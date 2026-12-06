--[[
    QUANTUMBLOXHUB — My Anime Mine Module (v1.3.0)
    Fully isolated module for My Anime Mine (PlaceId: 79389059854988 / GameId: 10740316645).
    Supports both central router loading (M.init(ctx)) and standalone loadstring execution.

    Architecture & Safety:
      - Zero hookmetamethod / __namecall hooks (safe with Adonis anti-cheat).
      - Uses official game modules (GameState, MineConfig, MineInventory, MineTradeHistoryConfig).
      - Pure-Executor UI Bridge (queueUI / flushPendingUI) prevents thread-identity capability errors.
      - Separate 1s fast telemetry loop (FPS/Ping/Players) and 3s inventory/index/RecentTrades sync.
      - Fixed Auto Accept Trade using exact server events (MineTradeShowRequest / MineTradeCancelRequest / MineTradeRespond).
      - Dedicated Auto Ready toggle (safe Ready & Confirm handling for both sender and receiver accounts).
      - Multi-Batch Auto-Continue (> 8 units) for Auto Trade Index across official Zones (Z1-Z16 / All Zones).
      - Auto Trade Item: dynamic inventory scanner (Gems, Enchanted Dice, Summon Scroll, Potions, Pickaxes, etc.)
        with multi-item queue, custom amount per item (supports shorthand like 10k/max), stock validation,
        and multi-batch chaining integrated with Auto Accept, Auto Ready, and History.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"

local M = {}

function M.init(ctx)
    ctx = ctx or {}
    local STATE = ctx.STATE
    local UI = ctx.UI
    local WindUI = ctx.WindUI

    if not STATE then
        local initLifecycle = loadstring(game:HttpGet(BASE_URL .. "/core/lifecycle.lua?t=" .. tostring(os.time())))()
        STATE = initLifecycle(_G.STATE)
    end
    if not UI then
        UI = loadstring(game:HttpGet(BASE_URL .. "/core/ui.lua?t=" .. tostring(os.time())))()
    end
    if not WindUI then
        WindUI = UI.loadWindUI()
    end
    UI.attachNotify(STATE, WindUI)

    local Telemetry = ctx.Telemetry or STATE.telemetry
    if not Telemetry then
        local genvCfg = (type(getgenv) == "function" and getgenv().QBH_CONFIG) or _G.QBH_CONFIG
        if type(genvCfg) == "table" and type(genvCfg.ApiKey) == "string" and genvCfg.ApiKey ~= "" then
            local okTel, createTel = pcall(function()
                return loadstring(game:HttpGet(BASE_URL .. "/core/telemetry.lua?t=" .. tostring(os.time())))()
            end)
            if okTel and type(createTel) == "function" then
                Telemetry = createTel(STATE, "my-anime-mine")
                STATE.telemetry = Telemetry
                Telemetry.start()
            end
        end
    end

    local HUB_VERSION = ctx.version or "v1.4.0"

    -- Isolated state for My Anime Mine
    STATE.mam = STATE.mam or {}
    local mam = STATE.mam
    mam.fps = mam.fps or 60
    mam.ping = mam.ping or 0
    mam.players = mam.players or #Players:GetPlayers()

    -- Auto Trade Index & Auto Trade Item configuration (streamlined & safe defaults)
    mam.autoTradeIndex = false
    mam.autoTradeItem = false
    mam.autoAcceptTrade = mam.autoAcceptTrade == true
    mam.autoReady = (mam.autoReady == nil) and true or (mam.autoReady == true)
    mam.targetUserId = mam.targetUserId or nil
    mam.targetLabel = mam.targetLabel or "Not selected"
    mam.selectedZoneKey = mam.selectedZoneKey or "ALL"
    mam.selectedZoneLabel = mam.selectedZoneLabel or "All Zones"
    mam.keepDuplicatesOnly = (mam.keepDuplicatesOnly == nil) and true or (mam.keepDuplicatesOnly == true)
    mam.skipEquipped = (mam.skipEquipped == nil) and true or (mam.skipEquipped == true)

    -- Auto Trade Item queue & multi-select state
    mam.itemQueue = mam.itemQueue or {} -- [itemKey] = { key, display, kind, remaining, requested, maxPerTrade }
    mam.selectedItemKeys = mam.selectedItemKeys or {} -- array of keys selected in Multi-Select dropdown
    mam.configAmountTarget = mam.configAmountTarget or "ALL_SELECTED"
    mam.itemAmountInput = mam.itemAmountInput or "1"
    mam.itemStatusText = "Idle — Select items, set amounts, then enable Start Auto Trade Item."

    local function isSenderActive()
        return mam.autoTradeIndex == true or mam.autoTradeItem == true
    end

    -- Background anti-spam & rate-limit guards
    local DEFAULT_BATCH_SIZE = 8
    local DEFAULT_TRADE_DELAY = 2.5
    local DEFAULT_REQUEST_TIMEOUT = 25
    local MAX_CONSECUTIVE_FAILS = 5

    -- Pure-Executor UI Bridge: calling game ModuleScript functions lowers Luau thread identity to 2,
    -- which blocks WindUI:SetDesc() on CoreGui instances. All UI text is queued in a plain table
    -- and flushed from a pure executor thread that never invokes game ModuleScript functions.
    local pendingUI = {}
    local appliedUI = {}
    local uiTargets = {}
    local pendingDropdowns = {}
    local dropdownTargets = {}
    local pendingNotifies = {}

    local function queueUI(key, text)
        if type(text) == "string" then
            pendingUI[key] = text
        end
    end

    local function queueDropdown(key, values)
        if type(values) == "table" then
            pendingDropdowns[key] = values
        end
    end

    local function queueNotify(title, content, duration)
        table.insert(pendingNotifies, { title = title, content = content, duration = duration or 2.5 })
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
        for key, values in pairs(pendingDropdowns) do
            local dd = dropdownTargets[key]
            if dd and dd.Refresh then
                pcall(function()
                    dd:Refresh(values)
                end)
                pendingDropdowns[key] = nil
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

    -- Per-target index progress & session trade history
    mam.sentIndexByTarget = mam.sentIndexByTarget or {}
    mam.history = mam.history or {}
    mam.historyFilter = mam.historyFilter or "All"
    mam.statusText = "Idle — Select a Target Player & Zone to begin."

    -- =========================================================================
    -- Safe Game Module Pre-Loader (Sequential, Zero Concurrent Require)
    -- =========================================================================
    local cachedModules = {}
    local function getModule(name)
        if cachedModules[name] ~= nil then
            return cachedModules[name] or nil
        end
        local modulesFolder = ReplicatedStorage:FindFirstChild("Modules")
        local modScript = modulesFolder and modulesFolder:FindFirstChild(name)
        if not modScript then
            cachedModules[name] = false
            return nil
        end
        local ok, result = pcall(require, modScript)
        if ok and result then
            cachedModules[name] = result
            return result
        end
        cachedModules[name] = false
        return nil
    end

    getModule("GameState")
    getModule("MineConfig")
    getModule("MineInventory")
    getModule("MineTradeHistoryConfig")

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

    local function sendGameEvent(eventName, ...)
        local gs = getModule("GameState")
        if not gs or type(gs.SendEvent) ~= "function" then
            return false, "GameState.SendEvent is unavailable"
        end
        local ok, err = pcall(gs.SendEvent, eventName, ...)
        if not ok then
            return false, tostring(err)
        end
        return true, nil
    end

    local function getTradeMaxStacks()
        local cfg = getModule("MineConfig")
        local v = cfg and tonumber(cfg.TradeMaxStacks)
        return (v and v >= 1) and math.floor(v) or DEFAULT_BATCH_SIZE
    end

    local function isTradingReady()
        local modulesFolder = ReplicatedStorage:FindFirstChild("Modules")
        local cfgInst = modulesFolder and modulesFolder:FindFirstChild("MineConfig")
        if cfgInst and cfgInst:GetAttribute("TradingEnabled") ~= true then
            return false, "Trading is currently disabled by the server."
        end
        local mg = getMineData()
        if not mg then
            return false, "MineGame data is still loading."
        end
        if mg.TutorialDone ~= true then
            return false, "Complete the tutorial first."
        end
        local cfg = getModule("MineConfig")
        if cfg and type(cfg.TradeUnlocked) == "function" then
            local ok, unlocked = pcall(cfg.TradeUnlocked, mg)
            if ok and not unlocked then
                local okZ, zName = pcall(cfg.TradeZoneName)
                return false, "Trading is locked (reach " .. tostring(okZ and zName or "Trade Zone") .. ")."
            end
        end
        if LocalPlayer:GetAttribute("MineTradeSettling") == true then
            return false, "Previous trade is still settling on the server."
        end
        if mg.PendingTrade ~= nil and mg.PendingTrade ~= false then
            return false, "Previous trade is still settling on the server."
        end
        return true, nil
    end

    -- =========================================================================
    -- Zone Catalog Builder (From MineConfig.ZoneKeys & MineConfig.Zones)
    -- =========================================================================
    local zoneList = {}
    local zoneByLabel = {}
    local zoneByKey = {}
    local unitToZoneKey = {}
    local totalZoneCatalogUnits = 0

    local function buildZoneCatalog()
        table.clear(zoneList)
        table.clear(zoneByLabel)
        table.clear(zoneByKey)
        table.clear(unitToZoneKey)
        totalZoneCatalogUnits = 0

        local cfg = getModule("MineConfig")
        if not cfg or type(cfg.ZoneKeys) ~= "table" or type(cfg.Zones) ~= "table" then
            return
        end

        for i, zk in ipairs(cfg.ZoneKeys) do
            local z = cfg.Zones[zk] or cfg.Zones[i]
            if type(z) == "table" then
                local displayName = tostring(z.DisplayName or z.Display or z.Name or zk)
                local label = string.format("%s — %s", tostring(zk), displayName)
                local poolSet = {}
                local poolCount = 0
                if type(z.CharacterPool) == "table" then
                    for k, v in pairs(z.CharacterPool) do
                        local uName = type(v) == "table" and (v.Name or v.ItemName or v.Id or k) or tostring(v)
                        if type(uName) == "string" and uName ~= "" then
                            if not poolSet[uName] then
                                poolSet[uName] = true
                                poolCount = poolCount + 1
                                unitToZoneKey[uName] = tostring(zk)
                            end
                        end
                    end
                end
                totalZoneCatalogUnits = totalZoneCatalogUnits + poolCount
                local info = {
                    key = tostring(zk),
                    index = i,
                    displayName = displayName,
                    label = label,
                    poolSet = poolSet,
                    poolCount = poolCount,
                }
                table.insert(zoneList, info)
                zoneByLabel[label] = info
                zoneByKey[tostring(zk)] = info
            end
        end
    end

    buildZoneCatalog()

    local function getZoneDropdownValues()
        local values = { "All Zones" }
        for _, z in ipairs(zoneList) do
            table.insert(values, z.label)
        end
        table.insert(values, "Special / Other")
        return values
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
    -- Formatting & Player Lookup Helpers
    -- =========================================================================
    local RARITY_ORDER = {
        Common = 1,
        Uncommon = 2,
        Rare = 3,
        Epic = 4,
        Legendary = 5,
        Mythic = 6,
        Secret = 7,
        Exclusive = 8,
        Celestial = 9,
        Divine = 10,
    }

    local function formatPlayerTag(player)
        if not player then
            return "Unknown"
        end
        local dn = player.DisplayName
        local un = player.Name
        if dn and dn ~= "" and dn ~= un then
            return string.format("%s (@%s)", dn, un)
        end
        return "@" .. tostring(un)
    end

    local function formatPlayerOption(player)
        return string.format("%s [%d]", formatPlayerTag(player), player.UserId)
    end

    local function findPlayerByUserId(uid)
        if not uid then
            return nil
        end
        for _, p in ipairs(Players:GetPlayers()) do
            if p.UserId == uid then
                return p
            end
        end
        return nil
    end

    local function getPlayerTradeStatus(player)
        if not player or not player.Parent then
            return false, "Offline / left server"
        end
        local cfg = getModule("MineConfig")
        local attrOpen = (cfg and cfg.TradeOpenAttribute) or "MineTradeOpen"
        local attrBusy = (cfg and cfg.TradeBusyAttribute) or "MineTradeBusy"
        local attrQuiet = (cfg and cfg.TradeQuietAttribute) or "MineTradeQuiet"

        if player:GetAttribute(attrOpen) ~= true then
            return false, "Trading not unlocked"
        end
        if player:GetAttribute(attrQuiet) == true then
            return false, "Not accepting trades (Quiet)"
        end
        if player:GetAttribute(attrBusy) == true then
            return false, "Busy in another trade"
        end
        return true, "Ready"
    end

    local function getTargetBucket(userId)
        local key = tostring(userId)
        if type(mam.sentIndexByTarget[key]) ~= "table" then
            mam.sentIndexByTarget[key] = {}
        end
        return mam.sentIndexByTarget[key]
    end

    -- =========================================================================
    -- Inventory, Equipped, Index & RecentTrades Inspection
    -- =========================================================================
    local function getEquippedKeySet(mg)
        local set = {}
        if type(mg) ~= "table" then
            return set
        end
        for _, field in ipairs({ "Hotbar", "Aces" }) do
            local tbl = mg[field]
            if type(tbl) == "table" then
                for _, v in pairs(tbl) do
                    if type(v) == "string" and v ~= "" then
                        set[v] = true
                    end
                end
            end
        end
        if type(mg.Holders) == "table" then
            for _, h in pairs(mg.Holders) do
                if type(h) == "table" then
                    local k = h.Key or h.Name or h.Char or h.Unit
                    if type(k) == "string" and k ~= "" then
                        set[k] = true
                    end
                elseif type(h) == "string" and h ~= "" then
                    set[h] = true
                end
            end
        end
        return set
    end

    local function getIndexStats()
        local mg = getMineData()
        local foundCount = 0
        if mg and type(mg.Found) == "table" then
            for _, v in pairs(mg.Found) do
                if v then
                    foundCount = foundCount + 1
                end
            end
        end
        return foundCount, totalZoneCatalogUnits
    end

    local function syncSentFromRecentTrades()
        local mg = getMineData()
        if not mg then
            return
        end
        local histCfg = getModule("MineTradeHistoryConfig")
        local dataKey = (histCfg and histCfg.DataKey) or "RecentTrades"
        local receipts = mg[dataKey]
        if type(receipts) ~= "table" then
            return
        end
        local cfg = getModule("MineConfig")
        for _, r in ipairs(receipts) do
            if type(r) == "table" and r.PartnerUserId and type(r.Gave) == "table" then
                local bucket = getTargetBucket(r.PartnerUserId)
                for rawKey, cnt in pairs(r.Gave) do
                    if (tonumber(cnt) or 0) > 0 and type(rawKey) == "string" then
                        local baseName = rawKey
                        if cfg and type(cfg.CharStackName) == "function" then
                            local ok, n = pcall(cfg.CharStackName, rawKey)
                            if ok and type(n) == "string" and n ~= "" then
                                baseName = n
                            end
                        else
                            baseName = rawKey:match("^([^|]+)") or rawKey
                        end
                        bucket[baseName] = true
                    end
                end
            end
        end
    end

    -- Collect unique tradeable units for the selected Zone and Target Player
    local function collectTradeableUnits(targetUserId, zoneKeyFilter)
        local mg = getMineData()
        local inv = getModule("MineInventory")
        local cfg = getModule("MineConfig")
        if not mg or not inv or type(inv.Collect) ~= "function" then
            return {}, 0, 0
        end

        local ok, entries = pcall(inv.Collect, mg, "All")
        if not ok or type(entries) ~= "table" then
            return {}, 0, 0
        end

        zoneKeyFilter = zoneKeyFilter or mam.selectedZoneKey or "ALL"
        local equippedSet = mam.skipEquipped and getEquippedKeySet(mg) or {}
        local sentBucket = targetUserId and getTargetBucket(targetUserId) or {}

        local byUnitName = {}
        local seenOwnedAll = {}
        local seenOwnedInZone = {}
        local totalOwnedAll = 0
        local totalOwnedInZone = 0

        for _, e in ipairs(entries) do
            if type(e) == "table" and e.Kind == "Character" and type(e.Key) == "string" then
                local unitName = tostring(e.Name or e.Display or e.Key)
                local entryZoneKey = resolveEntryZoneKey(e, unitName)

                if not seenOwnedAll[unitName] then
                    seenOwnedAll[unitName] = true
                    totalOwnedAll = totalOwnedAll + 1
                end

                local matchesZone = (zoneKeyFilter == "ALL") or (entryZoneKey == zoneKeyFilter)
                if matchesZone then
                    if not seenOwnedInZone[unitName] then
                        seenOwnedInZone[unitName] = true
                        totalOwnedInZone = totalOwnedInZone + 1
                    end

                    local canStack = true
                    if cfg and type(cfg.TradeStack) == "function" then
                        local okS, resS = pcall(cfg.TradeStack, e.Key)
                        canStack = okS and (resS ~= nil and resS ~= false)
                    end

                    local totalCount = tonumber(e.Count) or 0
                    local untradeable = tonumber(e.Untradeable) or 0
                    local tradeable = math.max(0, totalCount - untradeable)
                    local minNeeded = mam.keepDuplicatesOnly and 2 or 1

                    if canStack
                        and tradeable >= minNeeded
                        and not equippedSet[e.Key]
                        and not sentBucket[unitName]
                    then
                        local existing = byUnitName[unitName]
                        local isPlain = (e.Key == unitName)
                        if not existing
                            or (isPlain and not existing.isPlain)
                            or (isPlain == existing.isPlain and tradeable > existing.tradeable)
                        then
                            byUnitName[unitName] = {
                                key = e.Key,
                                name = unitName,
                                display = tostring(e.Display or unitName),
                                rarity = tostring(e.Rarity or "Common"),
                                rarityRank = RARITY_ORDER[tostring(e.Rarity or "Common")] or 1,
                                tradeable = tradeable,
                                zone = tonumber(e.Zone) or 0,
                                zoneKey = entryZoneKey,
                                isPlain = isPlain,
                            }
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
            if a.zone ~= b.zone then
                return a.zone < b.zone
            end
            if a.rarityRank ~= b.rarityRank then
                return a.rarityRank < b.rarityRank
            end
            return a.display < b.display
        end)

        return list, totalOwnedAll, totalOwnedInZone
    end

    -- =========================================================================
    -- Tradeable Items Collector (Gems, Enchanted Dice, Summon Scroll, Potions, etc.)
    -- =========================================================================
    local ITEM_KIND_ORDER = {
        Gem = 1,
        EnchantDice = 2,
        SummonScroll = 3,
        Potion = 4,
        Enchant = 5,
        MysteryBlock = 6,
        Gear = 7,
        Pickaxe = 8,
        BaseSkin = 9,
    }

    local function formatNumber(n)
        local num = math.floor(tonumber(n) or 0)
        local s = tostring(num)
        local k
        while true do
            s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
            if k == 0 then
                break
            end
        end
        return s
    end

    local function parseAmountInput(raw, maxStock)
        local s = tostring(raw or ""):gsub("%s+", ""):gsub(",", ""):lower()
        if s == "" then
            return nil, "Please enter an amount."
        end
        if s == "max" or s == "all" or s == "full" then
            return math.max(0, math.floor(tonumber(maxStock) or 0)), nil
        end
        local mult = 1
        local lastChar = s:sub(-1)
        if lastChar == "k" then
            mult = 1e3
            s = s:sub(1, -2)
        elseif lastChar == "m" then
            mult = 1e6
            s = s:sub(1, -2)
        elseif lastChar == "b" then
            mult = 1e9
            s = s:sub(1, -2)
        end
        local num = tonumber(s)
        if not num or num <= 0 then
            return nil, "Enter a valid positive number (e.g. 10, 5000, 10k, or max)."
        end
        return math.floor(num * mult), nil
    end

    local function collectTradeableItems()
        local mg = getMineData()
        local inv = getModule("MineInventory")
        local cfg = getModule("MineConfig")
        if not mg or not inv or type(inv.Collect) ~= "function" then
            return {}, {}
        end

        local list = {}
        local byKey = {}

        local function ingestEntries(entries)
            if type(entries) ~= "table" then
                return
            end
            for _, e in ipairs(entries) do
                if type(e) == "table" and e.Kind ~= "Character" and type(e.Key) == "string" and not byKey[e.Key] then
                    local stack = cfg and type(cfg.TradeStack) == "function" and select(2, pcall(cfg.TradeStack, e.Key)) or nil
                    if stack ~= nil and stack ~= false then
                        local tradeable
                        if e.Kind == "Pickaxe" or e.Kind == "BaseSkin" then
                            tradeable = tonumber(e.Spare) or 0
                        else
                            tradeable = math.max(0, (tonumber(e.Count) or 0) - (tonumber(e.Untradeable) or 0))
                        end
                        if tradeable > 0 then
                            local maxPer = (cfg and type(cfg.TradeMaxCountFor) == "function" and select(2, pcall(cfg.TradeMaxCountFor, stack)))
                                or (cfg and tonumber(cfg.TradeMaxCount))
                                or 999
                            maxPer = math.max(1, math.floor(tonumber(maxPer) or 999))
                            local item = {
                                key = e.Key,
                                display = tostring(e.Display or e.Name or e.Key),
                                kind = tostring(e.Kind or "Item"),
                                kindOrder = ITEM_KIND_ORDER[tostring(e.Kind or "")] or 10,
                                stock = math.floor(tradeable),
                                maxPerTrade = maxPer,
                            }
                            byKey[e.Key] = item
                            table.insert(list, item)
                        end
                    end
                end
            end
        end

        local okAll, entriesAll = pcall(inv.Collect, mg, "All")
        if okAll then
            ingestEntries(entriesAll)
        end
        if type(inv.TradeSkinEntries) == "function" then
            local okSkin, entriesSkin = pcall(inv.TradeSkinEntries, mg)
            if okSkin then
                ingestEntries(entriesSkin)
            end
        end

        table.sort(list, function(a, b)
            if a.kindOrder ~= b.kindOrder then
                return a.kindOrder < b.kindOrder
            end
            return a.display < b.display
        end)

        return list, byKey
    end

    -- =========================================================================
    -- History System (Structured Session Log + Server RecentTrades Sync)
    -- =========================================================================
    local MAX_HISTORY_ENTRIES = 100
    local historySummaryPara = nil
    local historyListPara = nil
    local gameHistoryPara = nil

    local function formatUnitSummary(units)
        if type(units) ~= "table" or #units == 0 then
            return "-"
        end
        local names = {}
        for i, u in ipairs(units) do
            if i <= 5 then
                local label = tostring(u.display or u.name or u.key or "Unit")
                if (tonumber(u.count) or 1) > 1 then
                    label = label .. " x" .. formatNumber(u.count)
                end
                table.insert(names, label)
            end
        end
        if #units > 5 then
            table.insert(names, string.format("+%d more", #units - 5))
        end
        return table.concat(names, ", ")
    end

    local function updateHistoryUI()
        local totalCount = #mam.history
        local okCount, failCount, totalUnitsSent = 0, 0, 0
        for _, h in ipairs(mam.history) do
            if h.status == "Success" or h.status == "Sukses" then
                okCount = okCount + 1
                totalUnitsSent = totalUnitsSent + (tonumber(h.unitCount) or 0)
            else
                failCount = failCount + 1
            end
        end

        queueUI("historySummary", string.format(
            "Sessions: %d  •  Success: %d  •  Units Traded: %d  •  Failed/Cancelled: %d",
            totalCount, okCount, totalUnitsSent, failCount
        ))

        do
            local lines = {}
            local filter = mam.historyFilter or "All"
            for i = #mam.history, 1, -1 do
                local h = mam.history[i]
                local isOk = (h.status == "Success" or h.status == "Sukses")
                local pass = (filter == "All")
                    or (filter == "Success" and isOk)
                    or (filter == "Failed / Cancelled" and not isOk)
                    or (filter == "Current Target" and mam.targetUserId and tostring(h.targetUserId) == tostring(mam.targetUserId))
                if pass then
                    local statusBadge = isOk and "SUCCESS"
                        or (h.status == "Timeout" and "TIMEOUT")
                        or ((h.status == "Cancelled" or h.status == "Cancel") and "CANCELLED")
                        or "FAILED"
                    local who = (h.targetDisplay and h.targetDisplay ~= "" and h.targetDisplay ~= h.targetName)
                        and string.format("%s (@%s)", h.targetDisplay, tostring(h.targetName))
                        or ("@" .. tostring(h.targetName or "Unknown"))
                    local zoneStr = tostring(h.zoneLabel or "All Zones")
                    local batchTag = (type(h.batchLabel) == "string" and h.batchLabel ~= "") and (" [" .. h.batchLabel .. "]") or ""
                    local notePart = (type(h.note) == "string" and h.note ~= "" and not isOk) and ("  •  " .. h.note) or ""
                    table.insert(lines, string.format(
                        "[%s] %s%s  •  %s (ID: %s)\nZone: %s  |  Units (%d): %s%s",
                        tostring(h.time or "--:--:--"),
                        statusBadge,
                        batchTag,
                        who,
                        tostring(h.targetUserId or 0),
                        zoneStr,
                        tonumber(h.unitCount) or 0,
                        formatUnitSummary(h.units),
                        notePart
                    ))
                    if #lines >= 15 then
                        break
                    end
                end
            end
            queueUI("historyList", #lines > 0 and table.concat(lines, "\n\n") or "No Auto Trade transactions recorded in this session yet.")
        end

        do
            local mg = getMineData()
            local histCfg = getModule("MineTradeHistoryConfig")
            local dataKey = (histCfg and histCfg.DataKey) or "RecentTrades"
            local receipts = mg and mg[dataKey]
            local lines = {}
            if type(receipts) == "table" and #receipts > 0 then
                for i = #receipts, math.max(1, #receipts - 7), -1 do
                    local r = receipts[i]
                    if type(r) == "table" then
                        local ts = "--:--"
                        if type(r.At) == "number" then
                            local okT, fmt = pcall(function()
                                return DateTime.fromUnixTimestamp(math.floor(r.At)):FormatLocalTime("DD MMM HH:mm", "en-us")
                            end)
                            if okT and fmt then
                                ts = fmt
                            end
                        end
                        local gaveList = {}
                        if type(r.Gave) == "table" then
                            for k, v in pairs(r.Gave) do
                                local n = tostring(k):match("^([^|]+)") or tostring(k)
                                table.insert(gaveList, n .. " x" .. tostring(v))
                            end
                        end
                        local gotList = {}
                        if type(r.Got) == "table" then
                            for k, v in pairs(r.Got) do
                                local n = tostring(k):match("^([^|]+)") or tostring(k)
                                table.insert(gotList, n .. " x" .. tostring(v))
                            end
                        end
                        table.insert(lines, string.format(
                            "[%s] @%s (ID: %s)\nGave: %s  |  Got: %s",
                            ts,
                            tostring(r.PartnerName or "Unknown"),
                            tostring(r.PartnerUserId or 0),
                            #gaveList > 0 and table.concat(gaveList, ", ") or "-",
                            #gotList > 0 and table.concat(gotList, ", ") or "-"
                        ))
                    end
                end
            end
            queueUI("gameHistory", #lines > 0 and table.concat(lines, "\n\n") or "No trade history saved on the server yet.")
        end
    end

    local function recordTradeHistory(targetInfo, zoneLabel, units, status, note, batchLabel)
        local entry = {
            id = #mam.history + 1,
            time = os.date("%H:%M:%S"),
            targetDisplay = targetInfo and targetInfo.displayName or "Unknown",
            targetName = targetInfo and targetInfo.name or "Unknown",
            targetUserId = targetInfo and targetInfo.userId or 0,
            zoneLabel = zoneLabel or mam.selectedZoneLabel or "All Zones",
            batchLabel = batchLabel or "",
            units = units or {},
            unitCount = type(units) == "table" and #units or 0,
            status = status or "Failed",
            note = note or "",
        }
        table.insert(mam.history, entry)
        while #mam.history > MAX_HISTORY_ENTRIES do
            table.remove(mam.history, 1)
        end
        updateHistoryUI()

        -- Forward completed/important trade events to QUANTUMBLOXHUB Dashboard (debounced & non-blocking)
        if Telemetry and type(Telemetry.pushEvent) == "function" and (status == "Success" or status == "Sukses") then
            local summaryItems = formatUnitSummary(units)
            local partnerTag = "@" .. tostring(entry.targetName or "Unknown")
            local totalQty = 0
            for _, u in ipairs(entry.units) do
                totalQty = totalQty + math.max(1, tonumber(u.count) or 1)
            end
            Telemetry.pushEvent(
                "TRADE",
                string.format("[%s] %s -> %s (%s)", tostring(entry.zoneLabel), summaryItems, partnerTag, tostring(entry.batchLabel ~= "" and entry.batchLabel or "Trade")),
                {
                    itemName = summaryItems,
                    rarity = entry.zoneLabel == "Item Trade" and "ITEM" or "INDEX",
                    action = entry.batchLabel == "Received" and "BUY" or "TRADE",
                    price = 0,
                    quantity = math.max(1, totalQty),
                    counterparty = partnerTag,
                }
            )
        end
        return entry
    end

    -- =========================================================================
    -- Live Trade Session & Incoming Request Manager (Verified Game Events)
    -- =========================================================================
    local currentSession = nil
    local sessionReadyAfterAt = 0
    local sessionConfirmAfterAt = 0
    local sessionReachedSaving = false
    local lastClosedSessionId = 0
    local lastClosedReason = nil
    local editSeq = 0
    local isAddingBatchItems = false
    local lastBatchSentEditId = 0

    -- Incoming request state (MineTradeShowRequest(senderName, senderUserId, requestId))
    local pendingRequest = nil -- { requestId = number, senderUserId = number, senderName = string, receivedAt = number }
    local respondedRequestIds = {}
    local eventUnsubscribes = {}

    -- Forward declarations
    local updateStatusQueueCard
    local setTradeStatus

    local function hideTradeRequestFrame()
        pcall(function()
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            local mgui = pg and pg:FindFirstChild("MineGui")
            local frame = mgui and mgui:FindFirstChild("TradeRequestFrame")
            if frame and frame.Visible then
                frame.Visible = false
            end
        end)
    end

    local function tryAutoAcceptPendingRequest()
        if not STATE.alive() or not mam.autoAcceptTrade then
            return false
        end
        if currentSession ~= nil then
            return false
        end
        local req = pendingRequest
        if not req or type(req.requestId) ~= "number" then
            return false
        end
        if respondedRequestIds[req.requestId] then
            return false
        end
        -- Expire stale requests (> 30s)
        if os.clock() - (req.receivedAt or 0) > 30 then
            pendingRequest = nil
            return false
        end
        -- If Target Player is selected, only accept from that Target Player; otherwise accept any incoming request
        if mam.targetUserId and req.senderUserId and req.senderUserId ~= mam.targetUserId then
            return false
        end
        -- Do not accept while previous trade is still settling
        if LocalPlayer:GetAttribute("MineTradeSettling") == true then
            return false
        end

        respondedRequestIds[req.requestId] = true
        pendingRequest = nil
        local ok = sendGameEvent("MineTradeRespond", true, req.requestId)
        if ok then
            hideTradeRequestFrame()
            if not isSenderActive() and setTradeStatus then
                setTradeStatus(string.format("Accepted trade request from %s.", tostring(req.senderName or "Player")))
            end
        end
        return ok
    end

    local function bindGameEvent(eventName, handler)
        local gs = getModule("GameState")
        if not gs or type(gs.ListenToEvent) ~= "function" then
            return
        end
        local ok, ret = pcall(gs.ListenToEvent, eventName, function(...)
            if not STATE.alive() then
                return
            end
            pcall(handler, ...)
        end)
        if ok and ret ~= nil then
            table.insert(eventUnsubscribes, ret)
        end
    end

    -- Snapshot received items for History logging when running in passive receiver mode
    local lastSessionSnapshot = nil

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
            pendingRequest = nil
        else
            editSeq = math.max(editSeq, tonumber(session.LastEditId) or 0)
        end
        currentSession = session
        sessionReadyAfterAt = os.clock() + (tonumber(session.ReadyAfter) or 0)
        sessionConfirmAfterAt = os.clock() + (tonumber(session.ConfirmAfter) or 0)
        if session.Stage == "saving" or session.Stage == "countdown" then
            sessionReachedSaving = true
        end

        -- Save lightweight snapshot for passive receiver history logging
        if not isSenderActive() then
            local gotUnits = {}
            if type(session.Get) == "table" then
                for k, cnt in pairs(session.Get) do
                    if (tonumber(cnt) or 0) > 0 then
                        local name = tostring(k):match("^([^|]+)") or tostring(k)
                        table.insert(gotUnits, { key = k, name = name, display = name, count = tonumber(cnt) or 1 })
                    end
                end
            end
            lastSessionSnapshot = {
                sessionId = session.SessionId,
                partnerUserId = tonumber(session.PartnerUserId) or 0,
                partnerName = tostring(session.PartnerName or "Partner"),
                gotUnits = gotUnits,
            }
        end
    end)

    bindGameEvent("MineTradeClosed", function(reason, sessionId)
        if type(sessionId) ~= "number" then
            return
        end
        lastClosedSessionId = math.max(lastClosedSessionId, sessionId)
        lastClosedReason = reason
        local wasSaving = sessionReachedSaving
        if currentSession and currentSession.SessionId == sessionId then
            currentSession = nil
        end

        -- If passive receiver mode completed a trade, record it in History
        if not isSenderActive() and lastSessionSnapshot and lastSessionSnapshot.sessionId == sessionId then
            local snap = lastSessionSnapshot
            lastSessionSnapshot = nil
            if wasSaving and #snap.gotUnits > 0 then
                local partnerPlr = findPlayerByUserId(snap.partnerUserId)
                recordTradeHistory(
                    {
                        userId = snap.partnerUserId,
                        name = partnerPlr and partnerPlr.Name or snap.partnerName,
                        displayName = partnerPlr and partnerPlr.DisplayName or snap.partnerName,
                    },
                    "Received",
                    snap.gotUnits,
                    "Success",
                    "",
                    "Received"
                )
                if setTradeStatus then
                    setTradeStatus(string.format("Received %d unit stacks from @%s.", #snap.gotUnits, snap.partnerName))
                end
            end
        end
    end)

    -- Exact game event from MineTradeClient: MineTradeShowRequest(senderName, senderUserId, requestId)
    bindGameEvent("MineTradeShowRequest", function(senderName, senderUserId, requestId)
        if type(requestId) ~= "number" then
            return
        end
        if currentSession ~= nil then
            return
        end
        pendingRequest = {
            requestId = requestId,
            senderUserId = tonumber(senderUserId),
            senderName = tostring(senderName or "Player"),
            receivedAt = os.clock(),
        }
        if mam.autoAcceptTrade then
            task.delay(0.25, function()
                if STATE.alive() and mam.autoAcceptTrade then
                    tryAutoAcceptPendingRequest()
                end
            end)
        end
    end)

    bindGameEvent("MineTradeCancelRequest", function(requestId)
        if pendingRequest and pendingRequest.requestId == requestId then
            pendingRequest = nil
        end
    end)

    -- =========================================================================
    -- Dedicated Auto Ready Engine (Safe for Both Sender & Receiver Accounts)
    -- =========================================================================
    local autoReadyRunToken = 0
    local lastReadySentKey = nil
    local lastConfirmSentKey = nil
    local lastReadyActionAt = 0

    local function countOfferStacks(tbl)
        if type(tbl) ~= "table" then
            return 0
        end
        local n = 0
        for _, v in pairs(tbl) do
            if (tonumber(v) or 0) > 0 then
                n = n + 1
            end
        end
        return n
    end

    local function tryAutoReadyStep()
        if not STATE.alive() or not mam.autoReady then
            return
        end
        local s = currentSession
        if not s or type(s.SessionId) ~= "number" then
            return
        end
        -- Never press Ready while Auto Trade Index is still adding batch units
        if isAddingBatchItems then
            return
        end
        local now = os.clock()
        if now - lastReadyActionAt < 0.6 then
            return
        end

        local revKey = tostring(s.SessionId) .. ":" .. tostring(s.Revision or 0)

        if s.Stage == "negotiate" then
            if s.MeReady then
                return
            end
            if now < (sessionReadyAfterAt + 0.2) then
                return
            end
            -- If a sender mode is active, ensure server acknowledged our last added item
            if isSenderActive() and (tonumber(s.LastEditId) or 0) < lastBatchSentEditId then
                return
            end
            -- In passive/receiver mode, wait until partner is Ready or at least 1 stack is offered
            if not isSenderActive() then
                local hasOffers = (countOfferStacks(s.Get) > 0) or (countOfferStacks(s.Give) > 0)
                if not s.ThemReady and not hasOffers then
                    return
                end
                -- If partner hasn't clicked Ready yet, wait for partner to finish adding their batch
                if not s.ThemReady then
                    return
                end
            end

            if lastReadySentKey ~= revKey then
                lastReadySentKey = revKey
                lastReadyActionAt = now
                sendGameEvent("MineTradeReady", true, s.SessionId, s.Revision)
                if not isSenderActive() and setTradeStatus then
                    setTradeStatus("Auto Ready — Ready sent, waiting for Confirm stage...")
                end
            end
        elseif s.Stage == "confirm" then
            if s.MeConfirmed then
                return
            end
            if now < (sessionConfirmAfterAt + 0.2) then
                return
            end
            if lastConfirmSentKey ~= revKey then
                lastConfirmSentKey = revKey
                lastReadyActionAt = now
                sendGameEvent("MineTradeConfirm", s.SessionId, s.Revision)
                if not isSenderActive() and setTradeStatus then
                    setTradeStatus("Auto Ready — Trade confirmed, waiting for partner...")
                end
            end
        end
    end

    local function startAutoReadyLoop()
        autoReadyRunToken = autoReadyRunToken + 1
        local token = autoReadyRunToken

        STATE.spawn(function()
            while STATE.alive() and mam.autoReady and autoReadyRunToken == token do
                pcall(tryAutoReadyStep)
                task.wait(0.25)
            end
        end)
    end

    local function stopAutoReadyLoop()
        autoReadyRunToken = autoReadyRunToken + 1
        lastReadySentKey = nil
        lastConfirmSentKey = nil
    end

    -- =========================================================================
    -- Auto Trade Index Engine (Multi-Batch > 8 Units, Zone-Filtered, Run-Token)
    -- =========================================================================
    local autoTradeRunToken = 0
    local statusQueuePara = nil

    updateStatusQueueCard = function()
        local eligible, totalOwnedAll, totalOwnedInZone = collectTradeableUnits(mam.targetUserId, mam.selectedZoneKey)
        local zoneInfo = zoneByKey[mam.selectedZoneKey]
        local poolInfo = zoneInfo and string.format("%d/%d owned", totalOwnedInZone, zoneInfo.poolCount)
            or string.format("%d owned", totalOwnedInZone)

        local maxStacks = math.min(DEFAULT_BATCH_SIZE, getTradeMaxStacks())
        local estBatches = #eligible > 0 and math.ceil(#eligible / maxStacks) or 0

        local preview = {}
        for i = 1, math.min(5, #eligible) do
            table.insert(preview, eligible[i].display)
        end
        if #eligible > 5 then
            table.insert(preview, string.format("+%d more", #eligible - 5))
        end

        local targetLine = mam.targetUserId and tostring(mam.targetLabel) or "Not selected"
        local nextLine = #eligible > 0 and table.concat(preview, ", ")
            or (mam.targetUserId and "All eligible units in this zone are completed." or "Select a Target Player to begin.")

        queueUI("statusQueue", string.format(
            "Status: %s\nTarget: %s  •  Zone: %s\nReady to Send: %d units (%d batch%s)  •  %s (Total: %d)\nQueue: %s",
            tostring(mam.statusText),
            targetLine,
            tostring(mam.selectedZoneLabel),
            #eligible,
            estBatches,
            estBatches == 1 and "" or "es",
            poolInfo,
            totalOwnedAll,
            nextLine
        ))
    end

    setTradeStatus = function(msg)
        mam.statusText = tostring(msg or "Idle")
        updateStatusQueueCard()
    end

    local function stopAutoTrade(reason)
        autoTradeRunToken = autoTradeRunToken + 1
        mam.autoTradeIndex = false
        isAddingBatchItems = false
        if reason then
            setTradeStatus("Stopped — " .. tostring(reason))
        end
    end

    local function waitForSettleBetweenBatches(targetPlayer, isActiveFn, maxWaitSec)
        local cfg = getModule("MineConfig")
        local attrBusy = (cfg and cfg.TradeBusyAttribute) or "MineTradeBusy"
        local deadline = os.clock() + (maxWaitSec or 10)
        while STATE.alive() and isActiveFn() do
            if not targetPlayer or not targetPlayer.Parent then
                return false
            end
            local mg = getMineData()
            local selfSettling = LocalPlayer:GetAttribute("MineTradeSettling") == true
            local selfBusy = LocalPlayer:GetAttribute(attrBusy) == true
            local targetBusy = targetPlayer:GetAttribute(attrBusy) == true
            local pendingFlag = mg and (mg.PendingTrade ~= nil and mg.PendingTrade ~= false)
            if not currentSession and not selfSettling and not selfBusy and not targetBusy and not pendingFlag then
                return true
            end
            if os.clock() >= deadline then
                return true
            end
            task.wait(0.3)
        end
        return false
    end

    local function executeOneTradeBatch(targetPlayer, zoneLabel, batch, batchNum, totalBatches, token)
        local targetInfo = {
            userId = targetPlayer.UserId,
            name = targetPlayer.Name,
            displayName = targetPlayer.DisplayName,
        }
        local batchLabel = string.format("Batch %d/%d", batchNum, math.max(batchNum, totalBatches))

        local function isStillValid()
            return STATE.alive() and mam.autoTradeIndex and autoTradeRunToken == token and targetPlayer.Parent ~= nil
        end

        -- 1. Send MineTradeRequest if not already in a trade session with the target
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            local okPlayer, playerReason = getPlayerTradeStatus(targetPlayer)
            if not okPlayer then
                setTradeStatus(string.format("[%s] Waiting for target: %s", batchLabel, tostring(playerReason)))
                return "wait", playerReason
            end

            setTradeStatus(string.format("[%s] Sending trade request to %s (%d units)...", batchLabel, formatPlayerTag(targetPlayer), #batch))
            local sentOk, sendErr = sendGameEvent("MineTradeRequest", targetPlayer.UserId)
            if not sentOk then
                recordTradeHistory(targetInfo, zoneLabel, batch, "Failed", tostring(sendErr), batchLabel)
                return "failed", tostring(sendErr)
            end

            local deadline = os.clock() + DEFAULT_REQUEST_TIMEOUT
            while isStillValid() and os.clock() < deadline do
                if currentSession and currentSession.PartnerUserId == targetPlayer.UserId then
                    break
                end
                task.wait(0.25)
            end

            if not isStillValid() then
                return "stopped", "Stopped by user / target left"
            end

            if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
                recordTradeHistory(targetInfo, zoneLabel, batch, "Timeout", "Target did not respond (" .. DEFAULT_REQUEST_TIMEOUT .. "s)", batchLabel)
                setTradeStatus(string.format("[%s] Timeout — target did not accept the request.", batchLabel))
                return "timeout", "Request timeout"
            end
        end

        local activeSessionId = currentSession.SessionId
        sessionReachedSaving = false
        lastClosedReason = nil
        lastReadySentKey = nil
        lastConfirmSentKey = nil

        -- 2. Negotiate stage: add batch units (1x per unique unit) while holding Auto Ready guard
        isAddingBatchItems = true
        setTradeStatus(string.format("[%s] Adding %d units to trade window...", batchLabel, #batch))
        local lastSentEditId = editSeq

        for idx, unit in ipairs(batch) do
            if not isStillValid() or not currentSession or currentSession.SessionId ~= activeSessionId then
                isAddingBatchItems = false
                recordTradeHistory(targetInfo, zoneLabel, batch, "Cancelled", "Session closed while adding units", batchLabel)
                return "cancelled", "Session closed"
            end
            if currentSession.Stage ~= "negotiate" then
                break
            end
            editSeq = editSeq + 1
            lastSentEditId = editSeq
            lastBatchSentEditId = editSeq
            sendGameEvent("MineTradeSetItem", unit.key, 1, activeSessionId, editSeq)
            setTradeStatus(string.format("[%s] Adding unit %d/%d: %s", batchLabel, idx, #batch, unit.display))
            task.wait(0.2)
        end

        -- Wait for server LastEditId acknowledgment and ReadyAfter timer
        local ackDeadline = os.clock() + 10
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId and currentSession.Stage == "negotiate" do
            local acked = (tonumber(currentSession.LastEditId) or 0) >= lastSentEditId
            local reviewDone = os.clock() >= (sessionReadyAfterAt + 0.15)
            if acked and reviewDone then
                break
            end
            if os.clock() > ackDeadline then
                break
            end
            task.wait(0.15)
        end

        isAddingBatchItems = false

        if not isStillValid() then
            return "stopped", "Stopped by user"
        end
        if not currentSession or currentSession.SessionId ~= activeSessionId then
            recordTradeHistory(targetInfo, zoneLabel, batch, "Cancelled", "Cancelled before Ready", batchLabel)
            return "cancelled", "Cancelled before Ready"
        end

        -- 3. Ready & Confirm stages (respects Auto Ready toggle)
        local sessionDeadline = os.clock() + 90
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId do
            local stage = currentSession.Stage
            if stage == "negotiate" then
                if mam.autoReady then
                    tryAutoReadyStep()
                    setTradeStatus(string.format("[%s] Negotiate — Ready sent, waiting for partner...", batchLabel))
                else
                    setTradeStatus(string.format("[%s] Units loaded — Click Ready (or enable Auto Ready)...", batchLabel))
                end
            elseif stage == "confirm" then
                if mam.autoReady then
                    tryAutoReadyStep()
                    setTradeStatus(currentSession.MeConfirmed
                        and string.format("[%s] Confirmed — waiting for partner...", batchLabel)
                        or string.format("[%s] Confirm — waiting for review timer...", batchLabel))
                else
                    setTradeStatus(string.format("[%s] Confirm stage — Click Confirm (or enable Auto Ready)...", batchLabel))
                end
            elseif stage == "countdown" then
                sessionReachedSaving = true
                setTradeStatus(string.format("[%s] Countdown — finalizing trade...", batchLabel))
            elseif stage == "saving" then
                sessionReachedSaving = true
                setTradeStatus(string.format("[%s] Saving — server is saving the trade...", batchLabel))
            end

            if os.clock() > sessionDeadline then
                sendGameEvent("MineTradeCancel", activeSessionId)
                recordTradeHistory(targetInfo, zoneLabel, batch, "Timeout", "Partner took too long in trade window", batchLabel)
                return "timeout", "Trade session timeout"
            end
            task.wait(0.25)
        end

        -- 4. Evaluate session outcome
        task.wait(0.5)
        local succeeded = sessionReachedSaving
        if not succeeded and type(lastClosedReason) == "string" then
            local low = string.lower(lastClosedReason)
            if low:find("complete", 1, true) or low:find("success", 1, true) or low:find("done", 1, true) then
                succeeded = true
            end
        end

        if succeeded then
            local bucket = getTargetBucket(targetPlayer.UserId)
            for _, u in ipairs(batch) do
                bucket[u.name] = true
            end
            syncSentFromRecentTrades()
            recordTradeHistory(targetInfo, zoneLabel, batch, "Success", "", batchLabel)
            setTradeStatus(string.format("[%s] Traded %d units (%s) to %s!", batchLabel, #batch, zoneLabel, formatPlayerTag(targetPlayer)))
            return "success", nil
        else
            local reasonText = (type(lastClosedReason) == "string" and lastClosedReason ~= "") and lastClosedReason or "Cancelled"
            recordTradeHistory(targetInfo, zoneLabel, batch, "Cancelled", reasonText, batchLabel)
            setTradeStatus(string.format("[%s] Trade cancelled: %s", batchLabel, reasonText))
            return "cancelled", reasonText
        end
    end

    local autoTradeToggle
    local function startAutoTradeLoop()
        autoTradeRunToken = autoTradeRunToken + 1
        local token = autoTradeRunToken

        STATE.spawn(function()
            local consecutiveFails = 0
            local completedBatches = 0
            local totalUnitsTradedInRun = 0
            syncSentFromRecentTrades()

            while STATE.alive() and mam.autoTradeIndex and autoTradeRunToken == token do
                local ready, readyErr = isTradingReady()
                if not ready then
                    setTradeStatus("Paused — " .. tostring(readyErr))
                    task.wait(2.0)
                elseif not mam.targetUserId then
                    setTradeStatus("Waiting — Select a Target Player first.")
                    task.wait(1.5)
                else
                    local targetPlayer = findPlayerByUserId(mam.targetUserId)
                    if not targetPlayer then
                        setTradeStatus("Target left the server. Auto Trade stopped.")
                        STATE.notify("Auto Trade Index", "Target player left the server.", 3)
                        stopAutoTrade("Target left server")
                        if autoTradeToggle and autoTradeToggle.Set then
                            pcall(function() autoTradeToggle:Set(false) end)
                        end
                        break
                    end

                    local activeZoneKey = mam.selectedZoneKey
                    local activeZoneLabel = mam.selectedZoneLabel
                    local eligible = collectTradeableUnits(targetPlayer.UserId, activeZoneKey)
                    updateStatusQueueCard()

                    if #eligible == 0 then
                        local summaryMsg = completedBatches > 0
                            and string.format("Completed! Sent %d units across %d batch%s in %s.",
                                totalUnitsTradedInRun, completedBatches, completedBatches == 1 and "" or "es", tostring(activeZoneLabel))
                            or ("Completed! No eligible units left in " .. tostring(activeZoneLabel))
                        setTradeStatus(summaryMsg)
                        STATE.notify("Auto Trade Index", summaryMsg, 4)
                        stopAutoTrade("Zone queue completed")
                        if autoTradeToggle and autoTradeToggle.Set then
                            pcall(function() autoTradeToggle:Set(false) end)
                        end
                        break
                    end

                    local maxStacks = math.min(DEFAULT_BATCH_SIZE, getTradeMaxStacks())
                    local remainingBatches = math.ceil(#eligible / maxStacks)
                    local currentBatchNum = completedBatches + 1
                    local totalPlannedBatches = completedBatches + remainingBatches

                    local batch = {}
                    for i = 1, math.min(maxStacks, #eligible) do
                        table.insert(batch, eligible[i])
                    end

                    local outcome = executeOneTradeBatch(targetPlayer, activeZoneLabel, batch, currentBatchNum, totalPlannedBatches, token)
                    updateStatusQueueCard()

                    if outcome == "success" then
                        consecutiveFails = 0
                        completedBatches = completedBatches + 1
                        totalUnitsTradedInRun = totalUnitsTradedInRun + #batch

                        -- Check if more units remain in this Zone (> 8 unit multi-batch continuation)
                        local remaining = collectTradeableUnits(targetPlayer.UserId, activeZoneKey)
                        if #remaining > 0 and STATE.alive() and mam.autoTradeIndex and autoTradeRunToken == token then
                            setTradeStatus(string.format(
                                "Batch %d done (%d units left in %s) — Preparing next batch...",
                                completedBatches, #remaining, tostring(activeZoneLabel)
                            ))
                            waitForSettleBetweenBatches(targetPlayer, function()
                                return mam.autoTradeIndex and autoTradeRunToken == token
                            end, 10)
                            task.wait(DEFAULT_TRADE_DELAY)
                        end
                    elseif outcome == "stopped" then
                        break
                    elseif outcome == "wait" then
                        task.wait(2.0)
                    else
                        consecutiveFails = consecutiveFails + 1
                        if consecutiveFails >= MAX_CONSECUTIVE_FAILS then
                            local stopMsg = string.format("Stopped after %d consecutive failed/cancelled attempts.", consecutiveFails)
                            STATE.notify("Auto Trade Index", stopMsg, 4)
                            stopAutoTrade(stopMsg)
                            if autoTradeToggle and autoTradeToggle.Set then
                                pcall(function() autoTradeToggle:Set(false) end)
                            end
                            break
                        end
                        local backoff = math.min(12, DEFAULT_TRADE_DELAY + consecutiveFails * 1.5)
                        setTradeStatus(string.format("Cooling down %.1fs before retry (%d/%d)...", backoff, consecutiveFails, MAX_CONSECUTIVE_FAILS))
                        task.wait(backoff)
                    end
                end
            end
        end)
    end

    -- =========================================================================
    -- Auto Trade Item Engine (Multi-Item, Custom Amounts, Multi-Batch Chaining)
    -- =========================================================================
    local autoTradeItemRunToken = 0
    local autoTradeItemToggle = nil
    local itemStatusQueuePara = nil

    local function getOrderedItemQueue()
        local list = {}
        for _, q in pairs(mam.itemQueue) do
            if type(q) == "table" and (tonumber(q.remaining) or 0) > 0 then
                table.insert(list, q)
            end
        end
        table.sort(list, function(a, b)
            local oa = ITEM_KIND_ORDER[tostring(a.kind or "")] or 10
            local ob = ITEM_KIND_ORDER[tostring(b.kind or "")] or 10
            if oa ~= ob then
                return oa < ob
            end
            return tostring(a.display or a.key) < tostring(b.display or b.key)
        end)
        return list
    end

    local function updateItemQueueCard()
        local _, liveByKey = collectTradeableItems()
        local ordered = getOrderedItemQueue()
        local maxStacks = math.min(DEFAULT_BATCH_SIZE, getTradeMaxStacks())

        -- Estimate batches needed (accounting for both 8-stack limit and per-item maxPerTrade)
        local estBatches = 0
        if #ordered > 0 then
            local maxItemBatches = 1
            for _, q in ipairs(ordered) do
                local live = liveByKey[q.key]
                local liveStock = live and live.stock or 0
                local maxPer = (live and live.maxPerTrade) or q.maxPerTrade or 999
                local effRem = math.min(q.remaining, liveStock)
                if effRem > 0 then
                    maxItemBatches = math.max(maxItemBatches, math.ceil(effRem / maxPer))
                end
            end
            estBatches = math.max(maxItemBatches, math.ceil(#ordered / maxStacks))
        end

        local targetLine = mam.targetUserId and tostring(mam.targetLabel) or "Not selected"
        local lines = {}
        for i, q in ipairs(ordered) do
            if i <= 8 then
                local live = liveByKey[q.key]
                local stockVal = live and live.stock or 0
                local warnStr = stockVal < q.remaining and " (low stock)" or ""
                table.insert(lines, string.format(
                    "• %s: %s / %s stock%s",
                    tostring(q.display or q.key),
                    formatNumber(q.remaining),
                    formatNumber(stockVal),
                    warnStr
                ))
            end
        end
        if #ordered > 8 then
            table.insert(lines, string.format("• ... +%d more items", #ordered - 8))
        end

        local queueBody = #lines > 0 and table.concat(lines, "\n") or "• No items selected — pick one or more items in Select Items above."

        queueUI("itemStatusQueue", string.format(
            "Status: %s\nTarget: %s  •  Selected: %d item%s (%d batch%s)\n%s",
            tostring(mam.itemStatusText),
            targetLine,
            #ordered,
            #ordered == 1 and "" or "s",
            estBatches,
            estBatches == 1 and "" or "es",
            queueBody
        ))
    end

    local function setItemTradeStatus(msg)
        mam.itemStatusText = tostring(msg or "Idle")
        updateItemQueueCard()
    end

    local function stopAutoTradeItem(reason)
        autoTradeItemRunToken = autoTradeItemRunToken + 1
        mam.autoTradeItem = false
        isAddingBatchItems = false
        if reason then
            setItemTradeStatus("Stopped — " .. tostring(reason))
        end
    end

    local function buildNextItemBatch()
        local _, liveByKey = collectTradeableItems()
        local ordered = getOrderedItemQueue()
        local maxStacks = math.min(DEFAULT_BATCH_SIZE, getTradeMaxStacks())
        local batch = {}

        for _, q in ipairs(ordered) do
            if #batch >= maxStacks then
                break
            end
            local live = liveByKey[q.key]
            local liveStock = live and live.stock or 0
            local maxPer = (live and live.maxPerTrade) or q.maxPerTrade or 999
            local sendAmt = math.min(math.floor(q.remaining), liveStock, maxPer)
            if sendAmt > 0 then
                table.insert(batch, {
                    key = q.key,
                    name = q.display,
                    display = q.display,
                    kind = q.kind,
                    count = sendAmt,
                })
            end
        end

        return batch
    end

    local function executeOneItemBatch(targetPlayer, batch, batchNum, token)
        local targetInfo = {
            userId = targetPlayer.UserId,
            name = targetPlayer.Name,
            displayName = targetPlayer.DisplayName,
        }
        local batchLabel = string.format("Item Batch #%d", batchNum)

        local function isStillValid()
            return STATE.alive() and mam.autoTradeItem and autoTradeItemRunToken == token and targetPlayer.Parent ~= nil
        end

        -- 1. Send MineTradeRequest if not already in a trade session with target
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            local okPlayer, playerReason = getPlayerTradeStatus(targetPlayer)
            if not okPlayer then
                setItemTradeStatus(string.format("[%s] Waiting for target: %s", batchLabel, tostring(playerReason)))
                return "wait", playerReason
            end

            setItemTradeStatus(string.format("[%s] Sending trade request to %s (%d item stacks)...", batchLabel, formatPlayerTag(targetPlayer), #batch))
            local sentOk, sendErr = sendGameEvent("MineTradeRequest", targetPlayer.UserId)
            if not sentOk then
                recordTradeHistory(targetInfo, "Item Trade", batch, "Failed", tostring(sendErr), batchLabel)
                return "failed", tostring(sendErr)
            end

            local deadline = os.clock() + DEFAULT_REQUEST_TIMEOUT
            while isStillValid() and os.clock() < deadline do
                if currentSession and currentSession.PartnerUserId == targetPlayer.UserId then
                    break
                end
                task.wait(0.25)
            end

            if not isStillValid() then
                return "stopped", "Stopped by user / target left"
            end

            if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
                recordTradeHistory(targetInfo, "Item Trade", batch, "Timeout", "Target did not respond (" .. DEFAULT_REQUEST_TIMEOUT .. "s)", batchLabel)
                setItemTradeStatus(string.format("[%s] Timeout — target did not accept the request.", batchLabel))
                return "timeout", "Request timeout"
            end
        end

        local activeSessionId = currentSession.SessionId
        sessionReachedSaving = false
        lastClosedReason = nil
        lastReadySentKey = nil
        lastConfirmSentKey = nil

        -- 2. Negotiate stage: add each item with its exact requested amount
        isAddingBatchItems = true
        setItemTradeStatus(string.format("[%s] Adding %d item stacks to trade window...", batchLabel, #batch))
        local lastSentEditId = editSeq

        for idx, item in ipairs(batch) do
            if not isStillValid() or not currentSession or currentSession.SessionId ~= activeSessionId then
                isAddingBatchItems = false
                recordTradeHistory(targetInfo, "Item Trade", batch, "Cancelled", "Session closed while adding items", batchLabel)
                return "cancelled", "Session closed"
            end
            if currentSession.Stage ~= "negotiate" then
                break
            end
            editSeq = editSeq + 1
            lastSentEditId = editSeq
            lastBatchSentEditId = editSeq
            sendGameEvent("MineTradeSetItem", item.key, item.count, activeSessionId, editSeq)
            setItemTradeStatus(string.format("[%s] Adding %d/%d: %s x%s", batchLabel, idx, #batch, item.display, formatNumber(item.count)))
            task.wait(0.22)
        end

        -- Wait for server LastEditId acknowledgment & ReadyAfter timer
        local ackDeadline = os.clock() + 10
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId and currentSession.Stage == "negotiate" do
            local acked = (tonumber(currentSession.LastEditId) or 0) >= lastSentEditId
            local reviewDone = os.clock() >= (sessionReadyAfterAt + 0.15)
            if acked and reviewDone then
                break
            end
            if os.clock() > ackDeadline then
                break
            end
            task.wait(0.15)
        end

        isAddingBatchItems = false

        if not isStillValid() then
            return "stopped", "Stopped by user"
        end
        if not currentSession or currentSession.SessionId ~= activeSessionId then
            recordTradeHistory(targetInfo, "Item Trade", batch, "Cancelled", "Cancelled before Ready", batchLabel)
            return "cancelled", "Cancelled before Ready"
        end

        -- 3. Ready & Confirm stages (respects Auto Ready toggle)
        local sessionDeadline = os.clock() + 90
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId do
            local stage = currentSession.Stage
            if stage == "negotiate" then
                if mam.autoReady then
                    tryAutoReadyStep()
                    setItemTradeStatus(string.format("[%s] Negotiate — Ready sent, waiting for partner...", batchLabel))
                else
                    setItemTradeStatus(string.format("[%s] Items loaded — Click Ready (or enable Auto Ready)...", batchLabel))
                end
            elseif stage == "confirm" then
                if mam.autoReady then
                    tryAutoReadyStep()
                    setItemTradeStatus(currentSession.MeConfirmed
                        and string.format("[%s] Confirmed — waiting for partner...", batchLabel)
                        or string.format("[%s] Confirm — waiting for review timer...", batchLabel))
                else
                    setItemTradeStatus(string.format("[%s] Confirm stage — Click Confirm (or enable Auto Ready)...", batchLabel))
                end
            elseif stage == "countdown" then
                sessionReachedSaving = true
                setItemTradeStatus(string.format("[%s] Countdown — finalizing item trade...", batchLabel))
            elseif stage == "saving" then
                sessionReachedSaving = true
                setItemTradeStatus(string.format("[%s] Saving — server is saving the trade...", batchLabel))
            end

            if os.clock() > sessionDeadline then
                sendGameEvent("MineTradeCancel", activeSessionId)
                recordTradeHistory(targetInfo, "Item Trade", batch, "Timeout", "Partner took too long in trade window", batchLabel)
                return "timeout", "Trade session timeout"
            end
            task.wait(0.25)
        end

        -- 4. Evaluate session outcome & deduct remaining amounts on success
        task.wait(0.5)
        local succeeded = sessionReachedSaving
        if not succeeded and type(lastClosedReason) == "string" then
            local low = string.lower(lastClosedReason)
            if low:find("complete", 1, true) or low:find("success", 1, true) or low:find("done", 1, true) then
                succeeded = true
            end
        end

        if succeeded then
            for _, item in ipairs(batch) do
                local q = mam.itemQueue[item.key]
                if q then
                    q.remaining = math.max(0, (tonumber(q.remaining) or 0) - item.count)
                    if q.remaining <= 0 then
                        mam.itemQueue[item.key] = nil
                    end
                end
            end
            recordTradeHistory(targetInfo, "Item Trade", batch, "Success", "", batchLabel)
            setItemTradeStatus(string.format("[%s] Sent %d item stacks to %s!", batchLabel, #batch, formatPlayerTag(targetPlayer)))
            return "success", nil
        else
            local reasonText = (type(lastClosedReason) == "string" and lastClosedReason ~= "") and lastClosedReason or "Cancelled"
            recordTradeHistory(targetInfo, "Item Trade", batch, "Cancelled", reasonText, batchLabel)
            setItemTradeStatus(string.format("[%s] Trade cancelled: %s", batchLabel, reasonText))
            return "cancelled", reasonText
        end
    end

    local function startAutoTradeItemLoop()
        autoTradeItemRunToken = autoTradeItemRunToken + 1
        local token = autoTradeItemRunToken

        STATE.spawn(function()
            local consecutiveFails = 0
            local completedBatches = 0

            while STATE.alive() and mam.autoTradeItem and autoTradeItemRunToken == token do
                local ready, readyErr = isTradingReady()
                if not ready then
                    setItemTradeStatus("Paused — " .. tostring(readyErr))
                    task.wait(2.0)
                elseif not mam.targetUserId then
                    setItemTradeStatus("Waiting — Select a Target Player first.")
                    task.wait(1.5)
                else
                    local targetPlayer = findPlayerByUserId(mam.targetUserId)
                    if not targetPlayer then
                        setItemTradeStatus("Target left the server. Auto Trade Item stopped.")
                        STATE.notify("Auto Trade Item", "Target player left the server.", 3)
                        stopAutoTradeItem("Target left server")
                        if autoTradeItemToggle and autoTradeItemToggle.Set then
                            pcall(function() autoTradeItemToggle:Set(false) end)
                        end
                        break
                    end

                    local batch = buildNextItemBatch()
                    updateItemQueueCard()

                    if #batch == 0 then
                        local orderedLeft = getOrderedItemQueue()
                        local doneMsg
                        if #orderedLeft == 0 then
                            doneMsg = completedBatches > 0
                                and string.format("Completed! All queued items sent across %d batch%s.", completedBatches, completedBatches == 1 and "" or "es")
                                or "Completed! Item queue is empty."
                        else
                            doneMsg = "Stopped — Remaining queued items have 0 available stock in inventory."
                        end
                        setItemTradeStatus(doneMsg)
                        STATE.notify("Auto Trade Item", doneMsg, 4)
                        stopAutoTradeItem("Item queue finished")
                        if autoTradeItemToggle and autoTradeItemToggle.Set then
                            pcall(function() autoTradeItemToggle:Set(false) end)
                        end
                        break
                    end

                    local outcome = executeOneItemBatch(targetPlayer, batch, completedBatches + 1, token)
                    updateItemQueueCard()

                    if outcome == "success" then
                        consecutiveFails = 0
                        completedBatches = completedBatches + 1
                        local nextBatch = buildNextItemBatch()
                        if #nextBatch > 0 and STATE.alive() and mam.autoTradeItem and autoTradeItemRunToken == token then
                            setItemTradeStatus(string.format("Item Batch #%d done — Preparing next batch...", completedBatches))
                            waitForSettleBetweenBatches(targetPlayer, function()
                                return mam.autoTradeItem and autoTradeItemRunToken == token
                            end, 10)
                            task.wait(DEFAULT_TRADE_DELAY)
                        end
                    elseif outcome == "stopped" then
                        break
                    elseif outcome == "wait" then
                        task.wait(2.0)
                    else
                        consecutiveFails = consecutiveFails + 1
                        if consecutiveFails >= MAX_CONSECUTIVE_FAILS then
                            local stopMsg = string.format("Stopped after %d consecutive failed/cancelled attempts.", consecutiveFails)
                            STATE.notify("Auto Trade Item", stopMsg, 4)
                            stopAutoTradeItem(stopMsg)
                            if autoTradeItemToggle and autoTradeItemToggle.Set then
                                pcall(function() autoTradeItemToggle:Set(false) end)
                            end
                            break
                        end
                        local backoff = math.min(12, DEFAULT_TRADE_DELAY + consecutiveFails * 1.5)
                        setItemTradeStatus(string.format("Cooling down %.1fs before retry (%d/%d)...", backoff, consecutiveFails, MAX_CONSECUTIVE_FAILS))
                        task.wait(backoff)
                    end
                end
            end
        end)
    end

    -- =========================================================================
    -- WindUI Window & Tabs (Modern QuantumBlue Layout — Unified Auto Trade)
    -- =========================================================================
    local Window = UI.createWindow(STATE, WindUI, {
        title = "QUANTUMBLOXHUB",
        author = "My Anime Mine",
        version = HUB_VERSION,
        size = UDim2.fromOffset(650, 520),
    })

    -- TAB 1: DASHBOARD (Clean, Compact Live Overview)
    local TabDashboard = Window:Tab({ Title = "Dashboard", Icon = "layout-dashboard" })
    TabDashboard:Section({ Title = "Overview", Icon = "activity" })

    local statCards = {
        accountPerf = TabDashboard:Paragraph({ Title = "Account & Performance", Desc = "Loading...", Image = "user", ImageSize = 20 }),
        inventory = TabDashboard:Paragraph({ Title = "Inventory & Index", Desc = "Syncing...", Image = "book-open", ImageSize = 20 }),
        tradeState = TabDashboard:Paragraph({ Title = "Active Trade Status", Desc = "[IDLE] Ready", Image = "arrow-left-right", ImageSize = 20 }),
    }

    local function setCardDesc(key, text)
        queueUI(key, text)
    end

    for k, card in pairs(statCards) do
        uiTargets[k] = card
    end

    -- TAB 2: AUTO TRADE (Unified Hub: Shared Setup + Index Trade + Item Trade)
    local TabTrade = Window:Tab({ Title = "Auto Trade", Icon = "arrow-left-right" })
    TabTrade:Section({ Title = "Trade Setup & Automation", Icon = "users" })

    local playerOptionMap = {}
    local function buildPlayerDropdownValues()
        playerOptionMap = {}
        local values = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then
                local opt = formatPlayerOption(p)
                playerOptionMap[opt] = p.UserId
                table.insert(values, opt)
            end
        end
        table.sort(values)
        if #values == 0 then
            table.insert(values, "No other players in server")
        end
        return values
    end

    local targetDropdown = TabTrade:Dropdown({
        Title = "Target Player",
        Desc = "Shared recipient for both Auto Trade Index and Auto Trade Item.",
        Values = buildPlayerDropdownValues(),
        Value = nil,
        Callback = function(selected)
            local uid = playerOptionMap[selected]
            if uid then
                mam.targetUserId = uid
                mam.targetLabel = selected
                task.spawn(function()
                    syncSentFromRecentTrades()
                    mam.statusText = "Target ready: " .. selected
                    updateStatusQueueCard()
                    updateItemQueueCard()
                    updateHistoryUI()
                end)
            else
                mam.targetUserId = nil
                mam.targetLabel = "Not selected"
                task.spawn(function()
                    updateStatusQueueCard()
                    updateItemQueueCard()
                end)
            end
        end,
    })
    dropdownTargets.targetDropdown = targetDropdown

    TabTrade:Toggle({
        Title = "Auto Accept Trade",
        Desc = "Accept incoming trade requests automatically (Target Player, or any player if none selected).",
        Value = mam.autoAcceptTrade,
        Callback = function(v)
            mam.autoAcceptTrade = v == true
            if mam.autoAcceptTrade then
                task.spawn(tryAutoAcceptPendingRequest)
            end
        end,
    })

    TabTrade:Toggle({
        Title = "Auto Ready",
        Desc = "Press Ready & Confirm automatically once batch items are loaded and review timers finish.",
        Value = mam.autoReady,
        Callback = function(v)
            mam.autoReady = v == true
            if mam.autoReady then
                startAutoReadyLoop()
            else
                stopAutoReadyLoop()
            end
        end,
    })

    local itemOptionMap = {}
    local function buildItemDropdownValues()
        itemOptionMap = {}
        local items = collectTradeableItems()
        local values = {}
        for _, item in ipairs(items) do
            local label = string.format("%s (Stock: %s)", item.display, formatNumber(item.stock))
            itemOptionMap[label] = item.key
            table.insert(values, label)
        end
        if #values == 0 then
            table.insert(values, "No tradeable items in inventory")
        end
        return values
    end

    local configAmountOptionMap = {}
    local function syncConfigAmountDropdown()
        configAmountOptionMap = { ["All Selected Items"] = "ALL_SELECTED" }
        local values = { "All Selected Items" }
        local ordered = getOrderedItemQueue()
        for _, q in ipairs(ordered) do
            local label = string.format("%s (Set: %s)", tostring(q.display or q.key), formatNumber(q.remaining))
            configAmountOptionMap[label] = q.key
            table.insert(values, label)
        end
        queueDropdown("configAmount", values)
    end

    local function refreshPlayerList()
        queueDropdown("targetDropdown", buildPlayerDropdownValues())
        task.spawn(function()
            updateStatusQueueCard()
            updateItemQueueCard()
        end)
    end

    TabTrade:Button({
        Title = "Refresh Players & Inventory",
        Desc = "Sync active server players, unit queues, and live tradeable item stocks.",
        Icon = "refresh-cw",
        Callback = function()
            task.spawn(function()
                syncSentFromRecentTrades()
                queueDropdown("targetDropdown", buildPlayerDropdownValues())
                queueDropdown("itemDropdown", buildItemDropdownValues())
                syncConfigAmountDropdown()
                updateStatusQueueCard()
                updateItemQueueCard()
                queueNotify("Auto Trade", "Players and inventory stocks refreshed.", 2)
            end)
        end,
    })

    -- SECTION 2: AUTO TRADE INDEX (Units by Zone)
    TabTrade:Section({ Title = "Auto Trade Index — Units by Zone", Icon = "book-open" })

    TabTrade:Dropdown({
        Title = "Select Zone",
        Desc = "Trade unique units from the selected Zone (auto-chains multi-batch if > 8 units).",
        Values = getZoneDropdownValues(),
        Value = mam.selectedZoneLabel,
        Callback = function(selected)
            if selected == "All Zones" then
                mam.selectedZoneKey = "ALL"
                mam.selectedZoneLabel = "All Zones"
            elseif selected == "Special / Other" then
                mam.selectedZoneKey = "OTHER"
                mam.selectedZoneLabel = "Special / Other"
            else
                local info = zoneByLabel[selected]
                if info then
                    mam.selectedZoneKey = info.key
                    mam.selectedZoneLabel = info.label
                else
                    mam.selectedZoneKey = "ALL"
                    mam.selectedZoneLabel = "All Zones"
                end
            end
            task.spawn(updateStatusQueueCard)
        end,
    })

    autoTradeToggle = TabTrade:Toggle({
        Title = "Start Auto Trade Index",
        Desc = "Send unique units in safe 8-slot batches until the selected Zone completes.",
        Value = false,
        Callback = function(enabled)
            mam.autoTradeIndex = enabled == true
            if mam.autoTradeIndex then
                if not mam.targetUserId then
                    mam.autoTradeIndex = false
                    queueNotify("Auto Trade Index", "Please select a Target Player first!", 3)
                    task.spawn(function() setTradeStatus("Cannot start — no Target Player selected.") end)
                    if autoTradeToggle and autoTradeToggle.Set then
                        pcall(function() autoTradeToggle:Set(false) end)
                    end
                    return
                end
                if mam.autoTradeItem then
                    stopAutoTradeItem("Switched to Auto Trade Index")
                    if autoTradeItemToggle and autoTradeItemToggle.Set then
                        pcall(function() autoTradeItemToggle:Set(false) end)
                    end
                end
                task.spawn(function() setTradeStatus("Starting Auto Trade Index (" .. tostring(mam.selectedZoneLabel) .. ")...") end)
                startAutoTradeLoop()
            else
                stopAutoTrade("Disabled by user")
            end
        end,
    })

    statusQueuePara = TabTrade:Paragraph({
        Title = "Index Status & Queue",
        Desc = "Preparing unit queue...",
        Image = "list-checks",
        ImageSize = 18,
    })
    uiTargets.statusQueue = statusQueuePara

    TabTrade:Toggle({
        Title = "Keep 1 Copy (Duplicates Only)",
        Desc = "Only trade units with count >= 2 so you never lose your last copy.",
        Value = mam.keepDuplicatesOnly,
        Callback = function(v)
            mam.keepDuplicatesOnly = v == true
            task.spawn(updateStatusQueueCard)
        end,
    })

    TabTrade:Toggle({
        Title = "Skip Equipped Units",
        Desc = "Protect units equipped in Hotbar, Holder, or Ace slots.",
        Value = mam.skipEquipped,
        Callback = function(v)
            mam.skipEquipped = v == true
            task.spawn(updateStatusQueueCard)
        end,
    })

    TabTrade:Button({
        Title = "Reset Target Index Progress",
        Desc = "Clear tracked sent units for the current target so they can be traded again.",
        Icon = "rotate-ccw",
        Callback = function()
            if mam.targetUserId then
                mam.sentIndexByTarget[tostring(mam.targetUserId)] = {}
                task.spawn(updateStatusQueueCard)
                queueNotify("Auto Trade Index", "Target progress has been reset.", 2)
            else
                queueNotify("Auto Trade Index", "Please select a Target Player first.", 2)
            end
        end,
    })

    -- SECTION 3: AUTO TRADE ITEM (Multi-Select & Custom Amounts)
    TabTrade:Section({ Title = "Auto Trade Item — Multi-Select & Amounts", Icon = "package" })

    local itemDropdown = TabTrade:Dropdown({
        Title = "Select Items",
        Desc = "Multi-select tradeable items from your inventory (Gems, Enchanted Dice, Summon Scroll, Potions, etc.).",
        Values = { "Loading inventory items..." },
        Value = {},
        Multi = true,
        AllowNone = true,
        Callback = function(selected)
            local chosenList = {}
            if type(selected) == "table" then
                for _, label in ipairs(selected) do
                    local key = itemOptionMap[label]
                    if key then
                        table.insert(chosenList, key)
                    end
                end
            elseif type(selected) == "string" then
                local key = itemOptionMap[selected]
                if key then
                    table.insert(chosenList, key)
                end
            end

            task.spawn(function()
                local _, liveByKey = collectTradeableItems()
                local chosenSet = {}
                for _, key in ipairs(chosenList) do
                    chosenSet[key] = true
                    if not mam.itemQueue[key] then
                        local live = liveByKey[key]
                        if live and live.stock > 0 then
                            local defAmt = math.min(live.stock, 1)
                            mam.itemQueue[key] = {
                                key = live.key,
                                display = live.display,
                                kind = live.kind,
                                requested = defAmt,
                                remaining = defAmt,
                                maxPerTrade = live.maxPerTrade,
                            }
                        end
                    end
                end
                -- Remove unchecked items from queue
                for key in pairs(mam.itemQueue) do
                    if not chosenSet[key] then
                        mam.itemQueue[key] = nil
                    end
                end
                mam.selectedItemKeys = chosenList
                syncConfigAmountDropdown()
                setItemTradeStatus(#chosenList > 0
                    and string.format("%d item%s selected — customize amounts below or start.", #chosenList, #chosenList == 1 and "" or "s")
                    or "Idle — Select one or more items above.")
            end)
        end,
    })
    dropdownTargets.itemDropdown = itemDropdown

    local configAmountDropdown = TabTrade:Dropdown({
        Title = "Configure Amount For",
        Desc = "Pick a specific selected item to set its amount, or choose All Selected Items.",
        Values = { "All Selected Items" },
        Value = "All Selected Items",
        Callback = function(selected)
            mam.configAmountTarget = configAmountOptionMap[selected] or "ALL_SELECTED"
        end,
    })
    dropdownTargets.configAmount = configAmountDropdown

    TabTrade:Input({
        Title = "Amount to Send",
        Desc = "Enter amount (supports numbers like 10, 5000, 10k, or 'max' for full stock).",
        Value = mam.itemAmountInput,
        Placeholder = "e.g. 10, 5000, 10k, or max",
        Callback = function(val)
            mam.itemAmountInput = tostring(val or "")
        end,
    })

    TabTrade:Button({
        Title = "Apply Amount",
        Desc = "Apply the entered amount to the configured item (or all selected items), clamped to live stock.",
        Icon = "check-circle",
        Callback = function()
            task.spawn(function()
                local ordered = getOrderedItemQueue()
                if #ordered == 0 then
                    queueNotify("Auto Trade Item", "Select at least one item in Select Items first.", 3)
                    return
                end
                local _, liveByKey = collectTradeableItems()
                local targetKey = mam.configAmountTarget or "ALL_SELECTED"

                if targetKey == "ALL_SELECTED" then
                    local updatedCount = 0
                    local lastErr = nil
                    for _, q in ipairs(ordered) do
                        local live = liveByKey[q.key]
                        if live and live.stock > 0 then
                            local parsed, err = parseAmountInput(mam.itemAmountInput, live.stock)
                            if parsed and parsed > 0 then
                                local finalAmt = math.min(parsed, live.stock)
                                q.requested = finalAmt
                                q.remaining = finalAmt
                                q.maxPerTrade = live.maxPerTrade
                                updatedCount = updatedCount + 1
                            else
                                lastErr = err
                            end
                        end
                    end
                    if updatedCount > 0 then
                        syncConfigAmountDropdown()
                        setItemTradeStatus(string.format("Updated amounts for %d selected items.", updatedCount))
                        queueNotify("Auto Trade Item", string.format("Applied amount to %d selected items.", updatedCount), 2.5)
                    else
                        queueNotify("Auto Trade Item", tostring(lastErr or "Invalid amount."), 3)
                    end
                else
                    local q = mam.itemQueue[targetKey]
                    local live = liveByKey[targetKey]
                    if not q or not live or live.stock <= 0 then
                        queueNotify("Auto Trade Item", "That item is no longer selected or out of stock.", 3)
                        return
                    end
                    local parsed, err = parseAmountInput(mam.itemAmountInput, live.stock)
                    if not parsed or parsed <= 0 then
                        queueNotify("Auto Trade Item", tostring(err or "Invalid amount."), 3)
                        return
                    end
                    local clamped = parsed > live.stock
                    local finalAmt = math.min(parsed, live.stock)
                    q.requested = finalAmt
                    q.remaining = finalAmt
                    q.maxPerTrade = live.maxPerTrade
                    syncConfigAmountDropdown()
                    setItemTradeStatus(string.format("Set %s amount to %s.", live.display, formatNumber(finalAmt)))
                    queueNotify(
                        "Auto Trade Item",
                        clamped
                            and string.format("Clamped to stock: %s x%s.", live.display, formatNumber(finalAmt))
                            or string.format("Updated %s to x%s.", live.display, formatNumber(finalAmt)),
                        2.5
                    )
                end
            end)
        end,
    })

    autoTradeItemToggle = TabTrade:Toggle({
        Title = "Start Auto Trade Item",
        Desc = "Send all selected items & custom amounts to Target Player (multi-batch auto-continue).",
        Value = false,
        Callback = function(enabled)
            mam.autoTradeItem = enabled == true
            if mam.autoTradeItem then
                if not mam.targetUserId then
                    mam.autoTradeItem = false
                    queueNotify("Auto Trade Item", "Please select a Target Player first!", 3)
                    task.spawn(function() setItemTradeStatus("Cannot start — no Target Player selected.") end)
                    if autoTradeItemToggle and autoTradeItemToggle.Set then
                        pcall(function() autoTradeItemToggle:Set(false) end)
                    end
                    return
                end
                if mam.autoTradeIndex then
                    stopAutoTrade("Switched to Auto Trade Item")
                    if autoTradeToggle and autoTradeToggle.Set then
                        pcall(function() autoTradeToggle:Set(false) end)
                    end
                end
                task.spawn(function()
                    local batch = buildNextItemBatch()
                    if #batch == 0 then
                        mam.autoTradeItem = false
                        queueNotify("Auto Trade Item", "Select at least one available item first!", 3)
                        setItemTradeStatus("Cannot start — no available items selected.")
                        if autoTradeItemToggle and autoTradeItemToggle.Set then
                            pcall(function() autoTradeItemToggle:Set(false) end)
                        end
                        return
                    end
                    setItemTradeStatus("Starting Auto Trade Item to " .. tostring(mam.targetLabel) .. "...")
                    startAutoTradeItemLoop()
                end)
            else
                stopAutoTradeItem("Disabled by user")
            end
        end,
    })

    itemStatusQueuePara = TabTrade:Paragraph({
        Title = "Item Status & Queue",
        Desc = "Preparing inventory items...",
        Image = "boxes",
        ImageSize = 18,
    })
    uiTargets.itemStatusQueue = itemStatusQueuePara

    TabTrade:Button({
        Title = "Clear Selected Items",
        Desc = "Clear all items from the Auto Trade Item queue.",
        Icon = "trash-2",
        Callback = function()
            table.clear(mam.itemQueue)
            table.clear(mam.selectedItemKeys)
            mam.configAmountTarget = "ALL_SELECTED"
            task.spawn(function()
                syncConfigAmountDropdown()
                setItemTradeStatus("Item queue cleared.")
            end)
            queueNotify("Auto Trade Item", "Cleared all queued items.", 2)
        end,
    })

    -- TAB 3: HISTORY
    local TabHistory = Window:Tab({ Title = "History", Icon = "history" })
    TabHistory:Section({ Title = "Summary & Filter", Icon = "bar-chart-2" })

    historySummaryPara = TabHistory:Paragraph({
        Title = "Trade Statistics",
        Desc = "Sessions: 0  •  Success: 0  •  Units Traded: 0  •  Failed/Cancelled: 0",
        Image = "clipboard-list",
        ImageSize = 18,
    })
    uiTargets.historySummary = historySummaryPara

    TabHistory:Dropdown({
        Title = "Filter Logs",
        Desc = "Filter session trade logs by status or active target.",
        Values = { "All", "Success", "Failed / Cancelled", "Current Target" },
        Value = mam.historyFilter,
        Callback = function(v)
            mam.historyFilter = v or "All"
            updateHistoryUI()
        end,
    })

    TabHistory:Section({ Title = "Session Trade History (Newest First)", Icon = "scroll-text" })
    historyListPara = TabHistory:Paragraph({
        Title = "Session Log",
        Desc = "No Auto Trade transactions recorded in this session yet.",
        Image = "file-text",
        ImageSize = 18,
    })
    uiTargets.historyList = historyListPara

    TabHistory:Section({ Title = "Server RecentTrades", Icon = "database" })
    gameHistoryPara = TabHistory:Paragraph({
        Title = "Game Server History",
        Desc = "No trade history saved on the server yet.",
        Image = "server",
        ImageSize = 18,
    })
    uiTargets.gameHistory = gameHistoryPara

    TabHistory:Section({ Title = "Actions", Icon = "wrench" })

    TabHistory:Button({
        Title = "Refresh History",
        Desc = "Reload session logs and sync RecentTrades from the server.",
        Icon = "refresh-cw",
        Callback = function()
            syncSentFromRecentTrades()
            updateHistoryUI()
            updateStatusQueueCard()
            STATE.notify("History", "Trade history refreshed.", 2)
        end,
    })

    TabHistory:Button({
        Title = "Copy History to Clipboard",
        Desc = "Copy session trade logs to your clipboard.",
        Icon = "copy",
        Callback = function()
            local lines = { "=== QUANTUMBLOXHUB — My Anime Mine Trade History ===" }
            for _, h in ipairs(mam.history) do
                local batchPart = (type(h.batchLabel) == "string" and h.batchLabel ~= "") and (" [" .. h.batchLabel .. "]") or ""
                table.insert(lines, string.format(
                    "[%s] [%s]%s -> %s (@%s | ID:%s) | Zone: %s | Units(%d): %s",
                    tostring(h.time or ""),
                    tostring(h.status or ""),
                    batchPart,
                    tostring(h.targetDisplay or ""),
                    tostring(h.targetName or ""),
                    tostring(h.targetUserId or 0),
                    tostring(h.zoneLabel or "All Zones"),
                    tonumber(h.unitCount) or 0,
                    formatUnitSummary(h.units)
                ))
            end
            if type(setclipboard) == "function" then
                pcall(setclipboard, table.concat(lines, "\n"))
                STATE.notify("History", "Trade history copied to clipboard.", 2)
            else
                STATE.notify("History", "Your executor does not support setclipboard.", 3)
            end
        end,
    })

    TabHistory:Button({
        Title = "Clear Session History",
        Desc = "Clear local session logs (does not affect server records).",
        Icon = "trash-2",
        Callback = function()
            table.clear(mam.history)
            updateHistoryUI()
            STATE.notify("History", "Local session history cleared.", 2)
        end,
    })

    -- TAB 4: CHANGELOGS
    local TabChangelogs = Window:Tab({ Title = "Changelogs", Icon = "file-clock" })
    TabChangelogs:Section({ Title = "Release Notes", Icon = "sparkles" })
    TabChangelogs:Paragraph({
        Title = "v1.4.0 — Unified Auto Trade Hub, Multi-Select Items & Modern UI",
        Desc = table.concat({
            "• Unified Auto Trade Index & Auto Trade Item under a single Auto Trade sidebar menu with shared Target Player, Auto Accept Trade, and Auto Ready controls.",
            "• Added Multi-Select support to Select Items so multiple inventory items (Gems, Enchanted Dice, Summon Scroll, Potions, etc.) can be picked together with individual or bulk custom amounts.",
            "• Modernized Dashboard into 3 compact live overview cards (Account & Performance, Inventory & Index, Active Trade Status) for cleaner readability.",
        }, "\n"),
        Image = "sparkles",
        ImageSize = 18,
    })
    TabChangelogs:Paragraph({
        Title = "v1.3.0 — Auto Trade Item (Multi-Item & Custom Amounts)",
        Desc = table.concat({
            "• Added Auto Trade Item tab with dynamic inventory detection (Gems, Enchanted Dice, Summon Scroll, Potions, Pickaxes, etc.).",
            "• Supports multi-item queuing with per-item custom amounts (including shorthand like 10k or 'max') and live stock clamping.",
            "• Integrated with Auto Accept Trade, Auto Ready, multi-batch chaining, mutual-exclusion safety with Auto Trade Index, and History logging.",
        }, "\n"),
        Image = "package",
        ImageSize = 18,
    })
    TabChangelogs:Paragraph({
        Title = "v1.2.0 — Auto Accept Fix, Auto Ready & Multi-Batch Chaining",
        Desc = table.concat({
            "• Fixed Auto Accept Trade using exact server events (MineTradeShowRequest / MineTradeCancelRequest / MineTradeRespond) with anti-spam & settle guards.",
            "• Added dedicated Auto Ready toggle with review-timer, revision-dedupe, and batch-loading guards for both sender and receiver accounts.",
            "• Added Multi-Batch Auto-Continue (> 8 units): automatically chains batches of up to 8 unique units until the selected Zone completes, with server settle waits and per-batch History logging.",
        }, "\n"),
        Image = "zap",
        ImageSize = 18,
    })
    TabChangelogs:Paragraph({
        Title = "v1.1.1 — Full English UI Standardization",
        Desc = "• Standardized all UI labels, descriptions, live status messages, notifications, trade logs, and changelogs to clean English.",
        Image = "globe",
        ImageSize = 18,
    })
    TabChangelogs:Paragraph({
        Title = "v1.1.0 — Telemetry Fix, Zone Filter & UI Overhaul",
        Desc = "• Fixed Dashboard telemetry with Pure-Executor UI Bridge, added official Zone selector (Z1-Z16), and redesigned Auto Trade & History tabs.",
        Image = "check-circle",
        ImageSize = 18,
    })

    -- TAB 5: SETTINGS (Shared Common Settings)
    local TabSettings = Window:Tab({ Title = "Settings", Icon = "settings" })
    UI.attachCommonSettings(TabSettings, Window, STATE, mam)

    -- =========================================================================
    -- Live Telemetry (Pure-Executor UI Flush Loop + Separate Game Data Sync)
    -- =========================================================================
    local fpsFrames = 0
    local fpsLastCheck = os.clock()
    local fpsSampled = false

    STATE.connect(RunService.RenderStepped, function(dt)
        if not fpsSampled and type(dt) == "number" and dt > 0 then
            fpsSampled = true
            mam.fps = math.clamp(math.floor(1 / dt + 0.5), 1, 999)
        end
        fpsFrames = fpsFrames + 1
        local now = os.clock()
        if now - fpsLastCheck >= 0.75 then
            mam.fps = math.clamp(math.floor(fpsFrames / (now - fpsLastCheck) + 0.5), 1, 999)
            fpsFrames = 0
            fpsLastCheck = now
        end
    end)

    STATE.connect(Players.PlayerAdded, function()
        task.delay(0.5, function()
            if STATE.alive() then
                refreshPlayerList()
            end
        end)
    end)

    STATE.connect(Players.PlayerRemoving, function(leaving)
        if leaving and mam.targetUserId == leaving.UserId then
            if mam.autoTradeIndex then
                stopAutoTrade("Target left the server")
                if autoTradeToggle and autoTradeToggle.Set then
                    pcall(function() autoTradeToggle:Set(false) end)
                end
            end
            if mam.autoTradeItem then
                stopAutoTradeItem("Target left the server")
                if autoTradeItemToggle and autoTradeItemToggle.Set then
                    pcall(function() autoTradeItemToggle:Set(false) end)
                end
            end
        end
        task.delay(0.25, function()
            if STATE.alive() then
                refreshPlayerList()
            end
        end)
    end)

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

    local function updateFastTelemetry()
        pcall(function()
            local dn = LocalPlayer.DisplayName
            local un = LocalPlayer.Name
            local idStr = (dn and dn ~= un)
                and string.format("%s (@%s)  •  ID %s", dn, un, tostring(LocalPlayer.UserId))
                or string.format("@%s  •  ID %s", un, tostring(LocalPlayer.UserId))
            local fpsVal = tonumber(mam.fps) or 0
            local fpsLabel = fpsVal >= 55 and "Smooth" or (fpsVal >= 30 and "Stable" or "Low")
            mam.ping = readPingMs()
            local pingLabel = mam.ping <= 90 and "Optimal" or (mam.ping <= 160 and "Moderate" or "High")
            mam.players = #Players:GetPlayers()
            local maxP = Players.MaxPlayers or 0
            local popStr = maxP > 0
                and string.format("%d/%d players", mam.players, maxP)
                or string.format("%d players", mam.players)
            setCardDesc("accountPerf", string.format(
                "%s\n%s  •  %d FPS (%s)  •  %d ms (%s)",
                idStr, popStr, fpsVal, fpsLabel, mam.ping, pingLabel
            ))
        end)

        pcall(function()
            local modeStr, activeStatus
            if mam.autoTradeItem then
                modeStr = "ITEM TRADE"
                activeStatus = mam.itemStatusText
            elseif mam.autoTradeIndex then
                modeStr = "INDEX TRADE"
                activeStatus = mam.statusText
            else
                modeStr = "IDLE"
                activeStatus = mam.statusText
            end
            local autoFlags = string.format(
                "Target: %s  •  Auto Accept: %s  •  Auto Ready: %s",
                mam.targetUserId and tostring(mam.targetLabel) or "None",
                mam.autoAcceptTrade and "ON" or "OFF",
                mam.autoReady and "ON" or "OFF"
            )
            setCardDesc("tradeState", string.format("[%s] %s\n%s", modeStr, tostring(activeStatus), autoFlags))
        end)
    end

    local function updateInventoryAndHistory()
        pcall(function()
            local foundCount, zoneCatalogCount = getIndexStats()
            local eligible, totalOwnedAll = collectTradeableUnits(mam.targetUserId, mam.selectedZoneKey)
            local tradeableItems = collectTradeableItems()
            local idxPart = zoneCatalogCount > 0
                and string.format("%d Found (%d Zone Pool)", foundCount, zoneCatalogCount)
                or string.format("%d Discovered", foundCount)
            queueUI("inventory", string.format(
                "%d Unique Units  •  %s  •  %d Tradeable Items\nZone Queue (%s): %d units ready",
                totalOwnedAll,
                idxPart,
                #tradeableItems,
                tostring(mam.selectedZoneLabel),
                #eligible
            ))
        end)
        pcall(updateStatusQueueCard)
        pcall(updateItemQueueCard)
        pcall(updateHistoryUI)
    end

    -- Start Auto Ready loop if enabled by default
    if mam.autoReady then
        startAutoReadyLoop()
    end

    -- Loop 1 (Pure Executor Thread): Lightweight telemetry + UI flush (identity stays 8)
    STATE.spawn(function()
        local lastFastAt = 0
        while STATE.alive() do
            local now = os.clock()
            if now - lastFastAt >= 1 then
                lastFastAt = now
                updateFastTelemetry()
            end
            flushPendingUI()
            task.wait(0.25)
        end
    end)

    -- Loop 2 (Game Data Thread): Inventory, Index, RecentTrades & pending Auto Accept check (3s)
    STATE.spawn(function()
        syncSentFromRecentTrades()
        pcall(function()
            queueDropdown("itemDropdown", buildItemDropdownValues())
        end)
        while STATE.alive() do
            updateInventoryAndHistory()
            if mam.autoAcceptTrade and pendingRequest then
                pcall(tryAutoAcceptPendingRequest)
            end
            task.wait(3)
        end
    end)

    STATE.onCleanup(function()
        stopAutoTrade("Module cleanup")
        stopAutoTradeItem("Module cleanup")
        stopAutoReadyLoop()
        currentSession = nil
        pendingRequest = nil
        lastSessionSnapshot = nil
        isAddingBatchItems = false
        table.clear(respondedRequestIds)
        for _, unsub in ipairs(eventUnsubscribes) do
            if type(unsub) == "function" then
                pcall(unsub)
            elseif typeof(unsub) == "RBXScriptConnection" then
                pcall(function() unsub:Disconnect() end)
            end
        end
        table.clear(eventUnsubscribes)
        table.clear(cachedModules)
    end)

    -- Register isolated telemetry provider for My Anime Mine
    if Telemetry and type(Telemetry.registerProvider) == "function" then
        Telemetry.registerProvider("my-anime-mine", function()
            local mg = getMineData()
            local cfg = getModule("MineConfig")
            local gems = (mg and cfg and type(cfg.GetGemCount) == "function" and select(2, pcall(cfg.GetGemCount, mg)))
                or (mg and tonumber(mg.Gems))
                or 0
            local dice = (mg and tonumber(mg.EnchantDice)) or 0
            local scrolls = (mg and tonumber(mg.SummonScrolls)) or 0
            local foundCount = getIndexStats()
            local _, totalOwnedAll = collectTradeableUnits(mam.targetUserId, "ALL")
            local tradeableItems = collectTradeableItems()
            local currentZone = (mg and tonumber(mg.CurrentZone)) or 1
            local modeStr = mam.autoTradeItem and "Auto Trade Item"
                or (mam.autoTradeIndex and "Auto Trade Index" or "Idle")
            return {
                currency = tonumber(gems) or 0,
                specialCurrencies = {
                    gems = tonumber(gems) or 0,
                    enchantedDice = dice,
                    summonScroll = scrolls,
                    units = totalOwnedAll,
                },
                inventoryCounts = {
                    Units = totalOwnedAll,
                    Artifacts = #tradeableItems,
                },
                progress = string.format("Zone %d • %d Found", currentZone, foundCount),
                activity = string.format("%s (%s)", modeStr, tostring(mam.selectedZoneLabel)),
            }
        end)
    end

    TabDashboard:Select()
    print(string.format("[QBX] My Anime Mine %s initialized PlaceId=%s GameId=%s", HUB_VERSION, tostring(game.PlaceId), tostring(game.GameId)))
end

-- Standalone compatibility when executed directly without main.lua router
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
