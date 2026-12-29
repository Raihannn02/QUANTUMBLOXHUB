--[[
    QUANTUMBLOXHUB — My Anime Mine: Bot Trade (v1.0.2)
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
local MODULE_VERSION = "v1.0.2"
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
    local oldHud = guiParent:FindFirstChild("QBX_BotTrade_HUD")
    if oldHud then pcall(function() oldHud:Destroy() end) end

    local hudGui = Instance.new("ScreenGui")
    hudGui.Name = "QBX_BotTrade_HUD"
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
    pillText.Text = "Bot Trade (PS)  •  IDLE"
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
    hSub.Text = "My Anime Mine  •  Bot Trade (PS)  •  " .. MODULE_VERSION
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

    local tabTradeBtn = makeTabBtn("BOT TRADE (PS)", 1)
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
    -- PAGE 1: BOT TRADE (PS)
    -- =========================================================================
    local ctrlCard = createCard(pageTrade, "Target & Controls", 1)

    local targetRow = Instance.new("Frame")
    targetRow.Size = UDim2.new(1, 0, 0, 34)
    targetRow.BackgroundTransparency = 1
    targetRow.LayoutOrder = 1
    targetRow.Parent = ctrlCard

    local function createInput(parent, placeholder, text)
        local box = Instance.new("TextBox")
        box.BackgroundColor3 = COLORS.Inset
        box.BorderSizePixel = 0
        box.ClearTextOnFocus = false
        box.FontFace = FONTS.SemiBold
        box.TextSize = 12
        box.TextColor3 = COLORS.TextPrimary
        box.PlaceholderColor3 = COLORS.TextDim
        box.PlaceholderText = placeholder
        box.Text = text
        box.Parent = parent
        addCorner(box, 8)
        addStroke(box, COLORS.Border, 1, 0)
        return box
    end

    local targetBox = createInput(targetRow, "Target Username (Main Account @username)", cfg.target)
    targetBox.Size = UDim2.new(1, -128, 1, 0)

    local pickBtn = Instance.new("TextButton")
    pickBtn.AnchorPoint = Vector2.new(1, 0)
    pickBtn.Position = UDim2.new(1, 0, 0, 0)
    pickBtn.Size = UDim2.new(0, 120, 1, 0)
    pickBtn.BackgroundColor3 = COLORS.Surface
    pickBtn.FontFace = FONTS.Bold
    pickBtn.TextSize = 10
    pickBtn.TextColor3 = COLORS.AccentCyan
    pickBtn.Text = "PICK FROM SERVER"
    pickBtn.Parent = targetRow
    addCorner(pickBtn, 8)
    addStroke(pickBtn, COLORS.Border, 1, 0)

    local function setTarget(name)
        name = cleanUsername(name)
        targetBox.Text = name
        if name == cfg.target then return end
        flushLedger()
        if cfg.running then stopRun() end
        cfg.target = name
        saveConfig()
        if cfg.running then startRun() end
        hudDirty = true
    end
    STATE.connect(targetBox.FocusLost, function() setTarget(targetBox.Text) end)
    STATE.connect(pickBtn.Activated, function()
        local names = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then table.insert(names, p.Name) end
        end
        if #names == 0 then
            setPhase(stats.phase, "No other player is in this server yet.")
            return
        end
        table.sort(names)
        setTarget(names[((table.find(names, cfg.target) or 0) % #names) + 1])
    end)

    createToggleRow(ctrlCard, "Start Bot Trade",
        "Returns Index units, claims rewards, then sends items. Resumes on the next execute.",
        cfg.running, 2, function(val)
            cfg.running = val
            saveConfig()
            if val then startRun() else stopRun() end
            hudDirty = true
        end)

    local statusCard = createCard(pageTrade, "Live Status", 2)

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

    local kpiRet = makeKpiBox("RETURNED", COLORS.Success)
    local kpiHold = makeKpiBox("TO RETURN", COLORS.Warn)
    local kpiRewards = makeKpiBox("REWARDS", COLORS.AccentCyan)
    local kpiItems = makeKpiBox("ITEMS SENT", COLORS.TextPrimary)

    -- Bag Stock Strip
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
    harvestStripText.Text = ""
    harvestStripText.Parent = harvestStrip

    -- Target & Phase Row (2 columns)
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

    local infoTargetVal = makeInfoBox("TARGET")
    local infoPhaseVal = makeInfoBox("PHASE")


    -- C. Index Configuration Card (Zone Chips + Select All / Clear Zones, Rarity Chips, Qty 1 / All)
    local cfgCard = createCard(pageTrade, "Own Index Units  (Borrowed Units Are Always Returned)", 3)

    -- Zones Header + Select All + Clear Zones Buttons
    local zTop = Instance.new("Frame")
    zTop.Size = UDim2.new(1, 0, 0, 22)
    zTop.BackgroundTransparency = 1
    zTop.LayoutOrder = 1
    zTop.Parent = cfgCard

    local zLbl = Instance.new("TextLabel")
    zLbl.Size = UDim2.new(1, -184, 1, 0)
    styleLabel(zLbl, FONTS.SemiBold, 11, COLORS.TextSecondary)
    zLbl.Text = "Zones (none selected = all)"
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
    zoneGridFrame.Size = UDim2.new(1, 0, 0, math.ceil(#zoneList / 8) * 33 - 4)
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
            saveConfig()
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
        saveConfig()
        hudDirty = true
    end)

    STATE.connect(clearZBtn.Activated, function()
        table.clear(cfg.selectedZones)
        for _, ref in pairs(zoneChipRefs) do
            styleChip(ref.btn, ref.stroke, false)
        end
        saveConfig()
        hudDirty = true
    end)

    -- Filter Rarity Units Chips
    local rLbl = Instance.new("TextLabel")
    rLbl.Size = UDim2.new(1, 0, 0, 18)
    styleLabel(rLbl, FONTS.SemiBold, 11, COLORS.TextSecondary)
    rLbl.Text = "Rarities (none selected = all)"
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
            saveConfig()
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
    qtyOneBtn.Text = "1 Copy Per Unit"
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
        saveConfig()
    end)
    STATE.connect(qtyAllBtn.Activated, function()
        cfg.qtyMode = "all"
        renderQtyButtons()
        saveConfig()
    end)


    -- Items to send after the Index phase
    local itemCard = createCard(pageTrade, "Items To Send  (After Index & Rewards)", 4)
    createToggleRow(itemCard, "Auto Send Items",
        "Sends the selected items to the Target once every Index unit is returned.",
        cfg.sendItems, 1, function(val)
            cfg.sendItems = val
            saveConfig()
        end)

    local itemGridFrame = Instance.new("Frame")
    itemGridFrame.Size = UDim2.new(1, 0, 0, math.ceil(#TRADE_ITEMS / 3) * 33 - 5)
    itemGridFrame.BackgroundTransparency = 1
    itemGridFrame.LayoutOrder = 2
    itemGridFrame.Parent = itemCard

    local iGrid = Instance.new("UIGridLayout")
    iGrid.CellSize = UDim2.new(0.3333, -5, 0, 28)
    iGrid.CellPadding = UDim2.fromOffset(5, 5)
    iGrid.SortOrder = Enum.SortOrder.LayoutOrder
    iGrid.Parent = itemGridFrame

    for idx, itemName in ipairs(TRADE_ITEMS) do
        local ib = Instance.new("TextButton")
        ib.AutoButtonColor = false
        ib.FontFace = FONTS.SemiBold
        ib.TextSize = 10
        ib.Text = itemName
        ib.LayoutOrder = idx
        ib.Parent = itemGridFrame
        addCorner(ib, 7)
        local iStr = addStroke(ib, COLORS.Border, 1, 0)
        styleChip(ib, iStr, cfg.selectedItems[itemName] == true)
        STATE.connect(ib.Activated, function()
            cfg.selectedItems[itemName] = (not cfg.selectedItems[itemName]) and true or nil
            styleChip(ib, iStr, cfg.selectedItems[itemName] == true)
            saveConfig()
        end)
    end

    local amtRow = Instance.new("Frame")
    amtRow.Size = UDim2.new(1, 0, 0, 32)
    amtRow.BackgroundTransparency = 1
    amtRow.LayoutOrder = 3
    amtRow.Parent = itemCard

    local amtLbl = Instance.new("TextLabel")
    amtLbl.Size = UDim2.new(1, -170, 1, 0)
    styleLabel(amtLbl, FONTS.SemiBold, 11, COLORS.TextSecondary)
    amtLbl.Text = "Amount Per Item  (0 = ALL)"
    amtLbl.Parent = amtRow

    local amtBox = createInput(amtRow, "0 = ALL", tostring(cfg.itemAmount))
    amtBox.AnchorPoint = Vector2.new(1, 0)
    amtBox.Position = UDim2.new(1, 0, 0, 0)
    amtBox.Size = UDim2.new(0, 160, 1, 0)
    STATE.connect(amtBox.FocusLost, function()
        -- Invalid input keeps the previous amount: falling back to 0 would send everything
        local n = tonumber((amtBox.Text:gsub("[%s,]", "")))
        if n and n >= 0 and n < math.huge then
            cfg.itemAmount = math.floor(n)
            saveConfig()
        end
        amtBox.Text = tostring(cfg.itemAmount)
    end)

    -- =========================================================================
    -- PAGE 2: SETTINGS
    -- =========================================================================
    local flowCard = createCard(pageSettings, "Harvest Flow", 1)
    createToggleRow(flowCard, "Auto Claim Index Rewards",
        "Claims every unlocked Index Reward before items are sent.",
        cfg.claimRewards, 1, function(val)
            cfg.claimRewards = val
            saveConfig()
        end)
    createToggleRow(flowCard, "Auto Leave When Done",
        "Leaves the game after all trades finish, so the next bot can take its turn.",
        cfg.autoLeave, 2, function(val)
            cfg.autoLeave = val
            saveConfig()
        end)
    local safetyCard = createCard(pageSettings, "Session Safety", 2)
    createToggleRow(safetyCard, "Anti-AFK",
        "Prevents idle disconnects while waiting for the Main Account.",
        cfg.antiAfk, 1, function(val)
            cfg.antiAfk = val
            saveConfig()
            applyAntiAfk()
        end)

    -- =========================================================================
    -- Pure-Executor RenderStepped HUD Sync (Zero Thread-Identity Errors)
    -- =========================================================================
    local lastHudFlush = 0
    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() then return end
        local now = os.clock()
        if not hudDirty and (now - lastHudFlush) < 0.5 then return end
        hudDirty = false
        lastHudFlush = now
        updateResponsiveScale()
        flushLedger()

        local toast = table.remove(hudToastQueue, 1)
        if toast then
            pcall(function()
                game:GetService("StarterGui"):SetCore("SendNotification", {
                    Title = toast.title, Text = toast.content, Duration = toast.duration,
                })
            end)
        end

        local attention = stats.phase == "Target Required" or stats.phase == "Return Blocked" or stats.phase == "Trade Stuck"
        local badgeCol = attention and COLORS.Warn or (cfg.running and COLORS.Success or COLORS.AccentCyan)
        hdrBadgeDot.BackgroundColor3 = badgeCol
        hdrBadgeText.TextColor3 = badgeCol
        hdrBadgeStroke.Color = badgeCol
        hdrBadgeText.Text = attention and "CHECK" or (run.completed and "DONE" or (cfg.running and "RUNNING" or "IDLE"))

        local borrowed = countLedger()
        stageText.Text = stats.statusText
        kpiRet.Text = tostring(stats.unitsReturned)
        kpiHold.Text = tostring(borrowed)
        kpiRewards.Text = tostring(stats.rewardsClaimed)
        kpiItems.Text = (formatCompactNum(stats.itemsSent))
        harvestStripText.Text = string.format("In Bag: %s Gems  •  %d Dice  •  %d Scrolls",
            (formatCompactNum(stats.gems)), stats.dice, stats.scrolls)
        harvestStripStroke.Color = borrowed > 0 and COLORS.Warn or COLORS.Border

        local target = resolveTarget()
        local targetLabel = cfg.target ~= "" and ("@" .. cfg.target) or "Not set"
        infoTargetVal.Text = targetLabel .. (cfg.target ~= "" and (target and "  •  In Server" or "  •  Not Here") or "")
        infoPhaseVal.Text = stats.phase
        pillDot.BackgroundColor3 = badgeCol
        pillText.Text = string.format("Bot Trade  •  %s  •  R:%d  •  Sent %s",
            cfg.running and stats.phase or "IDLE", stats.unitsReturned, (formatCompactNum(stats.itemsSent)))
    end)

    STATE.onCleanup(function()
        runToken = runToken + 1
        cfg.running = false
        flushLedger()
        pcall(function() LocalPlayer.PlayerScripts.Essentials.IdleRejoin.Enabled = true end)
        pcall(function() hudGui:Destroy() end)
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

    -- Mandatory License Gate
    if ctx.licenseVerified then
        launchBotTrade()
    elseif License and type(License.requireLicense) == "function" then
        License.requireLicense(STATE, UI, ctx.WindUI, {
            id = "my-anime-mine",
            name = "My Anime Mine — Bot Trade (PS)",
            version = MODULE_VERSION,
        }, function()
            task.spawn(launchBotTrade)
        end)
    else
        warn("[QUANTUMBLOXHUB] License module could not be loaded. Please run the loader again.")
    end
end

-- Standalone Execution Guard
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
