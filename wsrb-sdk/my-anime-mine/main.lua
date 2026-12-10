-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: My Anime Mine
-- Full-parity modular SDK runner (~1.0-1.2 tabs, 0 game LocalScripts, Track Stats enabled).

local S = require("./state")
local F = require("./features")
local DATA = S.DATA

local DASHBOARD_URL = "https://quantumbloxhub-dashboard.vercel.app"
local VERIFY_URL = DASHBOARD_URL .. "/api/licenses/verify"
local TELEMETRY_URL = DASHBOARD_URL .. "/api/telemetry/push"
local GAME_ID = "my-anime-mine"

local function httpJson(url, payload, extraHeaders, maxAttempts)
    local headers = {
        ["Content-Type"] = "application/json",
        ["Accept"] = "application/json",
    }
    if type(extraHeaders) == "table" then
        for k, v in pairs(extraHeaders) do
            headers[k] = v
        end
    end
    local body = api.json_encode(payload)
    local attempts = math.max(1, tonumber(maxAttempts) or 3)
    for attempt = 1, attempts do
        local ok, reply = pcall(api.http, {
            url = url,
            method = "POST",
            headers = headers,
            body = body,
        })
        if ok and type(reply) == "table" then
            local status = tonumber(reply.status) or 0
            if status >= 200 and status < 300 then
                local okDec, data = pcall(api.json_decode, tostring(reply.body or "{}"))
                return true, status, (okDec and type(data) == "table") and data or {}
            end
            if status == 429 or status >= 500 then
                if attempt < attempts then
                    local waitSec = tonumber(reply.headers and reply.headers["retry-after"]) or (attempt * 2)
                    api.wait(math.min(10, math.max(1, waitSec)))
                else
                    return false, status, {}
                end
            else
                local okDec, data = pcall(api.json_decode, tostring(reply.body or "{}"))
                return false, status, (okDec and type(data) == "table") and data or {}
            end
        else
            if attempt < attempts then
                api.wait(attempt * 1.5)
            end
        end
    end
    return false, 0, {}
end

