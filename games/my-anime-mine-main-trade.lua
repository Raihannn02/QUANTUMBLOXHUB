--[[
    QUANTUMBLOXHUB — My Anime Mine: Main Acc Trade (v1.0.0)
    Track A (Windows & Mobile Executor) — Dedicated In-Game UI Module (No Web Remote Control)
    Companion to Track B Bot Trade SDK (SDK - AM - TRADE) for Private Server (PS) Ping-Pong Trading.

    Key Features:
      - 100% Auto Detect Player (PS): automatically locks onto bots in the Private Server one by one.
      - Auto Trade Index ONLY: sends filtered Index units (Zones Z1-Z16, Rarity filter, Qty 1 / Custom / All).
      - ZERO Item Sending from Main Acc: never stages Gems, Enchanted Dice, or Summon Scrolls from Main Acc.
      - Auto Accept, Ready & Confirm: seamlessly receives ping-pong Index returns & Bot Items (Gems/Dice/Scrolls).
      - Adonis Safe: zero hookmetamethod / __namecall, official GameState events, Pure-Executor UI Bridge.
      - Full Lifecycle Cleanup: STATE.connect, STATE.alive(), run-tokens, STATE.onCleanup (zero duplicate GUI).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VirtualUser = nil
pcall(function() VirtualUser = game:GetService("VirtualUser") end)

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local MODULE_VERSION = "v1.0.0"
local TARGET_PLACE_ID = 79389059854988
local TARGET_GAME_ID = 10740316645

local M = {}

function M.init(ctx)
    ctx = ctx or {}
    local STATE = ctx.STATE
    local UI = ctx.UI
    local WindUI = ctx.WindUI

    local function stripBom(s)
        if type(s) == "string" and s:sub(1, 3) == "\239\187\191" then
            return s:sub(4)
        end
        return s
    end

    local function httpGetWithRetry(url, maxAttempts, baseDelay)
        maxAttempts = tonumber(maxAttempts) or 5
        baseDelay = tonumber(baseDelay) or 0.8
        local reqFn = request or http_request or (syn and syn.request) or (fluxus and fluxus.request)
        local lastErr = "HTTP error"
        local function isBad(body)
            if type(body) ~= "string" then return true end
            local trimmed = body:match("^%s*(.-)%s*$") or ""
            local head = trimmed:sub(1, 256):lower()
            return (#trimmed == 0)
                or head:find("^<!doctype") ~= nil
                or head:find("^<html") ~= nil
                or head:find("502 bad gateway", 1, true) ~= nil
                or head:find("503 service", 1, true) ~= nil
                or head:find("504 gateway", 1, true) ~= nil
        end
        for attempt = 1, maxAttempts do
            local sep = url:find("?", 1, true) and "&" or "?"
            local reqUrl = url .. sep .. "t=" .. tostring(os.time())
            local useReq = (attempt % 2 == 0) and type(reqFn) == "function"
            local ok, body = pcall(function()
                if useReq then
                    local r = reqFn({
                        Url = reqUrl,
                        Method = "GET",
                        Headers = { ["Connection"] = "close", ["Accept"] = "text/plain, */*" },
                    })
                    local sc = type(r) == "table" and (tonumber(r.StatusCode) or tonumber(r.status_code) or 200) or 0
                    if sc >= 200 and sc < 300 then return r.Body or r.body or "" end
                    error("HTTP " .. tostring(sc))
                end
                return game:HttpGet(reqUrl)
            end)
            if ok and not isBad(body) then
                return stripBom(body):match("^%s*(.-)%s*$")
            end
            if (not ok or isBad(body)) and not useReq and type(reqFn) == "function" then
                local ok2, r2 = pcall(reqFn, {
                    Url = reqUrl,
                    Method = "GET",
                    Headers = { ["Connection"] = "close", ["Accept"] = "text/plain, */*" },
                })
                local sc2 = (ok2 and type(r2) == "table") and (tonumber(r2.StatusCode) or tonumber(r2.status_code) or 200) or 0
                local b2 = (ok2 and type(r2) == "table") and (r2.Body or r2.body or "") or ""
                if sc2 >= 200 and sc2 < 300 and not isBad(b2) then
                    return stripBom(b2):match("^%s*(.-)%s*$")
                end
            end
            lastErr = ok and "Received empty or HTML error response" or tostring(body)
            if attempt < maxAttempts then
                task.wait(math.min(6, baseDelay * (2 ^ (attempt - 1))) + (math.random(5, 35) / 100))
            end
        end
        error(lastErr)
    end

    local function safeLoad(src)
        local fn = loadstring or (type(getgenv) == "function" and getgenv().loadstring) or load
        return assert(fn(stripBom(src)))()
    end

    if not STATE then
        local initLifecycle = safeLoad(httpGetWithRetry(BASE_URL .. "/core/lifecycle.lua", 5, 0.8))
        STATE = initLifecycle(_G.STATE)
    end
    if not UI then
        UI = safeLoad(httpGetWithRetry(BASE_URL .. "/core/ui.lua", 5, 0.8))
    end
    local License = ctx.License
    if not License then
        local okLic, licMod = pcall(function()
            return safeLoad(httpGetWithRetry(BASE_URL .. "/core/license.lua", 5, 0.8))
        end)
        if okLic and type(licMod) == "table" then
            License = licMod
        end
    end

    -- PlaceId / GameId Guard
    if game.PlaceId ~= TARGET_PLACE_ID and game.GameId ~= TARGET_GAME_ID then
        if License and type(License.showWrongLoaderUI) == "function" then
            License.showWrongLoaderUI(STATE, UI, {
                expectedGameId = "my-anime-mine",
                expectedName = "My Anime Mine — Main Trade (PS)",
                expectedPlaceId = tostring(TARGET_PLACE_ID),
                currentName = "Unrecognized Map",
                currentPlaceId = game.PlaceId,
                currentGameId = game.GameId,
            })
        else
            warn("[QUANTUMBLOXHUB] Wrong game! Expected My Anime Mine (PlaceId " .. tostring(TARGET_PLACE_ID) .. ").")
        end
        return
    end

    local launched = false
    local function launchMainTrade()
        if launched or not STATE.alive() then
            return
        end
        launched = true

        if not WindUI then
            WindUI = UI.loadWindUI()
        end
        UI.attachNotify(STATE, WindUI)

    -- =========================================================================
    -- Pure-Executor UI Bridge (Avoids Luau Identity 2 Capability Errors)
    -- =========================================================================
    local pendingUI = {}
    local appliedUI = {}
    local uiTargets = {}
    local pendingNotifies = {}

    local function queueUI(key, text)
        if type(text) == "string" then
            pendingUI[key] = text
        end
    end

    local function queueNotify(title, content, duration)
        table.insert(pendingNotifies, {
            title = tostring(title or "QUANTUMBLOXHUB"),
            content = tostring(content or ""),
            duration = tonumber(duration) or 3,
        })
    end

    local function flushPendingUI()
        for key, text in pairs(pendingUI) do
            local target = uiTargets[key]
            if target and target.SetDesc then
                if appliedUI[key] ~= text then
                    local ok = pcall(function()
                        target:SetDesc(text)
                    end)
                    if ok then
                        appliedUI[key] = text
                    end
                end
                pendingUI[key] = nil
            end
        end
        if #pendingNotifies > 0 then
            local batch = pendingNotifies
            pendingNotifies = {}
            for _, n in ipairs(batch) do
                STATE.notify(n.title, n.content, n.duration)
            end
        end
    end

    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() then
            return
        end
        flushPendingUI()
    end)

    -- =========================================================================
    -- Safe Game Module Pre-Loader (Official Modules Only — Zero Hooks)
    -- =========================================================================
    local function waitForReplication(maxWaitSec)
        if not game:IsLoaded() then
            pcall(function() game.Loaded:Wait() end)
        end
        local startClk = os.clock()
        local deadline = startClk + (tonumber(maxWaitSec) or 60)
        while STATE.alive() and os.clock() < deadline do
            local lp = Players.LocalPlayer
            local mods = ReplicatedStorage:FindFirstChild("Modules")
            local itemsFolder = ReplicatedStorage:FindFirstChild("Items")
            if lp and mods and itemsFolder
                and mods:FindFirstChild("GameState")
                and mods:FindFirstChild("MineConfig") then
                return true
            end
            task.wait(0.25)
        end
        return false
    end

    waitForReplication(60)

    local cachedModules = {}
    local function getModule(name)
        if cachedModules[name] then
            return cachedModules[name]
        end
        local modulesFolder = ReplicatedStorage:FindFirstChild("Modules")
        local itemsFolder = ReplicatedStorage:FindFirstChild("Items")
        if not modulesFolder or not itemsFolder then
            return nil
        end
        local modScript = modulesFolder:FindFirstChild(name)
        if not modScript then
            return nil
        end
        local ok, result = pcall(require, modScript)
        if ok and result then
            cachedModules[name] = result
            return result
        end
        return nil
    end

    getModule("GameState")
    getModule("MineConfig")
    getModule("MineInventory")

    local function getMineData()
        local gs = getModule("GameState")
        if not gs or type(gs.GetData2) ~= "function" then
            return nil
        end
        local ok, data = pcall(gs.GetData2)
        if not ok or type(data) ~= "table" then
            return nil
        end
        return type(data.MineGame) == "table" and data.MineGame or nil
    end

    local lastRemoteAt = 0
    local function sendGameEvent(eventName, ...)
        local gs = getModule("GameState")
        if not gs or type(gs.SendEvent) ~= "function" then
            return false, "GameState.SendEvent is unavailable"
        end
        local now = os.clock()
        local waitDur = (lastRemoteAt + 0.25) - now
        if waitDur > 0.005 then
            task.wait(waitDur)
        end
        if not STATE.alive() then
            return false, "Stopped"
        end
        lastRemoteAt = os.clock()
        local ok, err = pcall(gs.SendEvent, eventName, ...)
        if not ok then
            return false, tostring(err)
        end
        return true, nil
    end

    -- =========================================================================
    -- Zone Catalog & Rarity Definitions
    -- =========================================================================
    local DEFAULT_BATCH_SIZE = 6
    local DEFAULT_REQUEST_TIMEOUT = 15
    local DEFAULT_TRADE_DELAY = 1.6
    local PING_PONG_RETURN_WAIT = 2.8

    local ALL_RARITIES = {
        "Common", "Uncommon", "Rare", "Epic", "Legendary",
        "Mythical", "Exotic", "Secret", "Divine",
        "Limited", "Exclusive", "Scaled",
    }
    local RARITY_ORDER = {
        Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5,
        Mythical = 6, Mythic = 6, Exotic = 7, Secret = 8, Divine = 9,
        Limited = 10, Exclusive = 11, Scaled = 12,
    }

    local zoneList = {}
    local zoneByKey = {}
    local zoneByLabel = {}
    local unitToZoneKey = {}

    local function buildZoneCatalog()
        table.clear(zoneList)
        table.clear(zoneByKey)
        table.clear(zoneByLabel)
        table.clear(unitToZoneKey)

        local cfg = getModule("MineConfig")
        if not cfg or type(cfg.ZoneKeys) ~= "table" or type(cfg.Zones) ~= "table" then
            for i = 1, 16 do
                local zk = "Z" .. tostring(i)
                local lbl = zk
                local info = { key = zk, index = i, label = lbl, poolCount = 0 }
                table.insert(zoneList, info)
                zoneByKey[zk] = info
                zoneByLabel[lbl] = info
            end
            return
        end

        for i, zk in ipairs(cfg.ZoneKeys) do
            local z = cfg.Zones[zk] or cfg.Zones[i]
            if type(z) == "table" then
                local displayName = tostring(z.DisplayName or z.Display or z.Name or zk)
                local label = string.format("%s - %s", tostring(zk), displayName)
                local poolSet = {}
                local poolCount = 0
                if type(z.CharacterPool) == "table" then
                    for k, v in pairs(z.CharacterPool) do
                        local uName = type(v) == "table" and (v.Name or v.ItemName or v.Id or k) or tostring(v)
                        if type(uName) == "string" and uName ~= "" and not poolSet[uName] then
                            poolSet[uName] = true
                            poolCount = poolCount + 1
                            unitToZoneKey[uName] = tostring(zk)
                        end
                    end
                end
                local info = {
                    key = tostring(zk),
                    index = i,
                    displayName = displayName,
                    label = label,
                    poolCount = poolCount,
                }
                table.insert(zoneList, info)
                zoneByKey[tostring(zk)] = info
                zoneByLabel[label] = info
            end
        end
    end

    buildZoneCatalog()

    local function getZoneDropdownLabels()
        local out = {}
        for _, z in ipairs(zoneList) do
            table.insert(out, z.label)
        end
        return out
    end

    local function resolveEntryZoneKey(entry, unitName)
        if unitToZoneKey[unitName] then
            return unitToZoneKey[unitName]
        end
        local zNum = tonumber(entry and entry.Zone)
        if zNum and zNum >= 1 and zoneList[zNum] then
            return zoneList[zNum].key
        end
        return "OTHER"
    end

    -- =========================================================================
    -- Runtime State (In-Game Controlled — Auto Detect PS Only)
    -- =========================================================================
    local cfg = {
        running = false,
        autoAccept = true,
        antiAfk = true,
        selectedZones = {},      -- map[zoneKey] = true
        selectedRarities = {
            mythical = true,
            exotic = true,
            limited = true,
        },
        qtyMode = "1",           -- "1" | "all"
    }

    local stats = {
        statusText = "Idle — Select Zones and enable Start Auto Trade Index (PS).",
        activeBotUserId = nil,
        activeBotName = "None (Waiting)",
        currentZoneLabel = "-",
        currentBatch = 0,
        totalBatches = 0,
        unitsSent = 0,
        unitsReturned = 0,
        itemsReceived = 0,
        botsCompleted = 0,
    }

    local sentIndexByBot = {}    -- [tostring(uid)] = { [unitName] = true }
    local finishedBotIds = {}    -- [uid] = true (all zones sent to this bot)
    local runToken = 0
    local autoReadyToken = 0

    -- Active Trade Session Tracking
    local currentSession = nil
    local lastClosedSessionId = 0
    local lastClosedReason = nil
    local sessionReachedSaving = false
    local sessionReadyAfterAt = 0
    local sessionConfirmAfterAt = 0
    local editSeq = 0
    local lastBatchSentEditId = 0
    local isSendingBatch = false
    local isAddingBatchItems = false
    local activeOutgoingTargetId = nil
    local pendingRequestQueue = {}
    local respondedRequestIds = {}
    local lastReadySentKey = nil
    local lastConfirmSentKey = nil
    local lastReadyActionAt = 0
    local lastPartnerOfferSig = ""
    local lastPartnerOfferChangeAt = 0
    local lastPassiveSnapshot = nil
    local lastIncomingTradeAt = 0
    local eventUnsubscribes = {}

    local function getBotBucket(uid)
        local k = tostring(uid)
        if type(sentIndexByBot[k]) ~= "table" then
            sentIndexByBot[k] = {}
        end
        return sentIndexByBot[k]
    end

    local function findPlayerByUserId(uid)
        if not uid then return nil end
        for _, p in ipairs(Players:GetPlayers()) do
            if p.UserId == uid then
                return p
            end
        end
        return nil
    end

    local function getOtherPlayersInServer()
        local list = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then
                table.insert(list, p)
            end
        end
        table.sort(list, function(a, b)
            return a.UserId < b.UserId
        end)
        return list
    end

    local function formatPlayerTag(p)
        if not p then return "None" end
        if p.DisplayName and p.DisplayName ~= "" and p.DisplayName ~= p.Name then
            return string.format("%s (@%s)", p.DisplayName, p.Name)
        end
        return "@" .. tostring(p.Name)
    end

    local function getOrderedSelectedZones()
        local out = {}
        for _, z in ipairs(zoneList) do
            if cfg.selectedZones[z.key] == true then
                table.insert(out, z)
            end
        end
        return out
    end

    local function updateLiveStatusCard()
        local bots = getOtherPlayersInServer()
        local batchStr = stats.totalBatches > 0
            and string.format("%d / %d", stats.currentBatch, stats.totalBatches)
            or "-"
        local zonesSel = getOrderedSelectedZones()
        local zListStr = "None"
        if #zonesSel > 0 then
            local keys = {}
            for _, z in ipairs(zonesSel) do
                table.insert(keys, z.key)
            end
            if #keys <= 6 then
                zListStr = table.concat(keys, ", ")
            else
                zListStr = string.format("%s ... %s (%d zones)", keys[1], keys[#keys], #keys)
            end
        end
        local stateBadge = cfg.running and "RUNNING" or "IDLE"

        queueUI("liveStatus", string.format(
            "SESSION\n  State  :  %s\n  Stage  :  %s\n\nBOT & QUEUE (PS)\n  Active Bot  :  %s   |   Bots in PS: %d\n  Zone / Batch  :  %s   |   Batch: %s\n  Zones Queue  :  %s\n\nCOUNTERS\n  Sent: %d   •   Returned: %d   •   Items: %d   •   Bots Done: %d",
            stateBadge,
            tostring(stats.statusText),
            tostring(stats.activeBotName),
            #bots,
            tostring(stats.currentZoneLabel),
            batchStr,
            zListStr,
            stats.unitsSent,
            stats.unitsReturned,
            stats.itemsReceived,
            stats.botsCompleted
        ))
    end

    local function setStatus(msg)
        stats.statusText = tostring(msg or "Idle")
        updateLiveStatusCard()
    end

    -- =========================================================================
    -- Trading Readiness & Inventory Helpers
    -- =========================================================================
    local function getTradeMaxStacks()
        local mc = getModule("MineConfig")
        local v = mc and tonumber(mc.TradeMaxStacks)
        return (v and v >= 1) and math.min(DEFAULT_BATCH_SIZE, math.floor(v)) or DEFAULT_BATCH_SIZE
    end

    local function isTradingReady()
        local modulesFolder = ReplicatedStorage:FindFirstChild("Modules")
        local cfgInst = modulesFolder and modulesFolder:FindFirstChild("MineConfig")
        if cfgInst and cfgInst:GetAttribute("TradingEnabled") ~= true then
            return false, "Trading is currently disabled by server."
        end
        local mg = getMineData()
        if not mg then
            return false, "MineGame data is still loading..."
        end
        if mg.TutorialDone ~= true then
            return false, "Complete the tutorial first."
        end
        local mc = getModule("MineConfig")
        if mc and type(mc.TradeUnlocked) == "function" then
            local ok, unlocked = pcall(mc.TradeUnlocked, mg)
            if ok and not unlocked then
                return false, "Trading is not unlocked yet."
            end
        end
        if LocalPlayer:GetAttribute("MineTradeSettling") == true then
            return false, "Settling previous trade..."
        end
        if mg.PendingTrade ~= nil and mg.PendingTrade ~= false then
            return false, "Settling previous trade..."
        end
        return true, nil
    end

    local function getPlayerTradeStatus(player)
        if not player or not player.Parent then
            return false, "Bot left server"
        end
        local mc = getModule("MineConfig")
        local attrOpen = (mc and mc.TradeOpenAttribute) or "MineTradeOpen"
        local attrBusy = (mc and mc.TradeBusyAttribute) or "MineTradeBusy"
        local attrQuiet = (mc and mc.TradeQuietAttribute) or "MineTradeQuiet"

        if player:GetAttribute(attrOpen) ~= true then
            return false, "Bot trading not ready yet"
        end
        if player:GetAttribute(attrQuiet) == true then
            return false, "Bot has trades muted (Quiet)"
        end
        if player:GetAttribute(attrBusy) == true then
            return false, "Bot busy in trade"
        end
        return true, "Ready"
    end

    local function getHotbarSlotMap(mg)
        local map = {}
        if type(mg) == "table" and type(mg.Hotbar) == "table" then
            for slotKey, itemKey in pairs(mg.Hotbar) do
                if type(itemKey) == "string" and itemKey ~= "" and map[itemKey] == nil then
                    map[itemKey] = slotKey
                end
            end
        end
        return map
    end

    local function getLockedEquippedKeySet(mg)
        local set = {}
        if type(mg) ~= "table" then return set end
        if type(mg.Aces) == "table" then
            for _, v in pairs(mg.Aces) do
                if type(v) == "string" and v ~= "" then set[v] = true end
            end
        end
        if type(mg.Holders) == "table" then
            for _, h in pairs(mg.Holders) do
                if type(h) == "table" then
                    local k = h.Key or h.Name or h.Char or h.Unit
                    if type(k) == "string" and k ~= "" then set[k] = true end
                elseif type(h) == "string" and h ~= "" then
                    set[h] = true
                end
            end
        end
        return set
    end

    -- Collect ONLY eligible Character Index units for the given zone (ZERO items/gems/dice/scrolls!)
    local function collectTradeableUnits(botUserId, zoneKey)
        local mg = getMineData()
        local inv = getModule("MineInventory")
        local mc = getModule("MineConfig")
        if not mg or not inv or type(inv.Collect) ~= "function" then
            return {}
        end

        local ok, rawEntries = pcall(inv.Collect, mg, "All")
        if not ok or type(rawEntries) ~= "table" then
            return {}
        end

        local entries = {}
        local seenKeys = {}
        for _, e in ipairs(rawEntries) do
            if type(e) == "table" and type(e.Key) == "string" and e.Key ~= "" and not seenKeys[e.Key] then
                seenKeys[e.Key] = true
                table.insert(entries, e)
            end
        end

        local hotbarMap = getHotbarSlotMap(mg)
        if type(inv.Resolve) == "function" then
            local extra = {}
            for itemKey in pairs(hotbarMap) do
                if not seenKeys[itemKey] then
                    local okR, resolved = pcall(inv.Resolve, mg, itemKey)
                    if okR and type(resolved) == "table" and type(resolved.Key) == "string" and resolved.Key ~= "" then
                        seenKeys[resolved.Key] = true
                        table.insert(extra, resolved)
                    end
                end
            end
            if #extra > 0 then
                local untradeMod = getModule("MineUntradeable")
                if untradeMod and type(untradeMod.Annotate) == "function" then
                    pcall(untradeMod.Annotate, mg, extra)
                end
                for _, e in ipairs(extra) do
                    table.insert(entries, e)
                end
            end
        end

        local lockedSet = getLockedEquippedKeySet(mg)
        local sentBucket = botUserId and getBotBucket(botUserId) or {}
        local hasRarityFilter = next(cfg.selectedRarities) ~= nil
        local maxPerTrade = (mc and tonumber(mc.TradeMaxCount)) or 999
        local byUnitName = {}

        for _, e in ipairs(entries) do
            if type(e) == "table" and e.Kind == "Character" and type(e.Key) == "string" then
                local unitName = tostring(e.Name or e.Display or e.Key)
                local entryZoneKey = resolveEntryZoneKey(e, unitName)
                if entryZoneKey == zoneKey then
                    local rarLow = string.lower(tostring(e.Rarity or "Common"))
                    if rarLow == "mythic" then rarLow = "mythical" end
                    local rarOk = (not hasRarityFilter) or (cfg.selectedRarities[rarLow] == true)
                    if rarOk then
                        local canStack = true
                        if mc and type(mc.TradeStack) == "function" then
                            local okS, resS = pcall(mc.TradeStack, e.Key)
                            canStack = okS and (resS ~= nil and resS ~= false)
                        end
                        local totalCount = tonumber(e.Count) or 0
                        local untradeable = tonumber(e.Untradeable) or 0
                        local tradeable = math.max(0, totalCount - untradeable)

                        if canStack and tradeable >= 1 and not lockedSet[e.Key] and not sentBucket[unitName] then
                            local sendQty = 1
                            if cfg.qtyMode == "all" then
                                sendQty = math.max(1, math.min(tradeable, maxPerTrade))
                            else
                                sendQty = 1
                            end

                            local inHotbar = hotbarMap[e.Key] ~= nil
                            local isPlain = (e.Key == unitName)
                            local existing = byUnitName[unitName]
                            local shouldReplace = false
                            if not existing then
                                shouldReplace = true
                            elseif isPlain ~= existing.isPlain then
                                shouldReplace = isPlain
                            elseif tradeable ~= existing.tradeable then
                                shouldReplace = tradeable > existing.tradeable
                            elseif (not inHotbar) and existing.inHotbar then
                                shouldReplace = true
                            end

                            if shouldReplace then
                                byUnitName[unitName] = {
                                    key = e.Key,
                                    name = unitName,
                                    display = tostring(e.Display or unitName),
                                    rarity = tostring(e.Rarity or "Common"),
                                    rarityRank = RARITY_ORDER[tostring(e.Rarity or "Common")] or 1,
                                    tradeable = tradeable,
                                    count = sendQty,
                                    isPlain = isPlain,
                                    inHotbar = inHotbar,
                                }
                            end
                        end
                    end
                end
            end
        end

        local list = {}
        for _, item in pairs(byUnitName) do
            table.insert(list, item)
        end
        table.sort(list, function(a, b)
            if a.rarityRank ~= b.rarityRank then return a.rarityRank < b.rarityRank end
            return a.name < b.name
        end)
        return list
    end

    local function hasPendingUnitsForBot(botUserId, orderedZones)
        for _, z in ipairs(orderedZones) do
            if #collectTradeableUnits(botUserId, z.key) > 0 then
                return true
            end
        end
        return false
    end

    -- =========================================================================
    -- Event-Driven Trade Session, Auto Accept & Auto Ready / Confirm
    -- =========================================================================
    local function hideTradeRequestFrame()
        pcall(function()
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            if not pg then return end
            local gui = pg:FindFirstChild("MineTrade")
            local rf = gui and gui:FindFirstChild("RequestFrame")
            if rf then rf.Visible = false end
        end)
    end

    local function prunePendingRequests()
        local now = os.clock()
        for i = #pendingRequestQueue, 1, -1 do
            if (now - pendingRequestQueue[i].receivedAt) > 25 then
                table.remove(pendingRequestQueue, i)
            end
        end
    end

    local function countOfferStacks(tbl)
        if type(tbl) ~= "table" then return 0 end
        local n = 0
        for _, v in pairs(tbl) do
            if (tonumber(v) or 0) > 0 then n = n + 1 end
        end
        return n
    end

    local function buildOfferSignature(tbl)
        if type(tbl) ~= "table" then return "" end
        local parts = {}
        for k, cnt in pairs(tbl) do
            local qty = math.floor(tonumber(cnt) or 0)
            if qty > 0 then
                table.insert(parts, tostring(k) .. "=" .. tostring(qty))
            end
        end
        if #parts == 0 then return "" end
        table.sort(parts)
        return table.concat(parts, ";")
    end

    local function tryAutoAcceptPendingRequest()
        if not STATE.alive() or not cfg.autoAccept or currentSession ~= nil then
            return false
        end
        prunePendingRequests()
        if #pendingRequestQueue == 0 then
            return false
        end

        local chosenIdx = nil
        -- Prefer active bot first, then any other bot in PS
        if stats.activeBotUserId then
            for i = #pendingRequestQueue, 1, -1 do
                if pendingRequestQueue[i].senderUserId == stats.activeBotUserId then
                    chosenIdx = i
                    break
                end
            end
        end
        if not chosenIdx then
            chosenIdx = #pendingRequestQueue
        end

        local req = table.remove(pendingRequestQueue, chosenIdx)
        if not req or not req.requestId or respondedRequestIds[req.requestId] then
            return false
        end
        respondedRequestIds[req.requestId] = true

        -- If we had no active bot yet, lock onto the sender
        if not stats.activeBotUserId and req.senderUserId then
            local sp = findPlayerByUserId(req.senderUserId)
            if sp then
                stats.activeBotUserId = sp.UserId
                stats.activeBotName = formatPlayerTag(sp)
            end
        end

        local ok = sendGameEvent("MineTradeRespond", true, req.requestId)
        if ok then
            lastIncomingTradeAt = os.clock()
            hideTradeRequestFrame()
            if not isSendingBatch then
                setStatus(string.format("Accepted incoming trade from %s (Return / Bot Items)...", tostring(req.senderName)))
            end
        end
        return ok
    end

    local function tryAutoReadyStep()
        if not STATE.alive() or not cfg.autoAccept then
            return
        end
        local s = currentSession
        if not s or type(s.SessionId) ~= "number" then
            return
        end
        if isAddingBatchItems then
            return
        end
        local now = os.clock()
        if (now - lastReadyActionAt) < 0.22 then
            return
        end

        local revKey = tostring(s.SessionId) .. ":" .. tostring(s.Revision or 0)
        if s.Stage == "negotiate" then
            if s.MeReady then return end
            if now < (sessionReadyAfterAt + 0.06) then return end
            if isSendingBatch and (tonumber(s.LastEditId) or 0) < lastBatchSentEditId then
                return
            end
            -- If partner is actively staging return units / items, wait until settled or partner Ready
            if not s.ThemReady and countOfferStacks(s.Get) > 0 and (now - lastPartnerOfferChangeAt) < 0.95 then
                return
            end
            if not isSendingBatch then
                -- Passive receiver mode (Bot returning Index or sending Gems/Dice/Scrolls): wait until Bot clicks Ready
                if not s.ThemReady then
                    return
                end
            end
            if lastReadySentKey ~= revKey then
                lastReadySentKey = revKey
                lastReadyActionAt = now
                sendGameEvent("MineTradeReady", true, s.SessionId, s.Revision)
                if not isSendingBatch then
                    setStatus("Ready sent — waiting for Confirm stage...")
                end
            end
        elseif s.Stage == "confirm" then
            if s.MeConfirmed then return end
            if now < (sessionConfirmAfterAt + 0.06) then return end
            if lastConfirmSentKey ~= revKey then
                lastConfirmSentKey = revKey
                lastReadyActionAt = now
                sendGameEvent("MineTradeConfirm", s.SessionId, s.Revision)
                if not isSendingBatch then
                    setStatus("Trade confirmed — finalizing...")
                end
            end
        end
    end

    local function bindGameEvent(eventName, handler)
        local gs = getModule("GameState")
        if not gs or type(gs.ListenToEvent) ~= "function" then
            return
        end
        local ok, unsub = pcall(gs.ListenToEvent, eventName, function(...)
            if not STATE.alive() then return end
            pcall(handler, ...)
        end)
        if ok and unsub ~= nil then
            table.insert(eventUnsubscribes, unsub)
        end
    end

    local KNOWN_ITEM_NAMES = {
        ["Gems"] = true,
        ["Enchanted Dice"] = true,
        ["Summon Scroll"] = true,
    }

    local function isIncomingKeyItem(rawKey)
        local k = tostring(rawKey or "")
        if KNOWN_ITEM_NAMES[k] then return true end
        local low = string.lower(k)
        if low:find("potion", 1, true) or low:find("elixir", 1, true) or low:find("dice", 1, true)
            or low:find("scroll", 1, true) or low:find("gem", 1, true) or low:find("pickaxe", 1, true) then
            return true
        end
        return false
    end

    bindGameEvent("MineTradeSync", function(session)
        if type(session) ~= "table" or type(session.SessionId) ~= "number" then
            return
        end
        if session.SessionId <= lastClosedSessionId then
            return
        end
        local isNew = (not currentSession) or (currentSession.SessionId ~= session.SessionId)
        if isNew then
            editSeq = tonumber(session.LastEditId) or 0
            sessionReachedSaving = false
            table.clear(pendingRequestQueue)
            activeOutgoingTargetId = nil
            lastPassiveSnapshot = nil
            lastPartnerOfferSig = ""
            lastPartnerOfferChangeAt = 0
        else
            editSeq = math.max(editSeq, tonumber(session.LastEditId) or 0)
        end

        currentSession = session
        sessionReadyAfterAt = os.clock() + (tonumber(session.ReadyAfter) or 0)
        sessionConfirmAfterAt = os.clock() + (tonumber(session.ConfirmAfter) or 0)
        if session.Stage == "saving" or session.Stage == "countdown" then
            sessionReachedSaving = true
        end

        local partnerSig = buildOfferSignature(session.Get)
        local partnerOfferChanged = false
        if partnerSig ~= lastPartnerOfferSig then
            lastPartnerOfferSig = partnerSig
            if partnerSig ~= "" then
                lastPartnerOfferChangeAt = os.clock()
                partnerOfferChanged = true
            end
        end

        -- Track what the bot is sending us (Index return units vs Items)
        if not isSendingBatch then
            local unitCount = 0
            local itemStacks = 0
            if type(session.Get) == "table" then
                for k, cnt in pairs(session.Get) do
                    local qty = math.floor(tonumber(cnt) or 0)
                    if qty > 0 then
                        if isIncomingKeyItem(k) then
                            itemStacks = itemStacks + 1
                        else
                            unitCount = unitCount + qty
                        end
                    end
                end
            end
            lastPassiveSnapshot = {
                sessionId = session.SessionId,
                partnerName = tostring(session.PartnerName or "Bot"),
                unitCount = unitCount,
                itemStacks = itemStacks,
            }
        end

        if cfg.autoAccept then
            local waitDelay = math.max(0.05, math.max(tonumber(session.ReadyAfter) or 0, tonumber(session.ConfirmAfter) or 0) + 0.06)
            if partnerOfferChanged and not session.ThemReady then
                waitDelay = math.max(waitDelay, 1.0)
            end
            task.delay(waitDelay, function()
                if STATE.alive() and cfg.autoAccept then
                    pcall(tryAutoReadyStep)
                end
            end)
        end
    end)

    bindGameEvent("MineTradeClosed", function(reason, sessionId)
        if type(sessionId) ~= "number" then return end
        lastClosedSessionId = math.max(lastClosedSessionId, sessionId)
        lastClosedReason = reason
        local wasSaving = sessionReachedSaving
        if currentSession and currentSession.SessionId == sessionId then
            currentSession = nil
        end

        local reasonLow = type(reason) == "string" and string.lower(reason) or ""
        local closedOk = wasSaving
            or reasonLow:find("complete", 1, true) ~= nil
            or reasonLow:find("success", 1, true) ~= nil
            or reasonLow:find("done", 1, true) ~= nil

        if not isSendingBatch and lastPassiveSnapshot and lastPassiveSnapshot.sessionId == sessionId then
            local snap = lastPassiveSnapshot
            lastPassiveSnapshot = nil
            if closedOk then
                if snap.unitCount > 0 then
                    stats.unitsReturned = stats.unitsReturned + snap.unitCount
                end
                if snap.itemStacks > 0 then
                    stats.itemsReceived = stats.itemsReceived + snap.itemStacks
                end
                lastIncomingTradeAt = os.clock()
                setStatus(string.format(
                    "Received from @%s (+%d returned unit%s, +%d item stack%s).",
                    snap.partnerName,
                    snap.unitCount, snap.unitCount == 1 and "" or "s",
                    snap.itemStacks, snap.itemStacks == 1 and "" or "s"
                ))
            end
        end

        if cfg.autoAccept and #pendingRequestQueue > 0 then
            task.delay(0.4, function()
                if STATE.alive() then
                    tryAutoAcceptPendingRequest()
                end
            end)
        end
    end)

    bindGameEvent("MineTradeShowRequest", function(senderName, senderUserId, requestId)
        if type(requestId) ~= "number" or respondedRequestIds[requestId] then
            return
        end
        if currentSession ~= nil then
            return
        end
        prunePendingRequests()
        local sUid = tonumber(senderUserId)
        for i = #pendingRequestQueue, 1, -1 do
            local ex = pendingRequestQueue[i]
            if ex.requestId == requestId or (sUid and ex.senderUserId == sUid) then
                table.remove(pendingRequestQueue, i)
            end
        end
        table.insert(pendingRequestQueue, {
            requestId = requestId,
            senderUserId = sUid,
            senderName = tostring(senderName or "Bot"),
            receivedAt = os.clock(),
        })
        if cfg.autoAccept then
            local delaySec = 0.08
            if activeOutgoingTargetId and sUid == activeOutgoingTargetId then
                delaySec = (LocalPlayer.UserId < sUid) and 0.03 or 0.18
            end
            task.delay(delaySec, function()
                if STATE.alive() and cfg.autoAccept then
                    tryAutoAcceptPendingRequest()
                end
            end)
        end
    end)

    bindGameEvent("MineTradeCancelRequest", function(requestId)
        for i = #pendingRequestQueue, 1, -1 do
            if pendingRequestQueue[i].requestId == requestId then
                table.remove(pendingRequestQueue, i)
            end
        end
    end)

    -- Watch PS players joining / leaving
    STATE.connect(Players.PlayerAdded, function()
        updateLiveStatusCard()
    end)
    STATE.connect(Players.PlayerRemoving, function(leavingPlr)
        if leavingPlr and stats.activeBotUserId == leavingPlr.UserId then
            if finishedBotIds[leavingPlr.UserId] then
                stats.botsCompleted = stats.botsCompleted + 1
            end
            stats.activeBotUserId = nil
            stats.activeBotName = "None (Waiting)"
            stats.currentZoneLabel = "-"
            stats.currentBatch = 0
            stats.totalBatches = 0
            setStatus(string.format("Bot @%s left PS — Scanning for next bot...", tostring(leavingPlr.Name)))
        else
            updateLiveStatusCard()
        end
    end)

    -- Background Auto-Ready Poller
    autoReadyToken = autoReadyToken + 1
    local myReadyToken = autoReadyToken
    STATE.spawn(function()
        while STATE.alive() and autoReadyToken == myReadyToken do
            if cfg.autoAccept then
                pcall(tryAutoReadyStep)
            end
            task.wait(0.25)
        end
    end)

    -- =========================================================================
    -- Wait For Settle & Execute One Index Batch
    -- =========================================================================
    local function waitForSettle(targetPlayer, token, maxWaitSec)
        local mc = getModule("MineConfig")
        local attrBusy = (mc and mc.TradeBusyAttribute) or "MineTradeBusy"
        local deadline = os.clock() + (maxWaitSec or 10)
        while STATE.alive() and cfg.running and runToken == token do
            if not targetPlayer or not targetPlayer.Parent then
                return false
            end
            local mg = getMineData()
            local selfSettling = LocalPlayer:GetAttribute("MineTradeSettling") == true
            local selfBusy = LocalPlayer:GetAttribute(attrBusy) == true
            local botBusy = targetPlayer:GetAttribute(attrBusy) == true
            local pendingFlag = mg and (mg.PendingTrade ~= nil and mg.PendingTrade ~= false)
            if not currentSession and not selfSettling and not selfBusy and not botBusy and not pendingFlag then
                return true
            end
            if os.clock() >= deadline then
                return true
            end
            task.wait(0.3)
        end
        return false
    end

    local function executeOneIndexBatch(targetPlayer, zoneInfo, batch, batchNum, totalBatches, token)
        local function isStillValid()
            return STATE.alive() and cfg.running and runToken == token and targetPlayer.Parent ~= nil
        end

        local batchLabel = string.format("Batch %d/%d", batchNum, math.max(batchNum, totalBatches))
        stats.currentZoneLabel = zoneInfo.label
        stats.currentBatch = batchNum
        stats.totalBatches = math.max(batchNum, totalBatches)

        -- 0. Release hotbar units if held in hand or full stack is being sent
        if not currentSession then
            local mgPre = getMineData()
            local hbMap = getHotbarSlotMap(mgPre)
            local releasedAny = false
            for _, u in ipairs(batch) do
                if not isStillValid() then return "stopped" end
                local slotKey = hbMap[u.key]
                if slotKey ~= nil then
                    local isHeld = mgPre and mgPre.Equipped == u.key
                    if isHeld or u.count >= u.tradeable then
                        sendGameEvent("MineAssignHotbar", slotKey, "")
                        releasedAny = true
                        task.wait(0.25)
                    end
                end
            end
            if releasedAny then task.wait(0.15) end
        end

        -- 1. If bot already sent us an incoming trade request (e.g. ping-pong return!), accept it as receiver FIRST
        if #pendingRequestQueue > 0 and not currentSession then
            tryAutoAcceptPendingRequest()
            return "incoming_handled"
        end

        -- 2. Send MineTradeRequest to Bot
        local okBot, botReason = getPlayerTradeStatus(targetPlayer)
        if not okBot then
            setStatus(string.format("[%s] Waiting for %s: %s", batchLabel, formatPlayerTag(targetPlayer), tostring(botReason)))
            return "wait"
        end

        setStatus(string.format("[%s] Sending Index request to %s (%d units)...", batchLabel, formatPlayerTag(targetPlayer), #batch))
        activeOutgoingTargetId = targetPlayer.UserId
        local sentOk = sendGameEvent("MineTradeRequest", targetPlayer.UserId)
        if not sentOk then
            activeOutgoingTargetId = nil
            return "failed"
        end

        local reqDeadline = os.clock() + DEFAULT_REQUEST_TIMEOUT
        while isStillValid() and os.clock() < reqDeadline do
            if currentSession and currentSession.PartnerUserId == targetPlayer.UserId then
                break
            end
            if #pendingRequestQueue > 0 then
                tryAutoAcceptPendingRequest()
            end
            task.wait(0.12)
        end
        activeOutgoingTargetId = nil

        if not isStillValid() then return "stopped" end
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            setStatus(string.format("[%s] Request timeout — retrying...", batchLabel))
            return "timeout"
        end

        -- 3. Stage Index units (ONLY Characters — ZERO items!)
        local activeSessionId = currentSession.SessionId
        sessionReachedSaving = false
        lastClosedReason = nil
        lastReadySentKey = nil
        lastConfirmSentKey = nil
        isSendingBatch = true
        isAddingBatchItems = true

        local lastSentEditId = editSeq
        for idx, unit in ipairs(batch) do
            if not isStillValid() or not currentSession or currentSession.SessionId ~= activeSessionId then
                isAddingBatchItems = false
                isSendingBatch = false
                return "cancelled"
            end
            if currentSession.Stage ~= "negotiate" then
                break
            end
            editSeq = editSeq + 1
            lastSentEditId = editSeq
            lastBatchSentEditId = editSeq
            sendGameEvent("MineTradeSetItem", unit.key, unit.count, activeSessionId, editSeq)
            setStatus(string.format("[%s] Staging %d/%d: %s x%d", batchLabel, idx, #batch, unit.display, unit.count))
            task.wait(0.28)
        end

        local ackDeadline = os.clock() + 10
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId and currentSession.Stage == "negotiate" do
            local acked = (tonumber(currentSession.LastEditId) or 0) >= lastSentEditId
            local reviewDone = os.clock() >= (sessionReadyAfterAt + 0.15)
            if acked and reviewDone then break end
            if os.clock() > ackDeadline then break end
            task.wait(0.15)
        end
        isAddingBatchItems = false

        if not isStillValid() then
            isSendingBatch = false
            return "stopped"
        end
        if not currentSession or currentSession.SessionId ~= activeSessionId then
            isSendingBatch = false
            return "cancelled"
        end

        -- 4. Ready & Confirm Stages
        local sessionDeadline = os.clock() + 75
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId do
            local stage = currentSession.Stage
            if stage == "negotiate" then
                if cfg.autoAccept then tryAutoReadyStep() end
                setStatus(string.format("[%s] Ready sent — waiting for bot...", batchLabel))
            elseif stage == "confirm" then
                if cfg.autoAccept then tryAutoReadyStep() end
                setStatus(string.format("[%s] Confirming Index trade...", batchLabel))
            elseif stage == "countdown" or stage == "saving" then
                sessionReachedSaving = true
                setStatus(string.format("[%s] Finalizing trade on server...", batchLabel))
            end
            if os.clock() > sessionDeadline then
                sendGameEvent("MineTradeCancel", activeSessionId)
                isSendingBatch = false
                return "timeout"
            end
            task.wait(0.25)
        end

        isSendingBatch = false
        task.wait(0.5)

        local succeeded = sessionReachedSaving
        if not succeeded and type(lastClosedReason) == "string" then
            local low = string.lower(lastClosedReason)
            if low:find("complete", 1, true) or low:find("success", 1, true) or low:find("done", 1, true) then
                succeeded = true
            end
        end

        if succeeded then
            local bucket = getBotBucket(targetPlayer.UserId)
            for _, u in ipairs(batch) do
                bucket[u.name] = true
                stats.unitsSent = stats.unitsSent + u.count
            end
            setStatus(string.format("[%s] Sent %d units (%s) to %s!", batchLabel, #batch, zoneInfo.key, formatPlayerTag(targetPlayer)))
            return "success"
        end
        return "cancelled"
    end

    -- =========================================================================
    -- Main Auto Detect PS Ping-Pong Loop
    -- =========================================================================
    local function pickNextBotInPS(orderedZones)
        local bots = getOtherPlayersInServer()
        -- 1. Keep current locked bot if still in server
        if stats.activeBotUserId then
            local cur = findPlayerByUserId(stats.activeBotUserId)
            if cur then
                return cur
            end
            stats.activeBotUserId = nil
            stats.activeBotName = "None (Waiting)"
        end
        -- 2. Pick first bot that has not finished all zones yet
        for _, p in ipairs(bots) do
            if not finishedBotIds[p.UserId] and hasPendingUnitsForBot(p.UserId, orderedZones) then
                stats.activeBotUserId = p.UserId
                stats.activeBotName = formatPlayerTag(p)
                return p
            end
        end
        -- 3. Fallback: any bot still in PS (so we can receive its return / items)
        if #bots > 0 then
            stats.activeBotUserId = bots[1].UserId
            stats.activeBotName = formatPlayerTag(bots[1])
            return bots[1]
        end
        return nil
    end

    local function startMainTradeLoop()
        runToken = runToken + 1
        local token = runToken

        STATE.spawn(function()
            local completedBatchesForBot = 0
            local consecutiveFails = 0
            local lastBotUid = nil

            while STATE.alive() and cfg.running and runToken == token do
                local orderedZones = getOrderedSelectedZones()
                local ready, readyErr = isTradingReady()

                if #orderedZones == 0 then
                    stats.currentZoneLabel = "-"
                    stats.currentBatch = 0
                    stats.totalBatches = 0
                    setStatus("Waiting — Select at least 1 Zone (Z1-Z16) to start.")
                    task.wait(1.5)
                elseif not ready then
                    setStatus("Paused — " .. tostring(readyErr))
                    task.wait(1.5)
                elseif currentSession ~= nil then
                    -- Currently in an active trade (e.g. receiving ping-pong return or items from bot)
                    setStatus("In active trade — Receiving return / bot items...")
                    task.wait(0.4)
                elseif #pendingRequestQueue > 0 and cfg.autoAccept then
                    -- Always prioritize accepting incoming return / item trade from bot
                    tryAutoAcceptPendingRequest()
                    task.wait(0.5)
                else
                    local bot = pickNextBotInPS(orderedZones)
                    if not bot then
                        stats.activeBotUserId = nil
                        stats.activeBotName = "None (Waiting)"
                        stats.currentZoneLabel = "-"
                        stats.currentBatch = 0
                        stats.totalBatches = 0
                        setStatus("Waiting for bot to join Private Server...")
                        task.wait(2.0)
                    else
                        if lastBotUid ~= bot.UserId then
                            lastBotUid = bot.UserId
                            completedBatchesForBot = 0
                            consecutiveFails = 0
                            queueNotify("Auto Detect (PS)", "Locked onto bot: " .. formatPlayerTag(bot), 3)
                        end

                        -- Find next zone (strict ascending order) with pending Index units for this bot
                        local activeZone = nil
                        local eligible = {}
                        for _, z in ipairs(orderedZones) do
                            local list = collectTradeableUnits(bot.UserId, z.key)
                            if #list > 0 then
                                activeZone = z
                                eligible = list
                                break
                            end
                        end

                        if not activeZone or #eligible == 0 then
                            -- All selected zones sent to this bot!
                            if not finishedBotIds[bot.UserId] then
                                finishedBotIds[bot.UserId] = true
                                queueNotify(
                                    "Index Complete",
                                    string.format("Finished sending all selected Index zones to %s. Waiting for bot returns & items...", formatPlayerTag(bot)),
                                    4
                                )
                            end
                            stats.currentZoneLabel = "Complete (Receiving)"
                            stats.currentBatch = completedBatchesForBot
                            stats.totalBatches = completedBatchesForBot
                            setStatus(string.format("All Index sent to %s — Waiting for returns, items & bot leave...", formatPlayerTag(bot)))
                            task.wait(1.5)
                        else
                            local maxStacks = getTradeMaxStacks()
                            local remBatches = math.ceil(#eligible / maxStacks)
                            local batchNum = completedBatchesForBot + 1
                            local totalBatches = completedBatchesForBot + remBatches
                            local batch = {}
                            for i = 1, math.min(maxStacks, #eligible) do
                                table.insert(batch, eligible[i])
                            end

                            local outcome = executeOneIndexBatch(bot, activeZone, batch, batchNum, totalBatches, token)
                            if outcome == "success" then
                                consecutiveFails = 0
                                completedBatchesForBot = completedBatchesForBot + 1
                                waitForSettle(bot, token, 10)
                                -- Ping-Pong Window: pause briefly so Bot Trade SDK can immediately return this batch
                                setStatus(string.format("Batch %d sent — Waiting for bot ping-pong return...", completedBatchesForBot))
                                local ppEnd = os.clock() + PING_PONG_RETURN_WAIT
                                while STATE.alive() and cfg.running and runToken == token and os.clock() < ppEnd do
                                    if currentSession ~= nil or #pendingRequestQueue > 0 then
                                        break
                                    end
                                    task.wait(0.2)
                                end
                                -- If bot initiated ping-pong return, let the receiver finish cleanly before next batch
                                if currentSession ~= nil or #pendingRequestQueue > 0 then
                                    if #pendingRequestQueue > 0 and cfg.autoAccept then
                                        tryAutoAcceptPendingRequest()
                                    end
                                    local retDeadline = os.clock() + 45
                                    while STATE.alive() and cfg.running and runToken == token and os.clock() < retDeadline do
                                        if currentSession == nil and #pendingRequestQueue == 0 then
                                            break
                                        end
                                        task.wait(0.3)
                                    end
                                    waitForSettle(bot, token, 10)
                                end
                                task.wait(DEFAULT_TRADE_DELAY)
                            elseif outcome == "incoming_handled" then
                                task.wait(0.6)
                            elseif outcome == "stopped" then
                                break
                            elseif outcome == "wait" then
                                task.wait(1.8)
                            else
                                consecutiveFails = consecutiveFails + 1
                                local backoff = math.min(10, DEFAULT_TRADE_DELAY + consecutiveFails * 1.5)
                                setStatus(string.format("Trade interrupted — Cooling down %.1fs before retry...", backoff))
                                task.wait(backoff)
                            end
                        end
                    end
                end
            end

            isSendingBatch = false
            isAddingBatchItems = false
            if STATE.alive() and not cfg.running then
                setStatus("Stopped — Ready to resume anytime.")
            end
        end)
    end

    local function stopMainTradeLoop()
        runToken = runToken + 1
        cfg.running = false
        isSendingBatch = false
        isAddingBatchItems = false
        activeOutgoingTargetId = nil
        setStatus("Stopped by user.")
    end

    -- =========================================================================
    -- Anti-AFK (Prevents 20m Idle Kick While Running PS Trade Queue)
    -- =========================================================================
    STATE.connect(LocalPlayer.Idled, function()
        if not STATE.alive() or not cfg.antiAfk or not VirtualUser then
            return
        end
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    end)

    -- =========================================================================
    -- Responsive In-Game WindUI (Windows & Mobile — QuantumBlue Theme)
    -- =========================================================================
    local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
    local isMobile = vp.X < 760
    local winSize = isMobile and UDim2.fromOffset(480, 350) or UDim2.fromOffset(580, 440)

    local Window = UI.createWindow(STATE, WindUI, {
        title = "QUANTUMBLOXHUB",
        author = "My Anime Mine — Main Trade (PS)",
        version = MODULE_VERSION,
        size = winSize,
        toggleKey = Enum.KeyCode.RightShift,
    })

    local TabTrade = Window:Tab({
        Title = "Main Trade (PS)",
        Icon = "repeat",
    })

    TabTrade:Section({ Title = "Live Status (Auto Detect PS)", Icon = "activity" })
    uiTargets.liveStatus = TabTrade:Paragraph({
        Title = "PS Auto-Trade Monitor",
        Desc = stats.statusText,
    })
    updateLiveStatusCard()

    TabTrade:Section({ Title = "Controls", Icon = "play" })
    TabTrade:Toggle({
        Title = "Start Auto Trade Index (PS)",
        Desc = "Automatically detects bots in your Private Server, sends Index units in batches, and receives returns & bot items.",
        Value = false,
        Flag = "mam_main_trade_run",
        Callback = function(state)
            cfg.running = (state == true)
            if cfg.running then
                startMainTradeLoop()
            else
                stopMainTradeLoop()
            end
        end,
    })

    TabTrade:Toggle({
        Title = "Auto Accept, Ready & Confirm",
        Desc = "Automatically accepts ping-pong Index returns and incoming Gems / Dice / Scrolls from bots in PS.",
        Value = true,
        Flag = "mam_main_trade_accept",
        Callback = function(state)
            cfg.autoAccept = (state == true)
        end,
    })

    TabTrade:Button({
        Title = "Reset Session Tracking",
        Desc = "Clears per-bot sent Index tracking and session counters so all bots can be traded fresh.",
        Callback = function()
            table.clear(sentIndexByBot)
            table.clear(finishedBotIds)
            stats.unitsSent = 0
            stats.unitsReturned = 0
            stats.itemsReceived = 0
            stats.botsCompleted = 0
            setStatus("Session tracking reset.")
            queueNotify("Main Trade (PS)", "Session tracking cleared.", 2.5)
        end,
    })

    TabTrade:Section({ Title = "Index Configuration (No Items Sent)", Icon = "sliders" })

    local zoneLabels = getZoneDropdownLabels()
    local zoneDropdown = TabTrade:Dropdown({
        Title = "Trade Index Zones (Z1-Z16)",
        Desc = "Pick which zones to send to bots (processed in ascending order). Zero items are ever sent from Main Acc.",
        Values = zoneLabels,
        Multi = true,
        AllowNone = true,
        Value = {},
        Flag = "mam_main_trade_zones",
        Callback = function(selected)
            table.clear(cfg.selectedZones)
            if type(selected) == "table" then
                for _, lbl in ipairs(selected) do
                    local info = zoneByLabel[lbl]
                    if info then
                        cfg.selectedZones[info.key] = true
                    end
                end
            end
            updateLiveStatusCard()
        end,
    })

    TabTrade:Button({
        Title = "Clear Zones",
        Desc = "Unselects all zones.",
        Callback = function()
            table.clear(cfg.selectedZones)
            if zoneDropdown then
                if type(zoneDropdown.Select) == "function" then
                    pcall(function() zoneDropdown:Select({}) end)
                elseif type(zoneDropdown.Set) == "function" then
                    pcall(function() zoneDropdown:Set({}) end)
                end
            end
            updateLiveStatusCard()
        end,
    })

    TabTrade:Dropdown({
        Title = "Filter Rarity Units",
        Desc = "Only units matching the selected rarities will be sent to bots.",
        Values = ALL_RARITIES,
        Multi = true,
        AllowNone = true,
        Value = { "Mythical", "Exotic", "Limited" },
        Flag = "mam_main_trade_rarities",
        Callback = function(selected)
            table.clear(cfg.selectedRarities)
            if type(selected) == "table" then
                for _, r in ipairs(selected) do
                    local low = string.lower(tostring(r))
                    if low == "mythic" then low = "mythical" end
                    cfg.selectedRarities[low] = true
                end
            end
        end,
    })

    TabTrade:Dropdown({
        Title = "Unit Send Quantity",
        Desc = "Choose how many copies of each unique unit to send per batch (1 is safest for Index).",
        Values = { "1 (Safe Index)", "All" },
        Multi = false,
        Value = "1 (Safe Index)",
        Flag = "mam_main_trade_qty_mode",
        Callback = function(val)
            local s = string.lower(tostring(val or "1"))
            if s:find("all", 1, true) then
                cfg.qtyMode = "all"
            else
                cfg.qtyMode = "1"
            end
        end,
    })

    local TabSettings = Window:Tab({
        Title = "Settings",
        Icon = "settings",
    })

    TabSettings:Section({ Title = "Session Safety", Icon = "shield" })
    TabSettings:Toggle({
        Title = "Anti-AFK",
        Desc = "Prevents 20-minute idle disconnect while waiting for bots in your Private Server.",
        Value = true,
        Flag = "mam_main_trade_antiafk",
        Callback = function(state)
            cfg.antiAfk = (state == true)
        end,
    })

    pcall(function()
        if TabTrade and TabTrade.Select then
            TabTrade:Select()
        end
    end)

    -- Disable default WindUI OpenButton and provide a clean Top-Center Minimize Pill
    pcall(function()
        if Window.EditOpenButton then
            Window:EditOpenButton({ Enabled = false })
        end
    end)

    local pillGui = nil
    local pillBtn = nil
    local pillDot = nil
    local pillTitle = nil
    pcall(function()
        local guiParent = game:GetService("CoreGui")
        if type(gethui) == "function" then
            local okH, hui = pcall(gethui)
            if okH and hui then guiParent = hui end
        end

        pillGui = Instance.new("ScreenGui")
        pillGui.Name = "QBX_MainTrade_TopPill"
        pillGui.ResetOnSpawn = false
        pillGui.IgnoreGuiInset = true
        pillGui.DisplayOrder = 999
        pillGui.Parent = guiParent

        pillBtn = Instance.new("TextButton")
        pillBtn.Name = "TopCenterPill"
        pillBtn.AnchorPoint = Vector2.new(0.5, 0)
        pillBtn.Position = UDim2.new(0.5, 0, 0, 10)
        pillBtn.Size = UDim2.fromOffset(276, 36)
        pillBtn.BackgroundColor3 = Color3.fromHex("#090E1A")
        pillBtn.BackgroundTransparency = 0.08
        pillBtn.AutoButtonColor = false
        pillBtn.Text = ""
        pillBtn.Visible = false
        pillBtn.Parent = pillGui

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(1, 0)
        corner.Parent = pillBtn

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromHex("#38BDF8")
        stroke.Thickness = 1.25
        stroke.Transparency = 0.25
        stroke.Parent = pillBtn

        local pad = Instance.new("UIPadding")
        pad.PaddingLeft = UDim.new(0, 10)
        pad.PaddingRight = UDim.new(0, 12)
        pad.Parent = pillBtn

        local layout = Instance.new("UIListLayout")
        layout.FillDirection = Enum.FillDirection.Horizontal
        layout.VerticalAlignment = Enum.VerticalAlignment.Center
        layout.Padding = UDim.new(0, 8)
        layout.Parent = pillBtn

        local logoAsset, isCustomLogo = UI.loadHubLogo()
        if isCustomLogo and type(logoAsset) == "string" and logoAsset ~= "" then
            local logoImg = Instance.new("ImageLabel")
            logoImg.Name = "Logo"
            logoImg.Size = UDim2.fromOffset(20, 20)
            logoImg.BackgroundTransparency = 1
            logoImg.Image = logoAsset
            logoImg.ScaleType = Enum.ScaleType.Fit
            logoImg.LayoutOrder = 1
            logoImg.Parent = pillBtn
        end

        pillDot = Instance.new("Frame")
        pillDot.Name = "StatusDot"
        pillDot.Size = UDim2.fromOffset(8, 8)
        pillDot.BackgroundColor3 = Color3.fromHex("#38BDF8")
        pillDot.BorderSizePixel = 0
        pillDot.LayoutOrder = 2
        pillDot.Parent = pillBtn
        local dotCorner = Instance.new("UICorner")
        dotCorner.CornerRadius = UDim.new(1, 0)
        dotCorner.Parent = pillDot

        pillTitle = Instance.new("TextLabel")
        pillTitle.Name = "Title"
        pillTitle.Size = UDim2.new(1, -92, 1, 0)
        pillTitle.BackgroundTransparency = 1
        pillTitle.Font = Enum.Font.GothamBold
        pillTitle.TextSize = 12
        pillTitle.TextColor3 = Color3.fromHex("#F8FAFC")
        pillTitle.TextXAlignment = Enum.TextXAlignment.Left
        pillTitle.TextTruncate = Enum.TextTruncate.AtEnd
        pillTitle.Text = "QUANTUMBLOXHUB • Main Trade"
        pillTitle.LayoutOrder = 3
        pillTitle.Parent = pillBtn

        local openBadge = Instance.new("TextLabel")
        openBadge.Name = "OpenBadge"
        openBadge.Size = UDim2.fromOffset(44, 20)
        openBadge.BackgroundColor3 = Color3.fromHex("#1D4ED8")
        openBadge.Font = Enum.Font.GothamBold
        openBadge.TextSize = 10
        openBadge.TextColor3 = Color3.fromHex("#FFFFFF")
        openBadge.Text = "OPEN"
        openBadge.LayoutOrder = 4
        openBadge.Parent = pillBtn
        local badgeCorner = Instance.new("UICorner")
        badgeCorner.CornerRadius = UDim.new(1, 0)
        badgeCorner.Parent = openBadge

        STATE.connect(pillBtn.Activated, function()
            if not STATE.alive() then return end
            pcall(function()
                if type(Window.Open) == "function" then
                    Window:Open()
                elseif type(Window.Toggle) == "function" then
                    Window:Toggle()
                end
            end)
        end)
    end)

    -- Sync Top-Center Pill visibility cleanly with WindUI minimized state (Pure-Executor RenderStepped)
    local guiRootRef = game:GetService("CoreGui")
    if type(gethui) == "function" then
        local okH, hui = pcall(gethui)
        if okH and hui then guiRootRef = hui end
    end
    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() or not pillBtn then
            return
        end
        local isMinimized = false
        pcall(function()
            if Window.Closed == true then
                isMinimized = true
            elseif type(Window.UIElements) == "table" and Window.UIElements.Main and Window.UIElements.Main.Visible == false then
                isMinimized = true
            else
                local wGui = guiRootRef and guiRootRef:FindFirstChild("WindUI")
                local wFolder = wGui and wGui:FindFirstChild("Window")
                if wFolder then
                    local anyVisibleFrame = false
                    local foundFrame = false
                    for _, ch in ipairs(wFolder:GetChildren()) do
                        if ch:IsA("Frame") then
                            foundFrame = true
                            if ch.Visible then
                                anyVisibleFrame = true
                                break
                            end
                        end
                    end
                    if foundFrame and not anyVisibleFrame then
                        isMinimized = true
                    end
                end
            end
        end)
        if pillBtn.Visible ~= isMinimized then
            pillBtn.Visible = isMinimized
        end
        if isMinimized and pillDot and pillTitle then
            local targetColor = cfg.running and Color3.fromHex("#34D399") or Color3.fromHex("#38BDF8")
            if pillDot.BackgroundColor3 ~= targetColor then
                pillDot.BackgroundColor3 = targetColor
            end
            local labelText = cfg.running
                and string.format("Main Trade • Sent %d | Ret %d", stats.unitsSent, stats.unitsReturned)
                or "QUANTUMBLOXHUB • Main Trade"
            if pillTitle.Text ~= labelText then
                pillTitle.Text = labelText
            end
        end
    end)

    -- Cleanup handler (zero zombie threads, zero duplicate listeners, destroys Top-Center Pill)
    STATE.onCleanup(function()
        runToken = runToken + 1
        autoReadyToken = autoReadyToken + 1
        cfg.running = false
        isSendingBatch = false
        isAddingBatchItems = false
        if pillGui then
            pcall(function() pillGui:Destroy() end)
            pillGui = nil
        end
        for _, unsub in ipairs(eventUnsubscribes) do
            if type(unsub) == "function" then
                pcall(unsub)
            elseif type(unsub) == "table" and type(unsub.Disconnect) == "function" then
                pcall(function() unsub:Disconnect() end)
            elseif typeof(unsub) == "RBXScriptConnection" then
                pcall(function() unsub:Disconnect() end)
            end
        end
        table.clear(eventUnsubscribes)
    end)

    queueNotify("QUANTUMBLOXHUB", "My Anime Mine — Main Trade (PS) loaded!", 3)
    end -- end launchMainTrade

    -- Mandatory License Gate (exact 5-arg signature: STATE, UI, WindUI, gameEntry, onSuccess)
    if not ctx.licenseVerified and License and type(License.requireLicense) == "function" then
        local gameEntry = {
            id = "my-anime-mine",
            name = "My Anime Mine — Main Trade (PS)",
            version = MODULE_VERSION,
        }
        License.requireLicense(STATE, UI, WindUI, gameEntry, function()
            task.spawn(launchMainTrade)
        end)
    else
        launchMainTrade()
    end
end

-- Standalone Execution Guard
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
