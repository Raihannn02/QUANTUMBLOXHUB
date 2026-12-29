--[[
    QUANTUMBLOXHUB — My Anime Mine: Main Acc Trade (v1.6.0)
    Track A (Windows & Mobile Executor) — Dedicated In-Game UI Module (No Web Remote Control)
    Companion to Track B Bot Trade SDK (SDK - AM - TRADE v12) for Ping-Pong Trading in private and public servers.

    Key Features:
      - Trades only with the bots you choose (tap a player or type usernames), one by one. Works in public servers.
      - "Everyone Here" is for private servers only: it needs a confirmation and is never saved.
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
local MODULE_VERSION = "v1.6.0"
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
    local HUD = ctx.HUD
    if not HUD then
        local okHud, loaded = pcall(function()
            return safeLoad(httpGetWithRetry(BASE_URL .. "/core/hud.lua", 5, 0.8))
        end)
        HUD = okHud and loaded or nil
    end
    if type(HUD) ~= "table" or type(HUD.window) ~= "function" then
        warn("[QBX] core/hud.lua could not be loaded")
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = "Main Trade", Text = "The window could not be loaded. Run the script again.", Duration = 8,
            })
        end)
        return
    end
    -- PlaceId / GameId Guard
    if game.PlaceId ~= TARGET_PLACE_ID and game.GameId ~= TARGET_GAME_ID then
        local okWrong, WrongLoader = pcall(function()
            return safeLoad(httpGetWithRetry(BASE_URL .. "/core/wrong_loader.lua", 5, 0.8))
        end)
        if okWrong and type(WrongLoader) == "table" then
            WrongLoader.show(STATE, UI, {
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
        bots = {},               -- usernames to trade with
        everyone = false,        -- private servers only, never saved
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
                bots = cfg.bots,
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
            if type(decoded.bots) == "table" then
                for _, name in ipairs(decoded.bots) do
                    if type(name) == "string" and name:match("^[%w_]+$") then
                        table.insert(cfg.bots, name)
                    end
                end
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
        statusText = "Off. Choose your bots and zones, then switch this on.",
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

    -- Who this account trades with. The username counts, never the display name: anybody can copy a display name.
    local Who = {}
    function Who.find(name)
        name = string.lower(name)
        for i, known in ipairs(cfg.bots) do
            if string.lower(known) == name then return i end
        end
        return nil
    end
    function Who.allowed(uid)
        if cfg.everyone then return true end
        local p = findPlayerByUserId(uid)
        return p ~= nil and Who.find(p.Name) ~= nil
    end
    -- A bot that still holds our units may always give them back, also after it was removed from the list
    function Who.mayGive(uid)
        return Who.allowed(uid) or (uid ~= nil and countUnreturnedUnits(uid) > 0)
    end
    function Who.here()
        local list = {}
        for _, p in ipairs(getOtherPlayersInServer()) do
            if Who.allowed(p.UserId) then table.insert(list, p) end
        end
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
        for i = #pendingRequestQueue, 1, -1 do
            if not Who.mayGive(pendingRequestQueue[i].senderUserId) then
                table.remove(pendingRequestQueue, i)
            end
        end
        if #pendingRequestQueue == 0 then
            return false
        end

        local chosenIdx = nil
        -- Prefer active bot first, then any other chosen bot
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
        -- Never ready or confirm a trade with somebody who was not chosen
        if not (isSendingBatch and Who.allowed or Who.mayGive)(s.PartnerUserId) then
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
        if not Who.mayGive(sUid) then
            -- A stranger: decline while trading, so the request does not block the bots. Otherwise leave it to the player.
            if cfg.running and cfg.autoAccept then
                respondedRequestIds[requestId] = true
                hideTradeRequestFrame()
                task.spawn(sendGameEvent, "MineTradeRespond", false, requestId)
            end
            return
        end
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

    -- Watch players joining / leaving + Instant 1.5s Partner-Disconnect Watchdog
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
                setStatus(string.format("Bot @%s left (%d units not returned yet) — looking for the next bot...", tostring(leavingPlr.Name), remUnret))
            else
                setStatus(string.format("Bot @%s left — looking for the next bot...", tostring(leavingPlr.Name)))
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
            return STATE.alive() and cfg.running and runToken == token and targetPlayer.Parent ~= nil and Who.allowed(targetPlayer.UserId)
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
                    hint = string.format(" (%ds). Main username on the bot must be: %s", waited, LocalPlayer.Name)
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
            setStatus(string.format("[%s] Bot did not accept. Main username on the bot must be: %s", batchLabel, LocalPlayer.Name))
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
    -- Main Ping-Pong Loop
    -- =========================================================================
    local function pickNextBot(orderedZones)
        local bots = {}
        local skipped = {}
        for _, p in ipairs(Who.here()) do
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
            if cur and Who.allowed(cur.UserId) then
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
        -- 3. Fallback: any chosen bot still here (so we can receive its return / items)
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

                if not cfg.everyone and #cfg.bots == 0 then
                    setStatus("Waiting — choose your bots in the Bots card first.")
                    task.wait(1.0)
                elseif #orderedZones == 0 then
                    stats.currentZoneLabel = "-"
                    stats.currentBatch = 0
                    stats.totalBatches = 0
                    setStatus("Waiting — select at least 1 zone on the Index page.")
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
                    if currentSession and not Who.mayGive(currentSession.PartnerUserId) then
                        setStatus("A trade with a player who is not one of your bots is open. Close it to continue.")
                    else
                        setStatus("In active trade — Receiving return / bot items...")
                    end
                    task.wait(0.4)
                elseif #pendingRequestQueue > 0 and cfg.autoAccept then
                    -- Always prioritize accepting incoming return / item trade from bot
                    tryAutoAcceptPendingRequest()
                    task.wait(0.5)
                else
                    local bot = pickNextBot(orderedZones)
                    if not bot then
                        stats.activeBotUserId = nil
                        stats.activeBotName = "None (Waiting)"
                        stats.currentZoneLabel = "-"
                        stats.currentBatch = 0
                        stats.totalBatches = 0
                        setStatus(cfg.everyone and "Waiting for a bot to join this server..."
                            or string.format("Waiting for your bots to join this server (%d chosen)...", #cfg.bots))
                        task.wait(1.0)
                    else
                        if lastBotUid ~= bot.UserId then
                            lastBotUid = bot.UserId
                            completedBatchesForBot = 0
                            consecutiveFails = 0
                            queueNotify("Bot Found", "Trading with " .. formatPlayerTag(bot), 3)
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
                                -- Stopped, or this bot left or was removed from the list: then the next one is picked
                                task.wait(0.3)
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
    -- Anti-AFK (Prevents 20m Idle Kick While Waiting For Bots)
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
    -- HUD (shared parts from core/hud.lua)
    -- =========================================================================
    local Kit, Shell = HUD.window(STATE, UI, {
        guiName = "QBX_MainTrade_HUD",
        version = "Main Trade " .. MODULE_VERSION,
        barIcon = "coins",
        closeText = "Auto Trade stops and the window closes. Use the minus button to hide the window instead.",
    })
    local setWallet = Shell.wallet({ "users", "accent" }, { "coins", "muted" })

    -- Page 1: Trade
    local tradePage = Shell.page("trade", "Trade", "trade")
    local autoTrade = Kit.feature(tradePage, "Auto Trade Index", "send", cfg.running, function(on)
        cfg.running = on
        if on then
            startMainTradeLoop()
        else
            stopMainTradeLoop()
        end
        hudDirty = true
    end)
    local setTile = Kit.tiles(tradePage, {
        { "sent", "Units Sent" }, { "returned", "Returned", "good" }, { "items", "Items Received" }, { "bots", "Bots Done" },
    })
    -- Bots: tap a player in this server or type usernames
    Who.card = Kit.card(tradePage, "Bots", "users")
    function Who.changed()
        saveLocalTradeConfig()
        Who.dirty, hudDirty = true, true
        local uid = stats.activeBotUserId
        if uid and not Who.allowed(uid) then
            stats.activeBotUserId = nil
            stats.activeBotName = "None (Waiting)"
        end
        -- An open trade with a removed bot ends now, unless it only gives units back
        local s = currentSession
        if s and (s.Stage == "negotiate" or s.Stage == "confirm") and not (isSendingBatch and Who.allowed or Who.mayGive)(s.PartnerUserId) then
            task.spawn(sendGameEvent, "MineTradeCancel", s.SessionId)
        end
    end
    function Who.toggle(name)
        local i = Who.find(name)
        if i then
            table.remove(cfg.bots, i)
            local p = Players:FindFirstChild(name)
            local held = p and countUnreturnedUnits(p.UserId) or 0
            if held > 0 then
                queueNotify("Bot Removed", string.format("@%s still holds %d of your units. Returns from this bot are still accepted.", name, held), 6)
            end
        else
            table.insert(cfg.bots, name)
        end
        Who.changed()
    end
    Kit.paragraph(Who.card.body, "Units go only to the bots you choose here, so public servers are safe. Your choice is saved.", 14, "muted")
    Who.mode = Kit.segment(Who.card.body, "Trade With", nil, {
        { value = "chosen", label = "Chosen Bots" }, { value = "all", label = "Everyone Here" },
    }, "chosen", function(value)
        if value ~= "all" then
            cfg.everyone = false
            Who.changed()
            return
        end
        Who.mode:Set("chosen", false)
        Shell.confirm("Trade with everyone here?", "Your units are sent to every player in this server. Use this only in your own private server. It switches off when the script restarts.", "Trade With Everyone", function()
            cfg.everyone = true
            Who.mode:Set("all", false)
            Who.changed()
        end)
    end)
    Who.field = Kit.input(Who.card.body, "Add by Username", "The @username, not the display name. Separate several names with a comma or space.", "", "Username of your bot", function(text)
        local wrong, added = {}, false
        for word in string.gmatch(text, "[^%s,;]+") do
            local name = word:gsub("^@", "")
            if not name:match("^[%w_]+$") or #name < 3 or #name > 20 then
                table.insert(wrong, word)
            elseif string.lower(name) == string.lower(LocalPlayer.Name) then
                queueNotify("Not Added", "That is this account. Enter the username of a bot.", 5)
            elseif not Who.find(name) then
                table.insert(cfg.bots, name)
                added = true
            end
        end
        Who.field.Text = ""
        if #wrong > 0 then
            queueNotify("Not Added", "Not a username: " .. table.concat(wrong, ", "), 5)
        end
        if added then Who.changed() end
    end)
    Who.empty = Kit.label(Who.card.body, "No other player is here yet. You can still type the username.", 14, "muted")
    function Who.list()
        Who.dirty = false
        if Who.holder then
            Who.holder:Destroy()
            Who.holder = nil
        end
        local here, options = {}, {}
        for _, p in ipairs(getOtherPlayersInServer()) do
            here[string.lower(p.Name)] = p.Name
        end
        for _, name in ipairs(cfg.bots) do
            local real = here[string.lower(name)]
            table.insert(options, { value = real or name, label = real or (name .. " (not here)") })
        end
        local others = {}
        for key, name in pairs(here) do
            if not Who.find(key) then table.insert(others, name) end
        end
        table.sort(others)
        for _, name in ipairs(others) do
            table.insert(options, { value = name, label = name })
        end
        Who.empty.Visible = #options == 0
        if #options > 0 then
            local _, holder = Kit.chips(Who.card.body, options, function(name) return Who.find(name) ~= nil end, Who.toggle)
            Who.holder = holder
        end
    end
    Who.list()
    STATE.connect(Players.PlayerAdded, function() Who.dirty, hudDirty = true, true end)
    STATE.connect(Players.PlayerRemoving, function() task.defer(function() Who.dirty, hudDirty = true, true end) end)

    local liveCard = Kit.card(tradePage, "Current Trade", "activity")
    local setBot = Kit.line(liveCard.body, "Bot")
    local setZone = Kit.line(liveCard.body, "Zone")
    local setBatch = Kit.line(liveCard.body, "Batch")
    local setFlight = Kit.line(liveCard.body, "Not returned yet")
    local harvestCard = Kit.card(tradePage, "Received From Bots", "inbox")
    local setHarvest = Kit.tiles(harvestCard.body, { { "gems", "Gems" }, { "dice", "Dice" }, { "scrolls", "Scrolls" } }, 3, "back")
    local acceptCard = Kit.card(tradePage)
    Kit.toggle(acceptCard.body, "Auto Accept, Ready & Confirm", "Accepts Index returns, Gems, Dice and Scrolls from your bots. Requests from other players are declined while Auto Trade is on", cfg.autoAccept, function(on)
        cfg.autoAccept = on
        saveLocalTradeConfig()
        hudDirty = true
    end)

    -- Page 2: Index
    local indexPage = Shell.page("index", "Index", "layers")
    local function filtersChanged()
        saveLocalTradeConfig()
        hudDirty = true
    end
    local unitsCard = Kit.card(indexPage, "Units to Send", "layers")
    local zoneOptions, rarityOptions = {}, {}
    for _, z in ipairs(zoneList) do
        table.insert(zoneOptions, { value = z.key, label = z.key })
    end
    for _, name in ipairs(ALL_RARITIES) do
        table.insert(rarityOptions, { value = string.lower(name), label = name })
    end
    Kit.paragraph(unitsCard.body, "Only Index units are sent from this account, never items.", 14, "muted")
    Kit.setPicker(unitsCard.body, "Zones", zoneOptions, cfg.selectedZones, filtersChanged, "Nothing selected", "warn")
    Kit.setPicker(unitsCard.body, "Rarities", rarityOptions, cfg.selectedRarities, filtersChanged, "None selected, so every rarity is used")
    Kit.segment(unitsCard.body, "How Many of Each Unit", "One copy is the safe choice for filling the Index", {
        { value = "1", label = "1 Copy" }, { value = "all", label = "All Eligible Copies" },
    }, cfg.qtyMode == "all" and "all" or "1", function(value)
        cfg.qtyMode = value
        filtersChanged()
    end)

    -- Page 3: Settings
    local settingsPage = Shell.page("settings", "Settings", "settings")
    local safetyCard = Kit.card(settingsPage, "Session Safety", "shield")
    Kit.toggle(safetyCard.body, "Anti AFK", "Stops the 20 minute idle disconnect while you wait for bots", cfg.antiAfk, function(on)
        cfg.antiAfk = on
        saveLocalTradeConfig()
        hudDirty = true
    end)
    local trackCard = Kit.card(settingsPage, "Session Tracking", "reset")
    Kit.paragraph(trackCard.body, "Clears the counters and the memory of which units each bot already received.", 14, "muted")
    Kit.buttons(trackCard.body, { { "Reset Tracking", "reset", function()
        Shell.confirm("Reset tracking?", "Units already sent this session can be sent again, and units not returned yet are forgotten.", "Reset", function()
            table.clear(sentIndexByBot)
            table.clear(unreturnedByBot)
            table.clear(finishedBotIds)
            for _, key in ipairs({ "unitsSent", "unitsReturned", "itemsReceived", "gemsHarvested", "diceHarvested", "scrollsHarvested", "otherItemsHarvested", "botsCompleted" }) do
                stats[key] = 0
            end
            setStatus("Session tracking reset.")
        end)
    end, "danger" } })
    Kit.paragraph(settingsPage, "Right Shift hides or shows this window.", 14, "faint")
    Shell.select("trade")

    -- Pure-Executor HUD Bridge: the GUI is only updated here
    Shell.onOpen(function() hudDirty = true end)
    local lastHudFlush = 0
    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() then return end
        local note = table.remove(hudToastQueue, 1)
        if note then
            Shell.toast(note.title, note.content, note.duration)
        end
        local now = os.clock()
        if not hudDirty and (now - lastHudFlush) < 0.5 then
            return
        end
        hudDirty = false
        lastHudFlush = now
        if Who.dirty then Who.list() end

        local isRun = cfg.running == true
        local bots = #Who.here()
        local gems = formatCompactNum(stats.gemsHarvested)
        if not Shell.open then
            Shell.bar(isRun and string.format("Main Trade: %s", tostring(stats.activeBotName)) or "Main Trade off", isRun and "good" or nil, "+" .. gems)
            return
        end
        local zones = #getOrderedSelectedZones()
        local inFlight = countUnreturnedUnits()
        autoTrade:Set(isRun, false)
        autoTrade.status(tostring(stats.statusText), isRun and "good" or "muted")
        setTile("sent", stats.unitsSent)
        setTile("returned", stats.unitsReturned)
        setTile("items", stats.itemsReceived)
        setTile("bots", stats.botsCompleted)
        setBot(tostring(stats.activeBotName))
        setZone(tostring(stats.currentZoneLabel))
        setBatch(stats.totalBatches > 0 and string.format("%d of %d", stats.currentBatch, stats.totalBatches) or "-")
        setFlight(inFlight, inFlight > 0 and "warn" or "text")
        setHarvest("gems", "+" .. gems)
        setHarvest("dice", "+" .. stats.diceHarvested)
        setHarvest("scrolls", "+" .. stats.scrollsHarvested)
        setWallet(bots .. (cfg.everyone and " here" or string.format(" of %d bots here", #cfg.bots)), "+" .. gems .. " Gems")
        Shell.navState("trade", isRun and "Running" or "Off", isRun)
        Shell.navState("index", zones > 0 and zones .. (zones == 1 and " zone" or " zones") or "No zones", zones > 0)
        Shell.navState("settings", cfg.antiAfk and "Anti AFK on" or "Anti AFK off", cfg.antiAfk)
    end)

    -- Cleanup (the HUD removes itself)
    STATE.onCleanup(function()
        runToken = runToken + 1
        autoReadyToken = autoReadyToken + 1
        cfg.running = false
        isSendingBatch = false
        isAddingBatchItems = false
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

    launchMainTrade()
end

-- Standalone Execution Guard
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
