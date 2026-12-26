--[[
    QUANTUMBLOXHUB — My Anime Mine: Main Acc Trade (v1.4.1)
    Track A (Windows & Mobile Executor) — Dedicated In-Game UI Module (No Web Remote Control)
    Companion to Track B Bot Trade SDK (SDK - AM - TRADE v12) for Private Server (PS) Ping-Pong Trading.

    Key Features:
      - 100% Auto Detect Player (PS): automatically locks onto bots in the Private Server one by one.
      - Cross-Zone 8-Slot Batch Packing + Simultaneous 2-Way Ping-Pong Swap (3x-4x faster harvest).
      - Auto Trade Index ONLY: sends filtered Index units (Zones Z1-Z16, Rarity filter, Qty 1 / All).
      - ZERO Item Sending from Main Acc: never stages Gems, Enchanted Dice, or Summon Scrolls from Main Acc.
      - Live Exact Harvest Counter (+Gems, +Dice, +Scrolls, In-Flight Ledger) & 1.5s Disconnect Watchdog.
      - SELECT ALL / CLEAR ZONES + Local Config Auto-Save (zero secrets stored).
      - Adonis Safe: zero hookmetamethod / __namecall, official GameState events, Pure-Executor UI Bridge.
      - Full Lifecycle Cleanup: STATE.connect, STATE.alive(), run-tokens, STATE.onCleanup (zero duplicate GUI).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local VirtualUser = nil
pcall(function() VirtualUser = game:GetService("VirtualUser") end)

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local MODULE_VERSION = "v1.4.1"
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

    -- =========================================================================
    -- Pure-Executor HUD Bridge (Avoids Luau Identity 2 Capability Errors)
    -- =========================================================================
    local hudDirty = true
    local hudToastQueue = {}

    local function queueUI()
        hudDirty = true
    end

    local function queueNotify(title, content, duration)
        table.insert(hudToastQueue, {
            title = tostring(title or "QUANTUMBLOXHUB"),
            content = tostring(content or ""),
            duration = tonumber(duration) or 3,
        })
    end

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
    local DEFAULT_BATCH_SIZE = 8
    local DEFAULT_REQUEST_TIMEOUT = 15
    local DEFAULT_TRADE_DELAY = 1.2
    local FAST_SWAP_NEXT_DELAY = 0.65
    local PING_PONG_RETURN_WAIT = 3.2
    local BOT_WAIT_HINT_SEC = 20
    local BOT_SKIP_AFTER_SEC = 60
    local BOT_SKIP_FOR_SEC = 45
    local SESSION_STALE_SEC = 100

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

    local LOCAL_CFG_FILE = "qbh_mam_main_trade_cfg.json"
    local VALID_RARITY_KEYS = {}
    for _, rName in ipairs(ALL_RARITIES) do
        VALID_RARITY_KEYS[string.lower(rName)] = true
    end

    local function saveLocalTradeConfig()
        if type(writefile) ~= "function" then
            return
        end
        pcall(function()
            local zonesArr = {}
            for zk, on in pairs(cfg.selectedZones) do
                if on == true and zoneByKey[zk] then
                    table.insert(zonesArr, zk)
                end
            end
            table.sort(zonesArr)
            local rarsArr = {}
            for rk, on in pairs(cfg.selectedRarities) do
                if on == true and VALID_RARITY_KEYS[rk] then
                    table.insert(rarsArr, rk)
                end
            end
            table.sort(rarsArr)
            local payload = {
                version = 1,
                autoAccept = cfg.autoAccept == true,
                antiAfk = cfg.antiAfk == true,
                qtyMode = (cfg.qtyMode == "all") and "all" or "1",
                selectedZones = zonesArr,
                selectedRarities = rarsArr,
            }
            writefile(LOCAL_CFG_FILE, HttpService:JSONEncode(payload))
        end)
    end

    local function loadLocalTradeConfig()
        if type(readfile) ~= "function" then
            return
        end
        pcall(function()
            if type(isfile) == "function" and not isfile(LOCAL_CFG_FILE) then
                return
            end
            local raw = readfile(LOCAL_CFG_FILE)
            if type(raw) ~= "string" or #raw == 0 then
                return
            end
            local decoded = HttpService:JSONDecode(raw)
            if type(decoded) ~= "table" then
                return
            end
            if type(decoded.autoAccept) == "boolean" then
                cfg.autoAccept = decoded.autoAccept
            end
            if type(decoded.antiAfk) == "boolean" then
                cfg.antiAfk = decoded.antiAfk
            end
            if decoded.qtyMode == "all" or decoded.qtyMode == "1" then
                cfg.qtyMode = decoded.qtyMode
            end
            if type(decoded.selectedZones) == "table" then
                table.clear(cfg.selectedZones)
                for _, zk in ipairs(decoded.selectedZones) do
                    local k = tostring(zk or "")
                    if zoneByKey[k] then
                        cfg.selectedZones[k] = true
                    end
                end
            end
            if type(decoded.selectedRarities) == "table" then
                table.clear(cfg.selectedRarities)
                for _, rk in ipairs(decoded.selectedRarities) do
                    local k = string.lower(tostring(rk or ""))
                    if VALID_RARITY_KEYS[k] then
                        cfg.selectedRarities[k] = true
                    end
                end
            end
        end)
    end

    loadLocalTradeConfig()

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
        gemsHarvested = 0,
        diceHarvested = 0,
        scrollsHarvested = 0,
        otherItemsHarvested = 0,
        botsCompleted = 0,
    }

    local sentIndexByBot = {}    -- [tostring(uid)] = { [unitName] = true }
    local unreturnedByBot = {}   -- [tostring(uid)] = { [unitName] = count }
    local finishedBotIds = {}    -- [uid] = true (all zones sent to this bot)
    local runToken = 0
    local autoReadyToken = 0

    local function formatCompactNum(num)
        local n = math.floor(tonumber(num) or 0)
        if n >= 1e9 then
            return string.format("%.2fB", n / 1e9):gsub("%.00B$", "B")
        elseif n >= 1e6 then
            return string.format("%.2fM", n / 1e6):gsub("%.00M$", "M")
        elseif n >= 1e4 then
            return string.format("%.1fK", n / 1e3):gsub("%.0K$", "K")
        elseif n >= 1e3 then
            return string.format("%.2fK", n / 1e3):gsub("0K$", "K"):gsub("%.K$", "K")
        end
        return tostring(n)
    end

    -- Active Trade Session Tracking
    local currentSession = nil
    local lastSessionSyncAt = 0
    local botWaitSince = {}
    local botSkipUntil = {}
    local lastClosedSessionId = 0
    local lastClosedReason = nil
    local sessionReachedSaving = false
    local sessionReadyAfterAt = 0
    local sessionConfirmAfterAt = 0
    local editSeq = 0
    local lastBatchSentEditId = 0
    local isSendingBatch = false
    local isAddingBatchItems = false
    local batchStagingFinishedAt = 0
    local expectSimultaneousReturn = false
    local activeOutgoingTargetId = nil
    local pendingRequestQueue = {}
    local respondedRequestIds = {}
    local lastReadySentKey = nil
    local lastConfirmSentKey = nil
    local lastReadyActionAt = 0
    local lastPartnerOfferSig = ""
    local lastPartnerOfferChangeAt = 0
    local lastIncomingSnapshot = nil
    local lastIncomingTradeAt = 0
    local eventUnsubscribes = {}

    local function getBotBucket(uid)
        local k = tostring(uid)
        if type(sentIndexByBot[k]) ~= "table" then
            sentIndexByBot[k] = {}
        end
        return sentIndexByBot[k]
    end

    local function getUnreturnedBucket(uid)
        local k = tostring(uid)
        if type(unreturnedByBot[k]) ~= "table" then
            unreturnedByBot[k] = {}
        end
        return unreturnedByBot[k]
    end

    local function countUnreturnedUnits(optionalUid)
        local total = 0
        if optionalUid ~= nil then
            local b = unreturnedByBot[tostring(optionalUid)]
            if type(b) == "table" then
                for _, c in pairs(b) do
                    total = total + math.max(0, math.floor(tonumber(c) or 0))
                end
            end
            return total
        end
        for _, b in pairs(unreturnedByBot) do
            if type(b) == "table" then
                for _, c in pairs(b) do
                    total = total + math.max(0, math.floor(tonumber(c) or 0))
                end
            end
        end
        return total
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
        queueUI()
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

    -- Cross-Zone 8-Slot Candidate Collector (packs eligible units across all selected zones in Z1 -> Z16 order)
    local function collectAllPendingUnitsForBot(botUserId, orderedZones)
        local combined = {}
        local seenUnitNames = {}
        for _, z in ipairs(orderedZones) do
            local zUnits = collectTradeableUnits(botUserId, z.key)
            for _, u in ipairs(zUnits) do
                if not seenUnitNames[u.name] then
                    seenUnitNames[u.name] = true
                    u.zoneKey = z.key
                    u.zoneIndex = z.index
                    u.zoneLabel = z.label
                    table.insert(combined, u)
                end
            end
        end
        return combined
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
            -- Simultaneous 2-Way Swap Guard:
            -- 1. If bot has unreturned units in-flight from previous batch, allow 1.25s window for bot to begin staging return units
            if isSendingBatch and expectSimultaneousReturn and not s.ThemReady and countOfferStacks(s.Get) == 0 then
                if batchStagingFinishedAt > 0 and (now - batchStagingFinishedAt) < 1.25 then
                    return
                end
            end
            -- 2. If partner is actively staging return units / items, wait until settled (>=1.10s) or partner Ready
            if not s.ThemReady and countOfferStacks(s.Get) > 0 and (now - lastPartnerOfferChangeAt) < 1.10 then
                return
            end
            if not isSendingBatch then
                -- Passive receiver mode (Bot returning final Index or sending Gems/Dice/Scrolls): wait until Bot clicks Ready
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
            or low:find("scroll", 1, true) or low:find("gem", 1, true) or low:find("pickaxe", 1, true)
            or low:find("key", 1, true) then
            return true
        end
        return false
    end

    local function parseIncomingUnitName(rawKey)
        local k = tostring(rawKey or "")
        local base = k:match("^([^|]+)")
        return (base and base ~= "") and base or k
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
            lastIncomingSnapshot = nil
            lastPartnerOfferSig = ""
            lastPartnerOfferChangeAt = 0
        else
            editSeq = math.max(editSeq, tonumber(session.LastEditId) or 0)
        end

        currentSession = session
        lastSessionSyncAt = os.clock()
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

        -- Always snapshot incoming session.Get (supports BOTH passive receive AND simultaneous 2-way swap!)
        local unitCount = 0
        local itemStacks = 0
        local gemsQty = 0
        local diceQty = 0
        local scrollsQty = 0
        local otherItemsQty = 0
        local unitMap = {}
        if type(session.Get) == "table" then
            for k, cnt in pairs(session.Get) do
                local qty = math.floor(tonumber(cnt) or 0)
                if qty > 0 then
                    local keyStr = tostring(k or "")
                    if keyStr == "Gems" then
                        itemStacks = itemStacks + 1
                        gemsQty = gemsQty + qty
                    elseif keyStr == "Enchanted Dice" then
                        itemStacks = itemStacks + 1
                        diceQty = diceQty + qty
                    elseif keyStr == "Summon Scroll" then
                        itemStacks = itemStacks + 1
                        scrollsQty = scrollsQty + qty
                    elseif isIncomingKeyItem(keyStr) then
                        itemStacks = itemStacks + 1
                        otherItemsQty = otherItemsQty + qty
                    else
                        unitCount = unitCount + qty
                        local uName = parseIncomingUnitName(keyStr)
                        unitMap[uName] = (unitMap[uName] or 0) + qty
                    end
                end
            end
        end
        lastIncomingSnapshot = {
            sessionId = session.SessionId,
            partnerUserId = tonumber(session.PartnerUserId) or stats.activeBotUserId,
            partnerName = tostring(session.PartnerName or "Bot"),
            unitCount = unitCount,
            unitMap = unitMap,
            itemStacks = itemStacks,
            gems = gemsQty,
            dice = diceQty,
            scrolls = scrollsQty,
            otherItems = otherItemsQty,
        }

        if cfg.autoAccept then
            local waitDelay = math.max(0.05, math.max(tonumber(session.ReadyAfter) or 0, tonumber(session.ConfirmAfter) or 0) + 0.06)
            if partnerOfferChanged and not session.ThemReady then
                waitDelay = math.max(waitDelay, 1.1)
            end
            task.delay(waitDelay, function()
                if STATE.alive() and cfg.autoAccept then
                    pcall(tryAutoReadyStep)
                end
            end)
        end
    end)

    bindGameEvent("MineTradeClosed", function(reason, sessionId)
        -- Some closes arrive without an id: they still end the session that is open
        if type(sessionId) ~= "number" then
            sessionId = currentSession and currentSession.SessionId
        end
        if type(sessionId) ~= "number" then return end
        lastClosedSessionId = math.max(lastClosedSessionId, sessionId)
        lastClosedReason = reason
        local wasSaving = sessionReachedSaving
        if currentSession and currentSession.SessionId == sessionId then
            currentSession = nil
        end

        local reasonLow = type(reason) == "string" and string.lower(reason) or ""
        local isAborted = reasonLow:find("cancel", 1, true) ~= nil
            or reasonLow:find("declin", 1, true) ~= nil
            or reasonLow:find("abort", 1, true) ~= nil
            or reasonLow:find("fail", 1, true) ~= nil
            or reasonLow:find("timeout", 1, true) ~= nil
            or reasonLow:find("left", 1, true) ~= nil
            or reasonLow:find("disconnect", 1, true) ~= nil
        local closedOk = (not isAborted) and (
            wasSaving
            or reasonLow:find("complete", 1, true) ~= nil
            or reasonLow:find("success", 1, true) ~= nil
            or reasonLow:find("done", 1, true) ~= nil
        )

        if lastIncomingSnapshot and lastIncomingSnapshot.sessionId == sessionId then
            local snap = lastIncomingSnapshot
            lastIncomingSnapshot = nil
            if closedOk and (snap.unitCount > 0 or snap.itemStacks > 0) then
                if snap.unitCount > 0 then
                    stats.unitsReturned = stats.unitsReturned + snap.unitCount
                    if snap.partnerUserId then
                        local ub = unreturnedByBot[tostring(snap.partnerUserId)]
                        if type(ub) == "table" then
                            for uName, rQty in pairs(snap.unitMap) do
                                if ub[uName] then
                                    ub[uName] = math.max(0, ub[uName] - rQty)
                                    if ub[uName] <= 0 then
                                        ub[uName] = nil
                                    end
                                end
                            end
                        end
                    end
                end
                if snap.itemStacks > 0 then
                    stats.itemsReceived = stats.itemsReceived + snap.itemStacks
                    stats.gemsHarvested = stats.gemsHarvested + (snap.gems or 0)
                    stats.diceHarvested = stats.diceHarvested + (snap.dice or 0)
                    stats.scrollsHarvested = stats.scrollsHarvested + (snap.scrolls or 0)
                    stats.otherItemsHarvested = stats.otherItemsHarvested + (snap.otherItems or 0)
                end
                lastIncomingTradeAt = os.clock()
                queueUI()
                if not isSendingBatch then
                    local parts = {}
                    if snap.unitCount > 0 then
                        table.insert(parts, string.format("+%d returned", snap.unitCount))
                    end
                    if (snap.gems or 0) > 0 then
                        table.insert(parts, "+" .. formatCompactNum(snap.gems) .. " Gems")
                    end
                    if (snap.dice or 0) > 0 then
                        table.insert(parts, "+" .. tostring(snap.dice) .. " Dice")
                    end
                    if (snap.scrolls or 0) > 0 then
                        table.insert(parts, "+" .. tostring(snap.scrolls) .. " Scr")
                    end
                    if (snap.otherItems or 0) > 0 then
                        table.insert(parts, "+" .. tostring(snap.otherItems) .. " Items")
                    end
                    setStatus(string.format(
                        "Received from @%s (%s).",
                        snap.partnerName,
                        #parts > 0 and table.concat(parts, ", ") or "completed"
                    ))
                end
            end
        end

        if cfg.autoAccept and #pendingRequestQueue > 0 then
            task.delay(0.35, function()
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

    -- Watch PS players joining / leaving + Instant 1.5s Partner-Disconnect Watchdog
    STATE.connect(Players.PlayerAdded, function()
        updateLiveStatusCard()
    end)
    STATE.connect(Players.PlayerRemoving, function(leavingPlr)
        if not leavingPlr then return end
        local leavingUid = leavingPlr.UserId

        -- Purge stale pending requests from disconnected player immediately
        for i = #pendingRequestQueue, 1, -1 do
            if pendingRequestQueue[i].senderUserId == leavingUid then
                table.remove(pendingRequestQueue, i)
            end
        end
        if activeOutgoingTargetId == leavingUid then
            activeOutgoingTargetId = nil
        end

        -- Instant Session Watchdog: abort & clear stuck trade session in <=1.5s instead of 75s timeout
        if currentSession and (currentSession.PartnerUserId == leavingUid or stats.activeBotUserId == leavingUid) then
            local staleSid = currentSession.SessionId
            lastClosedSessionId = math.max(lastClosedSessionId, tonumber(staleSid) or 0)
            lastClosedReason = "Partner disconnected"
            sessionReachedSaving = false
            currentSession = nil
            lastIncomingSnapshot = nil
            isSendingBatch = false
            isAddingBatchItems = false
            expectSimultaneousReturn = false
            task.spawn(function()
                if STATE.alive() and type(staleSid) == "number" then
                    pcall(sendGameEvent, "MineTradeCancel", staleSid)
                end
            end)
        end

        botWaitSince[leavingUid] = nil
        botSkipUntil[leavingUid] = nil
        if stats.activeBotUserId == leavingUid then
            if finishedBotIds[leavingUid] then
                stats.botsCompleted = stats.botsCompleted + 1
            end
            local remUnret = countUnreturnedUnits(leavingUid)
            stats.activeBotUserId = nil
            stats.activeBotName = "None (Waiting)"
            stats.currentZoneLabel = "-"
            stats.currentBatch = 0
            stats.totalBatches = 0
            if remUnret > 0 then
                setStatus(string.format("Bot @%s left PS (%d unreturned tracked) — Scanning next...", tostring(leavingPlr.Name), remUnret))
            else
                setStatus(string.format("Bot @%s left PS — Scanning for next bot...", tostring(leavingPlr.Name)))
            end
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

    local function executeOneIndexBatch(targetPlayer, zoneSpanLabel, batch, batchNum, totalBatches, token)
        local function isStillValid()
            return STATE.alive() and cfg.running and runToken == token and targetPlayer.Parent ~= nil
        end

        local batchLabel = string.format("Batch %d/%d", batchNum, math.max(batchNum, totalBatches))
        stats.currentZoneLabel = zoneSpanLabel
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

        -- 1. If bot already sent a trade request, accept it; if from targetPlayer, swap simultaneously in that session!
        if #pendingRequestQueue > 0 and not currentSession then
            local hasFromTarget = false
            for i = #pendingRequestQueue, 1, -1 do
                if pendingRequestQueue[i].senderUserId == targetPlayer.UserId then
                    hasFromTarget = true
                    break
                end
            end
            tryAutoAcceptPendingRequest()
            if not hasFromTarget then
                return "incoming_handled"
            end
            local waitSessDeadline = os.clock() + 4.0
            while isStillValid() and os.clock() < waitSessDeadline do
                if currentSession and currentSession.PartnerUserId == targetPlayer.UserId then
                    break
                end
                task.wait(0.1)
            end
        end

        -- 2. Send MineTradeRequest to Bot if session is not already open
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            local okBot, botReason = getPlayerTradeStatus(targetPlayer)
            if not okBot then
                local since = botWaitSince[targetPlayer.UserId] or os.clock()
                botWaitSince[targetPlayer.UserId] = since
                local waited = math.floor(os.clock() - since)
                local hint = ""
                if waited >= BOT_WAIT_HINT_SEC then
                    hint = string.format(" (%ds). Set Target Username in the SDK to: %s", waited, LocalPlayer.Name)
                end
                setStatus(string.format("[%s] Waiting for %s: %s%s", batchLabel, formatPlayerTag(targetPlayer), tostring(botReason), hint))
                return "wait"
            end

            setStatus(string.format("[%s • %s] Sending Index request to %s (%d units)...", batchLabel, zoneSpanLabel, formatPlayerTag(targetPlayer), #batch))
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
        end

        if not isStillValid() then return "stopped" end
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            botWaitSince[targetPlayer.UserId] = botWaitSince[targetPlayer.UserId] or os.clock()
            setStatus(string.format("[%s] Bot did not accept. SDK Target Username must be: %s", batchLabel, LocalPlayer.Name))
            return "timeout"
        end

        -- 3. Stage Index units (ONLY Characters — ZERO items! Bot may simultaneously stage return units!)
        botWaitSince[targetPlayer.UserId] = nil
        local activeSessionId = currentSession.SessionId
        sessionReachedSaving = false
        lastClosedReason = nil
        lastReadySentKey = nil
        lastConfirmSentKey = nil
        isSendingBatch = true
        isAddingBatchItems = true
        batchStagingFinishedAt = 0
        expectSimultaneousReturn = countUnreturnedUnits(targetPlayer.UserId) > 0

        local lastSentEditId = editSeq
        for idx, unit in ipairs(batch) do
            if not isStillValid() or not currentSession or currentSession.SessionId ~= activeSessionId then
                isAddingBatchItems = false
                isSendingBatch = false
                expectSimultaneousReturn = false
                return "cancelled"
            end
            if currentSession.Stage ~= "negotiate" then
                break
            end
            editSeq = editSeq + 1
            lastSentEditId = editSeq
            lastBatchSentEditId = editSeq
            sendGameEvent("MineTradeSetItem", unit.key, unit.count, activeSessionId, editSeq)
            setStatus(string.format("[%s • %s] Staging %d/%d: %s x%d", batchLabel, zoneSpanLabel, idx, #batch, unit.display, unit.count))
            task.wait(0.26)
        end

        local ackDeadline = os.clock() + 10
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId and currentSession.Stage == "negotiate" do
            local acked = (tonumber(currentSession.LastEditId) or 0) >= lastSentEditId
            local reviewDone = os.clock() >= (sessionReadyAfterAt + 0.12)
            if acked and reviewDone then break end
            if os.clock() > ackDeadline then break end
            task.wait(0.12)
        end
        batchStagingFinishedAt = os.clock()
        isAddingBatchItems = false

        if not isStillValid() then
            isSendingBatch = false
            expectSimultaneousReturn = false
            return "stopped"
        end
        if not currentSession or currentSession.SessionId ~= activeSessionId then
            isSendingBatch = false
            expectSimultaneousReturn = false
            return "cancelled"
        end

        -- 4. Ready & Confirm Stages
        local sessionDeadline = os.clock() + 75
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId do
            local stage = currentSession.Stage
            if stage == "negotiate" then
                if cfg.autoAccept then tryAutoReadyStep() end
                local retOffers = countOfferStacks(currentSession.Get)
                if retOffers > 0 then
                    setStatus(string.format("[%s • %s] 2-Way Swap (+%d return) — waiting Ready...", batchLabel, zoneSpanLabel, retOffers))
                else
                    setStatus(string.format("[%s • %s] Ready — waiting for bot...", batchLabel, zoneSpanLabel))
                end
            elseif stage == "confirm" then
                if cfg.autoAccept then tryAutoReadyStep() end
                setStatus(string.format("[%s • %s] Confirming Index trade...", batchLabel, zoneSpanLabel))
            elseif stage == "countdown" or stage == "saving" then
                sessionReachedSaving = true
                setStatus(string.format("[%s • %s] Finalizing trade on server...", batchLabel, zoneSpanLabel))
            end
            if os.clock() > sessionDeadline then
                sendGameEvent("MineTradeCancel", activeSessionId)
                isSendingBatch = false
                expectSimultaneousReturn = false
                return "timeout"
            end
            task.wait(0.22)
        end

        isSendingBatch = false
        expectSimultaneousReturn = false
        task.wait(0.35)

        local succeeded = sessionReachedSaving
        if not succeeded and type(lastClosedReason) == "string" then
            local low = string.lower(lastClosedReason)
            local aborted = low:find("cancel", 1, true) or low:find("declin", 1, true)
                or low:find("abort", 1, true) or low:find("fail", 1, true)
                or low:find("timeout", 1, true) or low:find("left", 1, true)
                or low:find("disconnect", 1, true)
            if not aborted and (low:find("complete", 1, true) or low:find("success", 1, true) or low:find("done", 1, true)) then
                succeeded = true
            end
        end

        if succeeded then
            local bucket = getBotBucket(targetPlayer.UserId)
            local unretBucket = getUnreturnedBucket(targetPlayer.UserId)
            for _, u in ipairs(batch) do
                bucket[u.name] = true
                unretBucket[u.name] = (unretBucket[u.name] or 0) + u.count
                stats.unitsSent = stats.unitsSent + u.count
            end
            queueUI()
            setStatus(string.format("[%s] Sent %d units (%s) to %s!", batchLabel, #batch, zoneSpanLabel, formatPlayerTag(targetPlayer)))
            return "success"
        end
        return "cancelled"
    end

    -- =========================================================================
    -- Main Auto Detect PS Ping-Pong Loop
    -- =========================================================================
    local function pickNextBotInPS(orderedZones)
        local bots = {}
        local skipped = {}
        for _, p in ipairs(getOtherPlayersInServer()) do
            local since = botWaitSince[p.UserId]
            if since and (os.clock() - since) >= BOT_SKIP_AFTER_SEC then
                botSkipUntil[p.UserId] = os.clock() + BOT_SKIP_FOR_SEC
                botWaitSince[p.UserId] = nil
                if stats.activeBotUserId == p.UserId then
                    stats.activeBotUserId = nil
                end
            end
            table.insert((botSkipUntil[p.UserId] or 0) > os.clock() and skipped or bots, p)
        end
        -- An unresponsive bot must not hold up the others, but it is retried when it is the only one left
        if #bots == 0 then
            bots = skipped
        end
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
                    if os.clock() - lastSessionSyncAt > SESSION_STALE_SEC then
                        local staleSid = currentSession.SessionId
                        lastClosedSessionId = math.max(lastClosedSessionId, staleSid)
                        currentSession = nil
                        lastIncomingSnapshot = nil
                        sendGameEvent("MineTradeCancel", staleSid)
                    end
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

                        -- Pack up to 8 eligible Index units across ALL selected zones (Cross-Zone 8-Slot Batch Packing)
                        local allEligible = collectAllPendingUnitsForBot(bot.UserId, orderedZones)

                        if #allEligible == 0 then
                            -- All selected zones sent to this bot!
                            if not finishedBotIds[bot.UserId] then
                                finishedBotIds[bot.UserId] = true
                                queueNotify(
                                    "Index Complete",
                                    string.format("Finished sending all selected Index zones to %s. Waiting for bot returns & items...", formatPlayerTag(bot)),
                                    4
                                )
                            end
                            local remInFlight = countUnreturnedUnits(bot.UserId)
                            stats.currentZoneLabel = remInFlight > 0 and string.format("Return (%d)", remInFlight) or "Complete (Items)"
                            stats.currentBatch = completedBatchesForBot
                            stats.totalBatches = completedBatchesForBot
                            setStatus(string.format("All Index sent to %s — Waiting for returns (%d left), items & leave...", formatPlayerTag(bot), remInFlight))
                            task.wait(1.0)
                        else
                            local maxStacks = getTradeMaxStacks()
                            local remBatches = math.ceil(#allEligible / maxStacks)
                            local batchNum = completedBatchesForBot + 1
                            local totalBatches = completedBatchesForBot + remBatches
                            local batch = {}
                            for i = 1, math.min(maxStacks, #allEligible) do
                                table.insert(batch, allEligible[i])
                            end
                            local firstZk = tostring(batch[1].zoneKey or "Z?")
                            local lastZk = tostring(batch[#batch].zoneKey or firstZk)
                            local zoneSpanLabel = (firstZk == lastZk) and firstZk or (firstZk .. "-" .. lastZk)
                            local hasMoreAfterBatch = (#allEligible > #batch)

                            local outcome = executeOneIndexBatch(bot, zoneSpanLabel, batch, batchNum, totalBatches, token)
                            if outcome == "success" then
                                consecutiveFails = 0
                                completedBatchesForBot = completedBatchesForBot + 1
                                waitForSettle(bot, token, 8)
                                if hasMoreAfterBatch then
                                    -- Next batch exists: proceed rapidly so Bot returns previous batch inside the next trade session (2-Way Swap!)
                                    task.wait(FAST_SWAP_NEXT_DELAY)
                                else
                                    -- Final Index batch sent: wait cleanly for Bot's closing return trade!
                                    setStatus(string.format("Final Batch %d sent — Waiting for bot closing return & items...", completedBatchesForBot))
                                    local ppEnd = os.clock() + PING_PONG_RETURN_WAIT
                                    while STATE.alive() and cfg.running and runToken == token and bot.Parent ~= nil and os.clock() < ppEnd do
                                        if currentSession ~= nil or #pendingRequestQueue > 0 then
                                            break
                                        end
                                        task.wait(0.18)
                                    end
                                    if currentSession ~= nil or #pendingRequestQueue > 0 then
                                        if #pendingRequestQueue > 0 and cfg.autoAccept then
                                            tryAutoAcceptPendingRequest()
                                        end
                                        local retDeadline = os.clock() + 45
                                        while STATE.alive() and cfg.running and runToken == token and bot.Parent ~= nil and os.clock() < retDeadline do
                                            if currentSession == nil and #pendingRequestQueue == 0 then
                                                break
                                            end
                                            task.wait(0.25)
                                        end
                                        waitForSettle(bot, token, 8)
                                    end
                                    task.wait(DEFAULT_TRADE_DELAY)
                                end
                            elseif outcome == "incoming_handled" then
                                task.wait(0.5)
                            elseif outcome == "stopped" then
                                break
                            elseif outcome == "wait" then
                                task.wait(1.5)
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
    -- Native QUANTUMBLOXHUB HUD UI (100% Aligned with core/hud.lua — Full & Pill)
    -- =========================================================================
    local UserInputService = nil
    pcall(function() UserInputService = game:GetService("UserInputService") end)

    local COLORS = {
        Bg = Color3.fromHex("#080D1A"),
        Header = Color3.fromHex("#0A1020"),
        Surface = Color3.fromHex("#0F172A"),
        Card = Color3.fromHex("#0D1528"),
        Inset = Color3.fromHex("#0B1324"),
        Border = Color3.fromHex("#1E293B"),
        AccentCyan = Color3.fromHex("#38BDF8"),
        PrimaryBlue = Color3.fromHex("#2563EB"),
        PrimaryHover = Color3.fromHex("#1D4ED8"),
        TextPrimary = Color3.fromHex("#F8FAFC"),
        TextSecondary = Color3.fromHex("#CBD5E1"),
        TextMuted = Color3.fromHex("#94A3B8"),
        TextDim = Color3.fromHex("#64748B"),
        Success = Color3.fromHex("#34D399"),
        SuccessBg = Color3.fromHex("#064E3B"),
        Warn = Color3.fromHex("#FBBF24"),
        Danger = Color3.fromHex("#FB7185"),
    }

    local FONT_FAMILY = "rbxasset://fonts/families/GothamSSm.json"
    local FONTS = {
        Bold = Font.new(FONT_FAMILY, Enum.FontWeight.Bold),
        SemiBold = Font.new(FONT_FAMILY, Enum.FontWeight.SemiBold),
        Medium = Font.new(FONT_FAMILY, Enum.FontWeight.Medium),
        Regular = Font.new(FONT_FAMILY, Enum.FontWeight.Regular),
    }

    local function addCorner(inst, r)
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, r or 10)
        c.Parent = inst
        return c
    end

    local function addStroke(inst, color, thickness, trans)
        local s = Instance.new("UIStroke")
        s.Color = color or COLORS.Border
        s.Thickness = thickness or 1
        s.Transparency = trans or 0
        s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        s.Parent = inst
        return s
    end

    local function styleLabel(lbl, fontFace, size, color, xAlign)
        lbl.BackgroundTransparency = 1
        lbl.FontFace = fontFace or FONTS.Medium
        lbl.TextSize = size or 12
        lbl.TextColor3 = color or COLORS.TextPrimary
        lbl.TextXAlignment = xAlign or Enum.TextXAlignment.Left
    end

    local guiParent = game:GetService("CoreGui")
    if type(gethui) == "function" then
        local okH, hui = pcall(gethui)
        if okH and hui then guiParent = hui end
    end

    -- Tear down any stale HUD from prior run
    local oldHud = guiParent:FindFirstChild("QBX_MainTrade_HUD")
    if oldHud then pcall(function() oldHud:Destroy() end) end

    local hudGui = Instance.new("ScreenGui")
    hudGui.Name = "QBX_MainTrade_HUD"
    hudGui.ResetOnSpawn = false
    hudGui.IgnoreGuiInset = true
    hudGui.DisplayOrder = 950
    hudGui.Parent = guiParent

    local logoAsset, isCustomLogo = UI.loadHubLogo()
    local function createLogoIcon(parent, px)
        local holder = Instance.new("Frame")
        holder.Size = UDim2.fromOffset(px, px)
        holder.BackgroundColor3 = COLORS.PrimaryBlue
        holder.BackgroundTransparency = (isCustomLogo and logoAsset) and 1 or 0
        holder.BorderSizePixel = 0
        holder.Parent = parent
        addCorner(holder, math.floor(px * 0.28))
        if isCustomLogo and type(logoAsset) == "string" and logoAsset ~= "" then
            local img = Instance.new("ImageLabel")
            img.Size = UDim2.fromScale(1, 1)
            img.BackgroundTransparency = 1
            img.Image = logoAsset
            img.ScaleType = Enum.ScaleType.Fit
            img.Parent = holder
        else
            local t = Instance.new("TextLabel")
            t.Size = UDim2.fromScale(1, 1)
            styleLabel(t, FONTS.Bold, math.max(10, math.floor(px * 0.45)), COLORS.TextPrimary, Enum.TextXAlignment.Center)
            t.Text = "QB"
            t.Parent = holder
        end
        return holder
    end

    -- =========================================================================
    -- 1. Top-Center Minimalist Pill (Identical to core/hud.lua Runtime Pill)
    -- =========================================================================
    local pillBtn = Instance.new("TextButton")
    pillBtn.Name = "MinimalistPill"
    pillBtn.AnchorPoint = Vector2.new(0.5, 0)
    pillBtn.Position = UDim2.new(0.5, 0, 0, 10)
    pillBtn.Size = UDim2.fromOffset(330, 38)
    pillBtn.BackgroundColor3 = COLORS.Bg
    pillBtn.BackgroundTransparency = 0.06
    pillBtn.AutoButtonColor = false
    pillBtn.Text = ""
    pillBtn.Visible = false
    pillBtn.Parent = hudGui
    addCorner(pillBtn, 999)
    addStroke(pillBtn, COLORS.AccentCyan, 1.2, 0.25)

    local pillScale = Instance.new("UIScale")
    pillScale.Scale = 1
    pillScale.Parent = pillBtn

    local pillPad = Instance.new("UIPadding")
    pillPad.PaddingLeft = UDim.new(0, 10)
    pillPad.PaddingRight = UDim.new(0, 10)
    pillPad.Parent = pillBtn

    local pillLayout = Instance.new("UIListLayout")
    pillLayout.FillDirection = Enum.FillDirection.Horizontal
    pillLayout.VerticalAlignment = Enum.VerticalAlignment.Center
    pillLayout.Padding = UDim.new(0, 8)
    pillLayout.Parent = pillBtn

    local pillLogo = createLogoIcon(pillBtn, 22)
    pillLogo.LayoutOrder = 1

    local pillDot = Instance.new("Frame")
    pillDot.Size = UDim2.fromOffset(8, 8)
    pillDot.BackgroundColor3 = COLORS.AccentCyan
    pillDot.BorderSizePixel = 0
    pillDot.LayoutOrder = 2
    pillDot.Parent = pillBtn
    addCorner(pillDot, 999)

    local pillText = Instance.new("TextLabel")
    pillText.Size = UDim2.new(1, -104, 1, 0)
    styleLabel(pillText, FONTS.SemiBold, 11, COLORS.TextPrimary, Enum.TextXAlignment.Left)
    pillText.TextTruncate = Enum.TextTruncate.AtEnd
    pillText.Text = "Main Trade (PS)  •  IDLE"
    pillText.LayoutOrder = 3
    pillText.Parent = pillBtn

    local pillOpenBadge = Instance.new("TextLabel")
    pillOpenBadge.Size = UDim2.fromOffset(48, 22)
    pillOpenBadge.BackgroundColor3 = COLORS.PrimaryBlue
    pillOpenBadge.FontFace = FONTS.Bold
    pillOpenBadge.TextSize = 10
    pillOpenBadge.TextColor3 = COLORS.TextPrimary
    pillOpenBadge.Text = "FULL"
    pillOpenBadge.LayoutOrder = 4
    pillOpenBadge.Parent = pillBtn
    addCorner(pillOpenBadge, 999)

    -- =========================================================================
    -- 2. Full Mode Workspace HUD Panel (Midnight Navy + Sky Cyan)
    -- =========================================================================
    local BASE_W, BASE_H = 660, 520
    local mainFrame = Instance.new("Frame")
    mainFrame.Name = "FullHudWindow"
    mainFrame.AnchorPoint = Vector2.new(0.5, 0.5)
    mainFrame.Position = UDim2.fromScale(0.5, 0.5)
    mainFrame.Size = UDim2.fromOffset(BASE_W, BASE_H)
    mainFrame.BackgroundColor3 = COLORS.Bg
    mainFrame.BackgroundTransparency = 0.04
    mainFrame.BorderSizePixel = 0
    mainFrame.ClipsDescendants = true
    mainFrame.Parent = hudGui
    addCorner(mainFrame, 14)
    addStroke(mainFrame, COLORS.Border, 1.3, 0)

    local mainScale = Instance.new("UIScale")
    mainScale.Scale = 1
    mainScale.Parent = mainFrame

    -- Adaptive responsive scaling (Windows & Mobile)
    local function updateResponsiveScale()
        local cam = workspace.CurrentCamera
        if not cam then return end
        local vp = cam.ViewportSize
        local sx = (vp.X - 24) / BASE_W
        local sy = (vp.Y - 36) / BASE_H
        mainScale.Scale = math.clamp(math.min(sx, sy), 0.45, 1.0)
        pillScale.Scale = math.clamp((vp.X - 32) / 360, 0.72, 1.0)
    end
    updateResponsiveScale()

    -- Header Bar (Draggable)
    local header = Instance.new("Frame")
    header.Name = "Header"
    header.Size = UDim2.new(1, 0, 0, 50)
    header.BackgroundColor3 = COLORS.Header
    header.BorderSizePixel = 0
    header.Parent = mainFrame

    local headerDivider = Instance.new("Frame")
    headerDivider.Size = UDim2.new(1, 0, 0, 1)
    headerDivider.Position = UDim2.new(0, 0, 1, -1)
    headerDivider.BackgroundColor3 = COLORS.Border
    headerDivider.BorderSizePixel = 0
    headerDivider.Parent = header

    local hLogo = createLogoIcon(header, 28)
    hLogo.Position = UDim2.new(0, 14, 0.5, -14)

    local hTitle = Instance.new("TextLabel")
    hTitle.Position = UDim2.new(0, 50, 0, 8)
    hTitle.Size = UDim2.new(0, 220, 0, 18)
    styleLabel(hTitle, FONTS.Bold, 14, COLORS.TextPrimary)
    hTitle.Text = "QUANTUMBLOXHUB"
    hTitle.Parent = header

    local hSub = Instance.new("TextLabel")
    hSub.Position = UDim2.new(0, 50, 0, 26)
    hSub.Size = UDim2.new(0, 250, 0, 15)
    styleLabel(hSub, FONTS.Medium, 10, COLORS.TextMuted)
    hSub.Text = "My Anime Mine  •  Main Trade (PS)  •  " .. MODULE_VERSION
    hSub.Parent = header

    -- Live Status Pill Badge inside Header
    local hdrStatusBadge = Instance.new("Frame")
    hdrStatusBadge.AnchorPoint = Vector2.new(1, 0.5)
    hdrStatusBadge.Position = UDim2.new(1, -86, 0.5, 0)
    hdrStatusBadge.Size = UDim2.fromOffset(82, 24)
    hdrStatusBadge.BackgroundColor3 = COLORS.Inset
    hdrStatusBadge.BorderSizePixel = 0
    hdrStatusBadge.Parent = header
    addCorner(hdrStatusBadge, 999)
    local hdrBadgeStroke = addStroke(hdrStatusBadge, COLORS.AccentCyan, 1, 0.35)

    local hdrBadgeDot = Instance.new("Frame")
    hdrBadgeDot.AnchorPoint = Vector2.new(0, 0.5)
    hdrBadgeDot.Position = UDim2.new(0, 9, 0.5, 0)
    hdrBadgeDot.Size = UDim2.fromOffset(7, 7)
    hdrBadgeDot.BackgroundColor3 = COLORS.AccentCyan
    hdrBadgeDot.BorderSizePixel = 0
    hdrBadgeDot.Parent = hdrStatusBadge
    addCorner(hdrBadgeDot, 999)

    local hdrBadgeText = Instance.new("TextLabel")
    hdrBadgeText.Position = UDim2.new(0, 22, 0, 0)
    hdrBadgeText.Size = UDim2.new(1, -26, 1, 0)
    styleLabel(hdrBadgeText, FONTS.Bold, 10, COLORS.AccentCyan, Enum.TextXAlignment.Left)
    hdrBadgeText.Text = "IDLE"
    hdrBadgeText.Parent = hdrStatusBadge

    -- Minimize Button (Switches cleanly to Top-Center Minimalist Pill)
    local minBtn = Instance.new("TextButton")
    minBtn.AnchorPoint = Vector2.new(1, 0.5)
    minBtn.Position = UDim2.new(1, -46, 0.5, 0)
    minBtn.Size = UDim2.fromOffset(28, 28)
    minBtn.BackgroundColor3 = COLORS.Card
    minBtn.FontFace = FONTS.Bold
    minBtn.TextSize = 15
    minBtn.TextColor3 = COLORS.TextSecondary
    minBtn.Text = "-"
    minBtn.Parent = header
    addCorner(minBtn, 8)
    addStroke(minBtn, COLORS.Border, 1, 0)

    -- Close Button (Stops & cleans up HUD)
    local closeBtn = Instance.new("TextButton")
    closeBtn.AnchorPoint = Vector2.new(1, 0.5)
    closeBtn.Position = UDim2.new(1, -12, 0.5, 0)
    closeBtn.Size = UDim2.fromOffset(28, 28)
    closeBtn.BackgroundColor3 = COLORS.Card
    closeBtn.FontFace = FONTS.Bold
    closeBtn.TextSize = 13
    closeBtn.TextColor3 = COLORS.Danger
    closeBtn.Text = "X"
    closeBtn.Parent = header
    addCorner(closeBtn, 8)
    addStroke(closeBtn, COLORS.Border, 1, 0)

    local isMinimized = false
    local function setMinimized(state)
        isMinimized = (state == true)
        mainFrame.Visible = not isMinimized
        pillBtn.Visible = isMinimized
        hudDirty = true
    end

    STATE.connect(minBtn.Activated, function()
        setMinimized(true)
    end)
    STATE.connect(pillBtn.Activated, function()
        setMinimized(false)
    end)
    STATE.connect(closeBtn.Activated, function()
        STATE.cleanup()
    end)

    -- Optional RightShift shortcut also toggles Full <-> Minimalist Pill
    if UserInputService then
        STATE.connect(UserInputService.InputBegan, function(input, gpe)
            if gpe or not STATE.alive() then return end
            if input.KeyCode == Enum.KeyCode.RightShift then
                setMinimized(not isMinimized)
            end
        end)
    end

    -- Smooth Header Dragging
    if UserInputService then
        local dragging = false
        local dragStart, startPos
        STATE.connect(header.InputBegan, function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                dragStart = input.Position
                startPos = mainFrame.Position
            end
        end)
        STATE.connect(UserInputService.InputChanged, function(input)
            if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                local delta = input.Position - dragStart
                mainFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
            end
        end)
        STATE.connect(UserInputService.InputEnded, function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = false
            end
        end)
    end

    -- Compact HUD Tab Bar
    local tabBar = Instance.new("Frame")
    tabBar.Position = UDim2.new(0, 14, 0, 58)
    tabBar.Size = UDim2.new(1, -28, 0, 32)
    tabBar.BackgroundColor3 = COLORS.Inset
    tabBar.BorderSizePixel = 0
    tabBar.Parent = mainFrame
    addCorner(tabBar, 9)
    addStroke(tabBar, COLORS.Border, 1, 0)

    local tabPad = Instance.new("UIPadding")
    tabPad.PaddingLeft = UDim.new(0, 4)
    tabPad.PaddingRight = UDim.new(0, 4)
    tabPad.PaddingTop = UDim.new(0, 4)
    tabPad.PaddingBottom = UDim.new(0, 4)
    tabPad.Parent = tabBar

    local tabLayout = Instance.new("UIListLayout")
    tabLayout.FillDirection = Enum.FillDirection.Horizontal
    tabLayout.Padding = UDim.new(0, 6)
    tabLayout.Parent = tabBar

    local function makeTabBtn(text, order)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0.5, -3, 1, 0)
        b.BackgroundColor3 = COLORS.PrimaryBlue
        b.AutoButtonColor = false
        b.FontFace = FONTS.Bold
        b.TextSize = 11
        b.TextColor3 = COLORS.TextPrimary
        b.Text = text
        b.LayoutOrder = order
        b.Parent = tabBar
        addCorner(b, 7)
        return b
    end

    local tabTradeBtn = makeTabBtn("MAIN TRADE (PS)", 1)
    local tabSettingsBtn = makeTabBtn("SETTINGS", 2)

    -- Scrollable Content Area
    local function makeScrollPage(name)
        local sf = Instance.new("ScrollingFrame")
        sf.Name = name
        sf.Position = UDim2.new(0, 14, 0, 98)
        sf.Size = UDim2.new(1, -28, 1, -112)
        sf.BackgroundTransparency = 1
        sf.BorderSizePixel = 0
        sf.ScrollBarThickness = 4
        sf.ScrollBarImageColor3 = COLORS.AccentCyan
        sf.CanvasSize = UDim2.new(0, 0, 0, 0)
        sf.AutomaticCanvasSize = Enum.AutomaticSize.Y
        sf.Parent = mainFrame

        local lay = Instance.new("UIListLayout")
        lay.Padding = UDim.new(0, 10)
        lay.SortOrder = Enum.SortOrder.LayoutOrder
        lay.Parent = sf

        local p = Instance.new("UIPadding")
        p.PaddingBottom = UDim.new(0, 10)
        p.PaddingRight = UDim.new(0, 6)
        p.Parent = sf
        return sf
    end

    local pageTrade = makeScrollPage("PageTrade")
    local pageSettings = makeScrollPage("PageSettings")
    pageSettings.Visible = false

    local function setActiveTab(which)
        local isTrade = (which == "trade")
        pageTrade.Visible = isTrade
        pageSettings.Visible = not isTrade
        tabTradeBtn.BackgroundColor3 = isTrade and COLORS.PrimaryBlue or COLORS.Inset
        tabTradeBtn.TextColor3 = isTrade and COLORS.TextPrimary or COLORS.TextMuted
        tabSettingsBtn.BackgroundColor3 = (not isTrade) and COLORS.PrimaryBlue or COLORS.Inset
        tabSettingsBtn.TextColor3 = (not isTrade) and COLORS.TextPrimary or COLORS.TextMuted
    end
    setActiveTab("trade")
    STATE.connect(tabTradeBtn.Activated, function() setActiveTab("trade") end)
    STATE.connect(tabSettingsBtn.Activated, function() setActiveTab("settings") end)

    -- =========================================================================
    -- HUD Card & Toggle Builders
    -- =========================================================================
    local function createCard(parent, titleText, order)
        local card = Instance.new("Frame")
        card.Size = UDim2.new(1, 0, 0, 0)
        card.AutomaticSize = Enum.AutomaticSize.Y
        card.BackgroundColor3 = COLORS.Card
        card.BorderSizePixel = 0
        card.LayoutOrder = order
        card.Parent = parent
        addCorner(card, 11)
        addStroke(card, COLORS.Border, 1, 0)

        local pad = Instance.new("UIPadding")
        pad.PaddingLeft = UDim.new(0, 12)
        pad.PaddingRight = UDim.new(0, 12)
        pad.PaddingTop = UDim.new(0, 10)
        pad.PaddingBottom = UDim.new(0, 12)
        pad.Parent = card

        local lay = Instance.new("UIListLayout")
        lay.Padding = UDim.new(0, 8)
        lay.SortOrder = Enum.SortOrder.LayoutOrder
        lay.Parent = card

        if titleText then
            local hdr = Instance.new("TextLabel")
            hdr.Size = UDim2.new(1, 0, 0, 16)
            styleLabel(hdr, FONTS.Bold, 10, COLORS.AccentCyan)
            hdr.Text = string.upper(titleText)
            hdr.LayoutOrder = 0
            hdr.Parent = card
        end
        return card
    end

    local function createToggleRow(parent, title, desc, initialVal, order, onChange)
        local row = Instance.new("Frame")
        row.Size = UDim2.new(1, 0, 0, 46)
        row.BackgroundColor3 = COLORS.Inset
        row.BorderSizePixel = 0
        row.LayoutOrder = order
        row.Parent = parent
        addCorner(row, 9)
        addStroke(row, COLORS.Border, 1, 0.35)

        local lblT = Instance.new("TextLabel")
        lblT.Position = UDim2.new(0, 12, 0, 7)
        lblT.Size = UDim2.new(1, -74, 0, 16)
        styleLabel(lblT, FONTS.SemiBold, 12, COLORS.TextPrimary)
        lblT.Text = title
        lblT.Parent = row

        local lblD = Instance.new("TextLabel")
        lblD.Position = UDim2.new(0, 12, 0, 24)
        lblD.Size = UDim2.new(1, -74, 0, 14)
        styleLabel(lblD, FONTS.Regular, 10, COLORS.TextMuted)
        lblD.TextTruncate = Enum.TextTruncate.AtEnd
        lblD.Text = desc
        lblD.Parent = row

        local switchBtn = Instance.new("TextButton")
        switchBtn.AnchorPoint = Vector2.new(1, 0.5)
        switchBtn.Position = UDim2.new(1, -12, 0.5, 0)
        switchBtn.Size = UDim2.fromOffset(44, 24)
        switchBtn.AutoButtonColor = false
        switchBtn.Text = ""
        switchBtn.Parent = row
        addCorner(switchBtn, 999)

        local knob = Instance.new("Frame")
        knob.Size = UDim2.fromOffset(18, 18)
        knob.BackgroundColor3 = COLORS.TextPrimary
        knob.BorderSizePixel = 0
        knob.Parent = switchBtn
        addCorner(knob, 999)

        local curVal = (initialVal == true)
        local function renderSwitch()
            switchBtn.BackgroundColor3 = curVal and COLORS.PrimaryBlue or COLORS.Border
            knob.Position = curVal and UDim2.new(1, -21, 0.5, -9) or UDim2.new(0, 3, 0.5, -9)
        end
        renderSwitch()

        STATE.connect(switchBtn.Activated, function()
            curVal = not curVal
            renderSwitch()
            if type(onChange) == "function" then
                onChange(curVal)
            end
        end)
        return row
    end

    -- =========================================================================
    -- PAGE 1: MAIN TRADE (PS)
    -- =========================================================================
    -- A. Live Status Card (Stage Banner + 4 KPI Cards + Active Bot & Queue Grid)
    local statusCard = createCard(pageTrade, "Live Status  •  Auto Detect (PS)", 1)

    local stageBanner = Instance.new("Frame")
    stageBanner.Size = UDim2.new(1, 0, 0, 32)
    stageBanner.BackgroundColor3 = COLORS.Inset
    stageBanner.BorderSizePixel = 0
    stageBanner.LayoutOrder = 1
    stageBanner.Parent = statusCard
    addCorner(stageBanner, 8)
    addStroke(stageBanner, COLORS.AccentCyan, 1, 0.55)

    local stageText = Instance.new("TextLabel")
    stageText.Position = UDim2.new(0, 10, 0, 0)
    stageText.Size = UDim2.new(1, -20, 1, 0)
    styleLabel(stageText, FONTS.Medium, 11, COLORS.TextPrimary)
    stageText.TextTruncate = Enum.TextTruncate.AtEnd
    stageText.Text = stats.statusText
    stageText.Parent = stageBanner

    -- 4 KPI Cards Row
    local kpiRow = Instance.new("Frame")
    kpiRow.Size = UDim2.new(1, 0, 0, 52)
    kpiRow.BackgroundTransparency = 1
    kpiRow.LayoutOrder = 2
    kpiRow.Parent = statusCard

    local kpiGrid = Instance.new("UIGridLayout")
    kpiGrid.CellSize = UDim2.new(0.25, -6, 1, 0)
    kpiGrid.CellPadding = UDim2.fromOffset(8, 0)
    kpiGrid.Parent = kpiRow

    local function makeKpiBox(labelStr, accentColor)
        local box = Instance.new("Frame")
        box.BackgroundColor3 = COLORS.Inset
        box.BorderSizePixel = 0
        box.Parent = kpiRow
        addCorner(box, 9)
        addStroke(box, COLORS.Border, 1, 0.25)

        local l = Instance.new("TextLabel")
        l.Position = UDim2.new(0, 10, 0, 7)
        l.Size = UDim2.new(1, -16, 0, 12)
        styleLabel(l, FONTS.Bold, 9, COLORS.TextMuted)
        l.Text = labelStr
        l.Parent = box

        local v = Instance.new("TextLabel")
        v.Position = UDim2.new(0, 10, 0, 22)
        v.Size = UDim2.new(1, -16, 0, 22)
        styleLabel(v, FONTS.Bold, 16, accentColor or COLORS.TextPrimary)
        v.Text = "0"
        v.Parent = box
        return v
    end

    local kpiSent = makeKpiBox("UNITS SENT", COLORS.AccentCyan)
    local kpiRet = makeKpiBox("RETURNED", COLORS.Success)
    local kpiItems = makeKpiBox("ITEMS RECV", COLORS.Warn)
    local kpiBots = makeKpiBox("BOTS DONE", COLORS.TextPrimary)

    -- Live Exact Harvest Ledger Strip (+Gems, +Dice, +Scrolls, In-Flight Unreturned)
    local harvestStrip = Instance.new("Frame")
    harvestStrip.Size = UDim2.new(1, 0, 0, 28)
    harvestStrip.BackgroundColor3 = COLORS.Inset
    harvestStrip.BorderSizePixel = 0
    harvestStrip.LayoutOrder = 3
    harvestStrip.Parent = statusCard
    addCorner(harvestStrip, 8)
    local harvestStripStroke = addStroke(harvestStrip, COLORS.Border, 1, 0.35)

    local harvestStripText = Instance.new("TextLabel")
    harvestStripText.Position = UDim2.new(0, 10, 0, 0)
    harvestStripText.Size = UDim2.new(1, -20, 1, 0)
    styleLabel(harvestStripText, FONTS.SemiBold, 11, COLORS.TextSecondary)
    harvestStripText.TextTruncate = Enum.TextTruncate.AtEnd
    harvestStripText.Text = "Harvested: +0 Gems  •  +0 Dice  •  +0 Scrolls  •  In-Flight: 0"
    harvestStripText.Parent = harvestStrip

    -- Active Bot & Queue Info Row (2 columns)
    local infoRow = Instance.new("Frame")
    infoRow.Size = UDim2.new(1, 0, 0, 44)
    infoRow.BackgroundTransparency = 1
    infoRow.LayoutOrder = 4
    infoRow.Parent = statusCard

    local infoGrid = Instance.new("UIGridLayout")
    infoGrid.CellSize = UDim2.new(0.5, -4, 1, 0)
    infoGrid.CellPadding = UDim2.fromOffset(8, 0)
    infoGrid.Parent = infoRow

    local function makeInfoBox(labelStr)
        local box = Instance.new("Frame")
        box.BackgroundColor3 = COLORS.Inset
        box.BorderSizePixel = 0
        box.Parent = infoRow
        addCorner(box, 8)
        addStroke(box, COLORS.Border, 1, 0.35)

        local l = Instance.new("TextLabel")
        l.Position = UDim2.new(0, 10, 0, 5)
        l.Size = UDim2.new(1, -16, 0, 12)
        styleLabel(l, FONTS.Bold, 9, COLORS.TextMuted)
        l.Text = labelStr
        l.Parent = box

        local v = Instance.new("TextLabel")
        v.Position = UDim2.new(0, 10, 0, 20)
        v.Size = UDim2.new(1, -16, 0, 18)
        styleLabel(v, FONTS.SemiBold, 11, COLORS.TextPrimary)
        v.TextTruncate = Enum.TextTruncate.AtEnd
        v.Text = "-"
        v.Parent = box
        return v
    end

    local infoBotVal = makeInfoBox("ACTIVE BOT  •  BOTS IN PS")
    local infoZoneVal = makeInfoBox("CURRENT ZONE  •  BATCH  •  QUEUE")

    -- B. Controls Card
    local ctrlCard = createCard(pageTrade, "Controls", 2)

    createToggleRow(
        ctrlCard,
        "Start Auto Trade Index (PS)",
        "Auto-detects bots in Private Server, sends Index batches, receives returns & items.",
        false,
        1,
        function(val)
            cfg.running = val
            if cfg.running then
                startMainTradeLoop()
            else
                stopMainTradeLoop()
            end
            hudDirty = true
        end
    )

    createToggleRow(
        ctrlCard,
        "Auto Accept, Ready & Confirm",
        "Accepts ping-pong Index returns & Gems / Dice / Scrolls from bots in PS.",
        cfg.autoAccept,
        2,
        function(val)
            cfg.autoAccept = val
            saveLocalTradeConfig()
            hudDirty = true
        end
    )

    local resetBtn = Instance.new("TextButton")
    resetBtn.Size = UDim2.new(1, 0, 0, 32)
    resetBtn.BackgroundColor3 = COLORS.Surface
    resetBtn.FontFace = FONTS.Bold
    resetBtn.TextSize = 11
    resetBtn.TextColor3 = COLORS.TextSecondary
    resetBtn.Text = "RESET SESSION TRACKING"
    resetBtn.LayoutOrder = 3
    resetBtn.Parent = ctrlCard
    addCorner(resetBtn, 8)
    addStroke(resetBtn, COLORS.Border, 1, 0)
    STATE.connect(resetBtn.Activated, function()
        table.clear(sentIndexByBot)
        table.clear(unreturnedByBot)
        table.clear(finishedBotIds)
        stats.unitsSent = 0
        stats.unitsReturned = 0
        stats.itemsReceived = 0
        stats.gemsHarvested = 0
        stats.diceHarvested = 0
        stats.scrollsHarvested = 0
        stats.otherItemsHarvested = 0
        stats.botsCompleted = 0
        setStatus("Session tracking reset.")
    end)

    -- C. Index Configuration Card (Zones Z1-Z16 Chips + Select All / Clear Zones, Rarity Chips, Qty 1 / All)
    local cfgCard = createCard(pageTrade, "Index Configuration  (Zero Items Sent From Main Acc)", 3)

    -- Zones Header + Select All + Clear Zones Buttons
    local zTop = Instance.new("Frame")
    zTop.Size = UDim2.new(1, 0, 0, 22)
    zTop.BackgroundTransparency = 1
    zTop.LayoutOrder = 1
    zTop.Parent = cfgCard

    local zLbl = Instance.new("TextLabel")
    zLbl.Size = UDim2.new(1, -184, 1, 0)
    styleLabel(zLbl, FONTS.SemiBold, 11, COLORS.TextSecondary)
    zLbl.Text = "Trade Index Zones (Z1 - Z16)"
    zLbl.Parent = zTop

    local selAllZBtn = Instance.new("TextButton")
    selAllZBtn.AnchorPoint = Vector2.new(1, 0.5)
    selAllZBtn.Position = UDim2.new(1, -92, 0.5, 0)
    selAllZBtn.Size = UDim2.fromOffset(86, 22)
    selAllZBtn.BackgroundColor3 = COLORS.Inset
    selAllZBtn.FontFace = FONTS.Bold
    selAllZBtn.TextSize = 10
    selAllZBtn.TextColor3 = COLORS.AccentCyan
    selAllZBtn.Text = "SELECT ALL"
    selAllZBtn.Parent = zTop
    addCorner(selAllZBtn, 6)
    addStroke(selAllZBtn, COLORS.Border, 1, 0)

    local clearZBtn = Instance.new("TextButton")
    clearZBtn.AnchorPoint = Vector2.new(1, 0.5)
    clearZBtn.Position = UDim2.new(1, 0, 0.5, 0)
    clearZBtn.Size = UDim2.fromOffset(86, 22)
    clearZBtn.BackgroundColor3 = COLORS.Inset
    clearZBtn.FontFace = FONTS.Bold
    clearZBtn.TextSize = 10
    clearZBtn.TextColor3 = COLORS.Danger
    clearZBtn.Text = "CLEAR ZONES"
    clearZBtn.Parent = zTop
    addCorner(clearZBtn, 6)
    addStroke(clearZBtn, COLORS.Border, 1, 0)

    local zoneGridFrame = Instance.new("Frame")
    zoneGridFrame.Size = UDim2.new(1, 0, 0, 62)
    zoneGridFrame.BackgroundTransparency = 1
    zoneGridFrame.LayoutOrder = 2
    zoneGridFrame.Parent = cfgCard

    local zGrid = Instance.new("UIGridLayout")
    zGrid.CellSize = UDim2.new(0.125, -5, 0, 28)
    zGrid.CellPadding = UDim2.fromOffset(5, 5)
    zGrid.Parent = zoneGridFrame

    local zoneChipRefs = {}
    local function styleChip(btn, strokeRef, active)
        btn.BackgroundColor3 = active and COLORS.PrimaryBlue or COLORS.Inset
        btn.TextColor3 = active and COLORS.TextPrimary or COLORS.TextMuted
        if strokeRef then
            strokeRef.Color = active and COLORS.AccentCyan or COLORS.Border
        end
    end

    for _, z in ipairs(zoneList) do
        local zb = Instance.new("TextButton")
        zb.AutoButtonColor = false
        zb.FontFace = FONTS.Bold
        zb.TextSize = 11
        zb.Text = z.key
        zb.Parent = zoneGridFrame
        addCorner(zb, 7)
        local zStr = addStroke(zb, COLORS.Border, 1, 0)
        styleChip(zb, zStr, cfg.selectedZones[z.key] == true)
        zoneChipRefs[z.key] = { btn = zb, stroke = zStr }

        STATE.connect(zb.Activated, function()
            cfg.selectedZones[z.key] = not (cfg.selectedZones[z.key] == true)
            if not cfg.selectedZones[z.key] then cfg.selectedZones[z.key] = nil end
            styleChip(zb, zStr, cfg.selectedZones[z.key] == true)
            saveLocalTradeConfig()
            hudDirty = true
        end)
    end

    STATE.connect(selAllZBtn.Activated, function()
        for _, z in ipairs(zoneList) do
            cfg.selectedZones[z.key] = true
        end
        for zk, ref in pairs(zoneChipRefs) do
            styleChip(ref.btn, ref.stroke, cfg.selectedZones[zk] == true)
        end
        saveLocalTradeConfig()
        hudDirty = true
    end)

    STATE.connect(clearZBtn.Activated, function()
        table.clear(cfg.selectedZones)
        for _, ref in pairs(zoneChipRefs) do
            styleChip(ref.btn, ref.stroke, false)
        end
        saveLocalTradeConfig()
        hudDirty = true
    end)

    -- Filter Rarity Units Chips
    local rLbl = Instance.new("TextLabel")
    rLbl.Size = UDim2.new(1, 0, 0, 18)
    styleLabel(rLbl, FONTS.SemiBold, 11, COLORS.TextSecondary)
    rLbl.Text = "Filter Rarity Units"
    rLbl.LayoutOrder = 3
    rLbl.Parent = cfgCard

    local rarGridFrame = Instance.new("Frame")
    rarGridFrame.Size = UDim2.new(1, 0, 0, 62)
    rarGridFrame.BackgroundTransparency = 1
    rarGridFrame.LayoutOrder = 4
    rarGridFrame.Parent = cfgCard

    local rGrid = Instance.new("UIGridLayout")
    rGrid.CellSize = UDim2.new(0.1666, -5, 0, 28)
    rGrid.CellPadding = UDim2.fromOffset(5, 5)
    rGrid.Parent = rarGridFrame

    for _, rName in ipairs(ALL_RARITIES) do
        local rLow = string.lower(rName)
        local rb = Instance.new("TextButton")
        rb.AutoButtonColor = false
        rb.FontFace = FONTS.SemiBold
        rb.TextSize = 10
        rb.Text = rName
        rb.Parent = rarGridFrame
        addCorner(rb, 7)
        local rStr = addStroke(rb, COLORS.Border, 1, 0)
        styleChip(rb, rStr, cfg.selectedRarities[rLow] == true)

        STATE.connect(rb.Activated, function()
            cfg.selectedRarities[rLow] = not (cfg.selectedRarities[rLow] == true)
            if not cfg.selectedRarities[rLow] then cfg.selectedRarities[rLow] = nil end
            styleChip(rb, rStr, cfg.selectedRarities[rLow] == true)
            saveLocalTradeConfig()
        end)
    end

    -- Unit Send Quantity (2-option segmented toggle: 1 (Safe Index) | All)
    local qLbl = Instance.new("TextLabel")
    qLbl.Size = UDim2.new(1, 0, 0, 18)
    styleLabel(qLbl, FONTS.SemiBold, 11, COLORS.TextSecondary)
    qLbl.Text = "Unit Send Quantity"
    qLbl.LayoutOrder = 5
    qLbl.Parent = cfgCard

    local qtyRow = Instance.new("Frame")
    qtyRow.Size = UDim2.new(1, 0, 0, 32)
    qtyRow.BackgroundTransparency = 1
    qtyRow.LayoutOrder = 6
    qtyRow.Parent = cfgCard

    local qGrid = Instance.new("UIGridLayout")
    qGrid.CellSize = UDim2.new(0.5, -4, 1, 0)
    qGrid.CellPadding = UDim2.fromOffset(8, 0)
    qGrid.Parent = qtyRow

    local qtyOneBtn = Instance.new("TextButton")
    qtyOneBtn.AutoButtonColor = false
    qtyOneBtn.FontFace = FONTS.Bold
    qtyOneBtn.TextSize = 11
    qtyOneBtn.Text = "1 (Safe Index)"
    qtyOneBtn.Parent = qtyRow
    addCorner(qtyOneBtn, 8)
    local qtyOneStroke = addStroke(qtyOneBtn, COLORS.AccentCyan, 1, 0)

    local qtyAllBtn = Instance.new("TextButton")
    qtyAllBtn.AutoButtonColor = false
    qtyAllBtn.FontFace = FONTS.Bold
    qtyAllBtn.TextSize = 11
    qtyAllBtn.Text = "All Eligible Copies"
    qtyAllBtn.Parent = qtyRow
    addCorner(qtyAllBtn, 8)
    local qtyAllStroke = addStroke(qtyAllBtn, COLORS.Border, 1, 0)

    local function renderQtyButtons()
        styleChip(qtyOneBtn, qtyOneStroke, cfg.qtyMode ~= "all")
        styleChip(qtyAllBtn, qtyAllStroke, cfg.qtyMode == "all")
    end
    renderQtyButtons()
    STATE.connect(qtyOneBtn.Activated, function()
        cfg.qtyMode = "1"
        renderQtyButtons()
        saveLocalTradeConfig()
    end)
    STATE.connect(qtyAllBtn.Activated, function()
        cfg.qtyMode = "all"
        renderQtyButtons()
        saveLocalTradeConfig()
    end)

    -- =========================================================================
    -- PAGE 2: SETTINGS (Session Safety -> Anti-AFK ONLY)
    -- =========================================================================
    local safetyCard = createCard(pageSettings, "Session Safety", 1)
    createToggleRow(
        safetyCard,
        "Anti-AFK",
        "Prevents 20-minute idle disconnect while waiting for bots in your Private Server.",
        cfg.antiAfk,
        1,
        function(val)
            cfg.antiAfk = val
            saveLocalTradeConfig()
        end
    )

    task.defer(function()
        if pageTrade and pageTrade.Parent then
            pageTrade.CanvasPosition = Vector2.new(0, 0)
        end
        if pageSettings and pageSettings.Parent then
            pageSettings.CanvasPosition = Vector2.new(0, 0)
        end
    end)

    -- =========================================================================
    -- Pure-Executor RenderStepped HUD Sync (Zero Thread-Identity Errors)
    -- =========================================================================
    local lastHudFlush = 0
    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() then return end
        local now = os.clock()
        if not hudDirty and (now - lastHudFlush) < 0.5 then
            return
        end
        hudDirty = false
        lastHudFlush = now
        updateResponsiveScale()

        local bots = getOtherPlayersInServer()
        local zonesSel = getOrderedSelectedZones()
        local zSummary = #zonesSel > 0 and (tostring(#zonesSel) .. "z") or "0z"
        local batchStr = stats.totalBatches > 0
            and string.format("%d/%d", stats.currentBatch, stats.totalBatches)
            or "-"

        local isRun = cfg.running == true
        local badgeCol = isRun and COLORS.Success or COLORS.AccentCyan
        hdrBadgeDot.BackgroundColor3 = badgeCol
        hdrBadgeText.TextColor3 = badgeCol
        hdrBadgeText.Text = isRun and "RUNNING" or "IDLE"
        hdrBadgeStroke.Color = badgeCol

        local inFlightCount = countUnreturnedUnits()
        stageText.Text = tostring(stats.statusText)
        kpiSent.Text = tostring(stats.unitsSent)
        kpiRet.Text = tostring(stats.unitsReturned)
        kpiItems.Text = stats.gemsHarvested > 0
            and ("+" .. formatCompactNum(stats.gemsHarvested))
            or tostring(stats.itemsReceived)
        kpiBots.Text = tostring(stats.botsCompleted)

        harvestStripText.Text = string.format(
            "Harvested: +%s Gems  •  +%d Dice  •  +%d Scrolls  •  In-Flight: %d",
            formatCompactNum(stats.gemsHarvested),
            stats.diceHarvested,
            stats.scrollsHarvested,
            inFlightCount
        )
        harvestStripStroke.Color = inFlightCount > 0 and COLORS.Warn or COLORS.Border

        infoBotVal.Text = string.format("%s  •  %d in PS", tostring(stats.activeBotName), #bots)
        infoZoneVal.Text = string.format("%s  •  %s  •  %s", tostring(stats.currentZoneLabel), batchStr, zSummary)

        -- Sync Top-Center Minimalist Pill
        pillDot.BackgroundColor3 = badgeCol
        if isRun then
            pillText.Text = string.format(
                "Main Trade  •  %s  •  S:%d R:%d  •  +%s Gems",
                tostring(stats.activeBotName),
                stats.unitsSent,
                stats.unitsReturned,
                formatCompactNum(stats.gemsHarvested)
            )
        else
            pillText.Text = string.format("Main Trade (PS)  •  IDLE  •  %d in PS", #bots)
        end
    end)

    -- Cleanup handler (zero zombie threads, zero duplicate HUD/Pill)
    STATE.onCleanup(function()
        runToken = runToken + 1
        autoReadyToken = autoReadyToken + 1
        cfg.running = false
        isSendingBatch = false
        isAddingBatchItems = false
        if hudGui then
            pcall(function() hudGui:Destroy() end)
            hudGui = nil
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
