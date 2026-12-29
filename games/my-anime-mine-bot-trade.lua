--[[
    QUANTUMBLOXHUB — My Anime Mine: Bot Trade (v1.1.0)
    Track A (Windows & Mobile Executor) — Dedicated In-Game HUD Module (No Web Remote Control)
    Runs on the BOT account. Partner of Main Acc Trade (PS); same 4-phase flow as the Trade SDK.

      1. Index Ping-Pong: accepts Index units from the Target and returns every one of them.
      2. Claims the unlocked Index Rewards.
      3. Sends the selected items (0 = ALL).
      4. Verifies that nothing is left, then leaves the game (optional).

    Trades only with the Target Username. Borrowed units are saved to disk until they are returned.
    Adonis Safe: zero hookmetamethod / __namecall, official GameState events, Pure-Executor UI Bridge.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local VirtualUser = nil
pcall(function() VirtualUser = game:GetService("VirtualUser") end)

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local MODULE_VERSION = "v1.1.0"
local TARGET_PLACE_ID = 79389059854988
local TARGET_GAME_ID = 10740316645

local M = {}

function M.init(ctx)
    ctx = ctx or {}
    local STATE = ctx.STATE
    local UI = ctx.UI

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
                Title = "Bot Trade", Text = "The window could not be loaded. Run the script again.", Duration = 8,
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
                expectedName = "My Anime Mine — Bot Trade (PS)",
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
    local function launchBotTrade()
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
    local ALL_RARITIES = {
        "Common", "Uncommon", "Rare", "Epic", "Legendary",
        "Mythical", "Exotic", "Secret", "Divine",
        "Limited", "Exclusive", "Scaled",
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
            for i = 1, 17 do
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

    -- itemData: the game's own unit data. Crate / Mega / Limited units are in no zone pool, so their tier decides.
    local function resolveEntryZoneKey(entry, unitName, itemData)
        if unitToZoneKey[unitName] then
            return unitToZoneKey[unitName]
        end
        local mc = getModule("MineConfig")
        if mc and type(itemData) == "table" and tonumber(itemData.MineTier) and type(mc.TierZone) == "function" then
            local ok, tierZone = pcall(mc.TierZone, itemData.MineTier)
            if ok and tonumber(tierZone) then
                return "Z" .. string.format("%d", tierZone)
            end
        end
        local zNum = tonumber(entry and entry.Zone)
        if zNum and zNum >= 1 and zoneList[zNum] then
            return zoneList[zNum].key
        end
        return "OTHER"
    end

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
            return false, "left the server"
        end
        local mc = getModule("MineConfig")
        local attrOpen = (mc and mc.TradeOpenAttribute) or "MineTradeOpen"
        local attrBusy = (mc and mc.TradeBusyAttribute) or "MineTradeBusy"
        local attrQuiet = (mc and mc.TradeQuietAttribute) or "MineTradeQuiet"

        if player:GetAttribute(attrOpen) ~= true then
            return false, "trading not ready yet"
        end
        if player:GetAttribute(attrQuiet) == true then
            return false, "trades are muted (Quiet)"
        end
        if player:GetAttribute(attrBusy) == true then
            return false, "busy in another trade"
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

    local function hideTradeRequestFrame()
        pcall(function()
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            if not pg then return end
            local gui = pg:FindFirstChild("MineGui")
            local rf = gui and gui:FindFirstChild("TradeRequestFrame")
            if rf then rf.Visible = false end
        end)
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

    -- =========================================================================
    -- Config (In-Game HUD Controlled, Saved Per Account)
    -- =========================================================================
    local TRADE_ITEMS = {
        "Gems", "Enchanted Dice", "Summon Scroll",
        "Character Luck Potion", "Character Luck Potion II", "Enchant Luck Potion",
        "Mythic Luck Potion", "Mutation Luck Potion I", "Mutation Luck Potion II",
        "Mutation Luck Potion III", "Summon Luck Potion", "Ore Luck Potion II",
        "Ore Elixir", "Ore Elixir II", "Ore Elixir III",
        "Unearth Elixir", "Unearth Elixir II", "Crit Elixir II",
        "Haste Potion", "Haste Potion II", "Colossus Rally II",
        "Prospector's Bottle II", "Ace Key", "Food Key",
        "Gear Key", "Godly Dice",
    }
    local DEFAULT_OFF_ITEMS = {
        ["Character Luck Potion"] = true, ["Mutation Luck Potion I"] = true, ["Ore Elixir"] = true,
        ["Ace Key"] = true, ["Food Key"] = true, ["Gear Key"] = true, ["Godly Dice"] = true,
    }
    local IS_TRADE_ITEM = {}
    for _, itemName in ipairs(TRADE_ITEMS) do
        IS_TRADE_ITEM[itemName] = true
    end
    local VALID_RARITY_KEYS = {}
    for _, rName in ipairs(ALL_RARITIES) do
        VALID_RARITY_KEYS[string.lower(rName)] = true
    end

    local CONFIG_VERSION = 2
    local DEFAULT_FIRST_ZONE = 11

    -- Z11 up to the newest zone of the game (at least Z17)
    local function defaultZones()
        local set = {}
        for i = DEFAULT_FIRST_ZONE, math.max(17, #zoneList) do
            set[zoneList[i] and zoneList[i].key or ("Z" .. tostring(i))] = true
        end
        return set
    end

    local function defaultItems()
        local set = {}
        for _, itemName in ipairs(TRADE_ITEMS) do
            if not DEFAULT_OFF_ITEMS[itemName] then set[itemName] = true end
        end
        return set
    end

    local cfg = {
        running = true,
        target = "",
        selectedZones = defaultZones(), -- empty = all zones
        selectedRarities = { mythical = true, exotic = true, limited = true }, -- empty = all rarities
        qtyMode = "all",         -- "1" | "all"
        claimRewards = true,
        sendItems = true,
        selectedItems = defaultItems(),
        itemAmount = 0,          -- 0 = all stock
        autoLeave = true,
        antiAfk = true,
    }

    local CFG_FILE = "qbh_mam_bot_trade_" .. tostring(LocalPlayer.UserId) .. ".json"
    local LEDGER_FILE = "qbh_mam_bot_trade_ledger_" .. tostring(LocalPlayer.UserId) .. ".json"

    local function cleanUsername(raw)
        return (tostring(raw or ""):gsub("[%s@]", ""))
    end

    local function sortedKeys(map)
        local out = {}
        for k, on in pairs(map) do
            if on == true then table.insert(out, k) end
        end
        table.sort(out)
        return out
    end

    local function readJson(path)
        if type(readfile) ~= "function" then return nil end
        local ok, decoded = pcall(function()
            if type(isfile) == "function" and not isfile(path) then return nil end
            return HttpService:JSONDecode(readfile(path))
        end)
        return (ok and type(decoded) == "table") and decoded or nil
    end

    local function writeJson(path, payload)
        if type(writefile) ~= "function" then return end
        pcall(function()
            writefile(path, HttpService:JSONEncode(payload))
        end)
    end

    local function saveConfig()
        writeJson(CFG_FILE, {
            version = CONFIG_VERSION,
            running = cfg.running == true,
            target = cfg.target,
            zones = sortedKeys(cfg.selectedZones),
            rarities = sortedKeys(cfg.selectedRarities),
            qtyMode = cfg.qtyMode,
            claimRewards = cfg.claimRewards,
            sendItems = cfg.sendItems,
            items = sortedKeys(cfg.selectedItems),
            itemAmount = cfg.itemAmount,
            autoLeave = cfg.autoLeave,
            antiAfk = cfg.antiAfk,
        })
    end

    do
        local saved = readJson(CFG_FILE)
        if saved then
            for _, key in ipairs({ "running", "claimRewards", "sendItems", "autoLeave", "antiAfk" }) do
                if type(saved[key]) == "boolean" then cfg[key] = saved[key] end
            end
            cfg.target = cleanUsername(saved.target)
            if saved.qtyMode == "1" or saved.qtyMode == "all" then cfg.qtyMode = saved.qtyMode end
            cfg.itemAmount = math.max(0, math.floor(tonumber(saved.itemAmount) or 0))
            local function loadSet(list, isValid)
                local set = {}
                for _, k in ipairs(list) do
                    if isValid(k) then set[k] = true end
                end
                return set
            end
            if type(saved.zones) == "table" then
                cfg.selectedZones = loadSet(saved.zones, function(k)
                    -- A zone missing from the catalog stays saved: dropping the last one would mean "all zones"
                    return zoneByKey[k] ~= nil or (type(k) == "string" and k:match("^Z%d+$") ~= nil)
                end)
            end
            if type(saved.rarities) == "table" then
                cfg.selectedRarities = loadSet(saved.rarities, function(k) return VALID_RARITY_KEYS[k] == true end)
            end
            if type(saved.items) == "table" then
                cfg.selectedItems = loadSet(saved.items, function(k) return IS_TRADE_ITEM[k] == true end)
            end
            -- Settings saved by v1.0.0 / v1.0.1: move the untouched old defaults to the new ones, once
            if (tonumber(saved.version) or 1) < 2 then
                cfg.running = true
                if next(cfg.selectedZones) == nil then cfg.selectedZones = defaultZones() end
                if table.concat(sortedKeys(cfg.selectedItems), ",") == "Enchanted Dice,Gems,Summon Scroll" then
                    cfg.selectedItems = defaultItems()
                end
                saveConfig()
            end
        end
    end

    -- =========================================================================
    -- Runtime State
    -- =========================================================================
    local COURTESY_SEC = 2.2          -- lets Main open the next batch so both batches swap in one trade
    local INDEX_SETTLE_SEC = 12
    local MAIN_INDEX_WAIT_SEC = 45
    local MAIN_INDEX_WAIT_QUEUED_SEC = 120 -- other bots are here: Main may still be finishing one of them
    local REQUEST_COOLDOWN_SEC = 4.5
    local SESSION_STALE_SEC = 65
    local EMPTY_SESSION_SEC = 20
    local BUSY_STUCK_SEC = 45
    local LEDGER_MISSING_SEC = 20
    local MAX_STAGE_FAILS = 3
    local MAX_CLAIM_ATTEMPTS = 3

    local stats = {
        phase = "Idle",
        statusText = "Idle - Set the Target Username, then enable Start Bot Trade.",
        unitsReturned = 0,
        rewardsClaimed = 0,
        itemsSent = 0,
        gems = 0,
        dice = 0,
        scrolls = 0,
    }

    local runToken = 0
    local run = {}
    local ledger = {}            -- [characterKey] = count borrowed from the Target and not returned yet
    local lastIndexReceivedTs = 0
    local ledgerDirty = false

    local currentSession = nil
    local sessionStartedAt = 0
    local lastSessionSyncAt = 0
    local lastClosedSessionId = 0
    local sessionReachedSaving = false
    local sessionIsBotTrade = false
    local sessionReadyAfterAt = 0
    local sessionConfirmAfterAt = 0
    local editSeq = 0
    local partnerOfferSig = ""
    local partnerOfferChangedAt = 0
    local lastReadySent = { key = nil, at = 0 }
    local lastConfirmSent = { key = nil, at = 0 }
    local pendingRequests = {}
    local eventUnsubscribes = {}

    local function resetRun()
        local now = os.clock()
        run = {
            targetUid = nil,
            receivedIndex = false,
            justReceivedAt = -math.huge,
            lastIndexActivityAt = now,
            waitSince = 0,
            doneSince = 0,
            busySince = 0,
            nextRequestAt = 0,
            nextStageAt = 0,
            sweepDone = false,
            claimAttempts = {},
            lastClaimAt = -math.huge,
            stageFails = {},
            ownSent = {},
            keepOne = {},
            pendingIn = nil,
            itemsSent = {},
            completed = false,
        }
    end
    resetRun()

    local function setPhase(phase, text)
        if stats.phase ~= phase or stats.statusText ~= text then
            stats.phase = phase
            stats.statusText = text or phase
            queueUI()
        end
    end

    local function countLedger()
        local total = 0
        for _, n in pairs(ledger) do total = total + n end
        return total
    end

    -- Borrowed units survive a disconnect or re-execute, so they are always given back to the same Target
    local function loadLedger()
        table.clear(ledger)
        lastIndexReceivedTs = 0
        local saved = readJson(LEDGER_FILE)
        if not saved or string.lower(tostring(saved.target or "")) ~= string.lower(cfg.target) then
            return
        end
        lastIndexReceivedTs = tonumber(saved.receivedAt) or 0
        if type(saved.units) == "table" then
            for k, n in pairs(saved.units) do
                n = math.floor(tonumber(n) or 0)
                if type(k) == "string" and n > 0 then ledger[k] = n end
            end
        end
    end

    local function flushLedger()
        if not ledgerDirty then return end
        ledgerDirty = false
        local units, receivedAt = ledger, lastIndexReceivedTs
        if run.pendingIn then
            -- The server is saving a trade: its units may already be in the bag, so record them now
            units, receivedAt = {}, os.time()
            for k, n in pairs(ledger) do units[k] = n end
            for k, n in pairs(run.pendingIn) do units[k] = (units[k] or 0) + n end
        end
        writeJson(LEDGER_FILE, { target = cfg.target, receivedAt = receivedAt, units = units })
    end

    -- =========================================================================
    -- Target & Inventory
    -- =========================================================================
    local function resolveTarget()
        local want = string.lower(cfg.target)
        if want == "" then return nil end
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer and string.lower(p.Name) == want then
                return p
            end
        end
        return nil
    end

    -- Reports the @username when the display name was typed by mistake
    local function findDisplayNameHint()
        local want = string.lower(cfg.target)
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer and string.lower((tostring(p.DisplayName or ""):gsub("%s", ""))) == want then
                return p.Name
            end
        end
        return nil
    end

    local function countOtherPlayers(targetPlayer)
        local n = 0
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer and p ~= targetPlayer then n = n + 1 end
        end
        return n
    end

    local function getLockedCounts(mg)
        local locked = {}
        local function lock(key)
            if type(key) == "string" and key ~= "" then
                locked[key] = (locked[key] or 0) + 1
            end
        end
        for _, v in pairs(type(mg.Aces) == "table" and mg.Aces or {}) do lock(v) end
        for _, h in pairs(type(mg.Holders) == "table" and mg.Holders or {}) do
            if type(h) == "table" then
                lock(h.Key or h.CharKey or h.Unit or h.Char or h.Name)
            else
                lock(h)
            end
        end
        return locked
    end

    local function collectEntries(mg)
        local inv = getModule("MineInventory")
        local byKey = {}
        if not inv or type(inv.Collect) ~= "function" then return byKey end
        local ok, entries = pcall(inv.Collect, mg, "All")
        for _, e in ipairs(ok and type(entries) == "table" and entries or {}) do
            if type(e) == "table" and type(e.Key) == "string" then
                byKey[e.Key] = byKey[e.Key] or e
            end
        end
        return byKey
    end

    local function isStackTradeable(key)
        local mc = getModule("MineConfig")
        if not mc or type(mc.TradeStack) ~= "function" then return true, key end
        local ok, stack = pcall(mc.TradeStack, key)
        return ok and stack ~= nil and stack ~= false, stack
    end

    local function isBlocked(key)
        return (run.stageFails[key] or 0) >= MAX_STAGE_FAILS
    end

    -- Borrowed units come first and ignore every filter; own units follow the zone / rarity filters
    local function collectIndexUnits(mg, entries)
        local chars = type(mg.Characters) == "table" and mg.Characters or {}
        local mc = getModule("MineConfig")
        local maxPerTrade = math.max(1, math.floor(tonumber(mc and mc.TradeMaxCount) or 999))
        local locked = getLockedCounts(mg)
        local hotbar = getHotbarSlotMap(mg)
        local anyZone = next(cfg.selectedZones) == nil
        local anyRarity = next(cfg.selectedRarities) == nil
        local list = {}
        local blockedBorrowed = 0

        for key, rawCount in pairs(chars) do
            local count = math.floor(tonumber(rawCount) or 0)
            if type(key) == "string" and count > 0 then
                local borrowed = math.min(count, ledger[key] or 0)
                local own = 0
                local e = entries[key]
                if e and e.Kind == "Character" then
                    local rarity = string.lower(tostring(e.Rarity or "Common"))
                    if rarity == "mythic" then rarity = "mythical" end
                    local tradeable, stack = isStackTradeable(key)
                    local zoneKey = resolveEntryZoneKey(e, tostring(e.Name or e.Display or key),
                        type(stack) == "table" and stack.Item or nil)
                    if (anyRarity or cfg.selectedRarities[rarity]) and (anyZone or cfg.selectedZones[zoneKey])
                        and tradeable then
                        own = count - borrowed - (locked[key] or 0) - math.floor(tonumber(e.Untradeable) or 0)
                        if hotbar[key] ~= nil or run.keepOne[key] then own = own - 1 end
                        own = math.max(0, own)
                        if cfg.qtyMode ~= "all" then
                            own = (borrowed > 0 or run.ownSent[key]) and 0 or math.min(own, 1)
                        end
                    end
                end
                local qty = math.min(borrowed + own, maxPerTrade)
                -- Free the hotbar slot only when the bot has no spare copy, or the server refused the trade
                local needSlot = borrowed > 0 and hotbar[key] ~= nil
                    and (qty >= count or (run.stageFails[key] or 0) > 0)
                if qty > 0 then
                    if not isBlocked(key) then
                        table.insert(list, {
                            key = key,
                            count = qty,
                            borrowed = borrowed > 0,
                            hotbarSlot = needSlot and hotbar[key] or nil,
                            keepOne = count > borrowed,
                        })
                    elseif borrowed > 0 then
                        blockedBorrowed = blockedBorrowed + borrowed
                    end
                end
            end
        end
        table.sort(list, function(a, b)
            if a.borrowed ~= b.borrowed then return a.borrowed end
            return a.key < b.key
        end)
        return list, blockedBorrowed
    end

    local function collectItems(entries)
        local list = {}
        if not cfg.sendItems then return list end
        local mc = getModule("MineConfig")
        for _, itemName in ipairs(TRADE_ITEMS) do
            if cfg.selectedItems[itemName] and not isBlocked(itemName) then
                local e = entries[itemName]
                if not e then
                    for _, other in pairs(entries) do
                        if other.Kind ~= "Character" and (other.Name == itemName or other.Display == itemName) then
                            e = other
                            break
                        end
                    end
                end
                if e and e.Kind ~= "Character" and not isBlocked(e.Key) then
                    local tradeable, stack = isStackTradeable(e.Key)
                    local qty = math.floor((tonumber(e.Count) or 0) - (tonumber(e.Untradeable) or 0))
                    if cfg.itemAmount > 0 then
                        qty = math.min(qty, cfg.itemAmount - (run.itemsSent[e.Key] or 0))
                    end
                    local maxPer = nil
                    if mc and type(mc.TradeMaxCountFor) == "function" then
                        local okMax, resMax = pcall(mc.TradeMaxCountFor, stack)
                        maxPer = okMax and tonumber(resMax) or nil
                    end
                    maxPer = maxPer or tonumber(mc and mc.TradeMaxCount) or 999
                    qty = math.min(qty, math.floor(maxPer))
                    if tradeable and qty > 0 then
                        table.insert(list, { key = e.Key, count = qty })
                    end
                end
            end
        end
        return list
    end

    -- A borrowed unit that is no longer in the bag cannot be returned: stop waiting for it
    local function pruneLedger(mg)
        if type(mg.Characters) ~= "table" or (os.clock() - run.lastIndexActivityAt) < LEDGER_MISSING_SEC then
            return
        end
        -- While a trade is being saved the bag changes before the trade closes
        if (currentSession and sessionReachedSaving) or LocalPlayer:GetAttribute("MineTradeSettling") == true then
            return
        end
        for key, n in pairs(ledger) do
            local have = math.max(0, math.floor(tonumber(mg.Characters[key]) or 0))
            if have < n then
                warn(string.format("[QBX] Bot Trade: %d x %s is no longer in the bag, removed from the return list", n - have, key))
                ledger[key] = have > 0 and have or nil
                ledgerDirty = true
            end
        end
    end

    -- =========================================================================
    -- Trade Events
    -- =========================================================================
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

    local function closeSession(reason, countAsDone)
        local s = currentSession
        if not s then return end
        currentSession = nil
        if run.pendingIn then
            run.pendingIn = nil
            ledgerDirty = true
        end
        lastClosedSessionId = math.max(lastClosedSessionId, s.SessionId)
        run.nextRequestAt = math.max(run.nextRequestAt, os.clock() + 1)

        local low = type(reason) == "string" and string.lower(reason) or ""
        for _, word in ipairs({ "cancel", "declin", "abort", "fail", "timeout", "left", "disconnect" }) do
            if low:find(word, 1, true) then countAsDone = false end
        end
        for _, word in ipairs({ "complete", "success", "done" }) do
            if countAsDone == nil and low:find(word, 1, true) then countAsDone = true end
        end
        if countAsDone == nil then countAsDone = sessionReachedSaving end
        if not countAsDone or not sessionIsBotTrade or run.targetUid == nil
            or (tonumber(s.PartnerUserId) or run.targetUid) ~= run.targetUid then
            return
        end

        local now = os.clock()
        for key, cnt in pairs(type(s.Give) == "table" and s.Give or {}) do
            local n = math.floor(tonumber(cnt) or 0)
            if n > 0 and IS_TRADE_ITEM[key] then
                stats.itemsSent = stats.itemsSent + n
                run.itemsSent[key] = (run.itemsSent[key] or 0) + n
            elseif n > 0 then
                stats.unitsReturned = stats.unitsReturned + n
                run.lastIndexActivityAt = now
                run.ownSent[key] = true
                if ledger[key] then
                    ledger[key] = ledger[key] > n and (ledger[key] - n) or nil
                    ledgerDirty = true
                end
            end
            if n > 0 then run.stageFails[key] = nil end
        end
        for key, cnt in pairs(type(s.Get) == "table" and s.Get or {}) do
            local n = math.floor(tonumber(cnt) or 0)
            if n > 0 and not IS_TRADE_ITEM[key] then
                ledger[key] = (ledger[key] or 0) + n
                ledgerDirty = true
                lastIndexReceivedTs = os.time()
                run.receivedIndex = true
                run.justReceivedAt = now
                run.lastIndexActivityAt = now
                run.sweepDone = false
                table.clear(run.claimAttempts)
            end
        end
        queueUI()
    end

    bindGameEvent("MineTradeSync", function(session)
        if type(session) ~= "table" or type(session.SessionId) ~= "number" then
            return
        end
        if session.SessionId <= lastClosedSessionId then return end
        local now = os.clock()
        if not currentSession or currentSession.SessionId ~= session.SessionId then
            sessionStartedAt = now
            sessionIsBotTrade = cfg.running
            sessionReachedSaving = false
            editSeq = 0
            partnerOfferSig = ""
            partnerOfferChangedAt = now
            lastReadySent.key = nil
            lastConfirmSent.key = nil
            table.clear(pendingRequests)
        end
        currentSession = session
        lastSessionSyncAt = now
        editSeq = math.max(editSeq, tonumber(session.LastEditId) or 0)
        sessionReadyAfterAt = now + (tonumber(session.ReadyAfter) or 0)
        sessionConfirmAfterAt = now + (tonumber(session.ConfirmAfter) or 0)
        if session.Stage == "countdown" or session.Stage == "saving" then
            sessionReachedSaving = true
        end
        if session.Stage == "saving" and not run.pendingIn and sessionIsBotTrade and run.targetUid ~= nil
            and (tonumber(session.PartnerUserId) or run.targetUid) == run.targetUid then
            local incoming = {}
            for key, cnt in pairs(type(session.Get) == "table" and session.Get or {}) do
                local n = math.floor(tonumber(cnt) or 0)
                if n > 0 and not IS_TRADE_ITEM[key] then incoming[key] = n end
            end
            if next(incoming) ~= nil then
                run.pendingIn = incoming
                ledgerDirty = true
                flushLedger()
            end
        end
        local sig = buildOfferSignature(session.Get)
        if sig ~= partnerOfferSig then
            partnerOfferSig = sig
            partnerOfferChangedAt = now
        end
    end)

    bindGameEvent("MineTradeClosed", function(reason, sessionId)
        if type(sessionId) == "number" then
            lastClosedSessionId = math.max(lastClosedSessionId, sessionId)
            if currentSession and currentSession.SessionId ~= sessionId then return end
        end
        closeSession(reason, nil)
    end)

    bindGameEvent("MineTradeShowRequest", function(senderName, senderUserId, requestId)
        if type(requestId) ~= "number" or currentSession then return end
        local uid = tonumber(senderUserId)
        for i = #pendingRequests, 1, -1 do
            local r = pendingRequests[i]
            if r.requestId == requestId or (uid and r.senderUserId == uid) then
                table.remove(pendingRequests, i)
            end
        end
        table.insert(pendingRequests, {
            requestId = requestId,
            senderUserId = uid,
            senderName = tostring(senderName or "Player"),
            receivedAt = os.clock(),
        })
    end)

    bindGameEvent("MineTradeCancelRequest", function(requestId)
        for i = #pendingRequests, 1, -1 do
            if requestId == nil or pendingRequests[i].requestId == requestId then
                table.remove(pendingRequests, i)
            end
        end
    end)

    bindGameEvent("MineIndexRewardView", function(res)
        if cfg.running and type(res) == "table" and res.t == "claim" and res.ok == true then
            stats.rewardsClaimed = stats.rewardsClaimed + 1
            queueUI()
        end
    end)

    STATE.connect(Players.PlayerRemoving, function(leaving)
        if leaving and currentSession and currentSession.PartnerUserId == leaving.UserId then
            closeSession("Partner disconnected", false)
        end
    end)

    -- =========================================================================
    -- 4-Phase Engine: Index Ping-Pong -> Claim Rewards -> Send Items -> Complete
    -- =========================================================================
    local function cancelSession(reason)
        local s = currentSession
        if not s then return end
        closeSession(reason, false)
        sendGameEvent("MineTradeCancel", s.SessionId)
    end

    -- Only the Target is ever accepted. Anyone else is declined so the account does not stay busy.
    local function answerPendingRequest(targetPlayer)
        local now = os.clock()
        for i = #pendingRequests, 1, -1 do
            local r = pendingRequests[i]
            if (now - r.receivedAt) > 25 then
                table.remove(pendingRequests, i)
            elseif targetPlayer and r.senderUserId == targetPlayer.UserId then
                table.remove(pendingRequests, i)
                hideTradeRequestFrame()
                sendGameEvent("MineTradeRespond", true, r.requestId)
                run.nextRequestAt = os.clock() + REQUEST_COOLDOWN_SEC
                return true
            elseif r.senderUserId ~= nil then
                table.remove(pendingRequests, i)
                hideTradeRequestFrame()
                sendGameEvent("MineTradeRespond", false, r.requestId)
                warn("[QBX] Bot Trade: declined trade from " .. r.senderName .. " (not the Target)")
                return true
            end
        end
        return false
    end

    local function isSameNegotiation(sessionId)
        return cfg.running and currentSession ~= nil and currentSession.SessionId == sessionId
            and currentSession.Stage == "negotiate"
    end

    local function stageEntries(entries)
        local s = currentSession
        local give = type(s.Give) == "table" and s.Give or {}
        local free = getTradeMaxStacks() - countOfferStacks(give)
        local staged = {}
        for _, u in ipairs(entries) do
            if #staged >= free then break end
            if (tonumber(give[u.key]) or 0) <= 0 then
                if not isSameNegotiation(s.SessionId) then return true end
                if u.hotbarSlot ~= nil then
                    if u.keepOne then run.keepOne[u.key] = true end
                    sendGameEvent("MineAssignHotbar", u.hotbarSlot, "")
                end
                editSeq = editSeq + 1
                sendGameEvent("MineTradeSetItem", u.key, u.count, s.SessionId, editSeq)
                table.insert(staged, u)
            end
        end
        if #staged == 0 then return false end

        local lastEdit = editSeq
        local deadline = os.clock() + 4
        while isSameNegotiation(s.SessionId) and os.clock() < deadline
            and (tonumber(currentSession.LastEditId) or 0) < lastEdit do
            task.wait(0.1)
        end
        task.wait(0.25)
        if isSameNegotiation(s.SessionId) and (tonumber(currentSession.LastEditId) or 0) >= lastEdit then
            local latest = type(currentSession.Give) == "table" and currentSession.Give or {}
            for _, u in ipairs(staged) do
                if (tonumber(latest[u.key]) or 0) <= 0 then
                    run.stageFails[u.key] = (run.stageFails[u.key] or 0) + 1
                    if isBlocked(u.key) then
                        warn("[QBX] Bot Trade: the server refuses to trade " .. u.key)
                    end
                end
            end
        end
        run.nextStageAt = os.clock() + 1
        return true
    end

    local function handleSession(units, items, itemPhase)
        local s = currentSession
        local now = os.clock()
        local partnerUid = tonumber(s.PartnerUserId)
        if partnerUid and partnerUid ~= run.targetUid then
            cancelSession("cancelled: not the Target")
            return
        end
        if (now - lastSessionSyncAt) > SESSION_STALE_SEC then
            -- Already saving: the close event was lost, but the server finished the trade
            if sessionReachedSaving then closeSession(nil, true) else cancelSession("timeout") end
            return
        end

        if s.Stage == "negotiate" then
            local outgoing = (#units > 0 and units) or (itemPhase and items) or {}
            if itemPhase and #units == 0 and #items > 0 then
                setPhase("Sending Items", string.format("Sending %d item stack(s) to @%s...", #items, cfg.target))
            else
                setPhase("Index Ping-Pong", string.format("In trade with @%s - %d borrowed unit(s) to return", cfg.target, countLedger()))
            end
            if s.MeReady then return end
            if #outgoing > 0 and now >= run.nextStageAt and stageEntries(outgoing) then
                return
            end
            s = currentSession
            if not s or s.Stage ~= "negotiate" or s.MeReady then return end
            now = os.clock()
            if countOfferStacks(s.Give) == 0 and countOfferStacks(s.Get) == 0 then
                if (now - sessionStartedAt) > EMPTY_SESSION_SEC then
                    cancelSession("cancelled: empty trade")
                end
                return
            end
            -- Never press Ready while Main is still adding units
            if not s.ThemReady and (now - partnerOfferChangedAt) < 1.05 then return end
            if now < sessionReadyAfterAt + 0.06 then return end
            local key = tostring(s.SessionId) .. ":" .. tostring(s.Revision or 0)
            if lastReadySent.key ~= key or (now - lastReadySent.at) > 3 then
                lastReadySent.key, lastReadySent.at = key, now
                sendGameEvent("MineTradeReady", true, s.SessionId, s.Revision)
            end
        elseif s.Stage == "confirm" then
            setPhase(stats.phase, "Confirming trade with @" .. cfg.target .. "...")
            if s.MeConfirmed or now < sessionConfirmAfterAt + 0.06 then return end
            local key = tostring(s.SessionId) .. ":" .. tostring(s.Revision or 0)
            if lastConfirmSent.key ~= key or (now - lastConfirmSent.at) > 3 then
                lastConfirmSent.key, lastConfirmSent.at = key, now
                sendGameEvent("MineTradeConfirm", s.SessionId, s.Revision)
            end
        else
            setPhase(stats.phase, "Server is saving the trade...")
        end
    end

    local function requestTrade(targetPlayer)
        local now = os.clock()
        if now < run.nextRequestAt then return end
        local ok, reason = getPlayerTradeStatus(targetPlayer)
        if not ok then
            setPhase(stats.phase, string.format("Waiting for @%s: %s", cfg.target, tostring(reason)))
            return
        end
        run.nextRequestAt = now + REQUEST_COOLDOWN_SEC
        sendGameEvent("MineTradeRequest", targetPlayer.UserId)
    end

    -- Uses the game's own reward state, so only rewards that are really unlocked are claimed
    local function claimRewardsStep(mg)
        local mirc = getModule("MineIndexRewardsConfig")
        if type(mirc) ~= "table" or type(mirc.Keys) ~= "function" or type(mirc.State) ~= "function" then
            warn("[QBX] Bot Trade: Index Rewards module not found, skipping reward claims")
            return true
        end
        local eventName = (type(mirc.Events) == "table" and mirc.Events.Claim) or "MineIndexClaim"
        local okKeys, categories = pcall(mirc.Keys)
        local waiting = false
        for _, catKey in ipairs(okKeys and type(categories) == "table" and categories or {}) do
            local okState, st = pcall(mirc.State, mg, catKey)
            for _, tier in ipairs(okState and type(st) == "table" and type(st.Track) == "table" and st.Track or {}) do
                if type(tier) == "table" and tier.Reached == true and tier.Claimed ~= true then
                    local flags = type(tier.ClaimedRewards) == "table" and tier.ClaimedRewards or {}
                    for idx = 1, type(tier.Rewards) == "table" and #tier.Rewards or 0 do
                        local id = tostring(catKey) .. ":" .. tostring(tier.Key) .. ":" .. tostring(idx)
                        local attempt = run.claimAttempts[id] or { count = 0, at = -math.huge }
                        if flags[idx] ~= true and attempt.count < MAX_CLAIM_ATTEMPTS then
                            waiting = true
                            if (os.clock() - attempt.at) > 8 then
                                if currentSession or #pendingRequests > 0 or not cfg.running then return false end
                                run.claimAttempts[id] = { count = attempt.count + 1, at = os.clock() }
                                run.lastClaimAt = os.clock()
                                sendGameEvent(eventName, catKey, tier.Key, idx)
                            end
                        end
                    end
                end
            end
        end
        -- Claimed Gems / Dice need a moment to reach the bag before items are counted
        return not waiting and (os.clock() - run.lastClaimAt) >= 3
    end

    local function step()
        local now = os.clock()
        if cfg.target == "" then
            setPhase("Target Required", "Enter the Main Account @username in Target Username first.")
            return
        end
        if string.lower(cfg.target) == string.lower(LocalPlayer.Name) then
            setPhase("Target Required", "Target must be your Main Account, not this bot.")
            return
        end
        local mg = getMineData()
        if not mg then
            setPhase("Syncing Data", "Loading player data...")
            return
        end

        local targetPlayer = resolveTarget()
        if targetPlayer then
            run.targetUid = targetPlayer.UserId
        end
        pruneLedger(mg)

        local entries = collectEntries(mg)
        local units, blockedBorrowed = collectIndexUnits(mg, entries)
        local items = collectItems(entries)
        local indexDone = next(ledger) == nil and #units == 0
            and (now - run.lastIndexActivityAt) >= INDEX_SETTLE_SEC

        if currentSession then
            run.doneSince, run.waitSince, run.busySince = 0, 0, 0
            handleSession(units, items, indexDone and run.sweepDone)
            return
        end
        if answerPendingRequest(targetPlayer) then return end

        local ready, readyErr = isTradingReady()
        if not ready then
            run.doneSince = 0
            setPhase("Paused", "Paused - " .. tostring(readyErr))
            return
        end
        if LocalPlayer:GetAttribute("MineTradeBusy") == true then
            run.doneSince = 0
            if run.busySince == 0 then run.busySince = now end
            if (now - run.busySince) >= BUSY_STUCK_SEC then
                setPhase("Trade Stuck", "The server still marks this bot as busy. Rejoin the Private Server.")
            end
            return
        end
        run.busySince = 0

        if not targetPlayer then
            run.doneSince, run.waitSince = 0, 0
            local hint = findDisplayNameHint()
            setPhase("Waiting Target", hint
                and string.format("@%s is not here. It is only the display name of @%s - check the username.", cfg.target, hint)
                or string.format("Waiting for @%s to join this server...", cfg.target))
            return
        end

        -- PHASE 1: Index ping-pong
        if #units > 0 then
            run.doneSince, run.waitSince = 0, 0
            run.sweepDone = false
            setPhase("Index Ping-Pong", string.format("Returning Index units to @%s (%d borrowed)", cfg.target, countLedger()))
            if (now - run.justReceivedAt) >= COURTESY_SEC then requestTrade(targetPlayer) end
            return
        end
        if blockedBorrowed > 0 then
            run.doneSince = 0
            setPhase("Return Blocked", string.format("%d borrowed unit(s) cannot be traded. Return them manually, then restart.", blockedBorrowed))
            return
        end
        if not run.receivedIndex then
            run.doneSince = 0
            if run.waitSince == 0 or targetPlayer:GetAttribute("MineTradeBusy") == true then
                run.waitSince = now
            end
            local limit = countOtherPlayers(targetPlayer) > 0 and MAIN_INDEX_WAIT_QUEUED_SEC or MAIN_INDEX_WAIT_SEC
            local waited = now - run.waitSince
            if waited < limit then
                setPhase("Waiting Main Index", string.format("Waiting for Index units from @%s (%d/%ds)", cfg.target, math.floor(waited), limit))
                return
            end
            run.receivedIndex = true
        end
        if not indexDone then
            run.doneSince = 0
            setPhase("Waiting Next Batch", "Waiting for the next Index batch from @" .. cfg.target .. "...")
            return
        end

        -- PHASE 2: Claim unlocked Index Rewards
        if not run.sweepDone then
            run.doneSince = 0
            if cfg.claimRewards then
                setPhase("Claiming Rewards", string.format("Claiming Index Rewards (+%d)", stats.rewardsClaimed))
                run.sweepDone = claimRewardsStep(mg)
            else
                run.sweepDone = true
            end
            return
        end

        -- PHASE 3: Send items
        if #items > 0 then
            run.doneSince = 0
            setPhase("Sending Items", string.format("Sending %d item stack(s) to @%s...", #items, cfg.target))
            requestTrade(targetPlayer)
            return
        end

        -- PHASE 4: Verify nothing is left, then complete
        if run.doneSince == 0 then run.doneSince = now end
        setPhase("Verifying", "Verifying that everything was sent...")
        if (now - run.doneSince) >= 5 then run.completed = true end
    end

    local function startRun()
        runToken = runToken + 1
        local token = runToken
        if run.pendingIn then
            run.pendingIn = nil
            ledgerDirty = true
        end
        flushLedger()
        resetRun()
        loadLedger()
        -- Index already received from this Target recently: a rejoin must not wait for it again
        run.receivedIndex = next(ledger) ~= nil or (os.time() - lastIndexReceivedTs) <= 7200

        STATE.spawn(function()
            local function isActive()
                return STATE.alive() and cfg.running and runToken == token
            end
            local lastErr = nil
            while isActive() and not run.completed do
                local ok, err = pcall(step)
                if not ok and tostring(err) ~= lastErr then
                    lastErr = tostring(err)
                    warn("[QBX] Bot Trade step error: " .. lastErr)
                end
                task.wait(currentSession and 0.3 or 0.8)
            end
            if not isActive() then return end

            lastIndexReceivedTs = 0
            ledgerDirty = true
            local skipped = {}
            for key in pairs(run.stageFails) do
                if isBlocked(key) then table.insert(skipped, key) end
            end
            local note = #skipped > 0 and (" Not tradeable: " .. table.concat(skipped, ", ")) or ""
            setPhase("Completed", (cfg.autoLeave and "All trades complete - leaving the game..." or "All trades complete.") .. note)
            queueNotify("Bot Trade", "All trades complete." .. note, 4)
            if cfg.autoLeave then
                task.wait(3)
                if isActive() and cfg.autoLeave and not currentSession then
                    flushLedger()
                    LocalPlayer:Kick("QUANTUMBLOXHUB: All trades complete." .. note)
                end
            end
        end)
    end

    local function stopRun()
        runToken = runToken + 1
        if currentSession and (tonumber(currentSession.PartnerUserId) or 0) == run.targetUid
            and not sessionReachedSaving then
            local sid = currentSession.SessionId
            closeSession("cancelled by user", false)
            STATE.spawn(function() sendGameEvent("MineTradeCancel", sid) end)
        end
        setPhase("Idle", "Stopped.")
    end

    -- Bag snapshot for the HUD (kept off the render thread because it calls game modules)
    STATE.spawn(function()
        while STATE.alive() do
            local mg = getMineData()
            if mg then
                stats.gems = math.floor(tonumber(mg.Gems) or 0)
                stats.dice = math.floor(tonumber(mg.EnchantDice) or 0)
                stats.scrolls = math.floor(tonumber(mg.SummonScrolls) or 0)
            end
            task.wait(3)
        end
    end)

    -- =========================================================================
    -- Anti-AFK (Roblox idle kick + the game's own IdleRejoin teleport)
    -- =========================================================================
    local function applyAntiAfk()
        pcall(function()
            LocalPlayer.PlayerScripts.Essentials.IdleRejoin.Enabled = not cfg.antiAfk
        end)
    end
    applyAntiAfk()
    STATE.connect(LocalPlayer.Idled, function()
        if not STATE.alive() or not cfg.antiAfk or not VirtualUser then return end
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    end)
    STATE.spawn(function()
        while STATE.alive() do
            if cfg.antiAfk then
                applyAntiAfk()
                pcall(function()
                    local vim = game:GetService("VirtualInputManager")
                    vim:SendKeyEvent(true, Enum.KeyCode.F15, false, game)
                    vim:SendKeyEvent(false, Enum.KeyCode.F15, false, game)
                end)
            end
            task.wait(60)
        end
    end)

    -- Own function: Luau allows at most 200 locals per function
    local function buildHud()
    -- =========================================================================
    -- HUD (shared parts from core/hud.lua)
    -- =========================================================================
    local Kit, Shell = HUD.window(STATE, UI, {
        guiName = "QBX_BotTrade_HUD",
        version = "Bot Trade " .. MODULE_VERSION,
        barIcon = "package",
        closeText = "Bot Trade stops and the window closes. Use the minus button to hide the window instead.",
    })
    local setWallet = Shell.wallet({ "coins", "accent" }, { "package", "muted" })

    -- Page 1: Trade
    local tradePage = Shell.page("trade", "Trade", "trade")
    local botTrade = Kit.feature(tradePage, "Start Bot Trade", "send", cfg.running, function(on)
        cfg.running = on
        saveConfig()
        if on then startRun() else stopRun() end
        hudDirty = true
    end)

    local targetCard = Kit.card(tradePage, "Main Account", "user")
    local targetField, paintPlayers = nil, nil
    local function setTarget(name)
        name = cleanUsername(name)
        targetField.Text = name
        if name ~= cfg.target then
            flushLedger()
            if cfg.running then stopRun() end
            cfg.target = name
            saveConfig()
            if cfg.running then startRun() end
        end
        hudDirty = true
    end
    targetField = Kit.input(targetCard.body, nil, nil, cfg.target, "Username of your main account", function(text)
        setTarget(text)
        if paintPlayers then paintPlayers() end
    end)
    -- Players in this server, one tap to choose
    local playerHolder, aloneLabel = nil, Kit.label(targetCard.body, "No other player is here yet. You can still type the username.", 14, "muted")
    local function listPlayers()
        if playerHolder then
            playerHolder:Destroy()
            playerHolder, paintPlayers = nil, nil
        end
        local options = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then
                table.insert(options, { value = p.Name, label = p.Name })
            end
        end
        table.sort(options, function(a, b) return a.value < b.value end)
        aloneLabel.Visible = #options == 0
        if #options > 0 then
            paintPlayers, playerHolder = Kit.chips(targetCard.body, options, function(name)
                return string.lower(name) == string.lower(cfg.target)
            end, setTarget)
        end
    end
    listPlayers()
    STATE.connect(Players.PlayerAdded, listPlayers)
    STATE.connect(Players.PlayerRemoving, function() task.defer(listPlayers) end)

    local setTile = Kit.tiles(tradePage, {
        { "returned", "Returned", "good" }, { "hold", "To Return" }, { "rewards", "Rewards" }, { "items", "Items Sent" },
    })
    local bagCard = Kit.card(tradePage, "In Bag", "package")
    local setBag = Kit.tiles(bagCard.body, { { "gems", "Gems" }, { "dice", "Dice" }, { "scrolls", "Scrolls" } }, 3, "back")

    -- Page 2: Items
    local itemOptions, zoneOptions, rarityOptions = {}, {}, {}
    for _, name in ipairs(TRADE_ITEMS) do
        table.insert(itemOptions, { value = name, label = name })
    end
    for _, z in ipairs(zoneList) do
        table.insert(zoneOptions, { value = z.key, label = z.key })
    end
    for _, name in ipairs(ALL_RARITIES) do
        table.insert(rarityOptions, { value = string.lower(name), label = name })
    end
    local function filtersChanged()
        saveConfig()
        hudDirty = true
    end
    local itemPage = Shell.page("items", "Items", "package")
    local itemCard = Kit.card(itemPage, "Items to Send", "package")
    Kit.toggle(itemCard.body, "Auto Send Items", "Sends the items below to your main account after every Index unit is returned", cfg.sendItems, function(on)
        cfg.sendItems = on
        filtersChanged()
    end)
    Kit.setPicker(itemCard.body, "Items", itemOptions, cfg.selectedItems, filtersChanged, "Nothing selected", "warn")
    local amountField
    amountField = Kit.input(itemCard.body, "Amount per Item", "0 sends everything", tostring(cfg.itemAmount), "0", function(text)
        -- Invalid input keeps the previous amount: falling back to 0 would send everything
        local n = tonumber((text:gsub("[%s,]", "")))
        if n and n >= 0 and n < math.huge then
            cfg.itemAmount = math.floor(n)
        end
        amountField.Text = tostring(cfg.itemAmount)
        filtersChanged()
    end)

    -- Page 3: Index
    local indexPage = Shell.page("index", "Index", "layers")
    local unitsCard = Kit.card(indexPage, "Own Index Units", "layers")
    Kit.paragraph(unitsCard.body, "These filters are for this account's own units. Units borrowed from the main account are always returned.", 14, "muted")
    Kit.setPicker(unitsCard.body, "Zones", zoneOptions, cfg.selectedZones, filtersChanged, "None selected, so every zone is used")
    Kit.setPicker(unitsCard.body, "Rarities", rarityOptions, cfg.selectedRarities, filtersChanged, "None selected, so every rarity is used")
    Kit.segment(unitsCard.body, "How Many of Each Unit", nil, {
        { value = "1", label = "1 Copy" }, { value = "all", label = "All Eligible Copies" },
    }, cfg.qtyMode == "all" and "all" or "1", function(value)
        cfg.qtyMode = value
        filtersChanged()
    end)

    -- Page 4: Settings
    local settingsPage = Shell.page("settings", "Settings", "settings")
    local flowCard = Kit.card(settingsPage, "After Trading", "gift")
    Kit.toggle(flowCard.body, "Auto Claim Index Rewards", "Claims every unlocked Index Reward before items are sent", cfg.claimRewards, function(on)
        cfg.claimRewards = on
        filtersChanged()
    end)
    Kit.toggle(flowCard.body, "Auto Leave When Done", "Leaves the game after all trades finish, so the next bot can take its turn", cfg.autoLeave, function(on)
        cfg.autoLeave = on
        filtersChanged()
    end)
    local safetyCard = Kit.card(settingsPage, "Session Safety", "shield")
    Kit.toggle(safetyCard.body, "Anti AFK", "Stops idle disconnects while waiting for the main account", cfg.antiAfk, function(on)
        cfg.antiAfk = on
        saveConfig()
        applyAntiAfk()
        hudDirty = true
    end)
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
        if not hudDirty and (now - lastHudFlush) < 0.5 then return end
        hudDirty = false
        lastHudFlush = now
        flushLedger()

        local attention = stats.phase == "Target Required" or stats.phase == "Return Blocked" or stats.phase == "Trade Stuck"
        local tone = attention and "warn" or cfg.running and "good" or nil
        local state = attention and "Check" or run.completed and "Done" or cfg.running and "Running" or "Off"
        local sent = formatCompactNum(stats.itemsSent)
        if not Shell.open then
            Shell.bar("Bot Trade: " .. (cfg.running and stats.phase or "Off"), tone, sent .. " sent")
            return
        end
        local borrowed = countLedger()
        local gems = formatCompactNum(stats.gems)
        botTrade:Set(cfg.running, false)
        botTrade.status(stats.statusText, tone or "muted")
        local here = resolveTarget() ~= nil
        Kit.set(targetCard.note, "Text", cfg.target == "" and "Not set" or here and "In this server" or "Not here yet")
        Kit.set(targetCard.note, "TextColor3", Kit.color(cfg.target ~= "" and here and "good" or "warn"))
        setTile("returned", stats.unitsReturned)
        setTile("hold", borrowed, borrowed > 0 and "warn" or "text")
        setTile("rewards", stats.rewardsClaimed)
        setTile("items", sent)
        setBag("gems", gems)
        setBag("dice", stats.dice)
        setBag("scrolls", stats.scrolls)
        setWallet(gems .. " Gems", sent .. " sent")
        local zones, items = 0, 0
        for _ in pairs(cfg.selectedZones) do zones = zones + 1 end
        for _ in pairs(cfg.selectedItems) do items = items + 1 end
        Shell.navState("trade", state, tone ~= nil)
        Shell.navState("items", cfg.sendItems and items .. " selected" or "Off", cfg.sendItems and items > 0)
        Shell.navState("index", zones == 0 and "All zones" or zones .. (zones == 1 and " zone" or " zones"), true)
        Shell.navState("settings", cfg.antiAfk and "Anti AFK on" or "Anti AFK off", cfg.antiAfk)
    end)

    STATE.onCleanup(function()
        runToken = runToken + 1
        cfg.running = false
        flushLedger()
        pcall(function() LocalPlayer.PlayerScripts.Essentials.IdleRejoin.Enabled = true end)
        for _, unsub in ipairs(eventUnsubscribes) do
            if type(unsub) == "function" then
                pcall(unsub)
            else
                pcall(function() unsub:Disconnect() end)
            end
        end
        table.clear(eventUnsubscribes)
    end)

    end -- end buildHud

    buildHud()
    if cfg.running then startRun() end
    end -- end launchBotTrade

    launchBotTrade()
end

-- Standalone Execution Guard
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