local function fastHash(str)
    local h = 5381
    local s = tostring(str or "")
    for i = 1, #s do
        h = (h * 33 + string.byte(s, i)) % 4294967296
    end
    return string.format("%08x_%d", h, #s)
end

-- 1. Mandatory License Verification (with HMAC Proof fallback on DB/quota spike)
local licenseKey = S.trim(config.LicenseKey):upper()
if licenseKey == "" or licenseKey == "QBH-YOUR-LICENSE-KEY" then
    S.setStatus("Missing LicenseKey")
    S.setStat("License", "Missing")
    S.setStat("HealthStatus", "Missing License")
    warn("[QBX-SDK] Set LicenseKey (QBH-XXXX-XXXX-XXXX) in W Service Script Settings.")
    return
end

S.setStatus("Verifying license...")
local username = S.lp and S.lp:name() or "Player"
local savedProof = tostring(api.recall("qbx_proof_" .. licenseKey) or "")
local verifyHeaders = { ["x-license-key"] = licenseKey }
if savedProof ~= "" then
    verifyHeaders["x-qbh-proof"] = savedProof
end

local vOk, vStatus, vData = httpJson(VERIFY_URL, {
    key = licenseKey,
    username = username,
    proof = savedProof ~= "" and savedProof or nil,
}, verifyHeaders)

if not vOk or vData.valid ~= true then
    local reasonCode = tostring((type(vData) == "table" and vData.reason) or "")
    local isTransient = (tonumber(vStatus) == 0 or tonumber(vStatus) == 429 or (tonumber(vStatus) or 0) >= 500 or reasonCode == "SERVICE_DEGRADED")
    if isTransient and savedProof ~= "" then
        warn("[QBX-SDK] License server busy/degraded (" .. tostring(reasonCode ~= "" and reasonCode or vStatus) .. ") — continuing with cached proof.")
    else
        if reasonCode == "INVALID_KEY" or reasonCode == "REVOKED" or reasonCode == "UNREDEEMED" then
            api.remember("qbx_proof_" .. licenseKey, "")
        end
        local reason = tostring((vData and (vData.message or vData.reason)) or ("HTTP " .. tostring(vStatus)))
        S.setStatus("License failed: " .. reason)
        S.setStat("License", "Invalid")
        S.setStat("HealthStatus", "License Invalid")
        warn("[QBX-SDK] License verification failed: " .. reason)
        return
    end
elseif type(vData.offlineProof) == "string" and vData.offlineProof ~= "" then
    savedProof = vData.offlineProof
    api.remember("qbx_proof_" .. licenseKey, savedProof)
end

-- Restore last remoteConfig cached across teleports/restarts when FollowWebRemote is enabled
if config.FollowWebRemote then
    local rawCachedRc = api.recall("qbx_rc_mam_" .. username)
    if type(rawCachedRc) == "string" and #rawCachedRc > 2 then
        local okRc, rc = pcall(api.json_decode, rawCachedRc)
        if okRc and type(rc) == "table" and tonumber(rc.revision) and tonumber(rc.revision) > 0 then
            S.remoteRev = tonumber(rc.revision)
            S.controls = type(rc.controls) == "table" and rc.controls or {}
            S.setStat("RemoteRev", S.remoteRev)
        end
    end
end

S.setStat("License", "Active")
S.setStat("HealthStatus", "Healthy")
S.setStatus("Binding remotes...")

-- 2. Bind Game Remotes & Send Initial Client Handshake Once Per Session
local remotes = S.bindRemotes()
api.spawn(function()
    local sess = tostring(api.session())
    if api.recall("qbx_mam_loaded") == sess then
        return
    end
    api.wait(1.5)
    local confirmLoad = remotes:child("ConfirmLoad")
    local clientLoaded = remotes:child("PlayerClientLoaded")
    local reqData = remotes:child("RequestData")
    if confirmLoad then pcall(api.fire_server, confirmLoad) end
    if clientLoaded then pcall(api.fire_server, clientLoaded) end
    if reqData then pcall(api.fire_server, reqData) end
    api.remember("qbx_mam_loaded", sess)
end)

-- 3. Web Telemetry, Track Stats, & Inventory Reporter
local startedAt = api.now()
local lastInvSig = ""
local prevRareCounts = nil

local function hasAnyActiveControl()
    if S.remoteRev <= 0 or not config.FollowWebRemote then
        return config.AutoTapRocks or config.AutoTakeChest or config.AutoSellOres or config.AutoEquipBestMiners or config.AutoClaimRewards or config.AutoEventClaim
    end
    for _, v in pairs(S.controls) do
        if v == true then
            return true
        end
    end
    return false
end

local function buildInventoryAndCounts(mg)
    local webInv = {}
    local wsrbInv = {}
    local totalUnits = 0
    local rareUnits = 0
    local sigParts = {}
    local newRareSnap = {}

    if type(mg.Characters) == "table" then
        for k, cnt in pairs(mg.Characters) do
            local qty = math.floor(tonumber(cnt) or 0)
            if qty > 0 then
                totalUnits = totalUnits + qty
                local cname, lv, var = S.parseCharStack(tostring(k))
                local cleanName = (cname ~= "" and cname) or tostring(k)
                local rar = S.getCharRarity(cleanName)
                local rarRank = DATA.RARITY_ORDER[rar] or 1
                if S.isRarePlus(rar) then
                    rareUnits = rareUnits + qty
                    newRareSnap[cleanName] = (newRareSnap[cleanName] or 0) + qty
                    if prevRareCounts and (prevRareCounts[cleanName] or 0) < newRareSnap[cleanName] then
                        pcall(api.report_item, cleanName, rar, 0, newRareSnap[cleanName] - (prevRareCounts[cleanName] or 0))
                    end
                end
                if #webInv < 60 then
                    table.insert(webInv, {
                        key = tostring(k),
                        name = cleanName,
                        rarity = rar,
                        kind = "Character",
                        count = qty,
                    })
                end
                if #wsrbInv < 80 then
                    table.insert(wsrbInv, {
                        id = tostring(k),
                        name = var and (cleanName .. " (" .. tostring(var) .. ")") or cleanName,
                        rarity = rar,
                        kind = "Character",
                        rank = rarRank,
                        count = qty,
                        value = lv,
                    })
                    table.insert(sigParts, tostring(k) .. "=" .. tostring(qty))
                end
            end
        end
    end
    prevRareCounts = newRareSnap

    local function appendSimple(tbl, kind, rarLabel, rankVal)
        if type(tbl) ~= "table" then return end
        for k, cnt in pairs(tbl) do
            local qty = math.floor(tonumber(cnt) or 0)
            if qty > 0 then
                if #webInv < 60 then
                    table.insert(webInv, { key = tostring(k), name = tostring(k), rarity = rarLabel, kind = kind, count = qty })
                end
                if #wsrbInv < 80 then
                    table.insert(wsrbInv, { id = kind .. ":" .. tostring(k), name = tostring(k), rarity = rarLabel, kind = kind, rank = rankVal, count = qty, value = 0 })
                    table.insert(sigParts, kind .. ":" .. tostring(k) .. "=" .. tostring(qty))
                end
            end
        end
    end

    appendSimple(mg.Pickaxes, "Pickaxe", "Tool", 3)
    appendSimple(mg.Ores, "Ore", "Ore", 2)
    appendSimple(mg.Items, "Item", "Item", 2)

    table.sort(sigParts)
    local sig = table.concat(sigParts, ";")
    if sig ~= lastInvSig and #wsrbInv > 0 then
        lastInvSig = sig
        pcall(api.set_inventory, wsrbInv)
    end

    return webInv, totalUnits, rareUnits
end

local telemetryPushCount = 0
local lastFullPushAt = 0
local lastFullStateHash = ""
local telemetryErrStreak = 0
local nextTelemetryPushAt = 0

local function pushTelemetry()
    local nowTs = api.now()
    if nowTs < nextTelemetryPushAt then
        return true, 0
    end
    local okUid, rawUid = pcall(api.get, S.lp, "UserId")
    local okDisp, rawDisp = pcall(api.get, S.lp, "DisplayName")

    local mg = S.getMineGame()
    local cash = S.getMoney()
    local gems = tonumber(mg.Gems) or 0
    local zoneNum = S.getZoneNum(mg)
    local zoneStr = "Z" .. tostring(zoneNum)
    local scrolls = tonumber(mg.SummonScrolls) or 0
    local dice = tonumber(mg.EnchantDice) or 0

    local foundCount = 0
    if type(mg.Found) == "table" then
        for _, v in pairs(mg.Found) do
            if v then foundCount = foundCount + 1 end
        end
    end

    local webInv, unitsOwned, rareUnits = buildInventoryAndCounts(mg)

    S.setStat("Zone", zoneStr)
    S.setStat("ZoneNum", zoneNum)
    S.setStat("Money", cash)
    S.setStat("Gems", gems)
    S.setStat("Units", unitsOwned)
    S.setStat("RareUnits", rareUnits)
    S.setStat("Scrolls", scrolls)
    S.setStat("Dice", dice)
    S.setStat("IndexFound", foundCount)
    S.setStat("OresSold", S.oresSoldCount)
    S.setStat("EventsClaimed", S.eventsClaimedCount)
    S.setStat("HealthStatus", "Healthy")
    S.flushActions()

    local active = hasAnyActiveControl()
    S.setStatus(active and ("Mining " .. zoneStr) or ("Standby " .. zoneStr))
    S.setInfo(string.format("Cash $%s | Gems %s | Units %d", S.formatNumber(cash), S.formatNumber(gems), unitsOwned))

    local stateSig = string.format("%d|%d|%d|%d|%d|%d|%s|%s", math.floor(cash), math.floor(gems), unitsOwned, scrolls, dice, foundCount, zoneStr, tostring(lastInvSig))
    local sHash = fastHash(stateSig)
    local sendHeartbeatOnly = telemetryPushCount > 0 and lastFullStateHash ~= "" and sHash == lastFullStateHash and (nowTs - lastFullPushAt) < 180

    local playerList = nil
    if not sendHeartbeatOnly then
        playerList = {}
        if S.playersSvc then
            for _, p in S.playersSvc:children() do
                if p ~= S.lp and #playerList < 25 then
                    local _, pUid = pcall(api.get, p, "UserId")
                    local _, pDisp = pcall(api.get, p, "DisplayName")
                    table.insert(playerList, {
                        username = p:name(),
                        displayName = type(pDisp) == "string" and pDisp or p:name(),
                        userId = tonumber(pUid) or 0,
                    })
                end
            end
        end
    end

    local pushHeaders = { ["x-api-key"] = licenseKey }
    if savedProof ~= "" then
        pushHeaders["x-qbh-proof"] = savedProof
    end

    local ok, httpStatus, parsed = httpJson(TELEMETRY_URL, {
        gameId = GAME_ID,
        placeId = api.place_id(),
        username = username,
        displayName = (okDisp and type(rawDisp) == "string") and rawDisp or username,
        robloxUserId = (okUid and tonumber(rawUid)) or 0,
        jobId = api.job_id(),
        heartbeatOnly = sendHeartbeatOnly and true or nil,
        stateHash = sHash,
        currency = cash,
        currencyFormatted = "$" .. S.formatNumber(cash),
        specialCurrencies = (not sendHeartbeatOnly) and { gems = gems } or nil,
        unitsOwned = unitsOwned,
        indexStats = { found = foundCount, total = 0 },
        inventoryCounts = (not sendHeartbeatOnly) and {
            ["Summon Scroll"] = scrolls,
            ["Enchanted Dice"] = dice,
            ["Units"] = unitsOwned,
        } or nil,
        fps = 60,
        ping = math.floor((api.ping() or 0) * 1000),
        progress = zoneStr .. " | Cash $" .. S.formatNumber(cash),
        activity = active and "WSRB SDK Active" or "WSRB SDK Standby",
        uptimeSeconds = math.floor(api.now() - startedAt),
        appliedRemoteRevision = S.remoteRev,
        serverPlayers = playerList,
    }, pushHeaders, 1)

    if ok and type(parsed) == "table" then
        telemetryPushCount = telemetryPushCount + 1
        if not sendHeartbeatOnly then
            lastFullPushAt = nowTs
            lastFullStateHash = sHash
        end
        if parsed.degraded == true then
            nextTelemetryPushAt = api.now() + 120
        end
        if type(parsed.remoteConfig) == "table" then
            local rev = tonumber(parsed.remoteConfig.revision) or 0
            if rev ~= S.remoteRev then
                S.remoteRev = rev
                S.controls = type(parsed.remoteConfig.controls) == "table" and parsed.remoteConfig.controls or {}
                S.setStat("RemoteRev", rev)
                local okEnc, rcJson = pcall(api.json_encode, {
                    revision = rev,
                    controls = S.controls,
                })
                if okEnc and type(rcJson) == "string" then
                    api.remember("qbx_rc_mam_" .. username, rcJson)
                end
                F.handleOneShotNonces()
                S.setStatus(hasAnyActiveControl() and ("Mining " .. zoneStr) or ("Standby " .. zoneStr))
            end
        end
        return true, httpStatus
    end
    return false, httpStatus
end

api.wait(0.8 + (math.random(0, 500) / 100))
pcall(pushTelemetry)
api.spawn(function()
    while true do
        local baseInterval = hasAnyActiveControl() and 45 or 90
        local jitter = math.random(0, 400) / 100
        api.wait(baseInterval + jitter)
        local nowTs = api.now()
        if nowTs >= nextTelemetryPushAt then
            local okCall, okPush, status = pcall(pushTelemetry)
            if okCall and okPush then
                telemetryErrStreak = 0
                if nextTelemetryPushAt <= nowTs then
                    nextTelemetryPushAt = 0
                end
            else
                telemetryErrStreak = math.min(telemetryErrStreak + 1, 5)
                local backoff = math.min(240, 30 * (2 ^ (telemetryErrStreak - 1)))
                nextTelemetryPushAt = api.now() + backoff
                if tonumber(status) == 429 or (tonumber(status) or 0) >= 500 then
                    S.setStatus("Sync backoff (" .. tostring(backoff) .. "s)")
                end
            end
        end
    end
end)

-- 4. Execution Loops (Fast Tap Loop + Slow Automation Coordinator)
api.spawn(function()
    while true do
        pcall(F.stepSlow)
        api.wait(1.5)
    end
end)

while true do
    pcall(F.stepFast)
    local tapDelay = math.max(0.5, math.min(5, tonumber(S.getControlVal("tapIntervalSec", config.TapInterval)) or 0.5))
    api.wait(tapDelay)
end
