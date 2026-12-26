--[[
    QUANTUMBLOXHUB — Shared Telemetry Sender Core (v1.0.0)
    Connects all isolated game modules to https://quantumbloxhub.my.id/api/telemetry/push

    Bandwidth & Health Optimizations:
      - Adaptive Heartbeat: 30s active interval (min 20s), extends to 60s Idle Keepalive when metrics are unchanged.
      - Payload Deduplication: fingerprints key metrics to skip redundant active pushes.
      - Event & Trade Debouncing: flushes critical events/trades within ~2.5s without spamming per-tick requests.
      - Exponential Backoff: quietly backs off on 429 / 5xx / network errors (30s -> 60s -> 120s -> 240s).
      - Anti-Duplicate Guard: single active sender per client, cleanly released on STATE.onCleanup.
      - Zero Hardcoded Secrets: reads ApiKey strictly from getgenv().QBH_CONFIG; stays idle (0 requests) if unset.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")

local DEFAULT_ENDPOINT = "https://quantumbloxhub.my.id/api/telemetry/push"
local DEFAULT_FALLBACK_ENDPOINTS = {}
local DEFAULT_ACTIVE_INTERVAL = 35
local DEFAULT_IDLE_INTERVAL = 75
local HEADLESS_ACTIVE_INTERVAL = 60
local HEADLESS_IDLE_INTERVAL = 120
local MIN_INTERVAL = 25
local FULL_SNAPSHOT_MAX_AGE = 240

local function createTelemetry(STATE, defaultGameId)
    local genv = type(getgenv) == "function" and getgenv() or _G
    local LocalPlayer = Players.LocalPlayer

    local requestFn = request
        or http_request
        or (syn and syn.request)
        or (fluxus and fluxus.request)

    local telemetry = {
        active = false,
        gameId = defaultGameId,
        provider = nil,
        lastPushAt = 0,
        lastError = nil,
        pushCount = 0,
        remoteRevision = 0,
        remoteConfig = nil,
        latestVersion = nil,
    }

    local remoteListeners = {}
    local versionListeners = {}

    local startClock = os.clock()
    local currentFps = 60
    local fpsFrames = 0
    local fpsLastCheck = os.clock()
    local lastFingerprint = nil
    local lastFullStateHash = ""
    local lastFullPushAt = 0
    local consecutiveErrors = 0
    local nextAllowedPushAt = 0
    local pendingEvents = {}
    -- Pace requested by the server so the whole fleet stays inside the hosting quota
    local routineNotBefore = 0
    local eventNotBefore = 0
    local flushScheduled = false
    local httpInFlight = false
    local lastPlayersHash = ""
    local playersForceSyncAt = 0
    local started = false

    local function fastHash(str)
        local h = 5381
        local s = tostring(str or "")
        for i = 1, #s do
            h = (h * 33 + string.byte(s, i)) % 4294967296
        end
        return string.format("%08x_%d", h, #s)
    end

    local function getRemoteCacheFilename(gameId)
        local uname = LocalPlayer and LocalPlayer.Name or "player"
        local gClean = tostring(gameId or telemetry.gameId or "game"):gsub("[^%w_-]", "")
        local uClean = tostring(uname):gsub("[^%w_-]", "")
        return "qbh_rc_" .. gClean .. "_" .. uClean .. ".json"
    end

    local function saveCachedRemoteConfig(gameId, rc)
        if type(writefile) ~= "function" or type(rc) ~= "table" then
            return
        end
        local rev = tonumber(rc.revision) or 0
        if rev <= 0 then
            return
        end
        local okEnc, jsonStr = pcall(HttpService.JSONEncode, HttpService, {
            revision = rev,
            updatedAt = tonumber(rc.updatedAt) or 0,
            targetAccount = tostring(rc.targetAccount or ""),
            controls = type(rc.controls) == "table" and rc.controls or {},
        })
        if okEnc and type(jsonStr) == "string" then
            pcall(writefile, getRemoteCacheFilename(gameId), jsonStr)
        end
    end

    local function loadCachedRemoteConfig(gameId)
        if type(isfile) ~= "function" or type(readfile) ~= "function" then
            return nil
        end
        local fname = getRemoteCacheFilename(gameId)
        local okEx, exists = pcall(isfile, fname)
        if not okEx or not exists then
            return nil
        end
        local okRd, raw = pcall(readfile, fname)
        if not okRd or type(raw) ~= "string" or #raw < 2 then
            return nil
        end
        local okDec, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
        if okDec and type(decoded) == "table" and tonumber(decoded.revision) and tonumber(decoded.revision) > 0 then
            return decoded
        end
        return nil
    end

    local function readConfig()
        local cfg = (type(genv.QBH_CONFIG) == "table" and genv.QBH_CONFIG)
            or (type(_G.QBH_CONFIG) == "table" and _G.QBH_CONFIG)
            or nil
        if not cfg then
            return nil
        end
        if cfg.Enabled == false then
            return nil
        end
        local apiKey = type(cfg.ApiKey) == "string" and cfg.ApiKey:gsub("^%s+", ""):gsub("%s+$", "") or ""
        if apiKey == "" then
            return nil
        end
        local endpoint = (type(cfg.Endpoint) == "string" and cfg.Endpoint ~= "") and cfg.Endpoint or DEFAULT_ENDPOINT
        local isHeadless = (genv.QBH_HEADLESS == true) or (_G and _G.QBH_HEADLESS == true)
        local defaultActive = isHeadless and HEADLESS_ACTIVE_INTERVAL or DEFAULT_ACTIVE_INTERVAL
        local defaultIdle = isHeadless and HEADLESS_IDLE_INTERVAL or DEFAULT_IDLE_INTERVAL
        local activeInterval = math.max(MIN_INTERVAL, tonumber(cfg.HeartbeatInterval) or defaultActive)
        local idleInterval = math.max(activeInterval, tonumber(cfg.IdleInterval) or defaultIdle)
        return {
            apiKey = apiKey,
            offlineProof = type(cfg.OfflineProof) == "string" and cfg.OfflineProof or nil,
            endpoint = endpoint,
            gameId = (type(cfg.GameId) == "string" and cfg.GameId ~= "") and cfg.GameId or telemetry.gameId,
            activeInterval = activeInterval,
            idleInterval = idleInterval,
        }
    end

    local function readPingMs()
        local okLP, lpPing = pcall(function()
            return LocalPlayer:GetNetworkPing()
        end)
        if okLP and type(lpPing) == "number" and lpPing > 0 then
            return math.floor(lpPing * 1000 + 0.5)
        end
        local okSt, stPing = pcall(function()
            local item = Stats.Network.ServerStatsItem["Data Ping"]
            return item and tonumber(item:GetValue()) or 0
        end)
        if okSt and type(stPing) == "number" and stPing > 0 then
            return math.floor(stPing + 0.5)
        end
        return 0
    end

    local function readLeaderstatNumber(names)
        local ls = LocalPlayer and LocalPlayer:FindFirstChild("leaderstats")
        if not ls then
            return 0
        end
        for _, statName in ipairs(names) do
            local obj = ls:FindFirstChild(statName)
            if obj and typeof(obj.Value) == "number" then
                return obj.Value
            end
        end
        return 0
    end

    local function buildFingerprint(metrics)
        local parts = {
            tostring(math.floor(tonumber(metrics.currency) or 0)),
            tostring(metrics.currencyFormatted or ""),
            tostring(metrics.progress or ""),
            tostring(metrics.activity or ""),
        }
        if type(metrics.specialCurrencies) == "table" then
            local keys = {}
            for k in pairs(metrics.specialCurrencies) do
                table.insert(keys, tostring(k))
            end
            table.sort(keys)
            for _, k in ipairs(keys) do
                table.insert(parts, k .. "=" .. tostring(math.floor(tonumber(metrics.specialCurrencies[k]) or 0)))
            end
        end
        if type(metrics.inventoryCounts) == "table" then
            local keys = {}
            for k in pairs(metrics.inventoryCounts) do
                table.insert(keys, tostring(k))
            end
            table.sort(keys)
            for _, k in ipairs(keys) do
                table.insert(parts, "inv:" .. k .. "=" .. tostring(math.floor(tonumber(metrics.inventoryCounts[k]) or 0)))
            end
        end
        if type(metrics.liveBatch) == "table" and metrics.liveBatch.active then
            local lb = metrics.liveBatch
            table.insert(parts, "lb:" .. tostring(lb.mode or "") .. ":" .. tostring(lb.currentZone or "") .. ":" .. tostring(lb.currentBatch or 0) .. "/" .. tostring(lb.totalBatches or 0) .. ":" .. tostring(lb.stage or ""))
        else
            table.insert(parts, "lb:hidden")
        end
        return table.concat(parts, "|")
    end

    local function collectMetrics(overrideMetrics)
        local metrics = {}
        if type(telemetry.provider) == "function" then
            -- Run provider in an isolated child thread so requiring game ModuleScripts
            -- never lowers the Luau thread identity of the HTTP heartbeat coroutine.
            local done = false
            local okProvider = false
            local provided = nil
            task.spawn(function()
                okProvider, provided = pcall(telemetry.provider)
                done = true
            end)
            local deadline = os.clock() + 3
            while not done and os.clock() < deadline do
                task.wait(0.15)
            end
            if okProvider and type(provided) == "table" then
                for k, v in pairs(provided) do
                    metrics[k] = v
                end
            end
        end
        if type(overrideMetrics) == "table" then
            for k, v in pairs(overrideMetrics) do
                metrics[k] = v
            end
        end
        if metrics.currency == nil then
            metrics.currency = readLeaderstatNumber({ "Cash", "Money", "Coins", "Gems" })
        end
        return metrics
    end

    local function sendPayload(cfg, metrics, eventItem)
        if not requestFn or not cfg or not LocalPlayer then
            return false
        end
        if httpInFlight then
            return false
        end
        local now = os.clock()
        if now < nextAllowedPushAt then
            return false
        end

        local isEventPush = type(eventItem) == "table" or metrics.eventMessage ~= nil or metrics.trade ~= nil
        local fp = buildFingerprint(metrics)
        local sHash = fastHash(fp)
        local sendHeartbeatOnly = (not isEventPush)
            and telemetry.pushCount > 0
            and lastFullStateHash ~= ""
            and sHash == lastFullStateHash
            and (now - lastFullPushAt) < FULL_SNAPSHOT_MAX_AGE

        local serverPlayers = nil
        do
            local playerIds = {}
            local rawPlayers = {}
            local playerCount = 0
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LocalPlayer then
                    playerCount = playerCount + 1
                    if playerCount <= 25 then
                        table.insert(playerIds, tostring(p.UserId))
                        table.insert(rawPlayers, {
                            username = p.Name,
                            displayName = p.DisplayName,
                            userId = p.UserId,
                        })
                    end
                end
            end
            table.sort(playerIds)
            local playersHash = table.concat(playerIds, ",")
            if playersHash ~= lastPlayersHash or (now - playersForceSyncAt) >= 180 or telemetry.pushCount == 0 then
                serverPlayers = rawPlayers
                lastPlayersHash = playersHash
                playersForceSyncAt = now
            end
        end

        local numericCurrency = tonumber(metrics.currency) or 0
        if numericCurrency ~= numericCurrency or numericCurrency == math.huge or numericCurrency == -math.huge or numericCurrency < 0 then
            numericCurrency = 0
        end

        local payload = {
            clientType = "executor",
            gameId = cfg.gameId or telemetry.gameId,
            placeId = game.PlaceId,
            username = LocalPlayer.Name,
            displayName = LocalPlayer.DisplayName,
            robloxUserId = LocalPlayer.UserId,
            jobId = game.JobId,
            heartbeatOnly = sendHeartbeatOnly and true or nil,
            stateHash = sHash,
            currency = numericCurrency,
            currencyFormatted = (type(metrics.currencyFormatted) == "string" and metrics.currencyFormatted ~= "") and metrics.currencyFormatted or nil,
            specialCurrencies = (not sendHeartbeatOnly and type(metrics.specialCurrencies) == "table") and metrics.specialCurrencies or nil,
            inventoryCounts = (not sendHeartbeatOnly and type(metrics.inventoryCounts) == "table") and metrics.inventoryCounts or nil,
            fps = currentFps,
            ping = readPingMs(),
            progress = tostring(metrics.progress or "Active"),
            activity = tostring(metrics.activity or "Connected"),
            uptimeSeconds = math.floor(os.clock() - startClock),
            appliedRemoteRevision = tonumber(telemetry.remoteRevision) or 0,
            serverPlayers = serverPlayers,
            liveBatch = (not sendHeartbeatOnly and type(metrics.liveBatch) == "table" and metrics.liveBatch.active) and metrics.liveBatch or nil,
        }

        if type(eventItem) == "table" then
            payload.eventMessage = eventItem.eventMessage
            payload.eventLevel = eventItem.eventLevel
            payload.trade = eventItem.trade
            if type(eventItem.autoCompletedControls) == "table" then
                payload.autoCompletedControls = eventItem.autoCompletedControls
            end
        elseif metrics.eventMessage or metrics.trade then
            payload.eventMessage = metrics.eventMessage
            payload.eventLevel = metrics.eventLevel
            payload.trade = metrics.trade
        end

        local okEncode, body = pcall(HttpService.JSONEncode, HttpService, payload)
        if not okEncode or type(body) ~= "string" then
            return false
        end

        local headers = {
            ["Content-Type"] = "application/json",
            ["Connection"] = "close",
            ["x-api-key"] = cfg.apiKey,
            ["x-qbh-client"] = "executor",
        }
        if cfg.offlineProof and cfg.offlineProof ~= "" then
            headers["x-qbh-proof"] = cfg.offlineProof
        end

        local endpoints = { cfg.endpoint }
        local seenEp = { [cfg.endpoint] = true }
        local rawConf = type(genv.QBH_CONFIG) == "table" and genv.QBH_CONFIG or nil
        if rawConf and type(rawConf.FallbackEndpoints) == "table" then
            for _, ep in ipairs(rawConf.FallbackEndpoints) do
                if type(ep) == "string" and ep ~= "" and not seenEp[ep] then
                    seenEp[ep] = true
                    table.insert(endpoints, ep)
                end
            end
        end
        for _, ep in ipairs(DEFAULT_FALLBACK_ENDPOINTS) do
            if type(ep) == "string" and ep ~= "" and not seenEp[ep] then
                seenEp[ep] = true
                table.insert(endpoints, ep)
            end
        end

        httpInFlight = true
        local okReq, res, statusCode, rawBody, isHtmlProxyErr = false, nil, 0, nil, false
        for _, epUrl in ipairs(endpoints) do
            okReq, res = pcall(requestFn, {
                Url = epUrl,
                Method = "POST",
                Headers = headers,
                Body = body,
            })
            statusCode = (okReq and type(res) == "table") and (tonumber(res.StatusCode) or tonumber(res.status_code) or 200) or 0
            rawBody = (okReq and type(res) == "table") and (res.Body or res.body) or nil
            local headLow = type(rawBody) == "string" and rawBody:sub(1, 256):lower() or ""
            isHtmlProxyErr = headLow:find("<html", 1, true) ~= nil or headLow:find("temporarily paused", 1, true) ~= nil
            if okReq and statusCode >= 200 and statusCode < 300 and not isHtmlProxyErr then
                break
            end
        end
        httpInFlight = false
        body = nil
        if okReq and statusCode >= 200 and statusCode < 300 and not isHtmlProxyErr then
            consecutiveErrors = 0
            telemetry.lastPushAt = os.clock()
            telemetry.lastError = nil
            telemetry.pushCount = telemetry.pushCount + 1
            if not sendHeartbeatOnly then
                lastFullPushAt = telemetry.lastPushAt
                lastFullStateHash = sHash
            end

            -- Parse piggybacked Remote Control Config & latest Changelogs version (zero extra polling requests!)
            if type(rawBody) == "string" and #rawBody > 2 then
                local okDec, parsed = pcall(HttpService.JSONDecode, HttpService, rawBody)
                if okDec and type(parsed) == "table" then
                    local nextSec = tonumber(parsed.nextPushSec)
                    if nextSec then
                        nextSec = math.clamp(nextSec, MIN_INTERVAL, 900)
                        routineNotBefore = os.clock() + nextSec
                        eventNotBefore = os.clock() + math.max(20, nextSec / 3)
                    end
                    if parsed.degraded == true then
                        nextAllowedPushAt = os.clock() + math.max(cfg.idleInterval, 120)
                    end
                    if type(parsed.latestVersion) == "string" and parsed.latestVersion ~= "" then
                        local ver = parsed.latestVersion
                        if ver ~= telemetry.latestVersion then
                            telemetry.latestVersion = ver
                            for _, vListener in ipairs(versionListeners) do
                                task.spawn(function()
                                    pcall(vListener, ver)
                                end)
                            end
                        end
                    end
                    if type(parsed.remoteConfig) == "table" then
                        local rc = parsed.remoteConfig
                        local rev = tonumber(rc.revision) or 0
                        if rev > 0 and rev ~= telemetry.remoteRevision then
                            telemetry.remoteRevision = rev
                            telemetry.remoteConfig = rc
                            saveCachedRemoteConfig(cfg.gameId, rc)
                            for _, listener in ipairs(remoteListeners) do
                                task.spawn(function()
                                    pcall(listener, rc.controls or {}, rc)
                                end)
                            end
                            -- Send one lightweight ack heartbeat ~3s later so dashboard shows APPLIED promptly
                            task.delay(3, function()
                                if STATE.alive() and telemetry.remoteRevision == rev then
                                    local liveCfg = readConfig()
                                    if liveCfg then
                                        sendPayload(liveCfg, collectMetrics(), nil)
                                    end
                                end
                            end)
                        end
                    end
                end
            end
            return true
        end

        -- Bounded exponential backoff on 429 / 5xx / transient network errors (30s -> 60s -> 120s -> 240s max)
        consecutiveErrors = math.min(consecutiveErrors + 1, 5)
        local retryAfter = 0
        if okReq and type(res) == "table" and type(res.Headers) == "table" then
            retryAfter = tonumber(res.Headers["Retry-After"] or res.Headers["retry-after"]) or 0
        end
        local backoff = math.max(retryAfter, math.min(240, 30 * (2 ^ (consecutiveErrors - 1))))
        nextAllowedPushAt = os.clock() + backoff
        telemetry.lastError = statusCode > 0 and ("HTTP " .. tostring(statusCode)) or tostring(res)
        return false
    end

    function telemetry.registerProvider(gameId, providerFn)
        if type(gameId) == "string" and gameId ~= "" then
            telemetry.gameId = gameId
        end
        if type(providerFn) == "function" then
            telemetry.provider = providerFn
            if started and STATE.alive() then
                task.spawn(function()
                    task.wait(0.25)
                    if STATE.alive() and (telemetry.lastPushAt == 0 or (os.clock() - telemetry.lastPushAt) >= 3) then
                        telemetry.pushNow()
                    end
                end)
            end
        end
    end

    function telemetry.onRemoteConfig(fn)
        if type(fn) == "function" then
            table.insert(remoteListeners, fn)
            if type(telemetry.remoteConfig) ~= "table" then
                local cachedRc = loadCachedRemoteConfig(telemetry.gameId)
                if cachedRc then
                    telemetry.remoteRevision = tonumber(cachedRc.revision) or 0
                    telemetry.remoteConfig = cachedRc
                end
            end
            if type(telemetry.remoteConfig) == "table" then
                task.spawn(function()
                    pcall(fn, telemetry.remoteConfig.controls or {}, telemetry.remoteConfig)
                end)
            end
        end
    end

    function telemetry.onVersionSync(fn)
        if type(fn) == "function" then
            table.insert(versionListeners, fn)
            if type(telemetry.latestVersion) == "string" and telemetry.latestVersion ~= "" then
                task.spawn(function()
                    pcall(fn, telemetry.latestVersion)
                end)
            end
        end
    end

    function telemetry.getRemoteConfig()
        return telemetry.remoteConfig
    end

    function telemetry.getFps()
        return currentFps
    end

    function telemetry.getPing()
        return readPingMs()
    end

    function telemetry.pushEvent(level, message, trade, extra)
        local cfg = readConfig()
        if not cfg or not requestFn then
            return
        end
        local item = {
            eventLevel = level or "INFO",
            eventMessage = message,
            trade = trade,
        }
        if type(extra) == "table" and type(extra.autoCompletedControls) == "table" then
            item.autoCompletedControls = extra.autoCompletedControls
        end
        table.insert(pendingEvents, item)
        while #pendingEvents > 30 do
            table.remove(pendingEvents, 1)
        end

        -- Debounced flush (2.5s) so burst events don't spam serverless calls
        if not flushScheduled then
            flushScheduled = true
            task.delay(2.5, function()
                flushScheduled = false
                if not STATE.alive() then
                    return
                end
                local liveCfg = readConfig()
                if not liveCfg or #pendingEvents == 0 then
                    return
                end
                -- Not allowed yet: keep the event queued, the heartbeat loop delivers it
                if httpInFlight or os.clock() < math.max(eventNotBefore, nextAllowedPushAt) then
                    return
                end
                local ev = table.remove(pendingEvents, 1)
                local metrics = collectMetrics()
                lastFingerprint = buildFingerprint(metrics)
                sendPayload(liveCfg, metrics, ev)
            end)
        end
    end

    function telemetry.pushNow(customMetrics)
        local cfg = readConfig()
        if not cfg then
            return false
        end
        local metrics = collectMetrics(customMetrics)
        lastFingerprint = buildFingerprint(metrics)
        return sendPayload(cfg, metrics, nil)
    end

    function telemetry.start()
        if started then
            return
        end
        started = true
        telemetry.active = true
        local runToken = (tonumber(genv.__QBH_TELEMETRY_TOKEN__) or 0) + 1
        genv.__QBH_TELEMETRY_TOKEN__ = runToken
        genv.__QBH_TELEMETRY_RUNNING__ = true
        genv.QBH_PushTelemetry = telemetry.pushNow

        -- Lightweight FPS tracker
        STATE.connect(RunService.RenderStepped, function(dt)
            fpsFrames = fpsFrames + 1
            local now = os.clock()
            if now - fpsLastCheck >= 1 then
                currentFps = math.clamp(math.floor(fpsFrames / (now - fpsLastCheck) + 0.5), 1, 240)
                fpsFrames = 0
                fpsLastCheck = now
            elseif dt and dt > 0 and fpsFrames == 1 then
                currentFps = math.clamp(math.floor(1 / dt + 0.5), 1, 240)
            end
        end)

        -- Adaptive heartbeat loop (only collects metrics when a push window is actually due —
        -- eliminates 2-second inventory scan + GC/thread storms on multi-instance Android cloud phones)
        STATE.spawn(function()
            task.wait(1.5 + (math.random() * 6.5))
            local lastCheckedAt = 0
            while STATE.alive() and genv.__QBH_TELEMETRY_TOKEN__ == runToken do
                local cfg = readConfig()
                if cfg and requestFn then
                    local now = os.clock()
                    local elapsed = now - telemetry.lastPushAt
                    local hasPendingEvent = #pendingEvents > 0 and now >= eventNotBefore
                    local dueInitial = (telemetry.lastPushAt == 0)
                    local dueIdle = (elapsed >= cfg.idleInterval) and now >= routineNotBefore
                    local dueActiveCheck = now >= routineNotBefore and (elapsed >= cfg.activeInterval) and ((now - lastCheckedAt) >= cfg.activeInterval)

                    if (dueInitial or hasPendingEvent or dueIdle or dueActiveCheck) and not httpInFlight and now >= nextAllowedPushAt then
                        lastCheckedAt = now
                        local metrics = collectMetrics()
                        local fp = buildFingerprint(metrics)
                        local changed = (fp ~= lastFingerprint)
                        local shouldPush = dueInitial or hasPendingEvent or dueIdle or (changed and elapsed >= cfg.activeInterval)
                        if shouldPush then
                            local ev = hasPendingEvent and table.remove(pendingEvents, 1) or nil
                            if sendPayload(cfg, metrics, ev) then
                                lastFingerprint = fp
                            end
                        end
                    end
                    task.wait(hasPendingEvent and 2 or 4)
                else
                    -- Standby mode when QBH_CONFIG.ApiKey is not set (0 HTTP requests)
                    task.wait(6)
                end
            end
        end)

        STATE.onCleanup(function()
            telemetry.active = false
            started = false
            table.clear(pendingEvents)
            if genv.__QBH_TELEMETRY_TOKEN__ == runToken then
                genv.__QBH_TELEMETRY_RUNNING__ = nil
            end
            if genv.QBH_PushTelemetry == telemetry.pushNow then
                genv.QBH_PushTelemetry = nil
            end
        end)
    end

    return telemetry
end

return createTelemetry
