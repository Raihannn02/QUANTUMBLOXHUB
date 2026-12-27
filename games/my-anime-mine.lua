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

-- =============================================================================
-- In-game HUD settings (rendered and saved by core/settings.lua).
-- Keys are the ones applyControls reads. zoneOptions() returns the live zone list.
-- =============================================================================
local function buildSettingsSchema(zoneOptions)
    local RARITIES = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythical", "Exotic", "Limited", "Exclusive", "Scaled" }
    local function zoneKey(text)
        if string.lower(text) == "all zones" or string.upper(text) == "ALL" then
            return "ALL"
        end
        local n = text:match("(%d+)")
        return n and ("Z" .. n) or ""
    end
    local function rarityName(text)
        return string.lower(text) == "mythic" and "Mythical" or text
    end
    local function tiers(names, firstTier)
        local out = {}
        for i, name in ipairs(names) do
            out[i] = { value = name, label = name .. " (tier " .. (firstTier + i - 1) .. ")" }
        end
        return out
    end
    local function minerSlots()
        local out = {}
        for i = 1, 12 do
            out[i] = "M" .. i
        end
        return out
    end
    local ENCHANTS = {}
    for name, tier in ("Blazing1 Glacial2 Quaking3 Surging4 Radiant5 Thundering6 Cataclysmic7 Sundering8 Timeless9 Sovereign10 Spellbound10 Eclipsing11 Colossal12 Worldforged13 Starfall14 Cosmic15"):gmatch("(%a+)(%d+)") do
        table.insert(ENCHANTS, { value = name, label = name .. " (tier " .. tier .. ")" })
    end

    return {
        { id = "trade", title = "Trade", sub = "Target player, Auto Trade Index and Auto Trade Items", sections = {
            { title = "Target", fields = {
                { kind = "player", key = "targetPlayer", label = "Target Player", desc = "Type a username or tap a player in this server.", placeholder = "Username" },
                { kind = "toggle", key = "autoDetectPrivateServerPlayer", label = "Auto Detect Player (Private Server)", desc = "Finds the trade-open player by itself and ignores Target Player. Also accepts and confirms that player's trades." },
                { kind = "toggle", key = "autoAcceptTrade", label = "Auto Accept Trade", desc = "Accepts trade requests from the target player." },
                { kind = "toggle", key = "autoReady", label = "Auto Ready & Confirm", desc = "Presses Ready and Confirm once the items are in the trade." },
                { kind = "choice", key = "tradePriority", label = "Trade Priority", desc = "Which one runs first when Index and Items are both on.", default = "index_first", options = {
                    { value = "index_first", label = "Index first" }, { value = "item_first", label = "Items first" } } },
            } },
            { title = "Auto Trade Index", fields = {
                { kind = "toggle", key = "autoTradeIndex", label = "Auto Trade Index", desc = "Sends owned units that match the zones and rarities below, up to 8 slots per trade." },
                { kind = "multi", key = "tradeIndexZones", label = "Zones", desc = "Nothing is sent until you pick at least one zone.", options = function()
                    local list = zoneOptions()
                    table.insert(list, 1, { value = "ALL", label = "All Zones" })
                    return list
                end, normalize = zoneKey, all = "ALL" },
                { kind = "multi", key = "rarityFilters", label = "Unit Rarities", desc = "Leave empty to send every rarity.", options = RARITIES, normalize = rarityName, empty = "All rarities" },
                { kind = "choice", key = "tradeIndexAmountMode", label = "Amount Per Unit", default = "1", options = {
                    { value = "1", label = "1 of each" }, { value = "custom", label = "Custom amount" }, { value = "all", label = "All owned" } } },
                { kind = "number", key = "tradeIndexAmount", label = "Custom Amount", desc = "Used when Amount Per Unit is Custom amount.", min = 1, max = 999, default = 1 },
                { kind = "toggle", key = "autoClaimIndexRewards", label = "Auto Claim Index Rewards", desc = "Claims unlocked Index milestone rewards." },
            } },
            { title = "Auto Trade Items", fields = {
                { kind = "toggle", key = "autoTradeItems", label = "Auto Trade Items", desc = "Sends the items selected below to the target player." },
                { kind = "items", key = "tradeItemRules", label = "Items To Send", desc = "Tap an item to select it. All sends the whole stock.", max = 60, options = {
                    "Gems", "Enchanted Dice", "Summon Scroll", "Godly Dice", "Halloween Dice", "Mega Scroll", "Ace Key", "Gear Key", "Food Key",
                    "Ore Elixir I", "Ore Elixir II", "Ore Elixir III", "Character Luck Potion", "Character Luck Potion II", "Ore Luck Potion", "Ore Luck Potion II",
                    "Mutation Luck Potion I", "Mutation Luck Potion II", "Mutation Luck Potion III", "Enchant Luck Potion", "Mythic Luck Potion",
                    "Haste Potion", "Haste Potion II", "Crit Elixir", "Crit Elixir II", "Extra Token Potion" } },
            } },
        } },
        { id = "mining", title = "Mining", sub = "Rocks, chest and crew focus", sections = {
            { title = "Mining Farm", fields = {
                { kind = "toggle", key = "autoTapRock", label = "Auto Tap Rocks (Any Distance)", desc = "Taps the rocks on your plot from anywhere." },
                { kind = "choice", key = "tapTarget", label = "Tap Target", default = "lowest_hp", options = {
                    { value = "lowest_hp", label = "Lowest HP" }, { value = "highest_hp", label = "Highest HP" } } },
                { kind = "number", key = "tapIntervalSec", label = "Tap Interval", min = 0.2, max = 5, step = 0.1, decimals = 1, unit = "s", default = 0.5 },
                { kind = "toggle", key = "autoTakeChest", label = "Auto Take Chest (Remote)", desc = "Collects ores and units from your plot chest from anywhere." },
                { kind = "number", key = "takeChestIntervalSec", label = "Take Chest Interval", min = 1, max = 60, unit = "s", default = 5 },
                { kind = "toggle", key = "autoFocusCrew", label = "Auto Focus Crew on Special Rocks", desc = "Sends all miners to Motherlode, Colossus and special rocks." },
                { kind = "toggle", key = "autoCompleteTutorial", label = "Auto Tutorial (New Accounts)", desc = "Completes the starting tutorial on a new account." },
            } },
        } },
        { id = "sell", title = "Sell", sub = "Ores, junk and bag characters", sections = {
            { title = "Auto Sell", fields = {
                { kind = "toggle", key = "autoSellOres", label = "Auto Sell Ores (Hub Hop)", desc = "Goes to the Sell Stand, sells the ores and comes back." },
                { kind = "number", key = "sellIntervalSec", label = "Sell Interval", min = 5, max = 120, step = 5, unit = "s", default = 10 },
                { kind = "toggle", key = "stayAtSellStand", label = "Stay at Sell Stand", desc = "Stays at the Sell Stand. Auto Tap keeps working." },
                { kind = "toggle", key = "autoSellJunk", label = "Also Sell Crate Junk" },
            } },
            { title = "Characters", fields = {
                { kind = "toggle", key = "autoSellUnits", label = "Also Sell Bag Characters", desc = "Sells bag characters of the rarities selected below." },
                { kind = "multi", key = "sellCharacterRarities", label = "Character Rarities To Sell", desc = "No character is sold until you pick a rarity.", options = RARITIES, normalize = rarityName },
                { kind = "toggle", key = "protectUpgradedUnits", label = "Keep Leveled / Mutated Characters", desc = "Never sells leveled, mutated, shiny, warped or Slot Bar units.", default = true, guard = true },
                { kind = "toggle", key = "pauseSellDuringTrade", label = "Pause Selling During Trades", default = true, guard = true },
            } },
        } },
        { id = "crew", title = "Crew", sub = "Miners, pickaxes, upgrades and mutations", sections = {
            { title = "Crew Management", fields = {
                { kind = "toggle", key = "autoEquipBestMiners", label = "Auto Equip Best Miners" },
                { kind = "number", key = "equipBestIntervalSec", label = "Equip Best Interval", min = 5, max = 120, step = 5, unit = "s", default = 15 },
                { kind = "action", key = "equipBestNowNonce", label = "Equip Best Miners Now", button = "Equip" },
                { kind = "action", key = "previewBetterMinerNonce", label = "Preview Better Miner", desc = "Shows your strongest unequipped miner. Changes nothing.", button = "Preview" },
                { kind = "toggle", key = "autoBuyPickaxes", label = "Auto Buy Selected Pickaxes" },
                { kind = "multi", key = "pickaxesToBuy", label = "Pickaxes To Buy", options = {
                    "Stone Pickaxe", "Iron Pickaxe", "Gold Pickaxe", "Quartz Pickaxe", "Sapphire Pickaxe", "Sapphire Quartz Pickaxe", "Tidehook Pickaxe",
                    "Emerald Pickaxe", "Ruby Pickaxe", "Sunstone Pickaxe", "Riftcleaver Pickaxe", "Topaz Pickaxe", "Dawnwing Pickaxe", "Chrysoberyl Pickaxe",
                    "Sunwheel Pickaxe", "Zircon Pickaxe", "Thundercoil Pickaxe", "Rhodolite Pickaxe", "Heartpiercer Pickaxe", "Anvilheart Pickaxe",
                    "Soulflare Pickaxe", "Lanternfang Pickaxe", "Gloomwing Pickaxe", "Koifin Pickaxe", "Foxfire Pickaxe", "Dragonrise Pickaxe",
                    "Anchorfluke Pickaxe", "Nightcross Pickaxe", "Krakenmaw Pickaxe", "Glasswing Pickaxe", "Snapjaw Pickaxe", "Lotusbloom Pickaxe",
                    "Floebreaker Pickaxe", "Rimecutter Pickaxe", "Wintercrown Pickaxe" } },
                { kind = "number", key = "maxOwnedPerPickaxe", label = "Max Owned Per Pickaxe", min = 1, max = 30, default = 8 },
                { kind = "toggle", key = "autoEquipBestPickaxes", label = "Auto Equip Best Pickaxes", desc = "Gives your best pickaxes to the placed miners." },
                { kind = "toggle", key = "smartGrowthTrainOne", label = "Smart Growth (Train One Miner)", desc = "Upgrades your strongest miner first." },
                { kind = "toggle", key = "autoEquipBestAces", label = "Auto Equip Best Aces + Ace Keys (Z13+)" },
            } },
            { title = "Auto Upgrade (Cheapest First)", fields = {
                { kind = "toggle", key = "upgradeDamage", label = "Upgrade Damage" },
                { kind = "number", key = "maxDamageLevel", label = "Max Damage Level", min = 0, max = 200, step = 5, zero = "No limit", default = 0 },
                { kind = "toggle", key = "upgradeWalkSpeed", label = "Upgrade Walk Speed" },
                { kind = "number", key = "maxWalkSpeedLevel", label = "Max Walk Speed Level", min = 0, max = 100, step = 5, zero = "No limit", default = 0 },
                { kind = "toggle", key = "upgradeMiningSpeed", label = "Upgrade Mining Speed" },
                { kind = "number", key = "maxMiningSpeedLevel", label = "Max Mining Speed Level", min = 0, max = 100, step = 5, zero = "No limit", default = 0 },
                { kind = "number", key = "keepMoneyReservePct", label = "Keep Money Reserve", desc = "Part of your cash the upgrades never spend.", min = 0, max = 90, step = 5, unit = "%", default = 0 },
            } },
            { title = "Mutation Roll", fields = {
                { kind = "toggle", key = "autoRollMutation", label = "Auto Roll Until Target", desc = "Needs a target mutation and at least one miner slot." },
                { kind = "choice", key = "targetMutation", label = "Target Mutation (Or Better)", clearable = true, open = true,
                    options = tiers({ "Bronze", "Diamond", "Platinum", "Rainbow", "Frozen", "Inferno", "Nightmare", "Unreal", "Unleashed", "Paradox" }, 2) },
                { kind = "multi", key = "minerSlotsToRoll", label = "Miner Slots To Roll", options = minerSlots() },
            } },
        } },
        { id = "summon", title = "Summon", sub = "Summon scrolls and enchants", sections = {
            { title = "Summon & Enchant", fields = {
                { kind = "toggle", key = "autoSummon", label = "Auto Summon (Uses Scrolls)" },
                { kind = "toggle", key = "rollSummonX10", label = "Roll / Summon x10", desc = "Uses x10 when the game allows it and you own at least 10." },
                { kind = "toggle", key = "autoRollEnchant", label = "Auto Roll Enchant Until Target", desc = "Rolls Enchanted Dice until the target enchant below." },
                { kind = "choice", key = "targetEnchant", label = "Target Enchant (Or Better)", clearable = true, open = true, options = ENCHANTS },
                { kind = "toggle", key = "autoEquipBestEnchants", label = "Auto Equip Best Enchants" },
            } },
        } },
        { id = "progress", title = "Progress", sub = "Research, zones, plot and travel", sections = {
            { title = "Research", fields = {
                { kind = "toggle", key = "autoResearch", label = "Auto Research (Cheapest First)" },
                { kind = "toggle", key = "autoUpgradeTapPower", label = "Auto Upgrade Tap Power" },
                { kind = "toggle", key = "autoBuyMinerSlots", label = "Auto Buy Miner Slots" },
            } },
            { title = "Zones", fields = {
                { kind = "toggle", key = "autoUnlockBestZone", label = "Auto Unlock & Move To Best Zone" },
                { kind = "toggle", key = "autoColossusMaxLevel", label = "Auto Colossus (Max Level)" },
                { kind = "choice", key = "travelZone", label = "Travel Zone", default = "Z1", options = zoneOptions, normalize = zoneKey, open = true },
                { kind = "action", key = "travelZoneNowNonce", label = "Travel To Selected Zone", button = "Travel" },
            } },
            { title = "Plot & Gear", fields = {
                { kind = "toggle", key = "autoExpandPlotAnnex", label = "Auto Expand Plot (Annex)" },
                { kind = "toggle", key = "autoEquipBestGear", label = "Auto Equip Best Gear" },
                { kind = "action", key = "teleportToPlotNonce", label = "Teleport To Plot", button = "Teleport" },
                { kind = "action", key = "teleportToHubNonce", label = "Teleport To Hub", button = "Teleport" },
            } },
        } },
        { id = "rewards", title = "Rewards", sub = "Codes, daily rewards, events and trials", sections = {
            { title = "Free Rewards", fields = {
                { kind = "toggle", key = "autoRedeemCodes", label = "Auto Redeem Codes", desc = "Redeems the known active codes once per session." },
                { kind = "toggle", key = "autoDailySpin", label = "Auto Daily Spin" },
                { kind = "toggle", key = "autoClaimMailbox", label = "Auto Claim Mailbox" },
                { kind = "toggle", key = "autoClaimDailyQuests", label = "Auto Claim Daily Quests" },
                { kind = "toggle", key = "autoEventClaim", label = "Auto Event Claim" },
                { kind = "toggle", key = "smartTrial", label = "Smart Trial", desc = "Starts the Infinity Trial (Z10+) when it is unlocked and not maxed." },
                { kind = "toggle", key = "autoClaimTrial", label = "Auto Claim Trial" },
            } },
            { title = "Custom Code", fields = {
                { kind = "text", key = "customCodeInput", label = "Code", placeholder = "Enter a code", max = 48 },
                { kind = "action", key = "redeemCustomCodeNonce", label = "Redeem This Code", button = "Redeem" },
            } },
        } },
        { id = "system", title = "System", sub = "AFK, performance and reconnect", sections = {
            { title = "Performance", fields = {
                { kind = "toggle", key = "antiAfk", label = "Anti AFK", desc = "Prevents the 20-minute idle kick." },
                { kind = "toggle", key = "fpsBoost", label = "FPS Boost", desc = "Turns off particles, trails, beams, shadows and post effects." },
                { kind = "toggle", key = "lowGraphics", label = "Low Graphics", desc = "Plain materials and minimum quality for many accounts at once." },
                { kind = "toggle", key = "autoReconnect", label = "Auto Reconnect", desc = "Rejoins after errors 256, 277 and 279." },
            } },
        } },
    }
end

-- Kept outside M.init, which is close to Luau's 200-register limit
local function startHudSettings(ctx, STATE, hudView, deps)
    local Settings = ctx.Settings
    if not Settings then
        local ok, fetched = pcall(function()
            return loadstring(deps.fetch(BASE_URL .. "/core/settings.lua", 5, 0.8))()
        end)
        Settings = ok and fetched or nil
    end
    if type(Settings) ~= "table" then
        warn("[QBX] core/settings.lua could not be loaded")
        deps.notify("Settings", "Settings could not be loaded. Run the script again.", 8)
        return
    end
    Settings.create(STATE, hudView, {
        gameId = "my-anime-mine",
        schema = buildSettingsSchema(function()
            local list = {}
            for _, zone in ipairs(deps.zoneList) do
                table.insert(list, { value = zone.key, label = zone.label })
            end
            return list
        end),
        apply = deps.apply,
        fromControls = function(controls)
            -- Very old web profiles stored one zone instead of a list
            if (type(controls.tradeIndexZones) ~= "table" or #controls.tradeIndexZones == 0)
                and type(controls.tradeIndexZone) == "string" and controls.tradeIndexZone ~= "" then
                controls.tradeIndexZones = { controls.tradeIndexZone }
            end
            return controls
        end,
        toControls = function(values)
            if values.autoDetectPrivateServerPlayer then
                values.targetPlayer = ""
            end
            return values
        end,
        notify = deps.notify,
    })
end

local M = {}

function M.init(ctx)
    ctx = ctx or {}
    local STATE = ctx.STATE
    local UI = ctx.UI
    local WindUI = ctx.WindUI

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
                    local r = reqFn({ Url = reqUrl, Method = "GET", Headers = { ["Connection"] = "close", ["Accept"] = "text/plain, */*" } })
                    local sc = type(r) == "table" and (tonumber(r.StatusCode) or tonumber(r.status_code) or 200) or 0
                    if sc >= 200 and sc < 300 then return r.Body or r.body or "" end
                    error("HTTP " .. tostring(sc))
                end
                return game:HttpGet(reqUrl)
            end)
            if ok and not isBad(body) then
                return body:match("^%s*(.-)%s*$")
            end
            if (not ok or isBad(body)) and not useReq and type(reqFn) == "function" then
                local ok2, r2 = pcall(reqFn, { Url = reqUrl, Method = "GET", Headers = { ["Connection"] = "close", ["Accept"] = "text/plain, */*" } })
                local sc2 = (ok2 and type(r2) == "table") and (tonumber(r2.StatusCode) or tonumber(r2.status_code) or 200) or 0
                local b2 = (ok2 and type(r2) == "table") and (r2.Body or r2.body or "") or ""
                if sc2 >= 200 and sc2 < 300 and not isBad(b2) then
                    return b2:match("^%s*(.-)%s*$")
                end
            end
            lastErr = ok and "Received empty or HTML gateway error response" or tostring(body)
            if attempt < maxAttempts then
                local low = lastErr:lower()
                if low:find("502", 1, true) or low:find("503", 1, true) or low:find("504", 1, true)
                    or low:find("429", 1, true) or low:find("gateway", 1, true) or low:find("unreachable", 1, true)
                    or low:find("timeout", 1, true) or low:find("connection", 1, true) or isBad(body) then
                    task.wait(math.min(6, baseDelay * (2 ^ (attempt - 1))) + (math.random(5, 40) / 100))
                else
                    break
                end
            end
        end
        error(lastErr)
    end

    if not STATE then
        local initLifecycle = loadstring(httpGetWithRetry(BASE_URL .. "/core/lifecycle.lua", 5, 0.8))()
        STATE = initLifecycle(_G.STATE)
    end
    if not UI then
        UI = loadstring(httpGetWithRetry(BASE_URL .. "/core/ui.lua", 5, 0.8))()
    end
    -- Minimalist HUD module: never download WindUI (saves 30-60MB RAM per cloud-phone instance)
    UI.attachNotify(STATE, WindUI)

    local Telemetry = ctx.Telemetry or STATE.telemetry
    if not Telemetry then
        local genvCfg = (type(getgenv) == "function" and getgenv().QBH_CONFIG) or _G.QBH_CONFIG
        if type(genvCfg) == "table" and type(genvCfg.ApiKey) == "string" and genvCfg.ApiKey ~= "" then
            local okTel, createTel = pcall(function()
                return loadstring(httpGetWithRetry(BASE_URL .. "/core/telemetry.lua", 5, 0.8))()
            end)
            if okTel and type(createTel) == "function" then
                Telemetry = createTel(STATE, "my-anime-mine")
                STATE.telemetry = Telemetry
                Telemetry.start()
            end
        end
    end

    local HUB_VERSION = ctx.version or "v2.9.0"

    -- Isolated state for My Anime Mine
    STATE.mam = STATE.mam or {}
    local mam = STATE.mam
    mam.fps = mam.fps or 60
    mam.ping = mam.ping or 0
    mam.players = mam.players or #Players:GetPlayers()

    -- Auto Trade Index, Auto Trade Item, Trade Priority & Auto Claimed Rewards Index configuration
    mam.autoDetectPrivateServerPlayer = false
    mam.wantAutoTradeIndex = false
    mam.wantAutoTradeItem = false
    mam.autoTradeIndex = false
    mam.autoTradeItem = false
    mam.autoClaimIndexRewards = false
    mam.tradePriority = mam.tradePriority or "index_first" -- "item_first" | "index_first"
    mam.tradeItemRulesRaw = mam.tradeItemRulesRaw or {}

    -- Mining Farm configuration (all toggles default OFF)
    mam.autoTapRock = false
    mam.tapTarget = "lowest_hp" -- "lowest_hp" | "highest_hp"
    mam.tapIntervalSec = 0.5
    mam.autoTakeChest = false
    mam.takeChestIntervalSec = 5
    mam.autoFocusCrew = false
    mam.autoCompleteTutorial = false
    mam.holdPickstorm = false

    -- Auto Sell & Inventory Cleanup configuration (all sell toggles default OFF; safety guards default ON)
    mam.autoSellOres = false
    mam.sellIntervalSec = 10
    mam.stayAtSellStand = false
    mam.autoSellJunk = false
    mam.autoSellUnits = false
    mam.sellCharacterRarities = {} -- Multi-select rarity set (empty = sell no characters)
    mam.protectUpgradedUnits = true
    mam.pauseSellDuringTrade = true

    -- Crew Management & Auto Upgrade (Cheapest First) configuration (all toggles default OFF)
    mam.autoEquipBestMiners = false
    mam.equipBestIntervalSec = 15
    mam.lastEquipBestNonce = 0
    mam.autoBuyPickaxes = false
    mam.pickaxesToBuy = {} -- Multi-select pickaxe name set (lower-cased)
    mam.maxOwnedPerPickaxe = 8
    mam.autoEquipBestPickaxes = false
    mam.smartGrowthTrainOne = false
    mam.lastPreviewMinerNonce = 0
    mam.autoEquipBestAces = false
    mam.upgradeDamage = false
    mam.upgradeWalkSpeed = false
    mam.upgradeMiningSpeed = false
    mam.keepMoneyReservePct = 0
    mam.maxDamageLevel = 0
    mam.maxWalkSpeedLevel = 0
    mam.maxMiningSpeedLevel = 0
    mam.autoRollMutation = false
    mam.targetMutation = ""
    mam.minerSlotsToRoll = {} -- Ordered array of miner slot keys (e.g. "M1", "M2")

    -- Summon & Enchant configuration (all toggles default OFF)
    mam.autoSummon = false
    mam.autoRollEnchant = false
    mam.targetEnchant = ""
    mam.autoEquipBestEnchants = false
    mam.rollSummonX10 = false

    -- Progress (Research, Upgrades, and Zones) configuration (all toggles default OFF)
    mam.autoResearch = false
    mam.autoUpgradeTapPower = false
    mam.autoBuyMinerSlots = false
    mam.autoUnlockBestZone = false
    mam.autoColossusMaxLevel = false
    mam.travelZone = "Z1 The Underground"
    mam.lastTravelZoneNonce = 0
    mam.autoExpandPlotAnnex = false
    mam.autoEquipBestGear = false
    mam.lastTeleportPlotNonce = 0
    mam.lastTeleportHubNonce = 0

    -- Rewards (Claims, Daily Rewards, and Codes) configuration (all toggles default OFF)
    mam.autoRedeemCodes = false
    mam.autoDailySpin = false
    mam.autoClaimMailbox = false
    mam.autoClaimDailyQuests = false
    mam.autoClaimGroupBuff = false
    mam.autoDeclineGiftRequests = false
    mam.autoEventClaim = false
    mam.smartTrial = false
    mam.autoClaimTrial = false
    mam.customCodeInput = ""
    mam.lastRedeemCodeNonce = 0

    -- Performance & Settings configuration (all toggles default OFF)
    mam.antiAfk = false
    mam.fpsBoost = false
    mam.lowGraphics = false
    mam.autoReconnect = false
    mam._evWindowStart = 0
    mam._evWindowCount = 0
    mam._evLastAt = 0
    mam._plotNodesFolder = nil
    mam.autoAcceptTrade = mam.autoAcceptTrade == true
    mam.autoReady = (mam.autoReady == nil) and true or (mam.autoReady == true)
    mam.targetUserId = mam.targetUserId or nil
    mam.targetLabel = mam.targetLabel or "Not selected"
    mam.selectedZoneKey = mam.selectedZoneKey or "NONE"
    mam.selectedZoneKeys = mam.selectedZoneKeys or {} -- Empty = No Selected Zones (default)
    mam.selectedZoneLabel = mam.selectedZoneLabel or "No Selected Zones"
    mam.selectedRarities = mam.selectedRarities or {} -- Multi-select rarity set (empty = all rarities)
    mam.tradeIndexAmountMode = mam.tradeIndexAmountMode or "1" -- "1" (safe default) | "custom" | "all"
    mam.tradeIndexAmount = math.max(1, math.floor(tonumber(mam.tradeIndexAmount) or 1))
    mam.keepDuplicatesOnly = false -- Allow Count >= 1 units (Mythical, Exotic, Limited are typically Count = 1)
    mam.skipEquipped = false -- Include Slot Bar (1, 2, ...) units; only plot Holders & Aces remain protected

    -- Auto Trade Item queue & multi-select state
    mam.itemQueue = mam.itemQueue or {} -- [itemKey] = { key, display, kind, remaining, requested, maxPerTrade }
    mam.selectedItemKeys = mam.selectedItemKeys or {} -- array of keys selected in Multi-Select dropdown
    mam.configAmountTarget = mam.configAmountTarget or "ALL_SELECTED"
    mam.itemAmountInput = mam.itemAmountInput or "1"
    mam.itemStatusText = "Idle — Select items, set amounts, then enable Start Auto Trade Item."

    -- Background anti-spam & rate-limit guards
    local DEFAULT_BATCH_SIZE = 8
    local DEFAULT_TRADE_DELAY = 2.5
    local DEFAULT_REQUEST_TIMEOUT = 25
    local MAX_CONSECUTIVE_FAILS = 5

    -- Isolated per-account Live Batch state (max 8 slots per trade batch; nil = Hide mode)
    -- Shared trade session mutex prevents Auto Trade Index and Auto Trade Item from colliding
    mam.liveBatch = nil
    local tradeSessionOwner = nil -- nil | "INDEX" | "ITEM"

    local function isSenderActive()
        return tradeSessionOwner ~= nil
    end

    local function setLiveBatch(mode, data)
        if type(data) ~= "table" then
            return
        end
        local itemsOut = {}
        if type(data.items) == "table" then
            for i = 1, math.min(DEFAULT_BATCH_SIZE, #data.items) do
                local it = data.items[i]
                if type(it) == "table" then
                    table.insert(itemsOut, {
                        name = tostring(it.display or it.name or it.key or "Item"),
                        quantity = math.max(1, math.floor(tonumber(it.count or it.quantity) or 1)),
                        rarity = it.rarity and tostring(it.rarity) or nil,
                    })
                end
            end
        end
        mam.liveBatch = {
            active = true,
            mode = tostring(mode),
            targetPlayer = data.targetPlayer and tostring(data.targetPlayer) or nil,
            currentZone = data.currentZone and tostring(data.currentZone) or nil,
            zoneQueue = type(data.zoneQueue) == "table" and data.zoneQueue or nil,
            zoneIndex = tonumber(data.zoneIndex) or nil,
            totalZones = tonumber(data.totalZones) or nil,
            currentBatch = math.max(0, math.floor(tonumber(data.currentBatch) or 0)),
            totalBatches = math.max(0, math.floor(tonumber(data.totalBatches) or 0)),
            maxSlots = DEFAULT_BATCH_SIZE,
            stage = tostring(data.stage or "Active"),
            items = itemsOut,
            remainingCount = tonumber(data.remainingCount) or #itemsOut,
            updatedAt = os.time() * 1000,
        }
    end

    local function updateLiveBatchStage(mode, stageText)
        if type(mam.liveBatch) == "table" and mam.liveBatch.active and (not mode or mam.liveBatch.mode == mode) then
            mam.liveBatch.stage = tostring(stageText or "Active")
            mam.liveBatch.updatedAt = os.time() * 1000
        end
    end

    local function clearLiveBatch(mode)
        if type(mam.liveBatch) == "table" and (not mode or mam.liveBatch.mode == mode) then
            mam.liveBatch = nil
        end
    end

    local function notifyFeatureAllComplete(controlKey, title, summaryMsg)
        clearLiveBatch(nil)
        -- User-controlled toggles: NEVER auto-disable remote toggles; only log informational completion event
        if Telemetry and type(Telemetry.pushEvent) == "function" then
            pcall(Telemetry.pushEvent, "INFO", string.format("[%s] %s", tostring(title), tostring(summaryMsg)), nil)
        end
    end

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
    -- Safe Game Module Pre-Loader (Wait for Replication + Non-Poisoning Cache)
    -- Prevents premature require() errors like:
    --   "Items is not a valid member of ReplicatedStorage"
    --   "Requested module experienced an error while loading"
    -- =========================================================================
    local function waitForMamReplication(maxWaitSec)
        if not game:IsLoaded() then
            pcall(function()
                game.Loaded:Wait()
            end)
        end
        local startClk = os.clock()
        local deadline = startClk + (tonumber(maxWaitSec) or 75)
        while STATE.alive() and os.clock() < deadline do
            local lp = Players.LocalPlayer
            local pg = lp and lp:FindFirstChild("PlayerGui")
            local mods = ReplicatedStorage:FindFirstChild("Modules")
            local itemsFolder = ReplicatedStorage:FindFirstChild("Items")
            local guiReadyOrTimedOut = (pg ~= nil) or ((os.clock() - startClk) >= 15)
            if lp and guiReadyOrTimedOut and mods and itemsFolder
                and mods:FindFirstChild("GameState")
                and mods:FindFirstChild("MineConfig") then
                return true
            end
            task.wait(0.25)
        end
        return false
    end

    waitForMamReplication(75)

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
        -- Atomic Anti-Flood Event Pacer (reserves slot BEFORE yielding so concurrent loops never
        -- wake on the same frame and burst GamestateEvent; pauses non-critical remotes during Sell teleport)
        local evStr = tostring(eventName or "")
        local isCritical = evStr:sub(1, 9) == "MineTrade"
            or evStr == "MineSellItems"
            or evStr == "MineTeleport"
            or evStr == "MineRespondGift"
            or evStr == "RespondGift"
        if not isCritical then
            if sellTravelActive then
                local waitEnd = os.clock() + 3.0
                while STATE.alive() and sellTravelActive and os.clock() < waitEnd do
                    task.wait(0.15)
                end
                if not STATE.alive() then
                    return false, "Module stopped"
                end
            end
            local now = os.clock()
            local slotAt = math.max(now, mam._evNextSlotAt or 0)
            mam._evNextSlotAt = slotAt + 0.14
            local delaySec = slotAt - now
            if delaySec > 0.005 then
                task.wait(delaySec)
            end
            if not STATE.alive() then
                return false, "Module stopped"
            end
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
        Mythical = 6,
        Mythic = 6,
        Exotic = 7,
        Limited = 8,
        Exclusive = 9,
        Scaled = 10,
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
    -- Inventory, Slot Bar (Hotbar 1, 2, ...), Locked Plot/Aces & Index Inspection
    -- =========================================================================
    local function getHotbarSlotMap(mg)
        local slotByKey = {}
        if type(mg) ~= "table" or type(mg.Hotbar) ~= "table" then
            return slotByKey
        end
        for slotKey, itemKey in pairs(mg.Hotbar) do
            if type(itemKey) == "string" and itemKey ~= "" and slotByKey[itemKey] == nil then
                slotByKey[itemKey] = slotKey
            end
        end
        return slotByKey
    end

    -- Only plot-placed Holders and Aces are locked; Slot Bar (mg.Hotbar 1, 2, ...) is ALWAYS synced & tradeable
    local function getLockedEquippedKeySet(mg)
        local set = {}
        if type(mg) ~= "table" then
            return set
        end
        if type(mg.Aces) == "table" then
            for _, v in pairs(mg.Aces) do
                if type(v) == "string" and v ~= "" then
                    set[v] = true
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

    -- Collect unique tradeable units from BOTH Inventory AND Slot Bar (1, 2, ... / mg.Hotbar)
    local function collectTradeableUnits(targetUserId, zoneKeyFilter)
        local mg = getMineData()
        local inv = getModule("MineInventory")
        local cfg = getModule("MineConfig")
        if not mg or not inv or type(inv.Collect) ~= "function" then
            return {}, 0, 0
        end

        local ok, rawEntries = pcall(inv.Collect, mg, "All")
        if not ok or type(rawEntries) ~= "table" then
            return {}, 0, 0
        end

        -- Unify Inventory entries with Slot Bar (mg.Hotbar 1, 2, ...) without duplicates
        local entries = {}
        local seenEntryKeys = {}
        for _, e in ipairs(rawEntries) do
            if type(e) == "table" and type(e.Key) == "string" and e.Key ~= "" and not seenEntryKeys[e.Key] then
                seenEntryKeys[e.Key] = true
                table.insert(entries, e)
            end
        end

        local hotbarSlotByKey = getHotbarSlotMap(mg)
        if type(inv.Resolve) == "function" then
            local extraHotbarEntries = {}
            for itemKey in pairs(hotbarSlotByKey) do
                if not seenEntryKeys[itemKey] then
                    local okRes, resolved = pcall(inv.Resolve, mg, itemKey)
                    if okRes and type(resolved) == "table" and type(resolved.Key) == "string" and resolved.Key ~= "" then
                        seenEntryKeys[resolved.Key] = true
                        table.insert(extraHotbarEntries, resolved)
                    end
                end
            end
            if #extraHotbarEntries > 0 then
                local untradeMod = getModule("MineUntradeable")
                if untradeMod and type(untradeMod.Annotate) == "function" then
                    pcall(untradeMod.Annotate, mg, extraHotbarEntries)
                end
                for _, e in ipairs(extraHotbarEntries) do
                    table.insert(entries, e)
                end
            end
        end

        zoneKeyFilter = zoneKeyFilter or mam.selectedZoneKey or "ALL"
        local lockedSet = getLockedEquippedKeySet(mg)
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

                local matchesZone = false
                if type(zoneKeyFilter) == "table" then
                    matchesZone = (zoneKeyFilter.ALL == true) or (zoneKeyFilter[entryZoneKey] == true)
                elseif zoneKeyFilter == "ALL" then
                    matchesZone = true
                elseif type(mam.selectedZoneKeys) == "table" and next(mam.selectedZoneKeys) ~= nil and zoneKeyFilter == mam.selectedZoneKey then
                    matchesZone = (mam.selectedZoneKeys.ALL == true) or (mam.selectedZoneKeys[entryZoneKey] == true)
                else
                    matchesZone = (entryZoneKey == zoneKeyFilter)
                end

                local unitRarityLow = string.lower(tostring(e.Rarity or "Common"))
                if unitRarityLow == "mythic" then
                    unitRarityLow = "mythical"
                end
                local matchesRarity = true
                if type(mam.selectedRarities) == "table" and next(mam.selectedRarities) ~= nil then
                    matchesRarity = mam.selectedRarities[unitRarityLow] == true
                end

                if matchesZone and matchesRarity then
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
                    local sendMode = tostring(mam.tradeIndexAmountMode or "1")
                    local minNeeded = 1

                    if canStack
                        and tradeable >= minNeeded
                        and not lockedSet[e.Key]
                        and not sentBucket[unitName]
                    then
                        local maxPerTrade = (cfg and tonumber(cfg.TradeMaxCount)) or 999
                        local sendQty = 1
                        if sendMode == "all" then
                            sendQty = math.max(1, math.min(tradeable, maxPerTrade))
                        elseif sendMode == "custom" then
                            local want = math.max(1, math.floor(tonumber(mam.tradeIndexAmount) or 1))
                            sendQty = math.max(1, math.min(want, tradeable, maxPerTrade))
                        else
                            sendQty = 1
                        end

                        local hotbarSlot = hotbarSlotByKey[e.Key]
                        local inHotbar = hotbarSlot ~= nil
                        local existing = byUnitName[unitName]
                        local isPlain = (e.Key == unitName)
                        local shouldReplace = false
                        if not existing then
                            shouldReplace = true
                        elseif isPlain ~= existing.isPlain then
                            -- Always prefer plain (base Lv.1) stack over leveled/variant units to protect upgraded units
                            shouldReplace = isPlain
                        elseif tradeable ~= existing.tradeable then
                            -- Prefer stack with higher tradeable quantity (best for Send Qty 1 / Custom / All)
                            shouldReplace = tradeable > existing.tradeable
                        elseif (not inHotbar) and existing.inHotbar then
                            -- Tie-breaker: prefer Inventory over Slot Bar when plain status & quantity are equal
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
                                zone = tonumber(e.Zone) or 0,
                                zoneKey = entryZoneKey,
                                isPlain = isPlain,
                                inHotbar = inHotbar,
                                hotbarSlot = hotbarSlot,
                                source = inHotbar and ("Slot " .. tostring(hotbarSlot)) or "Inventory",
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
            local structuredItems = {}
            for _, u in ipairs(entry.units) do
                local q = math.max(1, tonumber(u.count) or 1)
                totalQty = totalQty + q
                table.insert(structuredItems, {
                    name = tostring(u.display or u.name or u.key or "Unit"),
                    quantity = q,
                    rarity = tostring(u.rarity or (entry.zoneLabel == "Item Trade" and "ITEM" or "UNIT")),
                })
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
                    items = structuredItems,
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

    -- Incoming request queue (MineTradeShowRequest(senderName, senderUserId, requestId))
    local pendingRequestQueue = {} -- FIFO array of { requestId, senderUserId, senderName, receivedAt }
    local respondedRequestIds = {}
    local activeOutgoingRequestTargetId = nil
    local eventUnsubscribes = {}

    -- Forward declarations
    local updateStatusQueueCard
    local setTradeStatus
    local refreshPlayerList
    local tryAutoReadyStep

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

    local function prunePendingRequestQueue()
        local now = os.clock()
        for i = #pendingRequestQueue, 1, -1 do
            local r = pendingRequestQueue[i]
            if not r or type(r.requestId) ~= "number" or respondedRequestIds[r.requestId] or (now - (r.receivedAt or 0) > 25) then
                table.remove(pendingRequestQueue, i)
            end
        end
    end

    local function tryAutoAcceptPendingRequest()
        if not STATE.alive() or not (mam.autoAcceptTrade or mam.autoDetectPrivateServerPlayer) then
            return false
        end
        if currentSession ~= nil then
            return false
        end
        if LocalPlayer:GetAttribute("MineTradeSettling") == true then
            return false
        end
        prunePendingRequestQueue()
        if #pendingRequestQueue == 0 then
            return false
        end

        local chosenIdx = nil
        local chosenReq = nil

        -- Prioritize simultaneous-request partner first to break deadlocks immediately
        if activeOutgoingRequestTargetId then
            for idx, r in ipairs(pendingRequestQueue) do
                if r.senderUserId == activeOutgoingRequestTargetId then
                    chosenIdx = idx
                    chosenReq = r
                    break
                end
            end
        end

        -- If another batch owns the trade lock and this isn't our outgoing target, wait
        if not chosenReq then
            if tradeSessionOwner ~= nil then
                return false
            end
            for idx, r in ipairs(pendingRequestQueue) do
                local allowedSender = true
                if not mam.autoDetectPrivateServerPlayer and mam.targetUserId and r.senderUserId and r.senderUserId ~= mam.targetUserId then
                    allowedSender = false
                end
                if allowedSender then
                    chosenIdx = idx
                    chosenReq = r
                    break
                end
            end
        end

        if not chosenReq or not chosenIdx then
            return false
        end

        table.remove(pendingRequestQueue, chosenIdx)
        respondedRequestIds[chosenReq.requestId] = true

        -- If Private Server Auto-Detect is ON and we have no target yet, lock onto the sender
        if mam.autoDetectPrivateServerPlayer and chosenReq.senderUserId and not mam.targetUserId then
            local sp = findPlayerByUserId(chosenReq.senderUserId)
            if sp then
                mam.targetUserId = sp.UserId
                mam.targetLabel = formatPlayerOption(sp) .. " (Auto-Detected)"
            end
        end

        local ok = sendGameEvent("MineTradeRespond", true, chosenReq.requestId)
        if ok then
            hideTradeRequestFrame()
            if not isSenderActive() and setTradeStatus then
                setTradeStatus(string.format("Accepted trade request from %s.", tostring(chosenReq.senderName or "Player")))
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
    local lastPartnerOfferSig = ""
    local lastPartnerOfferChangeAt = 0

    local function buildOfferSignature(tbl)
        if type(tbl) ~= "table" then
            return ""
        end
        local parts = {}
        for k, cnt in pairs(tbl) do
            local qty = math.floor(tonumber(cnt) or 0)
            if qty > 0 then
                table.insert(parts, tostring(k) .. "=" .. tostring(qty))
            end
        end
        if #parts == 0 then
            return ""
        end
        table.sort(parts)
        return table.concat(parts, ";")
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
            activeOutgoingRequestTargetId = nil
            lastSessionSnapshot = nil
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

        -- Event-driven Auto Ready / Confirm trigger for immediate response
        if (mam.autoReady or mam.autoDetectPrivateServerPlayer) and type(tryAutoReadyStep) == "function" then
            local waitDelay = math.max(0.03, math.max(tonumber(session.ReadyAfter) or 0, tonumber(session.ConfirmAfter) or 0) + 0.04)
            if partnerOfferChanged and not session.ThemReady then
                waitDelay = math.max(waitDelay, 0.95)
            end
            task.delay(waitDelay, function()
                if STATE.alive() and (mam.autoReady or mam.autoDetectPrivateServerPlayer) then
                    pcall(tryAutoReadyStep)
                end
            end)
        end

        -- Save live incoming offer snapshot for passive receiver logging
        if not isSenderActive() then
            local gotUnits = {}
            if type(session.Get) == "table" then
                for k, cnt in pairs(session.Get) do
                    local qty = math.floor(tonumber(cnt) or 0)
                    if qty > 0 then
                        local name = tostring(k):match("^([^|]+)") or tostring(k)
                        table.insert(gotUnits, { key = k, name = name, display = name, count = qty })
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

        local reasonLow = type(reason) == "string" and string.lower(reason) or ""
        local closedOk = wasSaving
            or reasonLow:find("complete", 1, true) ~= nil
            or reasonLow:find("success", 1, true) ~= nil
            or reasonLow:find("done", 1, true) ~= nil

        -- If passive receiver completed an incoming live trade, record it in history
        if not isSenderActive() and lastSessionSnapshot and lastSessionSnapshot.sessionId == sessionId then
            local snap = lastSessionSnapshot
            lastSessionSnapshot = nil
            if closedOk and #snap.gotUnits > 0 then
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
                    setTradeStatus(string.format("Received %d live stack%s from @%s.", #snap.gotUnits, #snap.gotUnits == 1 and "" or "s", snap.partnerName))
                end
            end
        end

        -- Drain any queued incoming trade requests once settling finishes
        if (mam.autoAcceptTrade or mam.autoDetectPrivateServerPlayer) and #pendingRequestQueue > 0 then
            task.delay(0.35, function()
                if STATE.alive() then
                    tryAutoAcceptPendingRequest()
                end
            end)
        end
    end)

    -- Exact game event from MineTradeClient: MineTradeShowRequest(senderName, senderUserId, requestId)
    bindGameEvent("MineTradeShowRequest", function(senderName, senderUserId, requestId)
        if type(requestId) ~= "number" or respondedRequestIds[requestId] then
            return
        end
        if currentSession ~= nil then
            return
        end
        prunePendingRequestQueue()
        local sUid = tonumber(senderUserId)
        -- Deduplicate by requestId or replace older request from same sender
        for i = #pendingRequestQueue, 1, -1 do
            local existing = pendingRequestQueue[i]
            if existing.requestId == requestId or (sUid and existing.senderUserId == sUid) then
                table.remove(pendingRequestQueue, i)
            end
        end
        if #pendingRequestQueue >= 10 then
            table.remove(pendingRequestQueue, 1)
        end
        table.insert(pendingRequestQueue, {
            requestId = requestId,
            senderUserId = sUid,
            senderName = tostring(senderName or "Player"),
            receivedAt = os.clock(),
        })
        if mam.autoAcceptTrade or mam.autoDetectPrivateServerPlayer then
            -- Deterministic simultaneous-request tie-breaker: lower UserId accepts immediately, higher waits 0.15s
            local delaySec = 0.05
            if activeOutgoingRequestTargetId and sUid == activeOutgoingRequestTargetId then
                delaySec = (LocalPlayer.UserId < sUid) and 0.02 or 0.15
            end
            task.delay(delaySec, function()
                if STATE.alive() and (mam.autoAcceptTrade or mam.autoDetectPrivateServerPlayer) then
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

    tryAutoReadyStep = function()
        if not STATE.alive() or not (mam.autoReady or mam.autoDetectPrivateServerPlayer) then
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
        if now - lastReadyActionAt < 0.2 then
            return
        end

        local revKey = tostring(s.SessionId) .. ":" .. tostring(s.Revision or 0)

        if s.Stage == "negotiate" then
            if s.MeReady then
                return
            end
            if now < (sessionReadyAfterAt + 0.05) then
                return
            end
            -- If a sender mode is active, ensure server acknowledged our last added item
            if isSenderActive() and (tonumber(s.LastEditId) or 0) < lastBatchSentEditId then
                return
            end
            -- Two-way staging guard: if partner is still actively staging slots (e.g. Redfinger/Android),
            -- wait 0.9s after their last offer change (or until s.ThemReady) to avoid Ready spam & revision resets
            if not s.ThemReady and countOfferStacks(s.Get) > 0 and (now - lastPartnerOfferChangeAt) < 0.9 then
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
            if now < (sessionConfirmAfterAt + 0.05) then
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
            while STATE.alive() and (mam.autoReady or mam.autoDetectPrivateServerPlayer) and autoReadyRunToken == token do
                pcall(tryAutoReadyStep)
                task.wait(0.2)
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
        if tradeSessionOwner == "INDEX" then
            tradeSessionOwner = nil
            isAddingBatchItems = false
        end
        clearLiveBatch("AUTO_TRADE_INDEX")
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

    local function executeOneTradeBatch(targetPlayer, zoneLabel, batch, batchNum, totalBatches, token, isValidOverride, modeTag)
        local targetInfo = {
            userId = targetPlayer.UserId,
            name = targetPlayer.Name,
            displayName = targetPlayer.DisplayName,
        }
        local batchLabel = string.format("Batch %d/%d", batchNum, math.max(batchNum, totalBatches))
        local activeMode = modeTag or "AUTO_TRADE_INDEX"

        local function isStillValid()
            if type(isValidOverride) == "function" then
                return isValidOverride()
            end
            return STATE.alive() and mam.autoTradeIndex and autoTradeRunToken == token and targetPlayer.Parent ~= nil
        end

        -- 0. Safely release Slot Bar (Hotbar 1, 2, ...) units that are held in hand or fully traded before opening trade
        if not currentSession and type(batch) == "table" and #batch > 0 then
            local mgPre = getMineData()
            local hotbarMapPre = getHotbarSlotMap(mgPre)
            local releasedAny = false
            for _, u in ipairs(batch) do
                if not isStillValid() then
                    return "stopped", "Stopped by user / target left"
                end
                local slotKey = (type(u) == "table" and type(u.key) == "string") and hotbarMapPre[u.key] or nil
                if slotKey ~= nil then
                    local isHeld = mgPre and mgPre.Equipped == u.key
                    local sendQty = math.max(1, math.floor(tonumber(u.count) or 1))
                    local stockAvail = tonumber(u.tradeable) or (mgPre and type(mgPre.Characters) == "table" and tonumber(mgPre.Characters[u.key])) or sendQty
                    if isHeld or sendQty >= stockAvail then
                        updateLiveBatchStage(activeMode, string.format("Moving Slot %s to Inventory", tostring(slotKey)))
                        sendGameEvent("MineAssignHotbar", slotKey, "")
                        releasedAny = true
                        local waitDeadline = os.clock() + 0.6
                        while isStillValid() and os.clock() < waitDeadline do
                            local mgNow = getMineData()
                            if not mgNow or type(mgNow.Hotbar) ~= "table" or mgNow.Hotbar[slotKey] ~= u.key then
                                break
                            end
                            task.wait(0.1)
                        end
                    end
                end
            end
            if releasedAny and isStillValid() then
                task.wait(0.15)
            end
        end

        -- 1. Send MineTradeRequest if not already in a trade session with the target
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            -- First check if target already sent us an incoming trade request (avoids simultaneous collision)
            activeOutgoingRequestTargetId = targetPlayer.UserId
            if tryAutoAcceptPendingRequest() then
                local waitOpen = os.clock() + 3.0
                while isStillValid() and os.clock() < waitOpen do
                    if currentSession and currentSession.PartnerUserId == targetPlayer.UserId then
                        break
                    end
                    task.wait(0.1)
                end
            end
        end
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            local okPlayer, playerReason = getPlayerTradeStatus(targetPlayer)
            if not okPlayer then
                activeOutgoingRequestTargetId = nil
                updateLiveBatchStage(activeMode, "Waiting for target")
                setTradeStatus(string.format("[%s] Waiting for target: %s", batchLabel, tostring(playerReason)))
                return "wait", playerReason
            end

            updateLiveBatchStage(activeMode, "Requesting trade")
            setTradeStatus(string.format("[%s] Sending trade request to %s (%d units)...", batchLabel, formatPlayerTag(targetPlayer), #batch))
            activeOutgoingRequestTargetId = targetPlayer.UserId
            local sentOk, sendErr = sendGameEvent("MineTradeRequest", targetPlayer.UserId)
            if not sentOk then
                activeOutgoingRequestTargetId = nil
                recordTradeHistory(targetInfo, zoneLabel, batch, "Failed", tostring(sendErr), batchLabel)
                return "failed", tostring(sendErr)
            end

            local deadline = os.clock() + DEFAULT_REQUEST_TIMEOUT
            while isStillValid() and os.clock() < deadline do
                if currentSession and currentSession.PartnerUserId == targetPlayer.UserId then
                    break
                end
                if #pendingRequestQueue > 0 then
                    tryAutoAcceptPendingRequest()
                end
                task.wait(0.1)
            end
            activeOutgoingRequestTargetId = nil

            if not isStillValid() then
                return "stopped", "Stopped by user / target left"
            end

            if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
                recordTradeHistory(targetInfo, zoneLabel, batch, "Timeout", "Target did not respond (" .. DEFAULT_REQUEST_TIMEOUT .. "s)", batchLabel)
                setTradeStatus(string.format("[%s] Timeout — target did not accept the request.", batchLabel))
                return "timeout", "Request timeout"
            end
        end
        activeOutgoingRequestTargetId = nil

        local activeSessionId = currentSession.SessionId
        sessionReachedSaving = false
        lastClosedReason = nil
        lastReadySentKey = nil
        lastConfirmSentKey = nil

        -- 2. Negotiate stage: add batch units (1x per unique unit) while holding Auto Ready guard
        isAddingBatchItems = true
        updateLiveBatchStage(activeMode, string.format("Staging 0/%d slots", #batch))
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
            local sendQty = math.max(1, math.floor(tonumber(unit.count) or 1))
            sendGameEvent("MineTradeSetItem", unit.key, sendQty, activeSessionId, editSeq)
            updateLiveBatchStage(activeMode, string.format("Staging %d/%d slots", idx, #batch))
            setTradeStatus(string.format("[%s] Adding unit %d/%d: %s", batchLabel, idx, #batch, unit.display))
            task.wait(0.26)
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
                updateLiveBatchStage(activeMode, "Negotiating — Ready")
                if mam.autoReady or mam.autoDetectPrivateServerPlayer then
                    tryAutoReadyStep()
                    setTradeStatus(string.format("[%s] Negotiate — Ready sent, waiting for partner...", batchLabel))
                else
                    setTradeStatus(string.format("[%s] Units loaded — Click Ready (or enable Auto Ready)...", batchLabel))
                end
            elseif stage == "confirm" then
                updateLiveBatchStage(activeMode, currentSession.MeConfirmed and "Confirmed — Waiting partner" or "Confirming trade")
                if mam.autoReady or mam.autoDetectPrivateServerPlayer then
                    tryAutoReadyStep()
                    setTradeStatus(currentSession.MeConfirmed
                        and string.format("[%s] Confirmed — waiting for partner...", batchLabel)
                        or string.format("[%s] Confirm — waiting for review timer...", batchLabel))
                else
                    setTradeStatus(string.format("[%s] Confirm stage — Click Confirm (or enable Auto Ready)...", batchLabel))
                end
            elseif stage == "countdown" then
                sessionReachedSaving = true
                updateLiveBatchStage(activeMode, "Finalizing countdown")
                setTradeStatus(string.format("[%s] Countdown — finalizing trade...", batchLabel))
            elseif stage == "saving" then
                sessionReachedSaving = true
                updateLiveBatchStage(activeMode, "Saving trade")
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
            if activeMode == "AUTO_TRADE_INDEX" then
                local bucket = getTargetBucket(targetPlayer.UserId)
                for _, u in ipairs(batch) do
                    bucket[u.name] = true
                end
            end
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

    local function getOrderedActiveZones()
        local list = {}
        local seen = {}
        if mam.selectedZoneKey == "NONE" or type(mam.selectedZoneKeys) ~= "table" or next(mam.selectedZoneKeys) == nil then
            return list
        end

        local useAll = (mam.selectedZoneKeys.ALL == true)

        if useAll then
            for k, info in pairs(zoneByKey) do
                if type(k) == "string" and k ~= "ALL" and not seen[k] then
                    seen[k] = true
                    local num = tonumber(k:match("(%d+)")) or 999
                    table.insert(list, {
                        key = k,
                        num = num,
                        label = (type(info) == "table" and info.label) or ("Zone " .. tostring(num)),
                    })
                end
            end
        else
            for k, enabled in pairs(mam.selectedZoneKeys) do
                if enabled == true and type(k) == "string" and k ~= "ALL" and not seen[k] then
                    seen[k] = true
                    local info = zoneByKey[k]
                    local num = tonumber(k:match("(%d+)")) or 999
                    table.insert(list, {
                        key = k,
                        num = num,
                        label = (type(info) == "table" and info.label) or ("Zone " .. tostring(num)),
                    })
                end
            end
        end

        table.sort(list, function(a, b)
            if a.num ~= b.num then
                return a.num < b.num
            end
            return tostring(a.key) < tostring(b.key)
        end)

        return list
    end

    -- Forward declaration for Trade Priority & Shared Session Mutex coordinator
    local canRunTradeMode

    local autoTradeToggle
    local function startAutoTradeLoop()
        autoTradeRunToken = autoTradeRunToken + 1
        local token = autoTradeRunToken

        -- Fresh run: clear stale sent-index tracking so past trades/tests never skip valid units
        table.clear(mam.sentIndexByTarget)

        STATE.spawn(function()
            local consecutiveFails = 0
            local completedBatches = 0
            local totalUnitsTradedInRun = 0
            local announcedComplete = false
            local lastTargetUid = nil

            while STATE.alive() and mam.autoTradeIndex and autoTradeRunToken == token do
                local ready, readyErr = isTradingReady()
                local orderedZones = getOrderedActiveZones()
                if not ready then
                    updateLiveBatchStage("AUTO_TRADE_INDEX", "Paused — " .. tostring(readyErr))
                    setTradeStatus("Paused — " .. tostring(readyErr))
                    task.wait(2.0)
                elseif #orderedZones == 0 then
                    -- Explicit No Selected Zones guard: NEVER mark complete or trade all zones
                    clearLiveBatch("AUTO_TRADE_INDEX")
                    setTradeStatus("Waiting — No Selected Zones. Select at least 1 zone in Remote Control.")
                    task.wait(2.0)
                elseif not mam.targetUserId then
                    if mam.autoDetectPrivateServerPlayer then
                        refreshPlayerList()
                    end
                    clearLiveBatch("AUTO_TRADE_INDEX")
                    setTradeStatus(mam.autoDetectPrivateServerPlayer
                        and "Waiting — Auto-detecting player in Private Server..."
                        or "Waiting — Select a Target Player first.")
                    task.wait(1.5)
                else
                    local targetPlayer = findPlayerByUserId(mam.targetUserId)
                    if not targetPlayer then
                        if mam.autoDetectPrivateServerPlayer then
                            mam.targetUserId = nil
                            mam.targetLabel = "Waiting for player in Private Server..."
                            refreshPlayerList()
                            clearLiveBatch("AUTO_TRADE_INDEX")
                            setTradeStatus("Target left — Waiting for next player in Private Server...")
                            task.wait(1.5)
                            continue
                        end
                        setTradeStatus("Target left the server. Auto Trade stopped.")
                        STATE.notify("Auto Trade Index", "Target player left the server.", 3)
                        clearLiveBatch("AUTO_TRADE_INDEX")
                        stopAutoTrade("Target left server")
                        if autoTradeToggle and autoTradeToggle.Set then
                            pcall(function() autoTradeToggle:Set(false) end)
                        end
                        break
                    end

                    if lastTargetUid ~= targetPlayer.UserId then
                        lastTargetUid = targetPlayer.UserId
                        announcedComplete = false
                        consecutiveFails = 0
                    end

                    -- Coordinate with Trade Priority & Shared Trade Mutex before starting a batch
                    if type(canRunTradeMode) == "function" then
                        local allowed, waitReason = canRunTradeMode("INDEX", targetPlayer.UserId)
                        if not allowed then
                            if tradeSessionOwner == nil then
                                clearLiveBatch("AUTO_TRADE_INDEX")
                            end
                            setTradeStatus(waitReason or "Waiting for priority queue...")
                            task.wait(1.0)
                            continue
                        end
                    end

                    -- Strict Ascending Zone Order: process smallest zone number first until 100% finished
                    local zoneLabelsQueue = {}
                    for _, z in ipairs(orderedZones) do
                        table.insert(zoneLabelsQueue, z.label)
                    end

                    local activeZone = nil
                    local activeZoneIdx = 1
                    local eligible = {}
                    for zIdx, zInfo in ipairs(orderedZones) do
                        local zEligible = collectTradeableUnits(targetPlayer.UserId, zInfo.key)
                        if #zEligible > 0 then
                            activeZone = zInfo
                            activeZoneIdx = zIdx
                            eligible = zEligible
                            break
                        end
                    end
                    updateStatusQueueCard()

                    if not activeZone or #eligible == 0 then
                        -- In Private Server Auto-Detect mode, rotate to any other player in server who still has pending Index units
                        if mam.autoDetectPrivateServerPlayer then
                            local rotated = false
                            for _, otherP in ipairs(Players:GetPlayers()) do
                                if otherP ~= LocalPlayer and otherP.UserId ~= targetPlayer.UserId then
                                    for _, zInfo in ipairs(orderedZones) do
                                        if #collectTradeableUnits(otherP.UserId, zInfo.key) > 0 then
                                            mam.targetUserId = otherP.UserId
                                            mam.targetLabel = formatPlayerOption(otherP) .. " (Auto-Detected)"
                                            announcedComplete = false
                                            rotated = true
                                            break
                                        end
                                    end
                                end
                                if rotated then break end
                            end
                            if rotated then
                                task.wait(0.5)
                                continue
                            end
                        end
                        clearLiveBatch("AUTO_TRADE_INDEX")
                        local summaryMsg = completedBatches > 0
                            and string.format("All Complete! Sent %d units across %d batch%s (%s). Standing by (toggle ON).",
                                totalUnitsTradedInRun, completedBatches, completedBatches == 1 and "" or "es", tostring(mam.selectedZoneLabel))
                            or ("All Complete! No eligible units left in " .. tostring(mam.selectedZoneLabel) .. ". Standing by (toggle ON).")
                        setTradeStatus(summaryMsg)
                        if not announcedComplete then
                            announcedComplete = true
                            STATE.notify("Auto Trade Index", summaryMsg, 4)
                            notifyFeatureAllComplete("autoTradeIndex", "Auto Trade Index", summaryMsg)
                        end
                        task.wait(3.0)
                        continue
                    end
                    announcedComplete = false

                    local maxStacks = math.min(DEFAULT_BATCH_SIZE, math.max(1, getTradeMaxStacks()))
                    local remainingBatchesInZone = math.ceil(#eligible / maxStacks)
                    local currentBatchNum = completedBatches + 1
                    local totalPlannedBatches = completedBatches + remainingBatchesInZone

                    local batch = {}
                    for i = 1, math.min(maxStacks, #eligible) do
                        table.insert(batch, eligible[i])
                    end

                    tradeSessionOwner = "INDEX"
                    setLiveBatch("AUTO_TRADE_INDEX", {
                        targetPlayer = targetPlayer.Name,
                        currentZone = activeZone.label,
                        zoneQueue = zoneLabelsQueue,
                        zoneIndex = activeZoneIdx,
                        totalZones = #orderedZones,
                        currentBatch = currentBatchNum,
                        totalBatches = totalPlannedBatches,
                        stage = "Starting batch",
                        items = batch,
                        remainingCount = #eligible,
                    })

                    local outcome = executeOneTradeBatch(targetPlayer, activeZone.label, batch, currentBatchNum, totalPlannedBatches, token, nil, "AUTO_TRADE_INDEX")
                    if tradeSessionOwner == "INDEX" then
                        tradeSessionOwner = nil
                    end
                    updateStatusQueueCard()

                    if outcome == "success" then
                        consecutiveFails = 0
                        completedBatches = completedBatches + 1
                        totalUnitsTradedInRun = totalUnitsTradedInRun + #batch

                        local remainingInZone = collectTradeableUnits(targetPlayer.UserId, activeZone.key)
                        if STATE.alive() and mam.autoTradeIndex and autoTradeRunToken == token then
                            if #remainingInZone > 0 then
                                updateLiveBatchStage("AUTO_TRADE_INDEX", "Settling before next batch")
                                setTradeStatus(string.format(
                                    "Batch %d done (%d units left in %s) — Preparing next batch...",
                                    completedBatches, #remainingInZone, tostring(activeZone.label)
                                ))
                            else
                                updateLiveBatchStage("AUTO_TRADE_INDEX", "Zone complete — Advancing next zone")
                                setTradeStatus(string.format(
                                    "Zone %s complete — Checking next zone in ascending order...",
                                    tostring(activeZone.label)
                                ))
                            end
                            waitForSettleBetweenBatches(targetPlayer, function()
                                return mam.autoTradeIndex and autoTradeRunToken == token
                            end, 10)
                            task.wait(DEFAULT_TRADE_DELAY)
                        end
                    elseif outcome == "stopped" then
                        clearLiveBatch("AUTO_TRADE_INDEX")
                        break
                    elseif outcome == "wait" then
                        task.wait(2.0)
                    else
                        consecutiveFails = consecutiveFails + 1
                        if consecutiveFails >= MAX_CONSECUTIVE_FAILS then
                            if mam.wantAutoTradeIndex then
                                consecutiveFails = 0
                                updateLiveBatchStage("AUTO_TRADE_INDEX", "Cooldown 8.0s (retrying)")
                                setTradeStatus("Transient trade failures — cooling down 8.0s before retrying...")
                                task.wait(8.0)
                            else
                                local stopMsg = string.format("Stopped after %d consecutive failed/cancelled attempts.", consecutiveFails)
                                STATE.notify("Auto Trade Index", stopMsg, 4)
                                clearLiveBatch("AUTO_TRADE_INDEX")
                                stopAutoTrade(stopMsg)
                                if autoTradeToggle and autoTradeToggle.Set then
                                    pcall(function() autoTradeToggle:Set(false) end)
                                end
                                break
                            end
                        else
                            local backoff = math.min(12, DEFAULT_TRADE_DELAY + consecutiveFails * 1.5)
                            updateLiveBatchStage("AUTO_TRADE_INDEX", string.format("Cooldown %.1fs (%d/%d)", backoff, consecutiveFails, MAX_CONSECUTIVE_FAILS))
                            setTradeStatus(string.format("Cooling down %.1fs before retry (%d/%d)...", backoff, consecutiveFails, MAX_CONSECUTIVE_FAILS))
                            task.wait(backoff)
                        end
                    end
                end
            end
            clearLiveBatch("AUTO_TRADE_INDEX")
        end)
    end

    -- =========================================================================
    -- Auto Trade Item Engine (Multi-Item, Custom Amounts, Multi-Batch Chaining)
    -- =========================================================================
    local autoTradeItemRunToken = 0
    local autoTradeItemToggle = nil
    local itemStatusQueuePara = nil

    local function syncItemQueueFromProfileRules()
        if type(mam.tradeItemRulesRaw) ~= "table" then
            return
        end
        local allItems = collectTradeableItems()
        for _, rule in ipairs(mam.tradeItemRulesRaw) do
            if type(rule) == "table" and rule.enabled == true then
                local wantName = string.lower(tostring(rule.name or "")):gsub("^%s+", ""):gsub("%s+$", "")
                local rawAmt = math.max(0, math.floor(tonumber(rule.amount) or 0))
                local sendAll = (rawAmt <= 0)
                if wantName ~= "" then
                    local matchedInv = nil
                    for _, inv in ipairs(allItems) do
                        local dispLow = string.lower(tostring(inv.display or ""))
                        local keyLow = string.lower(tostring(inv.key or ""))
                        if dispLow == wantName or keyLow == wantName then
                            matchedInv = inv
                            break
                        end
                    end
                    if not matchedInv then
                        for _, inv in ipairs(allItems) do
                            local dispLow = string.lower(tostring(inv.display or ""))
                            if dispLow:find(wantName, 1, true) then
                                matchedInv = inv
                                break
                            end
                        end
                    end
                    if matchedInv and (matchedInv.stock or 0) > 0 then
                        local existing = mam.itemQueue[matchedInv.key]
                        if not existing then
                            mam.itemQueue[matchedInv.key] = {
                                key = matchedInv.key,
                                display = matchedInv.display,
                                kind = matchedInv.kind,
                                requested = sendAll and 0 or rawAmt,
                                remaining = sendAll and matchedInv.stock or rawAmt,
                                sendAll = sendAll,
                                maxPerTrade = matchedInv.maxPerTrade or 999,
                            }
                        elseif sendAll then
                            existing.sendAll = true
                            existing.remaining = matchedInv.stock
                            existing.maxPerTrade = matchedInv.maxPerTrade or existing.maxPerTrade or 999
                        end
                    end
                end
            end
        end
    end

    local function getOrderedItemQueue()
        local list = {}
        for _, q in pairs(mam.itemQueue) do
            if type(q) == "table" and (q.sendAll == true or (tonumber(q.remaining) or 0) > 0) then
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
        if tradeSessionOwner == "ITEM" then
            tradeSessionOwner = nil
            isAddingBatchItems = false
        end
        clearLiveBatch("AUTO_TRADE_ITEM")
        if reason then
            setItemTradeStatus("Stopped — " .. tostring(reason))
        end
    end

    local function buildNextItemBatch()
        syncItemQueueFromProfileRules()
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
            local desired = q.sendAll and liveStock or math.floor(tonumber(q.remaining) or 0)
            local sendAmt = math.min(desired, liveStock, maxPer)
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

    -- FIX 6: Count claimable Index Rewards & enforce 10-15s sync barrier between Auto Trade Index -> Auto Trade Item
    local indexPriorityDoneAt = 0
    local INDEX_TO_ITEM_DELAY_SEC = 12
    local lastInlineIndexClaimAt = 0

    local function countClaimableIndexRewards()
        local mirc = getModule("MineIndexRewardsConfig")
        local mg = getMineData()
        if type(mirc) ~= "table" or not mg or type(mirc.Keys) ~= "function" or type(mirc.State) ~= "function" then
            return 0
        end
        local okKeys, categories = pcall(mirc.Keys)
        if not okKeys or type(categories) ~= "table" then
            return 0
        end
        local pending = 0
        for _, catKey in ipairs(categories) do
            local okState, st = pcall(mirc.State, mg, catKey)
            if okState and type(st) == "table" and type(st.Track) == "table" then
                for _, tier in ipairs(st.Track) do
                    if type(tier) == "table" and tier.Reached == true and tier.Claimed ~= true then
                        local rewards = type(tier.Rewards) == "table" and tier.Rewards or {}
                        local claimedFlags = type(tier.ClaimedRewards) == "table" and tier.ClaimedRewards or {}
                        for rIdx = 1, #rewards do
                            if claimedFlags[rIdx] ~= true then
                                pending = pending + 1
                            end
                        end
                    end
                end
            end
        end
        return pending
    end

    local function claimPendingIndexRewardsOnce()
        local now = os.clock()
        if now - lastInlineIndexClaimAt < 2.5 then
            return 0
        end
        lastInlineIndexClaimAt = now
        local mirc = getModule("MineIndexRewardsConfig")
        local mg = getMineData()
        if type(mirc) ~= "table" or not mg or type(mirc.Keys) ~= "function" or type(mirc.State) ~= "function" then
            return 0
        end
        local claimEventName = (type(mirc.Events) == "table" and mirc.Events.Claim) or "MineIndexClaim"
        local okKeys, categories = pcall(mirc.Keys)
        local claimed = 0
        if okKeys and type(categories) == "table" then
            for _, catKey in ipairs(categories) do
                local okState, st = pcall(mirc.State, mg, catKey)
                if okState and type(st) == "table" and type(st.Track) == "table" then
                    for _, tier in ipairs(st.Track) do
                        if type(tier) == "table" and tier.Reached == true and tier.Claimed ~= true then
                            local rewards = type(tier.Rewards) == "table" and tier.Rewards or {}
                            local claimedFlags = type(tier.ClaimedRewards) == "table" and tier.ClaimedRewards or {}
                            for rIdx = 1, #rewards do
                                if claimedFlags[rIdx] ~= true then
                                    if sendGameEvent(claimEventName, catKey, tier.Key, rIdx) then
                                        claimed = claimed + 1
                                    end
                                    task.wait(0.25)
                                end
                            end
                        end
                    end
                end
            end
        end
        return claimed
    end

    -- Priority & Shared Trade Mutex Coordinator (prevents Auto Trade Index & Auto Trade Item collisions)
    local function hasPendingItemWork()
        if not mam.autoTradeItem or not mam.targetUserId then
            return false
        end
        local nextBatch = buildNextItemBatch()
        return #nextBatch > 0
    end

    local function hasPendingIndexWork(targetUserId)
        if not mam.autoTradeIndex or not targetUserId then
            return false
        end
        local orderedZones = getOrderedActiveZones()
        if #orderedZones == 0 then
            return false
        end
        for _, zInfo in ipairs(orderedZones) do
            local zEligible = collectTradeableUnits(targetUserId, zInfo.key)
            if #zEligible > 0 then
                return true
            end
        end
        return false
    end

    canRunTradeMode = function(mode, targetUserId)
        if tradeSessionOwner ~= nil and tradeSessionOwner ~= mode then
            return false, string.format("Waiting for active %s trade batch to finish...", tostring(tradeSessionOwner))
        end
        local prio = (mam.tradePriority == "item_first") and "item_first" or "index_first"
        if mode == "INDEX" and prio == "item_first" and hasPendingItemWork() then
            return false, "Waiting — Priority: Auto Trade Item First"
        end
        if mode == "ITEM" and prio == "index_first" and mam.autoTradeIndex then
            -- Phase 1: Complete all Auto Trade Index units first
            if hasPendingIndexWork(targetUserId) then
                indexPriorityDoneAt = 0
                return false, "Waiting — Priority: Auto Trade Index First"
            end
            -- Phase 2: Ensure ALL unlocked Index Rewards are claimed before switching to Auto Trade Item
            local unclaimedRewards = countClaimableIndexRewards()
            if unclaimedRewards > 0 then
                indexPriorityDoneAt = 0
                if mam.autoClaimIndexRewards then
                    STATE.spawn(claimPendingIndexRewardsOnce)
                end
                return false, string.format("Waiting — %d Index Reward%s pending claim before Auto Trade Item...", unclaimedRewards, unclaimedRewards == 1 and "" or "s")
            end
            -- Phase 3: Mandatory 12s synchronization delay (10-15s) after Index + Claims finish
            local now = os.clock()
            if indexPriorityDoneAt == 0 then
                indexPriorityDoneAt = now
            end
            local elapsed = now - indexPriorityDoneAt
            if elapsed < INDEX_TO_ITEM_DELAY_SEC then
                return false, string.format("Sync delay before Auto Trade Item (%.0fs / %ds)...", elapsed, INDEX_TO_ITEM_DELAY_SEC)
            end
        end
        return true, nil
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
            activeOutgoingRequestTargetId = targetPlayer.UserId
            if tryAutoAcceptPendingRequest() then
                local waitOpen = os.clock() + 3.0
                while isStillValid() and os.clock() < waitOpen do
                    if currentSession and currentSession.PartnerUserId == targetPlayer.UserId then
                        break
                    end
                    task.wait(0.1)
                end
            end
        end
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            local okPlayer, playerReason = getPlayerTradeStatus(targetPlayer)
            if not okPlayer then
                activeOutgoingRequestTargetId = nil
                updateLiveBatchStage("AUTO_TRADE_ITEM", "Waiting for target")
                setItemTradeStatus(string.format("[%s] Waiting for target: %s", batchLabel, tostring(playerReason)))
                return "wait", playerReason
            end

            updateLiveBatchStage("AUTO_TRADE_ITEM", "Requesting trade")
            setItemTradeStatus(string.format("[%s] Sending trade request to %s (%d item stacks)...", batchLabel, formatPlayerTag(targetPlayer), #batch))
            activeOutgoingRequestTargetId = targetPlayer.UserId
            local sentOk, sendErr = sendGameEvent("MineTradeRequest", targetPlayer.UserId)
            if not sentOk then
                activeOutgoingRequestTargetId = nil
                recordTradeHistory(targetInfo, "Item Trade", batch, "Failed", tostring(sendErr), batchLabel)
                return "failed", tostring(sendErr)
            end

            local deadline = os.clock() + DEFAULT_REQUEST_TIMEOUT
            while isStillValid() and os.clock() < deadline do
                if currentSession and currentSession.PartnerUserId == targetPlayer.UserId then
                    break
                end
                if #pendingRequestQueue > 0 then
                    tryAutoAcceptPendingRequest()
                end
                task.wait(0.1)
            end
            activeOutgoingRequestTargetId = nil

            if not isStillValid() then
                return "stopped", "Stopped by user / target left"
            end

            if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
                recordTradeHistory(targetInfo, "Item Trade", batch, "Timeout", "Target did not respond (" .. DEFAULT_REQUEST_TIMEOUT .. "s)", batchLabel)
                setItemTradeStatus(string.format("[%s] Timeout — target did not accept the request.", batchLabel))
                return "timeout", "Request timeout"
            end
        end
        activeOutgoingRequestTargetId = nil

        local activeSessionId = currentSession.SessionId
        sessionReachedSaving = false
        lastClosedReason = nil
        lastReadySentKey = nil
        lastConfirmSentKey = nil

        -- 2. Negotiate stage: add each item with its exact requested amount
        isAddingBatchItems = true
        updateLiveBatchStage("AUTO_TRADE_ITEM", string.format("Staging 0/%d slots", #batch))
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
            updateLiveBatchStage("AUTO_TRADE_ITEM", string.format("Staging %d/%d slots", idx, #batch))
            setItemTradeStatus(string.format("[%s] Adding %d/%d: %s x%s", batchLabel, idx, #batch, item.display, formatNumber(item.count)))
            task.wait(0.26)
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
                updateLiveBatchStage("AUTO_TRADE_ITEM", "Negotiating — Ready")
                if mam.autoReady or mam.autoDetectPrivateServerPlayer then
                    tryAutoReadyStep()
                    setItemTradeStatus(string.format("[%s] Negotiate — Ready sent, waiting for partner...", batchLabel))
                else
                    setItemTradeStatus(string.format("[%s] Items loaded — Click Ready (or enable Auto Ready)...", batchLabel))
                end
            elseif stage == "confirm" then
                updateLiveBatchStage("AUTO_TRADE_ITEM", currentSession.MeConfirmed and "Confirmed — Waiting partner" or "Confirming trade")
                if mam.autoReady or mam.autoDetectPrivateServerPlayer then
                    tryAutoReadyStep()
                    setItemTradeStatus(currentSession.MeConfirmed
                        and string.format("[%s] Confirmed — waiting for partner...", batchLabel)
                        or string.format("[%s] Confirm — waiting for review timer...", batchLabel))
                else
                    setItemTradeStatus(string.format("[%s] Confirm stage — Click Confirm (or enable Auto Ready)...", batchLabel))
                end
            elseif stage == "countdown" then
                sessionReachedSaving = true
                updateLiveBatchStage("AUTO_TRADE_ITEM", "Finalizing countdown")
                setItemTradeStatus(string.format("[%s] Countdown — finalizing item trade...", batchLabel))
            elseif stage == "saving" then
                sessionReachedSaving = true
                updateLiveBatchStage("AUTO_TRADE_ITEM", "Saving trade")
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
                if q and not q.sendAll then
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
            local announcedComplete = false

            while STATE.alive() and mam.autoTradeItem and autoTradeItemRunToken == token do
                local ready, readyErr = isTradingReady()
                if not ready then
                    setItemTradeStatus("Paused — " .. tostring(readyErr))
                    task.wait(2.0)
                elseif not mam.targetUserId then
                    if mam.autoDetectPrivateServerPlayer then
                        refreshPlayerList()
                    end
                    setItemTradeStatus(mam.autoDetectPrivateServerPlayer
                        and "Waiting — Auto-detecting player in Private Server..."
                        or "Waiting — Select a Target Player first.")
                    task.wait(1.5)
                else
                    local targetPlayer = findPlayerByUserId(mam.targetUserId)
                    if not targetPlayer then
                        if mam.autoDetectPrivateServerPlayer then
                            mam.targetUserId = nil
                            mam.targetLabel = "Waiting for player in Private Server..."
                            refreshPlayerList()
                            setItemTradeStatus("Target left — Waiting for next player in Private Server...")
                            task.wait(1.5)
                            continue
                        end
                        setItemTradeStatus("Target left the server. Auto Trade Item stopped.")
                        STATE.notify("Auto Trade Item", "Target player left the server.", 3)
                        stopAutoTradeItem("Target left server")
                        if autoTradeItemToggle and autoTradeItemToggle.Set then
                            pcall(function() autoTradeItemToggle:Set(false) end)
                        end
                        break
                    end

                    if lastTargetUid ~= targetPlayer.UserId then
                        lastTargetUid = targetPlayer.UserId
                        announcedComplete = false
                        consecutiveFails = 0
                    end

                    -- Coordinate with Trade Priority & Shared Trade Mutex before starting a batch
                    if type(canRunTradeMode) == "function" then
                        local allowed, waitReason = canRunTradeMode("ITEM", targetPlayer.UserId)
                        if not allowed then
                            if tradeSessionOwner == nil then
                                clearLiveBatch("AUTO_TRADE_ITEM")
                            end
                            setItemTradeStatus(waitReason or "Waiting for priority queue...")
                            task.wait(1.0)
                            continue
                        end
                    end

                    local batch = buildNextItemBatch()
                    updateItemQueueCard()

                    if #batch == 0 then
                        clearLiveBatch("AUTO_TRADE_ITEM")
                        local orderedLeft = getOrderedItemQueue()
                        local doneMsg
                        if #orderedLeft == 0 then
                            doneMsg = completedBatches > 0
                                and string.format("All Complete! All queued items sent across %d batch%s. Standing by (toggle ON).", completedBatches, completedBatches == 1 and "" or "es")
                                or "Standing by (toggle ON) — Item queue is empty."
                        else
                            doneMsg = "Standing by (toggle ON) — Remaining queued items have 0 available stock in inventory."
                        end
                        setItemTradeStatus(doneMsg)
                        if not announcedComplete then
                            announcedComplete = true
                            STATE.notify("Auto Trade Item", doneMsg, 4)
                            notifyFeatureAllComplete("autoTradeItems", "Auto Trade Item", doneMsg)
                        end
                        task.wait(3.0)
                        continue
                    end
                    announcedComplete = false

                    local orderedLeftNow = getOrderedItemQueue()
                    local maxStacksItem = math.min(DEFAULT_BATCH_SIZE, math.max(1, getTradeMaxStacks()))
                    local estRemainingBatches = math.max(1, math.ceil(#orderedLeftNow / maxStacksItem))
                    tradeSessionOwner = "ITEM"
                    setLiveBatch("AUTO_TRADE_ITEM", {
                        targetPlayer = targetPlayer.Name,
                        currentZone = "Inventory Items",
                        currentBatch = completedBatches + 1,
                        totalBatches = completedBatches + estRemainingBatches,
                        stage = "Staging item batch",
                        items = batch,
                        remainingCount = #orderedLeftNow,
                    })

                    local outcome = executeOneItemBatch(targetPlayer, batch, completedBatches + 1, token)
                    if tradeSessionOwner == "ITEM" then
                        tradeSessionOwner = nil
                    end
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
                            if mam.wantAutoTradeItem then
                                consecutiveFails = 0
                                setItemTradeStatus("Transient item trade failures — cooling down 8.0s before retrying...")
                                task.wait(8.0)
                            else
                                local stopMsg = string.format("Stopped after %d consecutive failed/cancelled attempts.", consecutiveFails)
                                STATE.notify("Auto Trade Item", stopMsg, 4)
                                stopAutoTradeItem(stopMsg)
                                if autoTradeItemToggle and autoTradeItemToggle.Set then
                                    pcall(function() autoTradeItemToggle:Set(false) end)
                                end
                                break
                            end
                        else
                            local backoff = math.min(12, DEFAULT_TRADE_DELAY + consecutiveFails * 1.5)
                            setItemTradeStatus(string.format("Cooling down %.1fs before retry (%d/%d)...", backoff, consecutiveFails, MAX_CONSECUTIVE_FAILS))
                            task.wait(backoff)
                        end
                    end
                end
            end
        end)
    end

    -- =========================================================================
    -- In-Game HUD: live stats + settings pages (core/settings.lua, one file per account)
    -- =========================================================================
    local HUD = ctx.HUD
    if not HUD then
        local okHud, fetchedHud = pcall(function()
            return loadstring(httpGetWithRetry(BASE_URL .. "/core/hud.lua", 5, 0.8))()
        end)
        if okHud and type(fetchedHud) == "table" then
            HUD = fetchedHud
        end
    end

    local hudView = HUD and HUD.create(STATE, UI, {
        gameName = "My Anime Mine",
        version = HUB_VERSION,
    }) or nil
    if hudView and type(hudView.toast) == "function" then
        STATE.notify = hudView.toast
    end

    local function setCardDesc(key, text)
        queueUI(key, text)
    end

    local function buildItemDropdownValues()
        return {}
    end

    local function isPlayerTradeOpenForAutoDetect(p)
        if not p or not p.Parent or p == LocalPlayer then
            return false
        end
        if p:GetAttribute("MineTradeOpen") == false then
            return false
        end
        if p:GetAttribute("MineTradeQuiet") == true then
            return false
        end
        if p:GetAttribute("PolicyNoPaidTrading") == true then
            return false
        end
        return true
    end

    refreshPlayerList = function(joinedPlayer)
        -- 1. Manual Target Player ALWAYS has highest priority when present in the server
        local manualTarget = nil
        local rawManual = type(mam.remoteTargetName) == "string"
            and mam.remoteTargetName:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^@+", "")
            or ""
        if rawManual ~= "" then
            local q = string.lower(rawManual)
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LocalPlayer and (string.lower(p.Name) == q or string.lower(p.DisplayName) == q) then
                    manualTarget = p
                    break
                end
            end
            if manualTarget then
                mam.targetUserId = manualTarget.UserId
                mam.targetLabel = formatPlayerOption(manualTarget)
            elseif not mam.autoDetectPrivateServerPlayer then
                mam.targetUserId = nil
                mam.targetLabel = rawManual .. " (Not in server)"
            end
        end

        -- 2. Auto Detect Player (Private Server) — only used when no manual target is present in server,
        --    and skips locked-trade / trade-quiet accounts so harvesting never stalls on grey Trade buttons
        if mam.autoDetectPrivateServerPlayer then
            local currentTarget = mam.targetUserId and findPlayerByUserId(mam.targetUserId) or nil
            if not manualTarget then
                if currentTarget and not isPlayerTradeOpenForAutoDetect(currentTarget) then
                    currentTarget = nil
                    mam.targetUserId = nil
                end
                if joinedPlayer and joinedPlayer ~= LocalPlayer and joinedPlayer.Parent and isPlayerTradeOpenForAutoDetect(joinedPlayer) then
                    if not currentTarget or (mam.wantAutoTradeIndex and not hasPendingIndexWork(currentTarget.UserId)) then
                        currentTarget = joinedPlayer
                        mam.targetUserId = joinedPlayer.UserId
                        mam.targetLabel = formatPlayerOption(joinedPlayer) .. " (Auto-Detected)"
                    end
                end
                if not currentTarget then
                    local openCandidates = {}
                    for _, p in ipairs(Players:GetPlayers()) do
                        if isPlayerTradeOpenForAutoDetect(p) then
                            table.insert(openCandidates, p)
                        end
                    end
                    table.sort(openCandidates, function(a, b)
                        return a.UserId < b.UserId
                    end)
                    local picked = nil
                    if mam.wantAutoTradeIndex then
                        for _, cand in ipairs(openCandidates) do
                            if hasPendingIndexWork(cand.UserId) then
                                picked = cand
                                break
                            end
                        end
                    end
                    picked = picked or openCandidates[1]
                    if picked then
                        mam.targetUserId = picked.UserId
                        mam.targetLabel = formatPlayerOption(picked) .. " (Auto-Detected)"
                    else
                        mam.targetUserId = nil
                        mam.targetLabel = "Waiting for trade-open player in server..."
                    end
                end
            end
            -- Automatically resume Auto Trade Index / Item loops whenever a valid target is detected
            if mam.targetUserId then
                if mam.wantAutoTradeIndex and not mam.autoTradeIndex then
                    mam.autoTradeIndex = true
                    startAutoTradeLoop()
                end
                if mam.wantAutoTradeItem and not mam.autoTradeItem then
                    mam.autoTradeItem = true
                    startAutoTradeItemLoop()
                end
            end
        end
    end

    local function resolveZoneFromRemote(zoneLabel)
        local clean = tostring(zoneLabel or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if clean == "" or clean == "No Selected Zones" or clean == "NONE" then
            return "NONE", "No Selected Zones"
        end
        if clean == "All Zones" or clean == "ALL" then
            return "ALL", "All Zones"
        end
        if zoneByLabel[clean] then
            return zoneByLabel[clean].key, zoneByLabel[clean].label
        end
        local zNum = clean:match("(%d+)")
        if zNum then
            local zKey = "Z" .. zNum
            if zoneByKey[zKey] then
                return zoneByKey[zKey].key, zoneByKey[zKey].label
            end
        end
        return "NONE", "No Selected Zones"
    end

    local autoClaimIndexRunToken = 0

    -- =========================================================================
    -- Mining Farm & Auto Sell Engines (Official Safe Events, Per-Loop Tokens)
    -- =========================================================================
    local tapRockRunToken = 0
    local takeChestRunToken = 0
    local focusCrewRunToken = 0
    local tutorialRunToken = 0
    local pickstormRunToken = 0
    local autoSellRunToken = 0
    local staySellRunToken = 0
    local equipBestRunToken = 0
    local buyPickaxeRunToken = 0
    local equipPickaxeRunToken = 0
    local equipAcesRunToken = 0
    local autoUpgradeRunToken = 0
    local autoRollMutationRunToken = 0
    local autoSummonRunToken = 0
    local autoRollEnchantRunToken = 0
    local autoEquipEnchantsRunToken = 0
    local PR = {
        progressRunToken = 0,
        rewardsRunToken = 0,
        sessionRedeemedCodes = {},
        groupBuffIneligible = false,
        inCreatorGroup = nil,
        savedFpsState = nil,
        savedLowGfxState = nil,
    }

    -- =========================================================================
    -- Item Buyer (Sell Stand) Proximity Helpers
    -- The server rejects MineSellItems with "Walk up to the item buyer to sell."
    -- unless the character is within the SellPrompt activation range. These helpers
    -- compute a safe standing spot in front of the buyer and confirm the position
    -- is stable (replicated) before any sell request is sent.
    -- =========================================================================
    local SELL_RANGE_MARGIN = 4 -- studs kept inside the prompt range for server tolerance
    local sellTravelActive = false -- mutex: Auto Sell travel/sell in progress

    local function getSellStandInfo()
        local stand = workspace:FindFirstChild("SellStand")
        if not stand then
            return nil
        end
        local prompt = stand:FindFirstChild("SellPrompt", true)
        local anchorPart = (prompt and prompt.Parent and prompt.Parent:IsA("BasePart")) and prompt.Parent or nil
        local anchorPos
        if anchorPart then
            anchorPos = anchorPart.Position
        else
            local okP, cf = pcall(function() return stand:GetPivot() end)
            if not okP or not cf then
                return nil
            end
            anchorPos = cf.Position
        end
        local range = 14
        if prompt and prompt:IsA("ProximityPrompt") and tonumber(prompt.MaxActivationDistance) then
            range = math.max(6, tonumber(prompt.MaxActivationDistance))
        end

        -- Stand directly in front of the Item Buyer NPC (Keeper LookVector faces Hub)
        local dir = nil
        local keeper = stand:FindFirstChild("GingerbreadKeeper")
        local keeperHrp = keeper and keeper:FindFirstChild("HumanoidRootPart")
        if keeperHrp and keeperHrp:IsA("BasePart") then
            anchorPart = keeperHrp
            anchorPos = keeperHrp.Position
            local lv = keeperHrp.CFrame.LookVector
            local flat = Vector3.new(lv.X, 0, lv.Z)
            if flat.Magnitude > 0.1 then
                dir = flat.Unit
            end
        end
        if not dir then
            local mw = workspace:FindFirstChild("MineWorld")
            local trail = mw and mw:FindFirstChild("Hub") and mw.Hub:FindFirstChild("HubWayfinding")
            trail = trail and trail:FindFirstChild("Trails") and trail.Trails:FindFirstChild("Sell")
            if trail then
                local okT, tcf = pcall(function() return trail:GetPivot() end)
                if okT and tcf then
                    local d = tcf.Position - anchorPos
                    d = Vector3.new(d.X, 0, d.Z)
                    if d.Magnitude > 0.5 then
                        dir = d.Unit
                    end
                end
            end
        end
        dir = dir or Vector3.new(-1, 0, 0)

        local standXZ = anchorPos + dir * 5.5
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        local excl = { stand }
        if LocalPlayer.Character then
            table.insert(excl, LocalPlayer.Character)
        end
        params.FilterDescendantsInstances = excl
        local hit = workspace:Raycast(standXZ + Vector3.new(0, 10, 0), Vector3.new(0, -60, 0), params)
        local groundY = hit and (hit.Position.Y + 3) or (anchorPos.Y)
        local finalPos = Vector3.new(standXZ.X, groundY, standXZ.Z)
        return {
            cframe = CFrame.lookAt(finalPos, Vector3.new(anchorPos.X, finalPos.Y, anchorPos.Z)),
            anchorPos = anchorPos,
            range = range,
        }
    end

    local function isNearSellStand(info)
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if not info or not hrp then
            return false
        end
        return (hrp.Position - info.anchorPos).Magnitude <= (info.range - SELL_RANGE_MARGIN)
    end

    -- Moves the character to the item buyer (if needed) and waits until the position is
    -- stable inside the prompt range. Returns ok, savedCFrame (only when we actually moved), reason.
    local function travelToSellStand(isValid)
        local info = getSellStandInfo()
        if not info then
            return false, nil, "Item buyer not found"
        end
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if not hrp or not hum or hum.Health <= 0 then
            return false, nil, "Character not ready"
        end
        if isNearSellStand(info) then
            return true, nil, nil
        end

        local savedCF = hrp.CFrame
        local wasOnPlot = LocalPlayer:GetAttribute("MinePlotIndex") ~= nil
        -- If far from Hub (on Plot), use official MineTeleport("Hub") first so server updates player region
        if wasOnPlot or (hrp.Position - info.anchorPos).Magnitude > 40 then
            sendGameEvent("MineTeleport", "Hub")
            local hubWaitEnd = os.clock() + 1.4
            while isValid() and os.clock() < hubWaitEnd do
                if LocalPlayer:GetAttribute("MinePlotIndex") == nil or (hrp.Position - info.anchorPos).Magnitude < 90 then
                    break
                end
                task.wait(0.1)
            end
            task.wait(0.2)
            info = getSellStandInfo() or info
        end

        for attempt = 1, 3 do
            if not isValid() then
                return false, savedCF, "Cancelled", wasOnPlot
            end
            if hum.Sit then
                hum.Sit = false
            end
            pcall(function()
                char:PivotTo(info.cframe)
                hrp.AssemblyLinearVelocity = Vector3.zero
                hrp.AssemblyAngularVelocity = Vector3.zero
            end)
            -- Require the position to stay valid long enough for the server to replicate it
            local holdNeeded = 0.55 + attempt * 0.25
            local deadline = os.clock() + holdNeeded + 1.5
            local stableSince = nil
            while isValid() and os.clock() < deadline do
                if isNearSellStand(info) then
                    stableSince = stableSince or os.clock()
                    if os.clock() - stableSince >= holdNeeded then
                        return true, savedCF, nil, wasOnPlot
                    end
                else
                    stableSince = nil
                end
                task.wait(0.1)
            end
        end
        return false, savedCF, "Could not reach item buyer", wasOnPlot
    end

    local function isSpecialRockNode(node)
        if not node then
            return false
        end
        if node:GetAttribute("Motherlode") == true
            or node:GetAttribute("SuperBlock") == true
            or node:GetAttribute("Giant") == true
            or node:GetAttribute("Unreal") == true
            or node:GetAttribute("ColossusTitleProposal") ~= nil
        then
            return true
        end
        local title = string.lower(tostring(node:GetAttribute("NodeTitle") or ""))
        if title:find("colossus", 1, true)
            or title:find("motherlode", 1, true)
            or title:find("meteor", 1, true)
            or title:find("giant", 1, true)
            or title:find("geode", 1, true)
        then
            return true
        end
        return false
    end

    local function findMyPlotNodes()
        local cached = mam._plotNodesFolder
        if cached and cached.Parent then
            return cached:GetChildren()
        end
        mam._plotNodesFolder = nil
        local mw = workspace:FindFirstChild("MineWorld")
        local plots = mw and mw:FindFirstChild("Plots")
        if not plots then
            return {}
        end
        for _, plot in ipairs(plots:GetChildren()) do
            if plot:GetAttribute("OwnerUserId") == LocalPlayer.UserId then
                local nf = plot:FindFirstChild("Nodes")
                if nf then
                    mam._plotNodesFolder = nf
                    return nf:GetChildren()
                end
                return {}
            end
        end
        return {}
    end

    local function pickTargetRockNode(mode)
        local nodes = findMyPlotNodes()
        if #nodes == 0 then
            return nil, nil
        end
        local bestNode = nil
        local bestScore = nil
        local bestIdx = nil

        -- Special rock priority when mode == "special"
        if mode == "special" then
            for _, node in ipairs(nodes) do
                local hp = tonumber(node:GetAttribute("NodeHP")) or 0
                local idx = tonumber(node.Name:match("^Node(%d+)$"))
                if idx and hp > 0 and isSpecialRockNode(node) then
                    return node, idx
                end
            end
            return nil, nil
        end

        for _, node in ipairs(nodes) do
            local hp = tonumber(node:GetAttribute("NodeHP")) or 0
            local idx = tonumber(node.Name:match("^Node(%d+)$"))
            if idx and hp > 0 then
                local score = (mode == "highest_hp") and hp or (-hp)
                if bestScore == nil or score > bestScore then
                    bestScore = score
                    bestNode = node
                    bestIdx = idx
                end
            end
        end
        return bestNode, bestIdx
    end

    local function stopAutoTapRock()
        tapRockRunToken = tapRockRunToken + 1
        mam.autoTapRock = false
    end

    local function startAutoTapRockLoop()
        tapRockRunToken = tapRockRunToken + 1
        local token = tapRockRunToken
        STATE.spawn(function()
            while STATE.alive() and mam.autoTapRock and tapRockRunToken == token do
                local inTradeHub = LocalPlayer:GetAttribute("MineInTradeHub") == true
                local onPlotOrStay = (LocalPlayer:GetAttribute("MinePlotIndex") ~= nil) or mam.stayAtSellStand == true
                if not sellTravelActive and not inTradeHub and onPlotOrStay and type(fireclickdetector) == "function" then
                    local node = pickTargetRockNode(mam.tapTarget or "lowest_hp")
                    if node and node.Parent and node.Name:match("^Node(%d+)$") and (tonumber(node:GetAttribute("NodeHP")) or 0) > 0 then
                        local cd = node:FindFirstChild("NodeClick") or node:FindFirstChildWhichIsA("ClickDetector", true)
                        if cd and cd.Parent and cd:IsA("ClickDetector") and (tonumber(cd.MaxActivationDistance) or 0) > 0 then
                            pcall(fireclickdetector, cd, 0)
                        end
                    end
                end
                local waitSec = math.max(0.5, math.min(5, tonumber(mam.tapIntervalSec) or 0.5))
                task.wait(waitSec)
            end
        end)
    end

    local function stopAutoTakeChest()
        takeChestRunToken = takeChestRunToken + 1
        mam.autoTakeChest = false
    end

    local function startAutoTakeChestLoop()
        takeChestRunToken = takeChestRunToken + 1
        local token = takeChestRunToken
        STATE.spawn(function()
            while STATE.alive() and mam.autoTakeChest and takeChestRunToken == token do
                local mg = getMineData()
                local hasLoot = false
                if mg and type(mg.Chest) == "table" then
                    for _, v in pairs(mg.Chest) do
                        if (type(v) == "number" and v > 0) or (type(v) == "table" and next(v) ~= nil) then
                            hasLoot = true
                            break
                        end
                    end
                end
                if hasLoot then
                    sendGameEvent("MineTakeChest")
                end
                local waitSec = math.max(1, math.min(60, tonumber(mam.takeChestIntervalSec) or 5))
                task.wait(waitSec)
            end
        end)
    end

    local function stopAutoFocusCrew()
        focusCrewRunToken = focusCrewRunToken + 1
        mam.autoFocusCrew = false
    end

    local function startAutoFocusCrewLoop()
        focusCrewRunToken = focusCrewRunToken + 1
        local token = focusCrewRunToken
        STATE.spawn(function()
            local lastNodeIdx = nil
            local lastSentAt = 0
            while STATE.alive() and mam.autoFocusCrew and focusCrewRunToken == token do
                local mg = getMineData()
                local _, nodeIdx = pickTargetRockNode("special")
                if mg and type(mg.Holders) == "table" and nodeIdx then
                    local holderKeys = {}
                    for hk, hv in pairs(mg.Holders) do
                        if type(hk) == "string" and type(hv) == "table" then
                            table.insert(holderKeys, hk)
                        end
                    end
                    if #holderKeys > 0 then
                        table.sort(holderKeys)
                        local now = os.clock()
                        if nodeIdx ~= lastNodeIdx or (now - lastSentAt >= 4) then
                            sendGameEvent("MineFocusMany", holderKeys, nodeIdx)
                            lastNodeIdx = nodeIdx
                            lastSentAt = now
                        end
                    end
                end
                task.wait(1.5)
            end
        end)
    end

    local function stopAutoTutorial()
        tutorialRunToken = tutorialRunToken + 1
        mam.autoCompleteTutorial = false
    end

    local function startAutoTutorialLoop()
        tutorialRunToken = tutorialRunToken + 1
        local token = tutorialRunToken
        STATE.spawn(function()
            while STATE.alive() and mam.autoCompleteTutorial and tutorialRunToken == token do
                local mg = getMineData()
                if mg and mg.TutorialDone ~= true then
                    sendGameEvent("MineTutorialDone", "complete")
                    task.wait(0.5)
                    if STATE.alive() and mam.autoCompleteTutorial and tutorialRunToken == token then
                        sendGameEvent("MineTutorialGoalsDone")
                    end
                    task.wait(4.0)
                else
                    -- Tutorial is already finished; stop polling to save threads & CPU on cloud phones
                    break
                end
            end
        end)
    end

    local function findPickstormStaffKey(mg)
        if type(mg) ~= "table" or type(mg.Staffs) ~= "table" then
            return nil
        end
        local staffMod = getModule("MineStaffCatalog")
        for staffKey, cnt in pairs(mg.Staffs) do
            if type(staffKey) == "string" and (tonumber(cnt) or 0) > 0 then
                if staffMod and type(staffMod.Row) == "function" then
                    local okR, row = pcall(staffMod.Row, staffKey)
                    if okR and type(row) == "table" and row.Storm == true then
                        return staffKey
                    end
                end
                local low = string.lower(staffKey)
                if low:find("pickstorm", 1, true) or low:find("storm", 1, true) then
                    return staffKey
                end
            end
        end
        return nil
    end

    local function stopHoldPickstorm()
        pickstormRunToken = pickstormRunToken + 1
        mam.holdPickstorm = false
    end

    local function startHoldPickstormLoop()
        pickstormRunToken = pickstormRunToken + 1
        local token = pickstormRunToken
        STATE.spawn(function()
            while STATE.alive() and mam.holdPickstorm and pickstormRunToken == token do
                local mg = getMineData()
                local inv = getModule("MineInventory")
                local staffKey = findPickstormStaffKey(mg)
                if mg and inv and staffKey then
                    local hotbarMap = getHotbarSlotMap(mg)
                    local slotKey = hotbarMap[staffKey]
                    if not slotKey then
                        -- Assign Pickstorm staff to first empty slot (or slot "9" fallback)
                        local hb = type(mg.Hotbar) == "table" and mg.Hotbar or {}
                        for i = 1, 9 do
                            local sk = tostring(i)
                            if not hb[sk] or hb[sk] == "" then
                                slotKey = sk
                                break
                            end
                        end
                        slotKey = slotKey or "9"
                        sendGameEvent("MineAssignHotbar", slotKey, staffKey)
                        task.wait(0.4)
                    end
                    if STATE.alive() and mam.holdPickstorm and pickstormRunToken == token and slotKey then
                        local eqSlot = type(inv.EquippedSlot) == "function" and select(2, pcall(inv.EquippedSlot, mg)) or nil
                        if tostring(eqSlot or "") ~= tostring(slotKey) then
                            sendGameEvent("MineEquipSlot", slotKey)
                        end
                    end
                end
                task.wait(1.5)
            end
        end)
    end

    local function stopStayAtSellStand()
        staySellRunToken = staySellRunToken + 1
        mam.stayAtSellStand = false
    end

    local function startStayAtSellStandLoop()
        staySellRunToken = staySellRunToken + 1
        local token = staySellRunToken
        STATE.spawn(function()
            while STATE.alive() and mam.stayAtSellStand and staySellRunToken == token do
                -- Auto Sell owns the character while it is travelling/selling (no tug-of-war)
                local inTradeHub = LocalPlayer:GetAttribute("MineInTradeHub") == true
                if not sellTravelActive and not inTradeHub and currentSession == nil then
                    local info = getSellStandInfo()
                    local char = LocalPlayer.Character
                    local hrp = char and char:FindFirstChild("HumanoidRootPart")
                    if info and hrp and not isNearSellStand(info) then
                        pcall(function()
                            char:PivotTo(info.cframe)
                            hrp.AssemblyLinearVelocity = Vector3.zero
                        end)
                    end
                end
                task.wait(1.5)
            end
        end)
    end

    local function isAnyAutoSellEnabled()
        return mam.autoSellOres == true
            or mam.autoSellJunk == true
            or mam.autoSellUnits == true
    end

    local function stopAutoSell()
        autoSellRunToken = autoSellRunToken + 1
        mam.autoSellOres = false
        mam.autoSellJunk = false
        mam.autoSellUnits = false
        sellTravelActive = false
    end

    -- Builds the list of sellable keys respecting every Auto Sell filter/guard.
    -- Returns keysToSell (array) and totalUnits (sum of SellCount for those keys).
    local function collectAutoSellKeys(mg, inv)
        local keysToSell = {}
        local totalUnits = 0
        local ok, entries = pcall(inv.Collect, mg, "All")
        if not ok or type(entries) ~= "table" then
            return keysToSell, 0
        end
        local hotbarMap = getHotbarSlotMap(mg)
        local lockedSet = getLockedEquippedKeySet(mg)
        local hasSellRarities = type(mam.sellCharacterRarities) == "table" and next(mam.sellCharacterRarities) ~= nil
        for _, e in ipairs(entries) do
            if type(e) == "table" and type(e.Key) == "string" and (tonumber(e.Worth) or 0) > 0 then
                local sellCnt = tonumber(e.SellCount or e.Count) or 0
                if sellCnt > 0 then
                    local include = false
                    if e.Kind == "Ore" and mam.autoSellOres then
                        include = true
                    elseif e.Kind == "Junk" and mam.autoSellJunk then
                        include = true
                    elseif e.Kind == "Character" and mam.autoSellUnits and hasSellRarities then
                        local rLow = string.lower(tostring(e.Rarity or "Common"))
                        if rLow == "mythic" then rLow = "mythical" end
                        local okUnit = (mam.sellCharacterRarities[rLow] == true) and lockedSet[e.Key] ~= true
                        if okUnit and mam.protectUpgradedUnits then
                            local unitName = tostring(e.Name or e.Display or e.Key)
                            local isPlain = (e.Key == unitName) and (e.Key:find("|", 1, true) == nil)
                            local inHotbar = hotbarMap[e.Key] ~= nil
                            local hasSpecialTag = unitName:find("(", 1, true) ~= nil
                            okUnit = isPlain and (not inHotbar) and (not hasSpecialTag)
                        end
                        include = okUnit
                    end
                    if include then
                        table.insert(keysToSell, e.Key)
                        totalUnits = totalUnits + sellCnt
                    end
                end
            end
        end
        return keysToSell, totalUnits
    end

    local function startAutoSellLoop()
        autoSellRunToken = autoSellRunToken + 1
        local token = autoSellRunToken
        STATE.spawn(function()
            local failStreak = 0
            local backoffUntil = 0
            local function isValid()
                return STATE.alive() and isAnyAutoSellEnabled() and autoSellRunToken == token
            end

            while isValid() do
                local pausedForTrade = mam.pauseSellDuringTrade == true and (currentSession ~= nil or tradeSessionOwner ~= nil)
                local inTradeHub = LocalPlayer:GetAttribute("MineInTradeHub") == true
                if not pausedForTrade and not inTradeHub and os.clock() >= backoffUntil then
                    local mg = getMineData()
                    local inv = getModule("MineInventory")
                    if mg and mg.TutorialDone == true and inv and type(inv.Collect) == "function" then
                        local keysToSell, unitsBefore = collectAutoSellKeys(mg, inv)
                        if #keysToSell > 0 then
                            sellTravelActive = true
                            local reached, savedCF, reason, wasOnPlot = travelToSellStand(isValid)
                            local sold = false
                            if reached and isValid() then
                                -- Re-collect right before selling so filters/stock are fresh
                                local mgNow = getMineData() or mg
                                local keysNow, unitsNow = collectAutoSellKeys(mgNow, inv)
                                if #keysNow > 0 then
                                    unitsBefore = unitsNow
                                    -- Chunk MineSellItems into safe batches (max 60 keys) so oversized arrays never trip RakNet limits
                                    local CHUNK_SIZE = 60
                                    for startIdx = 1, #keysNow, CHUNK_SIZE do
                                        if not isValid() then break end
                                        local batch = {}
                                        local endIdx = math.min(#keysNow, startIdx + CHUNK_SIZE - 1)
                                        for j = startIdx, endIdx do
                                            table.insert(batch, keysNow[j])
                                        end
                                        sendGameEvent("MineSellItems", batch)
                                        if endIdx < #keysNow then
                                            task.wait(0.25)
                                        end
                                    end
                                    -- Verify the server actually accepted the sale (inventory shrinks)
                                    local verifyDeadline = os.clock() + 2.0
                                    while isValid() and os.clock() < verifyDeadline do
                                        task.wait(0.2)
                                        local mgAfter = getMineData()
                                        if mgAfter then
                                            local _, unitsAfter = collectAutoSellKeys(mgAfter, inv)
                                            if unitsAfter < unitsBefore then
                                                sold = true
                                                break
                                            end
                                        end
                                    end
                                else
                                    sold = true -- nothing left to sell (already sold elsewhere)
                                end
                            end

                            if sold then
                                failStreak = 0
                            else
                                -- Out of range / rejected: controlled backoff (10s, 20s, 40s, max 60s) instead of spamming
                                failStreak = math.min(4, failStreak + 1)
                                backoffUntil = os.clock() + math.min(60, 5 * (2 ^ failStreak))
                                if failStreak == 1 and Telemetry and type(Telemetry.pushEvent) == "function" then
                                    pcall(Telemetry.pushEvent, "WARN", "[Auto Sell] " .. tostring(reason or "Item buyer rejected the sale (out of range)") .. " - retrying with backoff.", nil)
                                end
                            end

                            -- Return to the original spot unless the user wants to stay at the Sell Stand
                            if savedCF and not mam.stayAtSellStand and STATE.alive() then
                                task.wait(0.25)
                                if wasOnPlot and currentSession == nil then
                                    sendGameEvent("MineTeleport", "Plot")
                                else
                                    local char = LocalPlayer.Character
                                    local hrp = char and char:FindFirstChild("HumanoidRootPart")
                                    if hrp and currentSession == nil then
                                        pcall(function()
                                            char:PivotTo(savedCF)
                                            hrp.AssemblyLinearVelocity = Vector3.zero
                                        end)
                                    end
                                end
                            end
                            sellTravelActive = false
                        end
                    end
                end
                local waitSec = math.max(5, math.min(120, tonumber(mam.sellIntervalSec) or 10))
                task.wait(waitSec)
            end
            sellTravelActive = false
        end)
    end

    -- =========================================================================
    -- Crew Management & Auto Upgrade (Cheapest First) Engines
    -- =========================================================================
    local function getFullPlayerData(forceFresh)
        local gs = getModule("GameState")
        if not gs or type(gs.GetData2) ~= "function" then
            return nil
        end
        local now = os.clock()
        if not forceFresh and mam._d2Snap and (now - (mam._d2SnapAt or 0)) < 0.2 then
            return mam._d2Snap
        end
        local ok, d2 = pcall(gs.GetData2)
        if ok and type(d2) == "table" then
            mam._d2Snap = d2
            mam._d2SnapAt = now
            return d2
        end
        return nil
    end

    local function getPlayerMoney()
        local d2 = getFullPlayerData()
        if d2 and tonumber(d2.Money) then
            return tonumber(d2.Money)
        end
        local mg = getMineData()
        if mg and tonumber(mg.Money or mg.Cash) then
            return tonumber(mg.Money or mg.Cash)
        end
        return 0
    end

    -- Unified Keep Money Reserve helper (0..90%):
    -- reservedMoney = currentMoney * (reservePct / 100)
    -- spendableMoney = max(0, currentMoney - reservedMoney)
    -- When reservePct == 0, returns 100% of currentMoney with zero rounding loss.
    local function computeSpendableMoney(currentMoney)
        local m = tonumber(currentMoney) or 0
        if m <= 0 or m ~= m then
            return 0
        end
        local reservePct = math.clamp(math.floor(tonumber(mam.keepMoneyReservePct) or 0), 0, 90)
        if reservePct <= 0 then
            return m
        end
        local reservedMoney = m * (reservePct / 100)
        return math.max(0, m - reservedMoney)
    end

    local function getItemInfoSafe(charName)
        if type(charName) ~= "string" or charName == "" then
            return nil
        end
        local itemsMod = getModule("Items")
        if itemsMod and type(itemsMod.GetItemData) == "function" then
            local ok, info = pcall(itemsMod.GetItemData, charName)
            if ok and type(info) == "table" then
                return info
            end
        end
        return nil
    end

    local function isAceCharacterInfo(info)
        return type(info) == "table" and (
            info.MineRole == "Ace"
            or info.Role == "Ace"
            or info.IsAce == true
            or info.Ace == true
        )
    end

    local function isHaulerCharacterInfo(info)
        return type(info) == "table" and (info.MineRole == "Hauler" or info.Role == "Hauler")
    end

    local function getUnitPowerScore(charName, level, variant, mineSpeedLevel, mgOrNil, scaledOpt)
        if type(charName) ~= "string" or charName == "" then
            return 0
        end
        local info = getItemInfoSafe(charName)
        local cfg = getModule("MineConfig")
        local lvl = math.max(1, math.floor(tonumber(level) or 1))
        local mspdLvl = math.max(1, math.floor(tonumber(mineSpeedLevel) or 1))

        if type(cfg) == "table" and type(info) == "table" then
            -- Build a pickaxe-free holder table matching MineTutorialClient.crewGain()
            -- so placed holders and bag units are compared 1:1 on character DPS (tier, level, variant, mine speed, scaled).
            local virt = {
                CharName = charName,
                CharVariant = (type(variant) == "string" and variant ~= "") and variant or nil,
                CharLevel = lvl,
                CharSpeedLevel = 1,
                CharMineSpeedLevel = mspdLvl,
                Scaled = type(scaledOpt) == "table" and scaledOpt or nil,
            }
            if not virt.Scaled and type(mgOrNil) == "table" and type(cfg.GetScaledPct) == "function" then
                local okSp, sp = pcall(cfg.GetScaledPct, info)
                if okSp and type(sp) == "number" and sp > 0 and type(cfg.GetScaledReference) == "function" then
                    local okAny, anyZone = pcall(cfg.IsScaledAnyZone, info)
                    local itemsMod = getModule("Items")
                    local getFn = itemsMod and itemsMod.GetItemData
                    if type(getFn) == "function" then
                        local okRef, ref = pcall(cfg.GetScaledReference, mgOrNil, getFn, okAny and anyZone == true or false)
                        if okRef and type(ref) == "table" and tonumber(ref.Power) then
                            virt.Scaled = { Base = tonumber(ref.Power) * sp }
                        end
                    end
                end
            end

            if type(cfg.GetHolderDamage) == "function" then
                local okD, dmg = pcall(cfg.GetHolderDamage, virt, info)
                if okD and type(dmg) == "number" and dmg > 0 then
                    local spd = 1
                    if type(cfg.GetHolderMineSpeed) == "function" then
                        local okMs, ms = pcall(cfg.GetHolderMineSpeed, virt)
                        if okMs and type(ms) == "number" and ms > 0 then
                            spd = ms
                        end
                    end
                    return dmg * spd
                end
            end

            if type(cfg.GetCharacterDamage) == "function" then
                local okCd, baseDmg = pcall(cfg.GetCharacterDamage, info)
                if okCd and type(baseDmg) == "number" and baseDmg > 0 then
                    local lvMult = 1
                    if type(cfg.GetCharacterLevelMultiplier) == "function" then
                        local okLm, lm = pcall(cfg.GetCharacterLevelMultiplier, lvl)
                        if okLm and type(lm) == "number" and lm > 0 then
                            lvMult = lm
                        end
                    end
                    local varMult = 1
                    if virt.CharVariant and type(cfg.GetVariantMult) == "function" then
                        local okVm, vm = pcall(cfg.GetVariantMult, virt.CharVariant)
                        if okVm and type(vm) == "number" and vm > 0 then
                            varMult = vm
                        end
                    end
                    local spd = 1
                    if type(cfg.GetCharacterMineSpeed) == "function" then
                        local okMs, ms = pcall(cfg.GetCharacterMineSpeed, mspdLvl)
                        if okMs and type(ms) == "number" and ms > 0 then
                            spd = ms
                        end
                    end
                    return baseDmg * lvMult * varMult * spd
                end
            end
        end

        if type(info) ~= "table" then
            return 0
        end
        local tier = tonumber(info.MineTier) or 0
        local mult = tonumber(info.MineDamageMult) or 1
        if tier > 0 or mult > 1 then
            return tier * 1000 + mult * 100
        end
        return tonumber(info.Damage or info.BaseDamage or info.Power or info.Strength or info.DPS) or 0
    end

    local function getHolderUnitPowerScore(cfg, mg, hv)
        if type(hv) ~= "table" or type(hv.CharName) ~= "string" or hv.CharName == "" then
            return 0
        end
        local lvl = hv.CharLevel or hv.Level or 1
        if type(cfg) == "table" and type(cfg.GetHolderLevel) == "function" then
            local okL, resL = pcall(cfg.GetHolderLevel, hv)
            if okL and tonumber(resL) then lvl = tonumber(resL) end
        end
        local var = hv.CharVariant or hv.Mutation
        if type(cfg) == "table" and type(cfg.GetHolderVariant) == "function" then
            local okV, resV = pcall(cfg.GetHolderVariant, hv)
            if okV and type(resV) == "string" and resV ~= "" then var = resV end
        end
        local mspd = hv.CharMineSpeedLevel or 1
        if type(cfg) == "table" and type(cfg.GetHolderMineSpeedLevel) == "function" then
            local okM, resM = pcall(cfg.GetHolderMineSpeedLevel, hv)
            if okM and tonumber(resM) then mspd = tonumber(resM) end
        end
        local scaled = nil
        if type(cfg) == "table" and type(cfg.GetHolderScaled) == "function" then
            local okS, resS = pcall(cfg.GetHolderScaled, hv)
            if okS and type(resS) == "table" then scaled = resS end
        elseif type(hv.Scaled) == "table" then
            scaled = hv.Scaled
        end
        return getUnitPowerScore(hv.CharName, lvl, var, mspd, mg, scaled)
    end

    local function runEquipBestMiners()
        return sendGameEvent("MineEquipBest")
    end

    local function stopAutoEquipBestMiners()
        equipBestRunToken = equipBestRunToken + 1
        mam.autoEquipBestMiners = false
    end

    local function hasBetterMinerAvailable(mg)
        local inv = getModule("MineInventory")
        local cfg = getModule("MineConfig")
        if not mg or not inv or type(inv.Collect) ~= "function" then
            return false, ""
        end
        local holdersMap = type(mg.Holders) == "table" and mg.Holders or {}
        local baseSlots = tonumber(mg.MinerSlots) or (cfg and tonumber(cfg.BaseMinerSlots)) or 1
        local totalCap = (cfg and tonumber(cfg.TotalMinerSlots)) or 12
        local regularSlots = math.max(1, math.min(baseSlots, totalCap))
        local placedCount = 0
        local hasOpenSlot = false
        local weakestPower = nil
        local hasScaledPlaced = false

        for i = 1, regularSlots do
            local hv = holdersMap["M" .. i]
            if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                placedCount = placedCount + 1
                local info = getItemInfoSafe(hv.CharName)
                if not isAceCharacterInfo(info) and not isHaulerCharacterInfo(info) then
                    if cfg and type(cfg.GetScaledPct) == "function" then
                        local okSp, sp = pcall(cfg.GetScaledPct, info)
                        if okSp and sp then
                            hasScaledPlaced = true
                        end
                    end
                    local pw = getHolderUnitPowerScore(cfg, mg, hv)
                    if weakestPower == nil or pw < weakestPower then
                        weakestPower = pw
                    end
                end
            else
                hasOpenSlot = true
            end
        end
        for hk, hv in pairs(holdersMap) do
            local idxNum = type(hk) == "string" and tonumber(hk:match("^M(%d+)$")) or nil
            if idxNum and idxNum > regularSlots and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                placedCount = placedCount + 1
                local info = getItemInfoSafe(hv.CharName)
                if not isAceCharacterInfo(info) and not isHaulerCharacterInfo(info) then
                    local pw = getHolderUnitPowerScore(cfg, mg, hv)
                    if weakestPower == nil or pw < weakestPower then
                        weakestPower = pw
                    end
                end
            end
        end

        local okC, entries = pcall(inv.Collect, mg, "All")
        if not okC or type(entries) ~= "table" then
            return false, ""
        end
        local hasUpgrade = false
        local totalChars = 0
        local maxCandPower = 0
        for _, e in ipairs(entries) do
            if type(e) == "table" and e.Kind == "Character" and type(e.Key) == "string" and (tonumber(e.Count) or 0) > 0 then
                totalChars = totalChars + (tonumber(e.Count) or 0)
                local cname = tostring(e.Name or e.Display or e.Key)
                local info = getItemInfoSafe(cname)
                if not isAceCharacterInfo(info) and not isHaulerCharacterInfo(info) then
                    local candPow = getUnitPowerScore(cname, e.Level, e.Variant, e.MineSpeedLevel, mg)
                    if candPow > maxCandPower then
                        maxCandPower = candPow
                    end
                    if hasOpenSlot or weakestPower == nil or candPow > (weakestPower * 1.000001) then
                        hasUpgrade = true
                    end
                end
            end
        end
        if hasScaledPlaced and not hasOpenSlot then
            -- Match MineTutorialClient safety: if any placed miner is Scaled, avoid misleading numeric comparisons unless an open slot exists.
            hasUpgrade = false
        end
        local sig = string.format("%d/%d:%d:%.4e:%.4e", placedCount, regularSlots, totalChars, maxCandPower, weakestPower or -1)
        return hasUpgrade, sig
    end

    local function startAutoEquipBestMinersLoop()
        equipBestRunToken = equipBestRunToken + 1
        local token = equipBestRunToken
        STATE.spawn(function()
            local lastBlockedSig = nil
            local blockedUntil = 0
            while STATE.alive() and mam.autoEquipBestMiners and equipBestRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                if not busyTrading and not sellTravelActive then
                    local mg = getMineData()
                    if mg and mg.TutorialDone == true then
                        local hasBetter, invSig = hasBetterMinerAvailable(mg)
                        local now = os.clock()
                        if hasBetter and (invSig ~= lastBlockedSig or now >= blockedUntil) then
                            runEquipBestMiners()
                            task.wait(0.6)
                            local d2After = getFullPlayerData(true)
                            local mgAfter = d2After and type(d2After.MineGame) == "table" and d2After.MineGame or nil
                            local stillBetter = mgAfter and select(1, hasBetterMinerAvailable(mgAfter))
                            if stillBetter then
                                task.wait(0.45)
                                d2After = getFullPlayerData(true)
                                mgAfter = d2After and type(d2After.MineGame) == "table" and d2After.MineGame or nil
                                stillBetter = mgAfter and select(1, hasBetterMinerAvailable(mgAfter))
                            end
                            if stillBetter then
                                lastBlockedSig = invSig
                                blockedUntil = os.clock() + 45
                            else
                                lastBlockedSig = nil
                                blockedUntil = 0
                            end
                        end
                    end
                end
                local waitSec = math.max(5, math.min(120, tonumber(mam.equipBestIntervalSec) or 15))
                task.wait(waitSec)
            end
        end)
    end

    local function runPreviewBetterMiner()
        local mg = getMineData()
        local cfg = getModule("MineConfig")
        local inv = getModule("MineInventory")
        if not mg or not inv or type(inv.Collect) ~= "function" then
            queueNotify("Preview Better Miner", "Mine data is still loading.", 3)
            return
        end

        local weakestName, weakestPower = nil, nil
        local placedCount = 0
        if type(mg.Holders) == "table" then
            for _, hv in pairs(mg.Holders) do
                if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                    placedCount = placedCount + 1
                    local info = getItemInfoSafe(hv.CharName)
                    if not isAceCharacterInfo(info) and not isHaulerCharacterInfo(info) then
                        local pw = getHolderUnitPowerScore(cfg, mg, hv)
                        if weakestPower == nil or pw < weakestPower then
                            weakestPower = pw
                            weakestName = hv.CharName
                        end
                    end
                end
            end
        end

        local okC, entries = pcall(inv.Collect, mg, "All")
        local bestBagName, bestBagPower = nil, -1
        if okC and type(entries) == "table" then
            for _, e in ipairs(entries) do
                if type(e) == "table" and e.Kind == "Character" and type(e.Key) == "string" then
                    local cnt = tonumber(e.Count) or 0
                    if cnt > 0 then
                        local cname = tostring(e.Name or e.Display or e.Key)
                        local info = getItemInfoSafe(cname)
                        if not isAceCharacterInfo(info) and not isHaulerCharacterInfo(info) then
                            local pw = getUnitPowerScore(cname, e.Level, e.Variant, e.MineSpeedLevel, mg)
                            if pw > bestBagPower then
                                bestBagPower = pw
                                bestBagName = cname
                            end
                        end
                    end
                end
            end
        end

        local msg
        if not bestBagName then
            msg = string.format("No unequipped miners in bag (%d placed). No changes made.", placedCount)
        elseif weakestPower == nil then
            msg = string.format("Best available miner in bag: %s (Power %s). No changes made.", bestBagName, formatNumber(bestBagPower))
        elseif bestBagPower > weakestPower then
            msg = string.format("Upgrade found: %s (%s) > weakest placed %s (%s). No changes made.", bestBagName, formatNumber(bestBagPower), tostring(weakestName), formatNumber(weakestPower))
        else
            msg = string.format("Crew is optimal: weakest placed %s (%s) >= best bag %s (%s). No changes made.", tostring(weakestName), formatNumber(weakestPower), bestBagName, formatNumber(bestBagPower))
        end

        queueNotify("Preview Better Miner", msg, 5)
        if Telemetry and type(Telemetry.pushEvent) == "function" then
            pcall(Telemetry.pushEvent, "INFO", "[Crew Preview] " .. msg, nil)
        end
    end

    local function stopAutoBuyPickaxes()
        buyPickaxeRunToken = buyPickaxeRunToken + 1
        mam.autoBuyPickaxes = false
    end

    local function isPickaxeBuyableInShop(d2, mg, cfg, stockMod, pickDef)
        if type(pickDef) ~= "table" or type(pickDef.Name) ~= "string" or pickDef.Name == "" then
            return false, "invalid"
        end
        if type(cfg.IsPickaxeFree) == "function" then
            local okF, isFree = pcall(cfg.IsPickaxeFree, pickDef)
            if okF and isFree == true then
                return false, "free"
            end
        end
        if pickDef.RobuxOnly == true or type(pickDef.Stock) ~= "table" then
            return false, "not_for_sale"
        end
        if type(cfg.PickaxeObtainable) == "function" then
            local okO, obtainable = pcall(cfg.PickaxeObtainable, pickDef)
            if not okO or obtainable ~= true then
                return false, "not_obtainable"
            end
        end
        local unlockedZones = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
        if type(pickDef.ZoneReq) == "string" and pickDef.ZoneReq ~= "" and unlockedZones[pickDef.ZoneReq] ~= true then
            return false, "zone_locked"
        end
        if not stockMod or type(stockMod.GetRemaining) ~= "function" then
            return false, "stock_unavailable"
        end
        local okRem, remaining = pcall(stockMod.GetRemaining, d2, pickDef.Name)
        if not okRem or type(remaining) ~= "number" or remaining <= 0 then
            return false, "sold_out"
        end
        return true, remaining
    end

    local function startAutoBuyPickaxesLoop()
        buyPickaxeRunToken = buyPickaxeRunToken + 1
        local token = buyPickaxeRunToken
        STATE.spawn(function()
            local pickCooldownUntil = {}
            local lastStockWindow = nil
            while STATE.alive() and mam.autoBuyPickaxes and buyPickaxeRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                local d2 = (not busyTrading) and getFullPlayerData(true) or nil
                local mg = d2 and type(d2.MineGame) == "table" and d2.MineGame or nil
                local cfg = getModule("MineConfig")
                local stockMod = getModule("MineStock")

                if mg and mg.TutorialDone == true and cfg and stockMod and type(cfg.Pickaxes) == "table" and type(mam.pickaxesToBuy) == "table" and next(mam.pickaxesToBuy) ~= nil then
                    if type(stockMod.WindowStart) == "function" then
                        local okW, curWin = pcall(stockMod.WindowStart)
                        if okW and curWin ~= nil and curWin ~= lastStockWindow then
                            lastStockWindow = curWin
                            pickCooldownUntil = {}
                        end
                    end

                    local maxOwned = math.max(1, math.min(50, math.floor(tonumber(mam.maxOwnedPerPickaxe) or 8)))
                    local ownedMap = type(mg.Pickaxes) == "table" and mg.Pickaxes or {}
                    local money = tonumber(d2.Money) or getPlayerMoney()
                    local spendable = computeSpendableMoney(money)
                    local boughtAny = false
                    local now = os.clock()
                    local secLeft = 8
                    if type(stockMod.SecondsLeft) == "function" then
                        local okSec, s = pcall(stockMod.SecondsLeft)
                        if okSec and type(s) == "number" and s >= 0 then
                            secLeft = s
                        end
                    end

                    -- Prioritize highest-multiplier unlocked pickaxes first so spendable budget goes to best tools first.
                    local candidates = {}
                    for idx, p in ipairs(cfg.Pickaxes) do
                        if type(p) == "table" and type(p.Name) == "string" then
                            local low = string.lower(p.Name)
                            if mam.pickaxesToBuy[low] == true then
                                table.insert(candidates, {
                                    idx = idx,
                                    p = p,
                                    mult = tonumber(p.Multiplier) or 1,
                                    cost = tonumber(p.Cost) or 0,
                                })
                            end
                        end
                    end
                    table.sort(candidates, function(a, b)
                        if a.mult ~= b.mult then return a.mult > b.mult end
                        if a.cost ~= b.cost then return a.cost > b.cost end
                        return a.idx > b.idx
                    end)

                    for _, item in ipairs(candidates) do
                        if not (STATE.alive() and mam.autoBuyPickaxes and buyPickaxeRunToken == token) then
                            break
                        end
                        local p = item.p
                        local cost = item.cost
                        now = os.clock()
                        if (pickCooldownUntil[p.Name] or 0) <= now and cost > 0 then
                            local owned = tonumber(ownedMap[p.Name]) or 0
                            if owned < maxOwned and spendable >= cost then
                                local buyable, remOrReason = isPickaxeBuyableInShop(d2, mg, cfg, stockMod, p)
                                if buyable then
                                    local maxCopies = math.min(maxOwned - owned, math.floor(tonumber(remOrReason) or 1), 8)
                                    for _ = 1, math.max(1, maxCopies) do
                                        if not (STATE.alive() and mam.autoBuyPickaxes and buyPickaxeRunToken == token) then
                                            break
                                        end
                                        local curOwned = tonumber(ownedMap[p.Name]) or 0
                                        local curMoney = tonumber(d2 and d2.Money) or getPlayerMoney()
                                        local curSpendable = computeSpendableMoney(curMoney)
                                        if curOwned >= maxOwned or curSpendable < cost then
                                            break
                                        end
                                        local okNow = select(1, isPickaxeBuyableInShop(d2, mg, cfg, stockMod, p))
                                        if not okNow then
                                            break
                                        end
                                        sendGameEvent("MineBuyPickaxe", item.idx)
                                        boughtAny = true
                                        task.wait(0.45)
                                        local d2After = getFullPlayerData(true)
                                        local mgAfter = d2After and type(d2After.MineGame) == "table" and d2After.MineGame or nil
                                        local ownedAfter = (mgAfter and type(mgAfter.Pickaxes) == "table" and tonumber(mgAfter.Pickaxes[p.Name])) or curOwned
                                        if ownedAfter <= curOwned then
                                            task.wait(0.4)
                                            d2After = getFullPlayerData(true)
                                            mgAfter = d2After and type(d2After.MineGame) == "table" and d2After.MineGame or nil
                                            ownedAfter = (mgAfter and type(mgAfter.Pickaxes) == "table" and tonumber(mgAfter.Pickaxes[p.Name])) or curOwned
                                        end
                                        if ownedAfter <= curOwned then
                                            pickCooldownUntil[p.Name] = os.clock() + 15
                                            break
                                        else
                                            d2 = d2After
                                            mg = mgAfter
                                            ownedMap = type(mg.Pickaxes) == "table" and mg.Pickaxes or ownedMap
                                            spendable = computeSpendableMoney(tonumber(d2.Money) or curMoney)
                                        end
                                    end
                                elseif remOrReason == "sold_out" then
                                    pickCooldownUntil[p.Name] = now + math.min(8, math.max(1.5, secLeft + 0.5))
                                elseif remOrReason == "zone_locked" or remOrReason == "not_obtainable" or remOrReason == "not_for_sale" then
                                    pickCooldownUntil[p.Name] = now + 8
                                end
                            end
                        end
                    end

                    -- Adaptive restock-aware sleep: poll faster right at restock boundary, relax otherwise
                    local sleepSec = boughtAny and 1.2 or 5.0
                    if not boughtAny and type(stockMod.SecondsLeft) == "function" then
                        local okSec, sLeft = pcall(stockMod.SecondsLeft)
                        if okSec and type(sLeft) == "number" and sLeft >= 0 and sLeft <= 4 then
                            sleepSec = 1.5
                        end
                    end
                    task.wait(sleepSec)
                else
                    task.wait(4.0)
                end
            end
        end)
    end

    local function stopAutoEquipBestPickaxes()
        equipPickaxeRunToken = equipPickaxeRunToken + 1
        mam.autoEquipBestPickaxes = false
    end

    local function resolveHolderPickaxeName(cfg, hv)
        if type(hv) ~= "table" then
            return "Wooden Pickaxe"
        end
        if type(hv.Pickaxe) == "string" and hv.Pickaxe ~= "" then
            return hv.Pickaxe
        end
        if cfg and type(cfg.GetHolderPickaxe) == "function" then
            local okP, res = pcall(cfg.GetHolderPickaxe, hv)
            if okP then
                if type(res) == "table" and type(res.Name) == "string" and res.Name ~= "" then
                    return res.Name
                elseif type(res) == "string" and res ~= "" then
                    return res
                end
            end
        end
        return "Wooden Pickaxe"
    end

    local function startAutoEquipBestPickaxesLoop()
        equipPickaxeRunToken = equipPickaxeRunToken + 1
        local token = equipPickaxeRunToken
        STATE.spawn(function()
            local pickEquipCooldownUntil = {}
            while STATE.alive() and mam.autoEquipBestPickaxes and equipPickaxeRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                local mg = (not busyTrading) and getMineData() or nil
                local cfg = getModule("MineConfig")
                local now = os.clock()
                local equippedAny = false
                if mg and mg.TutorialDone == true and cfg and type(cfg.Pickaxes) == "table" and type(mg.Holders) == "table" and type(mg.Pickaxes) == "table" then
                    local multByName = {}
                    for _, p in ipairs(cfg.Pickaxes) do
                        if type(p) == "table" and type(p.Name) == "string" then
                            multByName[p.Name] = tonumber(p.Multiplier) or 1
                        end
                    end

                    local ownedPicks = {}
                    for pName, cnt in pairs(mg.Pickaxes) do
                        local n = math.floor(tonumber(cnt) or 0)
                        if type(pName) == "string" and n > 0 and multByName[pName] then
                            table.insert(ownedPicks, { name = pName, count = n, mult = multByName[pName] })
                        end
                    end
                    table.sort(ownedPicks, function(a, b)
                        if a.mult ~= b.mult then return a.mult > b.mult end
                        return a.name < b.name
                    end)

                    local holders = {}
                    for hk, hv in pairs(mg.Holders) do
                        if type(hk) == "string" and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                            local curPick = resolveHolderPickaxeName(cfg, hv)
                            table.insert(holders, {
                                key = hk,
                                power = getHolderUnitPowerScore(cfg, mg, hv),
                                curPick = curPick,
                                curMult = multByName[curPick] or 1,
                            })
                        end
                    end
                    table.sort(holders, function(a, b)
                        if a.power ~= b.power then return a.power > b.power end
                        return a.key < b.key
                    end)

                    if #ownedPicks > 0 and #holders > 0 then
                        -- Count actual worn pickaxe names accurately (GetHolderPickaxe returns a table, not a string)
                        -- so we NEVER fire MineEquipPickaxe when all owned copies are already in holders' hands.
                        local ownedByName = {}
                        for _, op in ipairs(ownedPicks) do
                            ownedByName[op.name] = op.count
                        end
                        local wornByName = {}
                        for _, h in ipairs(holders) do
                            wornByName[h.curPick] = (wornByName[h.curPick] or 0) + 1
                        end

                        local remaining = {}
                        for _, op in ipairs(ownedPicks) do
                            remaining[op.name] = op.count
                        end

                        for _, h in ipairs(holders) do
                            if not (STATE.alive() and mam.autoEquipBestPickaxes and equipPickaxeRunToken == token) then
                                break
                            end
                            local desiredPick = nil
                            for _, op in ipairs(ownedPicks) do
                                if (remaining[op.name] or 0) > 0 then
                                    desiredPick = op.name
                                    remaining[op.name] = remaining[op.name] - 1
                                    break
                                end
                            end
                            local desiredMult = desiredPick and (multByName[desiredPick] or 1) or 0
                            if desiredPick and h.curPick ~= desiredPick and desiredMult > h.curMult and (pickEquipCooldownUntil[desiredPick] or 0) <= os.clock() then
                                local freeCopies = (ownedByName[desiredPick] or 0) - (wornByName[desiredPick] or 0)
                                if freeCopies > 0 then
                                    local prevPick = h.curPick
                                    sendGameEvent("MineEquipPickaxe", h.key, desiredPick)
                                    equippedAny = true
                                    task.wait(0.35)
                                    local d2After = getFullPlayerData(true)
                                    local mgAfter = d2After and type(d2After.MineGame) == "table" and d2After.MineGame or nil
                                    local hvAfter = mgAfter and type(mgAfter.Holders) == "table" and mgAfter.Holders[h.key] or nil
                                    local newPick = hvAfter and resolveHolderPickaxeName(cfg, hvAfter) or prevPick
                                    if newPick == desiredPick then
                                        wornByName[prevPick] = math.max(0, (wornByName[prevPick] or 1) - 1)
                                        wornByName[desiredPick] = (wornByName[desiredPick] or 0) + 1
                                        h.curPick = desiredPick
                                        h.curMult = desiredMult
                                    else
                                        -- Server rejected equip (already in hands or locked): cool down 30s & stop pass (zero toast spam)
                                        pickEquipCooldownUntil[desiredPick] = os.clock() + 30
                                        break
                                    end
                                end
                            end
                        end
                    end
                end
                task.wait(equippedAny and 4.0 or 8.0)
            end
        end)
    end

    local function stopAutoEquipBestAces()
        equipAcesRunToken = equipAcesRunToken + 1
        mam.autoEquipBestAces = false
    end

    local function startAutoEquipBestAcesLoop()
        equipAcesRunToken = equipAcesRunToken + 1
        local token = equipAcesRunToken
        STATE.spawn(function()
            while STATE.alive() and mam.autoEquipBestAces and equipAcesRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                local mg = (not busyTrading) and getMineData() or nil
                local inv = getModule("MineInventory")
                if mg and mg.TutorialDone == true and mg.AcesUnlocked == true and inv and type(inv.Collect) == "function" then
                    local openSlots = math.max(0, math.floor(tonumber(mg.AceSlotsOpen) or 0))
                    if openSlots > 0 then
                        local acesArr = type(mg.Aces) == "table" and mg.Aces or {}
                        local equippedAceKeys = {}
                        for i = 1, openSlots do
                            if type(acesArr[i]) == "string" and acesArr[i] ~= "" then
                                equippedAceKeys[acesArr[i]] = true
                            end
                        end

                        local okC, entries = pcall(inv.Collect, mg, "All")
                        local candidates = {}
                        if okC and type(entries) == "table" then
                            for _, e in ipairs(entries) do
                                if type(e) == "table" and e.Kind == "Character" and type(e.Key) == "string" and (tonumber(e.Count) or 0) > 0 then
                                    local cname = tostring(e.Name or e.Display or e.Key)
                                    local info = getItemInfoSafe(cname)
                                    if isAceCharacterInfo(info) and not equippedAceKeys[e.Key] then
                                        table.insert(candidates, {
                                            key = e.Key,
                                            name = cname,
                                            power = getUnitPowerScore(cname, e.Level, e.Variant, e.MineSpeedLevel, mg),
                                        })
                                    end
                                end
                            end
                        end
                        table.sort(candidates, function(a, b)
                            if a.power ~= b.power then return a.power > b.power end
                            return a.name < b.name
                        end)

                        local candIdx = 1
                        for slotIdx = 1, openSlots do
                            if not (STATE.alive() and mam.autoEquipBestAces and equipAcesRunToken == token) then
                                break
                            end
                            local curKey = acesArr[slotIdx]
                            local cand = candidates[candIdx]
                            if cand then
                                local curPower = -1
                                if type(curKey) == "string" and curKey ~= "" then
                                    local aName, aLv, aVar, _, aMspd = curKey, 1, nil, 1, 1
                                    if type(cfg.ParseCharStack) == "function" then
                                        local okP, n, lv, vr, _, ms = pcall(cfg.ParseCharStack, curKey)
                                        if okP and type(n) == "string" and n ~= "" then
                                            aName, aLv, aVar, aMspd = n, lv or 1, vr, ms or 1
                                        end
                                    end
                                    curPower = getUnitPowerScore(aName, aLv, aVar, aMspd, mg)
                                end
                                if curPower < 0 or cand.power > curPower then
                                    sendGameEvent("MineAceSet", slotIdx, cand.key, "bag")
                                    candIdx = candIdx + 1
                                    task.wait(0.3)
                                end
                            end
                        end
                    end
                end
                task.wait(5.0)
            end
        end)
    end

    local function isAnyAutoUpgradeEnabled()
        return mam.upgradeDamage == true
            or mam.upgradeWalkSpeed == true
            or mam.upgradeMiningSpeed == true
    end

    local function stopAutoUpgrade()
        autoUpgradeRunToken = autoUpgradeRunToken + 1
        mam.upgradeDamage = false
        mam.upgradeWalkSpeed = false
        mam.upgradeMiningSpeed = false
    end

    local function startAutoUpgradeLoop()
        autoUpgradeRunToken = autoUpgradeRunToken + 1
        local token = autoUpgradeRunToken
        STATE.spawn(function()
            local consecutiveNoOp = 0
            while STATE.alive() and isAnyAutoUpgradeEnabled() and autoUpgradeRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                local mg = (not busyTrading) and getMineData() or nil
                local cfg = getModule("MineConfig")
                local itemsMod = getModule("Items")
                local upgradedThisPass = false

                if mg and mg.TutorialDone == true and cfg and type(mg.Holders) == "table" and itemsMod and type(itemsMod.GetItemData) == "function" then
                    local money = getPlayerMoney()
                    local spendable = computeSpendableMoney(money)

                    local holders = {}
                    for hk, hv in pairs(mg.Holders) do
                        if type(hk) == "string" and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                            local item = getItemInfoSafe(hv.CharName)
                            if item then
                                table.insert(holders, {
                                    key = hk,
                                    hv = hv,
                                    item = item,
                                    power = getHolderUnitPowerScore(cfg, mg, hv),
                                })
                            end
                        end
                    end

                    -- Smart Growth (Train One Miner): prioritize strongest miner first until capped
                    if mam.smartGrowthTrainOne and #holders > 1 then
                        table.sort(holders, function(a, b)
                            if a.power ~= b.power then return a.power > b.power end
                            return a.key < b.key
                        end)
                    end

                    local function findCheapestForList(list)
                        local best = nil
                        local speedCap = tonumber(cfg.CharSpeedMaxLevel) or 50
                        local mineCap = tonumber(cfg.CharMineSpeedMaxLevel) or 50
                        local maxDmg = math.max(0, math.floor(tonumber(mam.maxDamageLevel) or 0))
                        local maxSpd = math.max(0, math.floor(tonumber(mam.maxWalkSpeedLevel) or 0))
                        local maxMine = math.max(0, math.floor(tonumber(mam.maxMiningSpeedLevel) or 0))

                        for _, h in ipairs(list) do
                            if mam.upgradeDamage and type(cfg.GetHolderLevel) == "function" and type(cfg.GetCharacterUpgradeCost) == "function" then
                                local okL, curL = pcall(cfg.GetHolderLevel, h.hv)
                                local okCap, capL = pcall(cfg.GetCharLevelCap, mg, h.key, h.hv, h.item, itemsMod.GetItemData)
                                local lvl = (okL and tonumber(curL)) or 1
                                local cap = (okCap and tonumber(capL)) or 100
                                if lvl < cap and (maxDmg == 0 or lvl < maxDmg) then
                                    local okRaw, rawCost = pcall(cfg.GetCharacterUpgradeCost, lvl, h.item)
                                    local okFin, finCost = pcall(cfg.PassiveCost, mg, rawCost, nil)
                                    local cost = (okFin and tonumber(finCost)) or (okRaw and tonumber(rawCost)) or nil
                                    if cost and cost > 0 and (not best or cost < best.cost) then
                                        best = { holderKey = h.key, stat = "Damage", cost = cost, beforeLvl = lvl }
                                    end
                                end
                            end

                            if mam.upgradeWalkSpeed and type(cfg.GetHolderSpeedLevel) == "function" and type(cfg.GetCharacterSpeedUpgradeCost) == "function" then
                                local okL, curL = pcall(cfg.GetHolderSpeedLevel, h.hv)
                                local lvl = (okL and tonumber(curL)) or 0
                                if lvl < speedCap and (maxSpd == 0 or lvl < maxSpd) then
                                    local okRaw, rawCost = pcall(cfg.GetCharacterSpeedUpgradeCost, lvl, h.item)
                                    local okFin, finCost = pcall(cfg.PassiveCost, mg, rawCost, "Speed")
                                    local cost = (okFin and tonumber(finCost)) or (okRaw and tonumber(rawCost)) or nil
                                    if cost and cost > 0 and (not best or cost < best.cost) then
                                        best = { holderKey = h.key, stat = "Speed", cost = cost, beforeLvl = lvl }
                                    end
                                end
                            end

                            if mam.upgradeMiningSpeed and type(cfg.GetHolderMineSpeedLevel) == "function" and type(cfg.GetCharacterMineSpeedUpgradeCost) == "function" then
                                local okL, curL = pcall(cfg.GetHolderMineSpeedLevel, h.hv)
                                local lvl = (okL and tonumber(curL)) or 0
                                if lvl < mineCap and (maxMine == 0 or lvl < maxMine) then
                                    local okRaw, rawCost = pcall(cfg.GetCharacterMineSpeedUpgradeCost, lvl, h.item)
                                    local okFin, finCost = pcall(cfg.PassiveCost, mg, rawCost, "Speed")
                                    local cost = (okFin and tonumber(finCost)) or (okRaw and tonumber(rawCost)) or nil
                                    if cost and cost > 0 and (not best or cost < best.cost) then
                                        best = { holderKey = h.key, stat = "Mining", cost = cost, beforeLvl = lvl }
                                    end
                                end
                            end
                        end
                        return best
                    end

                    local chosen = nil
                    if mam.smartGrowthTrainOne and #holders > 0 then
                        for _, h in ipairs(holders) do
                            local cand = findCheapestForList({ h })
                            if cand and cand.cost <= spendable then
                                chosen = cand
                                break
                            end
                        end
                    else
                        chosen = findCheapestForList(holders)
                    end

                    if chosen and chosen.cost <= spendable then
                        sendGameEvent("MineUpgradeCharacter", chosen.holderKey, chosen.stat, 1)
                        upgradedThisPass = true
                        task.wait(0.4)
                        local mgAfter = getMineData()
                        local hvAfter = mgAfter and type(mgAfter.Holders) == "table" and mgAfter.Holders[chosen.holderKey] or nil
                        local afterLvl = chosen.beforeLvl
                        if hvAfter then
                            if chosen.stat == "Damage" and type(cfg.GetHolderLevel) == "function" then
                                afterLvl = select(2, pcall(cfg.GetHolderLevel, hvAfter)) or afterLvl
                            elseif chosen.stat == "Speed" and type(cfg.GetHolderSpeedLevel) == "function" then
                                afterLvl = select(2, pcall(cfg.GetHolderSpeedLevel, hvAfter)) or afterLvl
                            elseif chosen.stat == "Mining" and type(cfg.GetHolderMineSpeedLevel) == "function" then
                                afterLvl = select(2, pcall(cfg.GetHolderMineSpeedLevel, hvAfter)) or afterLvl
                            end
                        end
                        if (tonumber(afterLvl) or 0) > (tonumber(chosen.beforeLvl) or 0) then
                            consecutiveNoOp = 0
                        else
                            consecutiveNoOp = math.min(4, consecutiveNoOp + 1)
                        end
                    else
                        consecutiveNoOp = 0
                    end
                end

                if consecutiveNoOp > 0 then
                    task.wait(math.min(12, 2.0 * consecutiveNoOp))
                else
                    task.wait(upgradedThisPass and 0.15 or 1.8)
                end
            end
        end)
    end

    local MUTATION_RUNG_FALLBACK = {
        normal = 1,
        bronze = 2,
        diamond = 3,
        platinum = 4,
        rainbow = 5,
        frozen = 6,
        inferno = 7,
        nightmare = 8,
        unreal = 9,
        unleashed = 10,
        paradox = 11,
    }

    local function getMutationRung(cfg, variantName)
        local clean = tostring(variantName or "Normal"):gsub("^%s+", ""):gsub("%s+$", "")
        if clean == "" then
            return 1
        end
        if cfg and type(cfg.MutationRung) == "function" then
            local okR, rung = pcall(cfg.MutationRung, clean)
            if okR and type(rung) == "number" and rung >= 1 then
                return rung
            end
        end
        return MUTATION_RUNG_FALLBACK[string.lower(clean)] or 1
    end

    local function stopAutoRollMutation()
        autoRollMutationRunToken = autoRollMutationRunToken + 1
        mam.autoRollMutation = false
    end

    local function startAutoRollMutationLoop()
        autoRollMutationRunToken = autoRollMutationRunToken + 1
        local token = autoRollMutationRunToken
        STATE.spawn(function()
            local slotCooldownUntil = {}
            while STATE.alive() and mam.autoRollMutation and autoRollMutationRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                local mg = (not busyTrading) and getMineData() or nil
                local cfg = getModule("MineConfig")
                local targetName = tostring(mam.targetMutation or ""):gsub("^%s+", ""):gsub("%s+$", "")
                local slots = type(mam.minerSlotsToRoll) == "table" and mam.minerSlotsToRoll or {}
                local rolledThisPass = false

                if mg and mg.TutorialDone == true and cfg and type(mg.Holders) == "table" and targetName ~= "" and #slots > 0 then
                    local targetRung = getMutationRung(cfg, targetName)
                    if targetRung >= 2 then
                        local money = getPlayerMoney()
                        local spendable = computeSpendableMoney(money)
                        local now = os.clock()

                        for _, slotKey in ipairs(slots) do
                            if not (STATE.alive() and mam.autoRollMutation and autoRollMutationRunToken == token) then
                                break
                            end
                            local hv = mg.Holders[slotKey]
                            if (slotCooldownUntil[slotKey] or 0) <= now and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                                local isScaled = type(cfg.GetHolderScaled) == "function" and select(2, pcall(cfg.GetHolderScaled, hv)) == true
                                local curVar = (type(cfg.GetHolderVariant) == "function" and select(2, pcall(cfg.GetHolderVariant, hv))) or hv.Variant or "Normal"
                                local isSetterOnly = type(cfg.IsSetterOnlyVariant) == "function" and select(2, pcall(cfg.IsSetterOnlyVariant, curVar)) == true
                                if not isScaled and not isSetterOnly then
                                    local curRung = getMutationRung(cfg, curVar)
                                    if curRung < targetRung then
                                        local item = getItemInfoSafe(hv.CharName)
                                        local cost = nil
                                        if item and type(cfg.GetMutationRollCost) == "function" then
                                            local okCost, cVal = pcall(cfg.GetMutationRollCost, item, mg)
                                            if okCost and type(cVal) == "number" and cVal >= 0 then
                                                cost = cVal
                                            end
                                        end
                                        if cost ~= nil and spendable >= cost then
                                            local moneyBefore = getPlayerMoney()
                                            sendGameEvent("MineRollMutation", slotKey)
                                            spendable = math.max(0, spendable - cost)
                                            rolledThisPass = true
                                            task.wait(0.5)
                                            -- Verify roll took effect; if rejected/no change, cool down slot for 10s
                                            local mgAfter = getMineData()
                                            local hvAfter = mgAfter and type(mgAfter.Holders) == "table" and mgAfter.Holders[slotKey] or nil
                                            local varAfter = hvAfter and ((type(cfg.GetHolderVariant) == "function" and select(2, pcall(cfg.GetHolderVariant, hvAfter))) or hvAfter.Variant or "Normal") or curVar
                                            local moneyAfter = getPlayerMoney()
                                            if cost > 0 and moneyAfter >= moneyBefore and varAfter == curVar then
                                                slotCooldownUntil[slotKey] = os.clock() + 10
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end

                task.wait(rolledThisPass and 0.6 or 2.5)
            end
        end)
    end

    -- =========================================================================
    -- Summon & Enchant Engines (Check Stock First, Safe x10 Fallback, Zero Spam)
    -- =========================================================================
    local ENCHANT_TIER_FALLBACK = {
        blazing = 1,
        glacial = 2,
        quaking = 3,
        surging = 4,
        radiant = 5,
        thundering = 6,
        cataclysmic = 7,
        sundering = 8,
        timeless = 9,
        sovereign = 10,
        spellbound = 10,
        eclipsing = 11,
        colossal = 12,
        worldforged = 13,
        starfall = 14,
        cosmic = 15,
    }

    local function getEnchantCatalogSafe()
        local cfg = getModule("MineConfig")
        if cfg and type(cfg.GetEnchantCatalog) == "function" then
            local ok, cat = pcall(cfg.GetEnchantCatalog)
            if ok and type(cat) == "table" then
                return cat
            end
        end
        return getModule("MineEnchantCatalog")
    end

    local function getEnchantTier(cat, enchName)
        local clean = tostring(enchName or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if clean == "" then
            return 0
        end
        if type(cat) == "table" and type(cat.TierOf) == "function" then
            local okT, tier = pcall(cat.TierOf, clean)
            if okT and type(tier) == "number" and tier > 0 then
                return tier
            end
        end
        return ENCHANT_TIER_FALLBACK[string.lower(clean)] or 0
    end

    local function getEnchantRank(cat, enchName)
        local clean = tostring(enchName or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if clean == "" then
            return 0
        end
        if type(cat) == "table" and type(cat.Rank) == "function" then
            local okR, rank = pcall(cat.Rank, clean)
            if okR and type(rank) == "number" and rank > 0 then
                return rank
            end
        end
        return ENCHANT_TIER_FALLBACK[string.lower(clean)] or 0
    end

    local function stopAutoSummon()
        autoSummonRunToken = autoSummonRunToken + 1
        mam.autoSummon = false
    end

    local function startAutoSummonLoop()
        autoSummonRunToken = autoSummonRunToken + 1
        local token = autoSummonRunToken
        STATE.spawn(function()
            local x10FallbackUntil = 0
            local failStreak = 0
            while STATE.alive() and mam.autoSummon and autoSummonRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                local mg = (not busyTrading) and getMineData() or nil
                local cfg = getModule("MineConfig")
                local sCat = getModule("MineSummonCatalog")
                local summonedThisPass = false

                if mg and mg.TutorialDone == true and cfg then
                    local unlocked = true
                    if sCat and type(sCat.Unlocked) == "function" then
                        local okU, u = pcall(sCat.Unlocked, mg)
                        if okU and u == false then
                            unlocked = false
                        end
                    end
                    local scrolls = (type(cfg.GetSummonScrollCount) == "function" and select(2, pcall(cfg.GetSummonScrollCount, mg)))
                        or tonumber(mg.SummonScrolls)
                        or 0
                    if unlocked and scrolls >= 1 then
                        local now = os.clock()
                        local canTryX10 = mam.rollSummonX10 == true
                            and scrolls >= 10
                            and now >= x10FallbackUntil
                            and getModule("MineSummonTen") ~= nil
                        local count = canTryX10 and 10 or 1
                        sendGameEvent("MineSummon", count)
                        summonedThisPass = true
                        task.wait(0.65)
                        local mgAfter = getMineData()
                        local scrollsAfter = mgAfter and ((type(cfg.GetSummonScrollCount) == "function" and select(2, pcall(cfg.GetSummonScrollCount, mgAfter))) or tonumber(mgAfter.SummonScrolls) or scrolls) or scrolls
                        if scrollsAfter < scrolls then
                            failStreak = 0
                        elseif count == 10 then
                            -- Game did not accept x10; fall back safely to x1
                            x10FallbackUntil = os.clock() + 120
                            failStreak = 0
                        else
                            failStreak = math.min(4, failStreak + 1)
                        end
                    else
                        failStreak = 0
                    end
                end

                if failStreak > 0 then
                    task.wait(math.min(20, 4 * failStreak))
                else
                    task.wait(summonedThisPass and 0.6 or 3.5)
                end
            end
        end)
    end

    local function stopAutoRollEnchant()
        autoRollEnchantRunToken = autoRollEnchantRunToken + 1
        mam.autoRollEnchant = false
    end

    local function startAutoRollEnchantLoop()
        autoRollEnchantRunToken = autoRollEnchantRunToken + 1
        local token = autoRollEnchantRunToken
        STATE.spawn(function()
            local x10FallbackUntil = 0
            local failStreak = 0
            while STATE.alive() and mam.autoRollEnchant and autoRollEnchantRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                local mg = (not busyTrading) and getMineData() or nil
                local cfg = getModule("MineConfig")
                local cat = getEnchantCatalogSafe()
                local rolledThisPass = false

                if mg and mg.TutorialDone == true and cfg then
                    local unlocked = true
                    if type(cfg.EnchantsUnlocked) == "function" then
                        local okU, u = pcall(cfg.EnchantsUnlocked, mg)
                        if okU and u == false then unlocked = false end
                    elseif type(cat) == "table" and type(cat.Unlocked) == "function" then
                        local okU, u = pcall(cat.Unlocked, mg)
                        if okU and u == false then unlocked = false end
                    end

                    local dice = (type(cfg.GetEnchantDiceCount) == "function" and select(2, pcall(cfg.GetEnchantDiceCount, mg)))
                        or tonumber(mg.EnchantDice)
                        or 0

                    local targetName = tostring(mam.targetEnchant or ""):gsub("^%s+", ""):gsub("%s+$", "")
                    local targetTier = getEnchantTier(cat, targetName)
                    local targetReached = false

                    if targetTier > 0 then
                        local bestTier = 0
                        if type(mg.EnchantItems) == "table" then
                            for eName, cnt in pairs(mg.EnchantItems) do
                                if (tonumber(cnt) or 0) > 0 then
                                    local t = getEnchantTier(cat, eName)
                                    if t > bestTier then bestTier = t end
                                end
                            end
                        end
                        if type(mg.Enchants) == "table" then
                            for _, eName in pairs(mg.Enchants) do
                                if type(eName) == "string" and eName ~= "" then
                                    local t = getEnchantTier(cat, eName)
                                    if t > bestTier then bestTier = t end
                                end
                            end
                        end
                        if bestTier >= targetTier then
                            targetReached = true
                        end
                    end

                    if unlocked and dice >= 1 and not targetReached then
                        local now = os.clock()
                        local canTryX10 = mam.rollSummonX10 == true
                            and dice >= 10
                            and now >= x10FallbackUntil
                            and getModule("MineEnchantTen") ~= nil
                        local count = canTryX10 and 10 or 1
                        sendGameEvent("MineRollEnchant", count, nil)
                        rolledThisPass = true
                        task.wait(0.65)
                        local mgAfter = getMineData()
                        local diceAfter = mgAfter and ((type(cfg.GetEnchantDiceCount) == "function" and select(2, pcall(cfg.GetEnchantDiceCount, mgAfter))) or tonumber(mgAfter.EnchantDice) or dice) or dice
                        if diceAfter < dice then
                            failStreak = 0
                        elseif count == 10 then
                            -- Game did not accept x10; fall back safely to x1
                            x10FallbackUntil = os.clock() + 120
                            failStreak = 0
                        else
                            failStreak = math.min(4, failStreak + 1)
                        end
                    else
                        failStreak = 0
                    end
                end

                if failStreak > 0 then
                    task.wait(math.min(20, 4 * failStreak))
                else
                    task.wait(rolledThisPass and 0.6 or 3.5)
                end
            end
        end)
    end

    local function stopAutoEquipBestEnchants()
        autoEquipEnchantsRunToken = autoEquipEnchantsRunToken + 1
        mam.autoEquipBestEnchants = false
    end

    local function startAutoEquipBestEnchantsLoop()
        autoEquipEnchantsRunToken = autoEquipEnchantsRunToken + 1
        local token = autoEquipEnchantsRunToken
        STATE.spawn(function()
            local holderCooldownUntil = {}
            while STATE.alive() and mam.autoEquipBestEnchants and autoEquipEnchantsRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                local mg = (not busyTrading) and getMineData() or nil
                local cfg = getModule("MineConfig")
                local cat = getEnchantCatalogSafe()

                if mg and mg.TutorialDone == true and cfg and type(mg.Holders) == "table" and type(mg.EnchantItems) == "table" then
                    local sparePool = {}
                    for eName, cnt in pairs(mg.EnchantItems) do
                        local n = math.floor(tonumber(cnt) or 0)
                        if type(eName) == "string" and eName ~= "" and n > 0 then
                            table.insert(sparePool, {
                                name = eName,
                                count = n,
                                tier = getEnchantTier(cat, eName),
                                rank = getEnchantRank(cat, eName),
                            })
                        end
                    end
                    table.sort(sparePool, function(a, b)
                        if a.tier ~= b.tier then return a.tier > b.tier end
                        if a.rank ~= b.rank then return a.rank > b.rank end
                        return a.name < b.name
                    end)

                    if #sparePool > 0 then
                        local wornMap = type(mg.Enchants) == "table" and mg.Enchants or {}
                        local holders = {}
                        for hk, hv in pairs(mg.Holders) do
                            if type(hk) == "string" and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                                local curEnch = type(wornMap[hk]) == "string" and wornMap[hk] or ""
                                table.insert(holders, {
                                    key = hk,
                                    power = getHolderUnitPowerScore(cfg, mg, hv),
                                    curEnch = curEnch,
                                    curTier = getEnchantTier(cat, curEnch),
                                    curRank = getEnchantRank(cat, curEnch),
                                })
                            end
                        end
                        table.sort(holders, function(a, b)
                            if a.power ~= b.power then return a.power > b.power end
                            return a.key < b.key
                        end)

                        local now = os.clock()
                        for _, h in ipairs(holders) do
                            if not (STATE.alive() and mam.autoEquipBestEnchants and autoEquipEnchantsRunToken == token) then
                                break
                            end
                            if (holderCooldownUntil[h.key] or 0) <= now then
                                local bestSpare = nil
                                for _, sp in ipairs(sparePool) do
                                    if sp.count > 0 then
                                        bestSpare = sp
                                        break
                                    end
                                end
                                if bestSpare then
                                    local isBetter = (h.curEnch == "")
                                        or (bestSpare.tier > h.curTier)
                                        or (bestSpare.tier == h.curTier and bestSpare.rank > h.curRank)
                                    if isBetter and h.curEnch ~= bestSpare.name then
                                        sendGameEvent("MineEquipEnchant", h.key, bestSpare.name)
                                        bestSpare.count = bestSpare.count - 1
                                        task.wait(0.35)
                                        local mgAfter = getMineData()
                                        local wornAfter = mgAfter and type(mgAfter.Enchants) == "table" and mgAfter.Enchants[h.key] or ""
                                        if wornAfter ~= bestSpare.name then
                                            holderCooldownUntil[h.key] = os.clock() + 10
                                        end
                                    end
                                end
                            end
                        end
                    end
                end

                task.wait(4.5)
            end
        end)
    end

    local function stopAutoClaimIndexRewards(reason)
        autoClaimIndexRunToken = autoClaimIndexRunToken + 1
        mam.autoClaimIndexRewards = false
        if reason then
            setTradeStatus("Auto Claimed Rewards Index — " .. tostring(reason))
        end
    end

    local function startAutoClaimIndexRewardsLoop()
        autoClaimIndexRunToken = autoClaimIndexRunToken + 1
        local token = autoClaimIndexRunToken

        STATE.spawn(function()
            local totalClaimed = 0
            local announcedClaimDone = false
            local claimAttemptCooldownUntil = {}

            while STATE.alive() and mam.autoClaimIndexRewards and autoClaimIndexRunToken == token do
                local mirc = getModule("MineIndexRewardsConfig")
                local mg = getMineData()

                if type(mirc) ~= "table" or not mg or type(mirc.Keys) ~= "function" or type(mirc.State) ~= "function" then
                    setTradeStatus("Auto Claimed Rewards Index — Waiting for Index Rewards module...")
                    task.wait(3.0)
                else
                    local claimEventName = (type(mirc.Events) == "table" and mirc.Events.Claim) or "MineIndexClaim"
                    local okKeys, categories = pcall(mirc.Keys)
                    local claimedThisPass = 0
                    local now = os.clock()

                    if okKeys and type(categories) == "table" then
                        for _, catKey in ipairs(categories) do
                            if not (STATE.alive() and mam.autoClaimIndexRewards and autoClaimIndexRunToken == token) then
                                break
                            end
                            local okState, st = pcall(mirc.State, mg, catKey)
                            if okState and type(st) == "table" and type(st.Track) == "table" then
                                for _, tier in ipairs(st.Track) do
                                    if type(tier) == "table" and tier.Reached == true and tier.Claimed ~= true then
                                        local rewards = type(tier.Rewards) == "table" and tier.Rewards or {}
                                        local claimedFlags = type(tier.ClaimedRewards) == "table" and tier.ClaimedRewards or {}
                                        for rIdx = 1, #rewards do
                                            if not (STATE.alive() and mam.autoClaimIndexRewards and autoClaimIndexRunToken == token) then
                                                break
                                            end
                                            local attemptKey = tostring(catKey) .. ":" .. tostring(tier.Key) .. ":" .. tostring(rIdx)
                                            if claimedFlags[rIdx] ~= true and (claimAttemptCooldownUntil[attemptKey] or 0) <= now then
                                                claimAttemptCooldownUntil[attemptKey] = now + 20
                                                local okSend = sendGameEvent(claimEventName, catKey, tier.Key, rIdx)
                                                if okSend then
                                                    claimedThisPass = claimedThisPass + 1
                                                    totalClaimed = totalClaimed + 1
                                                    setTradeStatus(string.format("Claimed Index Reward %s (Tier %s #%d)", tostring(catKey), tostring(tier.Key), rIdx))
                                                end
                                                task.wait(0.28)
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end

                    if claimedThisPass == 0 then
                        local doneMsg = totalClaimed > 0
                            and string.format("All Claimed! Collected %d unlocked Index Reward%s. Standing by (toggle ON).", totalClaimed, totalClaimed == 1 and "" or "s")
                            or "Standing by (toggle ON) — No claimable Index Rewards right now."
                        setTradeStatus(doneMsg)
                        if not announcedClaimDone then
                            announcedClaimDone = true
                            if totalClaimed > 0 then
                                STATE.notify("Auto Claimed Rewards Index", doneMsg, 4)
                                notifyFeatureAllComplete("autoClaimIndexRewards", "Auto Claimed Rewards Index", doneMsg)
                            end
                        end
                        task.wait(8.0)
                    else
                        announcedClaimDone = false
                        task.wait(1.0)
                    end
                end
            end
        end)
    end

    -- =========================================================================
    -- PROGRESS (Research, Upgrades, and Zones) & REWARDS Engines
    -- Grouped into PR table to keep M.init() well below Luau's 200-local limit
    -- Official Safe Events (Zero hookmetamethod / __namecall), Check Availability First
    -- =========================================================================
    function PR.isAnyProgressEnabled()
        return mam.autoResearch == true
            or mam.autoUpgradeTapPower == true
            or mam.autoBuyMinerSlots == true
            or mam.autoUnlockBestZone == true
            or mam.autoColossusMaxLevel == true
            or mam.autoExpandPlotAnnex == true
            or mam.autoEquipBestGear == true
    end

    function PR.isAnyRewardsEnabled()
        return mam.autoRedeemCodes == true
            or mam.autoDailySpin == true
            or mam.autoClaimMailbox == true
            or mam.autoClaimDailyQuests == true
            or mam.autoClaimGroupBuff == true
            or mam.autoEventClaim == true
            or mam.smartTrial == true
            or mam.autoClaimTrial == true
    end

    function PR.resolveZoneFromLabel(cfg, label)
        local clean = tostring(label or ""):gsub("^%s+", ""):gsub("%s+$", "")
        local idxNum = tonumber(clean:match("^[Zz](%d+)")) or tonumber(clean:match("[Zz]one%s+(%d+)"))
        local nameOnly = clean:gsub("^[Zz]%d+%s+", ""):gsub("^[Zz]one%s+%d+%s*%-*%s*", "")
        local lowName = string.lower(nameOnly)
        if cfg and type(cfg.Zones) == "table" then
            if idxNum then
                local zk = "Z" .. tostring(idxNum)
                local z = cfg.Zones[zk] or cfg.Zones[idxNum]
                if type(z) == "table" then
                    return zk, idxNum, tostring(z.Name or clean)
                end
            end
            for i = 1, 16 do
                local zk = "Z" .. tostring(i)
                local z = cfg.Zones[zk] or cfg.Zones[i]
                if type(z) == "table" then
                    local zn = string.lower(tostring(z.Name or ""))
                    if lowName ~= "" and (zn == lowName or string.lower(zk) == lowName) then
                        return zk, i, tostring(z.Name or clean)
                    end
                end
            end
        end
        local fallbackIdx = idxNum or 1
        return "Z" .. tostring(fallbackIdx), fallbackIdx, clean ~= "" and clean or "Z1 The Underground"
    end

    function PR.runTravelToZone(zoneLabel)
        local mg = getMineData()
        local cfg = getModule("MineConfig")
        local zoneKey, zoneIdx, displayName = PR.resolveZoneFromLabel(cfg, zoneLabel)
        if mg and type(mg.UnlockedZones) == "table" then
            local unlocked = mg.UnlockedZones[zoneKey] == true
                or mg.UnlockedZones[zoneIdx] == true
                or mg.UnlockedZones[tostring(zoneIdx)] == true
                or zoneIdx <= 1
            if not unlocked then
                queueNotify("Zone Travel", displayName .. " is still locked.", 3)
                return false
            end
        end
        local ok = sendGameEvent("MineSelectZone", zoneKey)
        if ok then
            queueNotify("Zone Travel", "Traveling to " .. displayName .. ".", 3)
        end
        return ok
    end

    function PR.runTeleportToPlot()
        local ok = sendGameEvent("MineTeleport", "Plot")
        queueNotify("Plot & Gear", "Teleported to Plot.", 3)
        return ok
    end

    function PR.runTeleportToHub()
        local ok = sendGameEvent("MineTeleport", "Hub")
        queueNotify("Plot & Gear", "Teleported to Hub.", 3)
        return ok
    end

    function PR.stopProgress()
        PR.progressRunToken = PR.progressRunToken + 1
        mam.autoResearch = false
        mam.autoUpgradeTapPower = false
        mam.autoBuyMinerSlots = false
        mam.autoUnlockBestZone = false
        mam.autoColossusMaxLevel = false
        mam.autoExpandPlotAnnex = false
        mam.autoEquipBestGear = false
    end

    function PR.startProgressLoop()
        PR.progressRunToken = PR.progressRunToken + 1
        local token = PR.progressRunToken
        STATE.spawn(function()
            local cooldownUntil = {}
            while STATE.alive() and PR.isAnyProgressEnabled() and PR.progressRunToken == token do
                local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                local d2 = (not busyTrading) and getFullPlayerData() or nil
                local mg = d2 and type(d2.MineGame) == "table" and d2.MineGame or getMineData()
                local cfg = getModule("MineConfig")
                local now = os.clock()

                if mg and mg.TutorialDone == true and cfg then
                    local money = (d2 and tonumber(d2.Money)) or getPlayerMoney()
                    local spendable = computeSpendableMoney(money)

                    -- 1. Auto Research (Cheapest Node First across unlocked zones via MineBuySkill + Team Power gate)
                    if mam.autoResearch and (cooldownUntil.research or 0) <= now then
                        local unlockedMap = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
                        local allSkills = type(mg.Skills) == "table" and mg.Skills or {}
                        local myPower = tonumber(LocalPlayer:GetAttribute("MinePower")) or 0
                        local bestNode, bestCost = nil, nil
                        if type(cfg.GetSkillNodes) == "function" and type(cfg.IsSkillNodeOpen) == "function" and type(cfg.IsSkillNodeMaxed) == "function" then
                            for zIdx = 1, 16 do
                                local zKey = "Z" .. tostring(zIdx)
                                if unlockedMap[zKey] == true or zIdx == 1 then
                                    local okN, nodes = pcall(cfg.GetSkillNodes, zKey)
                                    local zSkills = type(allSkills[zKey]) == "table" and allSkills[zKey] or {}
                                    if okN and type(nodes) == "table" then
                                        for _, node in ipairs(nodes) do
                                            if type(node) == "table" and node.Id and node.Family then
                                                local okMax, isMax = pcall(cfg.IsSkillNodeMaxed, zSkills, node)
                                                local okOpen, isOpen = pcall(cfg.IsSkillNodeOpen, zSkills, node)
                                                local cdKey = "res:" .. zKey .. ":" .. tostring(node.Id)
                                                if okMax and not isMax and okOpen and isOpen and (cooldownUntil[cdKey] or 0) <= now then
                                                    local curLv = tonumber(zSkills[node.Family]) or 0
                                                    -- Verify Team Power requirement (MineConfig.GetSkillPowerReq) before buying (zero toast spam)
                                                    local powerOk = true
                                                    if type(cfg.GetSkillPowerReq) == "function" then
                                                        local okP, reqPower = pcall(cfg.GetSkillPowerReq, zKey, node.Family, curLv + 1)
                                                        if okP and type(reqPower) == "number" and reqPower > 0 and myPower < reqPower then
                                                            powerOk = false
                                                        end
                                                    end
                                                    if powerOk then
                                                        local cost = nil
                                                        if type(cfg.GetSkillCost) == "function" then
                                                            -- Verified via MineSkillTreeClient: GetSkillCost(zoneKey, curLv, family)
                                                            local okC, cVal = pcall(cfg.GetSkillCost, zKey, curLv, node.Family)
                                                            if okC and type(cVal) == "number" then cost = cVal end
                                                        end
                                                        if cost and cost > 0 and spendable >= cost and (bestCost == nil or cost < bestCost) then
                                                            bestCost = cost
                                                            bestNode = { zKey = zKey, family = node.Family, id = node.Id, prevLv = curLv, cdKey = cdKey }
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                        if bestNode then
                            sendGameEvent("MineBuySkill", bestNode.zKey, bestNode.family, bestNode.id)
                            spendable = math.max(0, spendable - (bestCost or 0))
                            task.wait(0.4)
                            local mgAfter = getMineData()
                            local zSkillsAfter = mgAfter and type(mgAfter.Skills) == "table" and type(mgAfter.Skills[bestNode.zKey]) == "table" and mgAfter.Skills[bestNode.zKey] or nil
                            local newLv = zSkillsAfter and tonumber(zSkillsAfter[bestNode.family]) or bestNode.prevLv
                            if newLv <= bestNode.prevLv then
                                cooldownUntil[bestNode.cdKey] = os.clock() + 15
                            end
                        else
                            cooldownUntil.research = now + 5
                        end
                    end

                    -- 2. Auto Upgrade Tap Power (CoreUpgradeById.Tap -> MineUpgradeTap)
                    if mam.autoUpgradeTapPower and (cooldownUntil.tapPower or 0) <= now then
                        local tapDef = type(cfg.CoreUpgradeById) == "table" and cfg.CoreUpgradeById.Tap or nil
                        local curTap = (type(cfg.GetCoreLevel) == "function" and select(2, pcall(cfg.GetCoreLevel, mg, "Tap"))) or tonumber(mg.TapLevel) or 0
                        local maxTap = (type(tapDef) == "table" and tonumber(tapDef.Max)) or tonumber(cfg.TapMaxLevel) or 48
                        local cost = (type(tapDef) == "table" and type(tapDef.Cost) == "function") and select(2, pcall(tapDef.Cost, curTap)) or nil
                        if curTap < maxTap and type(cost) == "number" and cost > 0 and spendable >= cost then
                            local evName = (type(tapDef) == "table" and tapDef.Event) or "MineUpgradeTap"
                            sendGameEvent(evName)
                            spendable = math.max(0, spendable - cost)
                            task.wait(0.35)
                            local mgAfter = getMineData()
                            local nextTap = mgAfter and tonumber(mgAfter.TapLevel) or curTap
                            if nextTap <= curTap then
                                cooldownUntil.tapPower = os.clock() + 15
                            end
                        else
                            cooldownUntil.tapPower = now + 6
                        end
                    end

                    -- 3. Auto Buy Miner Slots (CoreUpgradeById.Slots -> MineBuyMinerSlot)
                    if mam.autoBuyMinerSlots and (cooldownUntil.minerSlot or 0) <= now then
                        local slotDef = type(cfg.CoreUpgradeById) == "table" and cfg.CoreUpgradeById.Slots or nil
                        local curCore = (type(cfg.GetCoreLevel) == "function" and select(2, pcall(cfg.GetCoreLevel, mg, "Slots"))) or 0
                        local maxCore = (type(slotDef) == "table" and tonumber(slotDef.Max)) or 8
                        local cost = (type(slotDef) == "table" and type(slotDef.Cost) == "function") and select(2, pcall(slotDef.Cost, curCore)) or nil
                        if curCore < maxCore and type(cost) == "number" and cost > 0 and spendable >= cost then
                            local evName = (type(slotDef) == "table" and slotDef.Event) or "MineBuyMinerSlot"
                            sendGameEvent(evName)
                            spendable = math.max(0, spendable - cost)
                            task.wait(0.4)
                            local mgAfter = getMineData()
                            local nextCore = (mgAfter and type(cfg.GetCoreLevel) == "function" and select(2, pcall(cfg.GetCoreLevel, mgAfter, "Slots"))) or curCore
                            if nextCore <= curCore then
                                cooldownUntil.minerSlot = os.clock() + 15
                            end
                        else
                            cooldownUntil.minerSlot = now + 6
                        end
                    end

                    -- 4. Auto Unlock & Move To Best Zone (FIX 4: Cash-based unlock via MineSelectZone, no bogus research gate)
                    if mam.autoUnlockBestZone and not sellTravelActive and (cooldownUntil.zones or 0) <= now then
                        if type(cfg.Zones) == "table" then
                            local highestIdx = 1
                            -- Unlock consecutive affordable zones with Cash until highest affordable is reached
                            for _ = 1, 4 do
                                local mgZ = getMineData()
                                if not mgZ then break end
                                local unlockedMap = type(mgZ.UnlockedZones) == "table" and mgZ.UnlockedZones or {}
                                highestIdx = 1
                                local nextLockedIdx, nextLockedKey, nextLockedCost = nil, nil, nil
                                for idx = 1, 16 do
                                    local zk = "Z" .. tostring(idx)
                                    local z = cfg.Zones[zk] or cfg.Zones[idx]
                                    if type(z) == "table" then
                                        local isUnl = idx <= 1 or unlockedMap[zk] == true or unlockedMap[idx] == true
                                        if isUnl then
                                            highestIdx = idx
                                        elseif not nextLockedIdx then
                                            nextLockedIdx = idx
                                            nextLockedKey = zk
                                            nextLockedCost = tonumber(z.UnlockCost or z.Cost) or 0
                                        end
                                    end
                                end
                                if nextLockedKey and nextLockedCost and nextLockedCost > 0 and money >= nextLockedCost then
                                    sendGameEvent("MineSelectZone", nextLockedKey)
                                    task.wait(0.5)
                                    local mgAfter = getMineData()
                                    local unlAfter = mgAfter and type(mgAfter.UnlockedZones) == "table" and mgAfter.UnlockedZones or {}
                                    if unlAfter[nextLockedKey] == true or unlAfter[nextLockedIdx] == true then
                                        highestIdx = nextLockedIdx
                                        money = getPlayerMoney()
                                        spendable = computeSpendableMoney(money)
                                    else
                                        cooldownUntil.zones = os.clock() + 12
                                        break
                                    end
                                else
                                    break
                                end
                            end
                            local mgCur = getMineData()
                            local curZone = (mgCur and (tonumber(mgCur.CurrentZone)
                                or tonumber(tostring(mgCur.CurrentZone or ""):match("(%d+)"))))
                                or 1
                            if highestIdx > curZone and (cooldownUntil.zoneMove or 0) <= os.clock() then
                                sendGameEvent("MineSelectZone", "Z" .. tostring(highestIdx))
                                cooldownUntil.zoneMove = os.clock() + 8
                            end
                        end
                        if (cooldownUntil.zones or 0) <= now then
                            cooldownUntil.zones = now + 5
                        end
                    end

                    -- 5. Auto Colossus (Max Level via MineBigNodeToggle)
                    if mam.autoColossusMaxLevel and (cooldownUntil.colossus or 0) <= now then
                        local ownedLv = (type(cfg.GetBigNodeLevel) == "function" and select(2, pcall(cfg.GetBigNodeLevel, mg))) or 0
                        local runLv = (type(cfg.GetBigNodeRunLevel) == "function" and select(2, pcall(cfg.GetBigNodeRunLevel, mg))) or 0
                        if type(ownedLv) == "number" and type(runLv) == "number" and ownedLv > 0 and runLv < ownedLv then
                            sendGameEvent("MineBigNodeToggle", ownedLv)
                            cooldownUntil.colossus = now + 10
                        else
                            cooldownUntil.colossus = now + 8
                        end
                    end

                    -- 6. Auto Expand Plot (Annex — skips cleanly when PlotExpanded == true)
                    if mam.autoExpandPlotAnnex and (cooldownUntil.annex or 0) <= now then
                        if mg.PlotExpanded ~= true then
                            local cost = tonumber(cfg.AnnexCost) or 0
                            if cost > 0 and spendable >= cost then
                                local triggeredPrompt = false
                                if type(fireproximityprompt) == "function" then
                                    local mw = workspace:FindFirstChild("MineWorld")
                                    local plots = mw and mw:FindFirstChild("Plots")
                                    if plots then
                                        for _, plot in ipairs(plots:GetChildren()) do
                                            if plot:GetAttribute("OwnerUserId") == LocalPlayer.UserId then
                                                for _, d in ipairs(plot:GetDescendants()) do
                                                    if d:IsA("ProximityPrompt") and (string.lower(d.ActionText):find("expand", 1, true) or string.lower(d.ObjectText):find("annex", 1, true) or string.lower(d.Name):find("annex", 1, true)) then
                                                        pcall(fireproximityprompt, d)
                                                        triggeredPrompt = true
                                                        break
                                                    end
                                                end
                                                break
                                            end
                                        end
                                    end
                                end
                                if not triggeredPrompt then
                                    sendGameEvent("MineExpandPlot")
                                end
                                spendable = math.max(0, spendable - cost)
                                task.wait(0.5)
                                local mgAfter = getMineData()
                                if not (mgAfter and mgAfter.PlotExpanded == true) then
                                    cooldownUntil.annex = os.clock() + 20
                                end
                            else
                                cooldownUntil.annex = now + 8
                            end
                        else
                            cooldownUntil.annex = now + 30
                        end
                    end

                    -- 7. Auto Equip Best Gear (MineEquipGear into free slots)
                    if mam.autoEquipBestGear and (cooldownUntil.gear or 0) <= now then
                        local gearUnlocked = type(cfg.GearUnlocked) == "function" and select(2, pcall(cfg.GearUnlocked, mg)) == true
                        if gearUnlocked and type(mg.Holders) == "table" and type(mg.GearItems) == "table" then
                            local gearCatalog = getModule("MineGearCatalog")
                            local spareGear = {}
                            for gName, cnt in pairs(mg.GearItems) do
                                local n = math.floor(tonumber(cnt) or 0)
                                if type(gName) == "string" and n > 0 then
                                    local score = n
                                    if type(gearCatalog) == "table" and type(gearCatalog.ByName) == "function" then
                                        local okG, gDef = pcall(gearCatalog.ByName, gName)
                                        if okG and type(gDef) == "table" then
                                            score = (tonumber(gDef.DamageMult or gDef.Power or gDef.Tier) or 1) * 100
                                        end
                                    end
                                    table.insert(spareGear, { name = gName, count = n, score = score })
                                end
                            end
                            table.sort(spareGear, function(a, b) return a.score > b.score end)
                            if #spareGear > 0 then
                                local wornAll = type(mg.Gear) == "table" and mg.Gear or {}
                                for hk, hv in pairs(mg.Holders) do
                                    if type(hk) == "string" and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                                        local maxSlots = (type(cfg.GetGearSlotCount) == "function" and select(2, pcall(cfg.GetGearSlotCount, mg, hk))) or 1
                                        local worn = type(wornAll[hk]) == "table" and wornAll[hk] or {}
                                        for sIdx = 1, maxSlots do
                                            if worn[sIdx] == nil then
                                                for _, sg in ipairs(spareGear) do
                                                    if sg.count > 0 then
                                                        sendGameEvent("MineEquipGear", hk, sIdx, sg.name)
                                                        sg.count = sg.count - 1
                                                        task.wait(0.35)
                                                        break
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                        cooldownUntil.gear = now + 12
                    end
                end

                task.wait(2.5)
            end
        end)
    end

    function PR.stopRewards()
        PR.rewardsRunToken = PR.rewardsRunToken + 1
        mam.autoRedeemCodes = false
        mam.autoDailySpin = false
        mam.autoClaimMailbox = false
        mam.autoClaimDailyQuests = false
        mam.autoClaimGroupBuff = false
        mam.autoDeclineGiftRequests = false
    mam.autoEventClaim = false
    mam.smartTrial = false
    mam.autoClaimTrial = false
    end

    function PR.runRedeemCustomCode(codeStr)
        local clean = tostring(codeStr or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if clean == "" then
            return false
        end
        PR.sessionRedeemedCodes[string.lower(clean)] = true
        local ok = sendGameEvent("UseCode", clean)
        queueNotify("Rewards — Codes", "Submitted code: " .. clean, 3)
        return ok
    end

    function PR.startRewardsLoop()
        PR.rewardsRunToken = PR.rewardsRunToken + 1
        local token = PR.rewardsRunToken
        STATE.spawn(function()
            local cooldownUntil = {}
            while STATE.alive() and PR.isAnyRewardsEnabled() and PR.rewardsRunToken == token do
                local d2 = getFullPlayerData()
                local mg = (d2 and type(d2.MineGame) == "table" and d2.MineGame) or getMineData()
                local now = os.clock()

                if mg and mg.TutorialDone == true then
                    -- 1. Auto Redeem Codes (once per code per session via UseCode)
                    if mam.autoRedeemCodes and (cooldownUntil.codes or 0) <= now then
                        local codeList = d2 and type(d2.Codes) == "table" and d2.Codes or nil
                        local redeemedMap = d2 and type(d2.RedeemedCodes) == "table" and d2.RedeemedCodes or {}
                        local redeemedAny = false
                        if type(codeList) == "table" then
                            for k, v in pairs(codeList) do
                                if not (STATE.alive() and mam.autoRedeemCodes and PR.rewardsRunToken == token) then
                                    break
                                end
                                local codeName = type(v) == "string" and v or (type(v) == "table" and (v.Code or k)) or (type(k) == "string" and k or nil)
                                local expired = type(v) == "table" and v.Expired == true
                                if type(codeName) == "string" and codeName ~= "" and not expired then
                                    local low = string.lower(codeName)
                                    if not redeemedMap[codeName] and not redeemedMap[low] and not PR.sessionRedeemedCodes[low] then
                                        PR.sessionRedeemedCodes[low] = true
                                        sendGameEvent("UseCode", codeName)
                                        redeemedAny = true
                                        task.wait(0.5)
                                    end
                                end
                            end
                        end
                        cooldownUntil.codes = now + (redeemedAny and 10 or 60)
                    end

                    -- 2. Auto Daily Spin (strict NextAt check against server clock — zero cooldown toast spam)
                    if mam.autoDailySpin and (cooldownUntil.dailySpin or 0) <= now then
                        local sc = getModule("ServerClock")
                        local nowUnix = (type(sc) == "table" and type(sc.Now) == "function" and select(2, pcall(sc.Now))) or os.time()
                        local spinTbl = type(mg.DailySpin) == "table" and mg.DailySpin or nil
                        local nextAt = spinTbl and tonumber(spinTbl.NextAt) or 0
                        if nextAt > nowUnix then
                            -- Still on cooldown: sleep until ready (capped at 300s recheck)
                            cooldownUntil.dailySpin = now + math.min(300, math.max(30, nextAt - nowUnix))
                        else
                            local spinMod = getModule("MineDailySpinConfig")
                            local canSpin = true
                            if type(spinMod) == "table" and type(spinMod.Ready) == "function" then
                                local okS, res = pcall(spinMod.Ready, mg, nowUnix)
                                if okS and res == false then
                                    canSpin = false
                                end
                            end
                            if canSpin then
                                local evName = (type(spinMod) == "table" and type(spinMod.Events) == "table" and spinMod.Events.Spin) or "MineDailySpin"
                                sendGameEvent(evName)
                                task.wait(1.2)
                                local mgAfter = getMineData()
                                local nextAfter = (mgAfter and type(mgAfter.DailySpin) == "table" and tonumber(mgAfter.DailySpin.NextAt)) or 0
                                if nextAfter > os.time() then
                                    cooldownUntil.dailySpin = os.clock() + math.min(300, math.max(30, nextAfter - os.time()))
                                else
                                    -- Rejected or still cooling down on server: back off 120s (zero spam)
                                    cooldownUntil.dailySpin = os.clock() + 120
                                end
                            else
                                cooldownUntil.dailySpin = now + 60
                            end
                        end
                    end

                    -- 3. Auto Claim Mailbox (d2.Mailbox.Messages -> ClaimMailboxReward(mailId, rewardIdx))
                    if mam.autoClaimMailbox and (cooldownUntil.mailbox or 0) <= now then
                        local messages = d2 and type(d2.Mailbox) == "table" and type(d2.Mailbox.Messages) == "table" and d2.Mailbox.Messages or nil
                        local claimedAny = false
                        if messages then
                            for _, msg in ipairs(messages) do
                                if not (STATE.alive() and mam.autoClaimMailbox and PR.rewardsRunToken == token) then
                                    break
                                end
                                if type(msg) == "table" and msg.Claimed ~= true and msg.Id ~= nil and type(msg.Rewards) == "table" then
                                    for rIdx = 1, #msg.Rewards do
                                        local cdKey = "mail:" .. tostring(msg.Id) .. ":" .. tostring(rIdx)
                                        if (cooldownUntil[cdKey] or 0) <= now then
                                            cooldownUntil[cdKey] = now + 25
                                            sendGameEvent("ClaimMailboxReward", msg.Id, rIdx)
                                            claimedAny = true
                                            task.wait(0.35)
                                        end
                                    end
                                end
                            end
                        end
                        cooldownUntil.mailbox = now + (claimedAny and 6 or 15)
                    end

                    -- 4. Auto Claim Daily Quests (MineDailyQuestsCatalog.OwedList -> MineDailyQuestClaim)
                    if mam.autoClaimDailyQuests and (cooldownUntil.dailyQuests or 0) <= now then
                        local dqMod = getModule("MineDailyQuestsCatalog")
                        local claimedAny = false
                        if type(dqMod) == "table" and type(dqMod.OwedList) == "function" then
                            local okO, owed = pcall(dqMod.OwedList, mg)
                            if okO and type(owed) == "table" then
                                local evName = (type(dqMod.Events) == "table" and dqMod.Events.Claim) or "MineDailyQuestClaim"
                                for _, entry in ipairs(owed) do
                                    if not (STATE.alive() and mam.autoClaimDailyQuests and PR.rewardsRunToken == token) then
                                        break
                                    end
                                    local slotKey = type(entry) == "table" and (entry.Slot or entry.Id or entry.Key) or entry
                                    if slotKey ~= nil then
                                        local cdKey = "dq:" .. tostring(slotKey)
                                        if (cooldownUntil[cdKey] or 0) <= now then
                                            cooldownUntil[cdKey] = now + 20
                                            sendGameEvent(evName, slotKey)
                                            claimedAny = true
                                            task.wait(0.35)
                                        end
                                    end
                                end
                            end
                        end
                        cooldownUntil.dailyQuests = now + (claimedAny and 5 or 12)
                    end

                    -- 5. Auto Claim Group Buff (2x Damage — checks group membership first, zero toast spam)
                    if mam.autoClaimGroupBuff and not PR.groupBuffIneligible and (cooldownUntil.groupBuff or 0) <= now then
                        if mg.BuffModeClaimed == true then
                            cooldownUntil.groupBuff = now + 120
                        else
                            local npcMod = getModule("MineNewPlayerConfig")
                            local padHidden = type(npcMod) == "table" and type(npcMod.GroupPadHidden) == "function" and select(2, pcall(npcMod.GroupPadHidden, mg)) == true
                            if padHidden then
                                cooldownUntil.groupBuff = now + 60
                            else
                                if PR.inCreatorGroup == nil and game.CreatorType == Enum.CreatorType.Group and game.CreatorId > 0 then
                                    local okGrp, isMem = pcall(function()
                                        return LocalPlayer:IsInGroup(game.CreatorId)
                                    end)
                                    if okGrp then
                                        PR.inCreatorGroup = (isMem == true)
                                    end
                                end
                                if PR.inCreatorGroup == false then
                                    PR.groupBuffIneligible = true
                                    cooldownUntil.groupBuff = now + 600
                                else
                                    sendGameEvent("MineBuffModeClaim")
                                    task.wait(1.5)
                                    local mgAfter = getMineData()
                                    if mgAfter and mgAfter.BuffModeClaimed == true then
                                        cooldownUntil.groupBuff = os.clock() + 120
                                    else
                                        -- Account is not eligible (not in group / not liked): stop spamming for this session
                                        PR.groupBuffIneligible = true
                                        cooldownUntil.groupBuff = os.clock() + 600
                                    end
                                end
                            end
                        end
                    end
                    -- 6. Auto Event Claim (Zero-Spam: strictly active events only + authoritative MineEventsState + session claimed cache)
                    if mam.autoEventClaim and (cooldownUntil.eventClaim or 0) <= now then
                        local evCfg = getModule("MineEventsConfig")
                        local evRecs = type(mg.Events) == "table" and type(mg.Events.Recs) == "table" and mg.Events.Recs or nil
                        local claimedAnyEv = false
                        PR.sessionClaimedEvents = PR.sessionClaimedEvents or {}
                        PR.eventStateCache = PR.eventStateCache or {}
                        if not PR.eventStateBound and type(evCfg) == "table" then
                            PR.eventStateBound = true
                            local stateEvName = (type(evCfg.Events) == "table" and evCfg.Events.State) or "MineEventsState"
                            bindGameEvent(stateEvName, function(payload)
                                if type(payload) == "table" and type(payload.Events) == "table" then
                                    for _, ev in ipairs(payload.Events) do
                                        if type(ev) == "table" and type(ev.Id) == "string" then
                                            PR.eventStateCache[ev.Id] = ev
                                        end
                                    end
                                end
                            end)
                        end
                        if type(evCfg) == "table" and evRecs then
                            local claimEvName = (type(evCfg.Events) == "table" and evCfg.Events.Claim) or "MineEventsClaim"
                            local openEvName = (type(evCfg.Events) == "table" and evCfg.Events.Open) or "MineEventsOpen"
                            local sc = getModule("ServerClock")
                            local nowUnix = (type(sc) == "table" and type(sc.Now) == "function" and select(2, pcall(sc.Now))) or os.time()
                            -- Build strict active-only event map (never touch ended events -> zero "That event has ended" spam)
                            local activeMap = {}
                            if type(evCfg.Active) == "function" then
                                local okAct, actList = pcall(evCfg.Active, nowUnix)
                                if okAct and type(actList) == "table" then
                                    for _, a in ipairs(actList) do
                                        if type(a) == "table" and (a.Id or a.id) and a.Key then
                                            activeMap[tostring(a.Id or a.id)] = tostring(a.Key)
                                        end
                                    end
                                end
                            end
                            -- Refresh authoritative MineEventsState periodically (at most once every 90s)
                            if next(activeMap) ~= nil and (cooldownUntil.eventStateSync or 0) <= now then
                                cooldownUntil.eventStateSync = now + 90
                                sendGameEvent(openEvName)
                                task.wait(0.6)
                            end
                            for evId, runKey in pairs(activeMap) do
                                if not (STATE.alive() and mam.autoEventClaim and PR.rewardsRunToken == token) then
                                    break
                                end
                                local rec = evRecs[evId]
                                local srvEv = PR.eventStateCache[evId]
                                local isDone = type(rec) == "table" and rec.Done == true
                                local pts = (type(srvEv) == "table" and tonumber(srvEv.Points)) or (type(rec) == "table" and tonumber(rec.P)) or 0
                                if not isDone and pts > 0 then
                                    local spec = type(evCfg.Catalog) == "table" and evCfg.Catalog[runKey] or nil
                                    local thresholds = (type(srvEv) == "table" and type(srvEv.Thresholds) == "table" and srvEv.Thresholds) or nil
                                    if not thresholds and type(spec) == "table" and type(evCfg.Thresholds) == "function" and type(rec) == "table" then
                                        local zoneArg = rec.ZK or rec.Z
                                        local okTh, th = pcall(evCfg.Thresholds, spec, zoneArg)
                                        if okTh and type(th) == "table" then thresholds = th end
                                    end
                                    local okTr, tiers = (type(spec) == "table" and type(evCfg.Tiers) == "function") and pcall(evCfg.Tiers, spec) or false, nil
                                    if type(thresholds) == "table" then
                                        local srvClaimed = (type(srvEv) == "table" and type(srvEv.Claimed) == "table") and srvEv.Claimed or nil
                                        local srvGot = (type(srvEv) == "table" and type(srvEv.Got) == "table") and srvEv.Got or nil
                                        local recC = (type(rec) == "table" and type(rec.C) == "table") and rec.C or {}
                                        local recCM = (type(rec) == "table" and type(rec.CM) == "table") and rec.CM or {}
                                        for tierIdx, reqPts in ipairs(thresholds) do
                                            if not (STATE.alive() and mam.autoEventClaim and PR.rewardsRunToken == token) then
                                                break
                                            end
                                            local need = tonumber(reqPts) or 0
                                            local fullClaimed = (srvClaimed and srvClaimed[tierIdx] == true)
                                                or (recC[tierIdx] == true)
                                                or (recC[tostring(tierIdx)] == true)
                                            if need > 0 and pts >= need and not fullClaimed then
                                                local tierDef = (okTr and type(tiers) == "table") and tiers[tierIdx] or nil
                                                local rewardCount = (type(tierDef) == "table" and type(tierDef.Rewards) == "table" and #tierDef.Rewards > 0) and #tierDef.Rewards or 1
                                                local mask = (srvGot and tonumber(srvGot[tierIdx])) or tonumber(recCM[tierIdx] or recCM[tostring(tierIdx)]) or 0
                                                for rIdx = 1, rewardCount do
                                                    local bitClaimed = mask > 0 and bit32.btest(mask, bit32.lshift(1, rIdx - 1))
                                                    local cdKey = "ev:" .. evId .. ":" .. tostring(tierIdx) .. ":" .. tostring(rIdx)
                                                    if not bitClaimed and not PR.sessionClaimedEvents[cdKey] then
                                                        PR.sessionClaimedEvents[cdKey] = true
                                                        sendGameEvent(claimEvName, evId, tierIdx, rIdx)
                                                        claimedAnyEv = true
                                                        task.wait(0.35)
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                        cooldownUntil.eventClaim = now + (claimedAnyEv and 10 or 30)
                    end

                    -- 7. Auto Claim Trial (official MineTrialConfig.ClaimableTiers + ClaimKey + MineTrialClaim)
                    if mam.autoClaimTrial and (cooldownUntil.trialClaim or 0) <= now then
                        local trialCfg = getModule("MineTrialConfig")
                        local trialData = type(mg.Trial) == "table" and mg.Trial or nil
                        local claimedTrial = false
                        if type(trialCfg) == "table" and trialData then
                            local isUnlocked = type(trialCfg.Unlocked) ~= "function" or select(2, pcall(trialCfg.Unlocked, mg)) == true
                            if isUnlocked and type(trialCfg.ClaimableTiers) == "function" then
                                local okCT, tiers = pcall(trialCfg.ClaimableTiers, trialData)
                                if okCT and type(tiers) == "table" and #tiers > 0 then
                                    local ladderKey = tostring(trialData.Ladder or (type(trialCfg.LadderKey) == "function" and select(2, pcall(trialCfg.LadderKey))) or "Z10")
                                    local claimEv = (type(trialCfg.Events) == "table" and trialCfg.Events.Claim) or "MineTrialClaim"
                                    for _, tIdx in ipairs(tiers) do
                                        local cKey = (type(trialCfg.ClaimKey) == "function" and select(2, pcall(trialCfg.ClaimKey, tIdx, ladderKey))) or tIdx
                                        local already = type(trialCfg.IsClaimed) == "function" and select(2, pcall(trialCfg.IsClaimed, trialData, cKey)) == true
                                        local cdKey = "trial:" .. tostring(cKey)
                                        if cKey ~= nil and not already and (cooldownUntil[cdKey] or 0) <= now then
                                            cooldownUntil[cdKey] = now + 30
                                            sendGameEvent(claimEv, cKey)
                                            claimedTrial = true
                                            task.wait(0.35)
                                        end
                                    end
                                end
                            end
                        end
                        cooldownUntil.trialClaim = now + (claimedTrial and 8 or 25)
                    end

                    -- 8. Smart Infinity Trial (FIX 8: strictly 1x per official game daily reset cycle via MineTrialConfig.DayIndex + SecondsToNextDay)
                    if mam.smartTrial and (cooldownUntil.smartTrial or 0) <= now then
                        local busyTrading = currentSession ~= nil or tradeSessionOwner ~= nil
                        if not busyTrading and not sellTravelActive then
                            local trialCfg = getModule("MineTrialConfig")
                            local trialData = type(mg.Trial) == "table" and mg.Trial or {}
                            if type(trialCfg) == "table" then
                                local isUnlocked = type(trialCfg.Unlocked) == "function" and select(2, pcall(trialCfg.Unlocked, mg)) == true
                                if not isUnlocked then
                                    cooldownUntil.smartTrial = now + 60
                                else
                                    local sc = getModule("ServerClock")
                                    local nowUnix = (type(sc) == "table" and type(sc.Now) == "function" and select(2, pcall(sc.Now))) or os.time()
                                    local dayIdx = (type(trialCfg.DayIndex) == "function" and select(2, pcall(trialCfg.DayIndex, nowUnix))) or math.floor(nowUnix / 86400)
                                    local secsToReset = (type(trialCfg.SecondsToNextDay) == "function" and select(2, pcall(trialCfg.SecondsToNextDay, nowUnix))) or (86400 - (nowUnix % 86400))

                                    local genv = (type(getgenv) == "function" and getgenv()) or _G
                                    local persistedDay = tonumber(genv.__QBX_TRIAL_DONE_DAY)
                                    local attempt = type(trialData.Attempt) == "table" and trialData.Attempt or nil
                                    local endsAt = attempt and (tonumber(attempt.EndsAt) or 0) or 0
                                    local attemptDay = attempt and tonumber(attempt.Day or attempt.DayIndex) or nil
                                    local trialDay = tonumber(trialData.Day or trialData.DayIndex or trialData.LastDay)
                                    local dayBest = tonumber(trialData.DayBest) or 0

                                    local alreadyRanToday = (PR.smartTrialDoneDay == dayIdx)
                                        or (persistedDay == dayIdx)
                                        or (attemptDay == dayIdx)
                                        or (dayBest > 0 and (trialDay == nil or trialDay == dayIdx))
                                        or (trialDay == dayIdx and (tonumber(trialData.BestPoints) or 0) > 0)

                                    if endsAt > nowUnix then
                                        -- Currently inside active trial: mark today done and wait for attempt to end
                                        PR.smartTrialDoneDay = dayIdx
                                        genv.__QBX_TRIAL_DONE_DAY = dayIdx
                                        cooldownUntil.smartTrial = now + math.min(60, math.max(10, endsAt - nowUnix + 3))
                                    elseif alreadyRanToday then
                                        -- Daily 1x quota already used for this cycle: wait until game daily reset timer reaches 0
                                        PR.smartTrialDoneDay = dayIdx
                                        genv.__QBX_TRIAL_DONE_DAY = dayIdx
                                        cooldownUntil.smartTrial = now + math.min(300, math.max(15, secsToReset + 2))
                                    else
                                        -- Reset cycle is fresh (0 runs today): start Smart Infinity Trial exactly once
                                        local startEv = (type(trialCfg.Events) == "table" and trialCfg.Events.Start) or "MineTrialStart"
                                        sendGameEvent(startEv)
                                        PR.smartTrialDoneDay = dayIdx
                                        genv.__QBX_TRIAL_DONE_DAY = dayIdx
                                        cooldownUntil.smartTrial = now + 120
                                    end
                                end
                            else
                                cooldownUntil.smartTrial = now + 60
                            end
                        else
                            cooldownUntil.smartTrial = now + 10
                        end
                    end
                end

                task.wait(3.5)
            end
        end)
    end

    -- Event-driven Auto Decline Gift Requests (uses bindGameEvent — zero polling)
    bindGameEvent("MineShowGiftRequest", function()
        if not STATE.alive() or mam.autoDeclineGiftRequests ~= true then return end
        sendGameEvent("MineRespondGift", false)
    end)
    bindGameEvent("ShowGiftRequest", function()
        if not STATE.alive() or mam.autoDeclineGiftRequests ~= true then return end
        sendGameEvent("RespondGift", false)
    end)

    -- =========================================================================
    -- PERFORMANCE & SETTINGS (Anti AFK, FPS Boost, Low Graphics, Auto Reconnect)
    -- Uses weak-key tables (__mode = "k") so destroyed Instances never leak RAM
    -- =========================================================================
    -- Neutralizes BOTH Roblox's 20m idle kick AND My Anime Mine's PlayerScripts.Essentials.IdleRejoin
    -- (IdleRejoin runs a 5s loop calling TeleportService:Teleport after 900s without UIS input,
    -- which triggers Error Code 256 on Redfinger Android multi-instance executors).
    PR.disabledIdledConns = {}
    local antiAfkToken = 0

    local function setGameIdleRejoinEnabled(enabled)
        pcall(function()
            local ps = LocalPlayer:FindFirstChild("PlayerScripts")
            local ess = ps and ps:FindFirstChild("Essentials")
            local ir = ess and ess:FindFirstChild("IdleRejoin")
            if ir and ir:IsA("LocalScript") then
                ir.Enabled = enabled == true
            end
        end)
    end

    local function pulseVirtualInputActivity()
        local okVim, vim = pcall(game.GetService, game, "VirtualInputManager")
        if okVim and vim then
            pcall(function()
                -- Enum.KeyCode.F15 is unused by any game script (verified across 584 scripts)
                -- and fires UserInputService.InputBegan/Ended so Roblox + IdleRejoin timers stay reset.
                vim:SendKeyEvent(true, Enum.KeyCode.F15, false, game)
                task.wait(0.02)
                vim:SendKeyEvent(false, Enum.KeyCode.F15, false, game)
            end)
        end
        if type(getconnections) == "function" and debug and type(debug.getupvalues) == "function" and type(debug.setupvalue) == "function" then
            local okC, conns = pcall(getconnections, LocalPlayer.Idled)
            if okC and type(conns) == "table" then
                local nowClk = os.clock()
                for _, conn in ipairs(conns) do
                    local fn = conn and conn.Function
                    local info = fn and debug.getinfo and debug.getinfo(fn)
                    if info and tostring(info.short_src):find("IdleRejoin", 1, true) then
                        for k, v in pairs(debug.getupvalues(fn)) do
                            if type(v) == "number" and v > 100 then
                                pcall(debug.setupvalue, fn, k, nowClk)
                            end
                        end
                    end
                end
            end
        end
    end

    local function syncAntiAfkIdledConnections(enabled)
        setGameIdleRejoinEnabled(not enabled)
        if enabled then
            if type(getconnections) == "function" then
                local ok, conns = pcall(getconnections, LocalPlayer.Idled)
                if ok and type(conns) == "table" then
                    for _, conn in ipairs(conns) do
                        if conn and conn ~= PR.ownIdledConn and type(conn.Disable) == "function" then
                            local okDis = pcall(function() conn:Disable() end)
                            if okDis then
                                PR.disabledIdledConns[conn] = true
                            end
                        end
                    end
                end
            end
            antiAfkToken = antiAfkToken + 1
            local myTok = antiAfkToken
            STATE.spawn(function()
                pulseVirtualInputActivity()
                while STATE.alive() and mam.antiAfk == true and antiAfkToken == myTok do
                    task.wait(60)
                    if STATE.alive() and mam.antiAfk == true and antiAfkToken == myTok then
                        setGameIdleRejoinEnabled(false)
                        pulseVirtualInputActivity()
                    end
                end
            end)
        else
            antiAfkToken = antiAfkToken + 1
            for conn in pairs(PR.disabledIdledConns) do
                if conn and type(conn.Enable) == "function" then
                    pcall(function() conn:Enable() end)
                end
            end
            table.clear(PR.disabledIdledConns)
        end
    end

    PR.ownIdledConn = STATE.connect(LocalPlayer.Idled, function()
        if not STATE.alive() or mam.antiAfk ~= true then return end
        pulseVirtualInputActivity()
        pcall(function()
            local vu = game:GetService("VirtualUser")
            vu:CaptureController()
            vu:ClickButton2(Vector2.new())
        end)
    end)

    PR.lastReconnectAt = 0
    pcall(function()
        local GuiService = game:GetService("GuiService")
        local TeleportService = game:GetService("TeleportService")
        STATE.connect(GuiService.ErrorMessageChanged, function(msg)
            if not STATE.alive() or mam.autoReconnect ~= true then return end
            if type(msg) ~= "string" or msg == "" then return end
            local now = os.clock()
            if (now - (PR.lastReconnectAt or 0)) < 12 then return end
            PR.lastReconnectAt = now
            STATE.spawn(function()
                task.wait(4)
                if not STATE.alive() or mam.autoReconnect ~= true then return end
                pcall(function()
                    TeleportService:Teleport(game.PlaceId, LocalPlayer)
                end)
            end)
        end)
    end)

    function PR.setFpsBoost(enabled)
        local Lighting = game:GetService("Lighting")
        if enabled then
            if PR.fpsBoostApplied then
                return
            end
            PR.fpsBoostApplied = true
            if not PR.savedFpsState then
                PR.savedFpsState = {
                    globalShadows = Lighting.GlobalShadows,
                    fx = setmetatable({}, { __mode = "k" }),
                    effects = setmetatable({}, { __mode = "k" }),
                }
            end
            pcall(function() Lighting.GlobalShadows = false end)
            for _, inst in ipairs(Lighting:GetChildren()) do
                if inst:IsA("PostEffect") then
                    if PR.savedFpsState.effects[inst] == nil then
                        PR.savedFpsState.effects[inst] = inst.Enabled
                    end
                    pcall(function() inst.Enabled = false end)
                end
            end
            -- Per-child chunked scan avoids allocating one massive workspace:GetDescendants() array on low-RAM cloud phones
            local scanned = 0
            for _, topChild in ipairs(workspace:GetChildren()) do
                if not STATE.alive() or not mam.fpsBoost then return end
                local okDesc, list = pcall(topChild.GetDescendants, topChild)
                if okDesc and type(list) == "table" then
                    for _, d in ipairs(list) do
                        scanned = scanned + 1
                        if scanned % 180 == 0 then
                            task.wait()
                            if not STATE.alive() or not mam.fpsBoost then return end
                        end
                        if d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam") or d:IsA("Fire") or d:IsA("Smoke") or d:IsA("Sparkles") then
                            if PR.savedFpsState.fx[d] == nil then
                                PR.savedFpsState.fx[d] = d.Enabled
                            end
                            pcall(function() d.Enabled = false end)
                        end
                    end
                end
            end
            local lagMod = getModule("MineLagToggles")
            if type(lagMod) == "table" and type(lagMod.SetAll) == "function" then
                pcall(lagMod.SetAll, true)
            end
        elseif PR.savedFpsState then
            PR.fpsBoostApplied = false
            local st = PR.savedFpsState
            PR.savedFpsState = nil
            pcall(function() Lighting.GlobalShadows = st.globalShadows end)
            for inst, prev in pairs(st.effects) do
                if inst and inst.Parent then pcall(function() inst.Enabled = prev end) end
            end
            for inst, prev in pairs(st.fx) do
                if inst and inst.Parent then pcall(function() inst.Enabled = prev end) end
            end
            local lagMod = getModule("MineLagToggles")
            if type(lagMod) == "table" and type(lagMod.SetAll) == "function" then
                pcall(lagMod.SetAll, false)
            end
        end
    end

    function PR.setLowGraphics(enabled)
        local Lighting = game:GetService("Lighting")
        local terrain = workspace:FindFirstChildOfClass("Terrain")
        if enabled then
            if PR.lowGfxApplied then
                return
            end
            PR.lowGfxApplied = true
            if not PR.savedLowGfxState then
                local curQ = nil
                pcall(function() curQ = settings().Rendering.QualityLevel end)
                PR.savedLowGfxState = {
                    quality = curQ,
                    globalShadows = Lighting.GlobalShadows,
                    envDiffuse = Lighting.EnvironmentDiffuseScale,
                    envSpecular = Lighting.EnvironmentSpecularScale,
                    effects = setmetatable({}, { __mode = "k" }),
                }
            end
            -- Zero-rebuild Low Graphics: avoids mutating BasePart.Material (which causes ~1.9GB Roblox cluster rebuilds)
            pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
            pcall(function()
                Lighting.GlobalShadows = false
                Lighting.EnvironmentDiffuseScale = 0
                Lighting.EnvironmentSpecularScale = 0
            end)
            for _, inst in ipairs(Lighting:GetChildren()) do
                if inst:IsA("PostEffect") or inst:IsA("Atmosphere") then
                    if inst:IsA("PostEffect") then
                        if PR.savedLowGfxState.effects[inst] == nil then
                            PR.savedLowGfxState.effects[inst] = inst.Enabled
                        end
                        pcall(function() inst.Enabled = false end)
                    elseif inst:IsA("Atmosphere") then
                        if PR.savedLowGfxState.effects[inst] == nil then
                            PR.savedLowGfxState.effects[inst] = inst.Density
                        end
                        pcall(function() inst.Density = 0 end)
                    end
                end
            end
            if terrain then
                pcall(function()
                    terrain.WaterWaveSize = 0
                    terrain.WaterWaveSpeed = 0
                    terrain.WaterReflectance = 0
                    terrain.WaterTransparency = 0
                end)
                local clouds = terrain:FindFirstChildOfClass("Clouds")
                if clouds then
                    if PR.savedLowGfxState.effects[clouds] == nil then
                        PR.savedLowGfxState.effects[clouds] = clouds.Enabled
                    end
                    pcall(function() clouds.Enabled = false end)
                end
            end
            local lagMod = getModule("MineLagToggles")
            if type(lagMod) == "table" and type(lagMod.SetAll) == "function" then
                pcall(lagMod.SetAll, true)
            end
        elseif PR.savedLowGfxState then
            PR.lowGfxApplied = false
            local st = PR.savedLowGfxState
            PR.savedLowGfxState = nil
            if st.quality ~= nil then
                pcall(function() settings().Rendering.QualityLevel = st.quality end)
            end
            pcall(function()
                if not mam.fpsBoost then
                    Lighting.GlobalShadows = st.globalShadows
                end
                Lighting.EnvironmentDiffuseScale = st.envDiffuse
                Lighting.EnvironmentSpecularScale = st.envSpecular
            end)
            for inst, prev in pairs(st.effects) do
                if inst and inst.Parent then
                    if inst:IsA("Atmosphere") then
                        pcall(function() inst.Density = prev end)
                    else
                        pcall(function() inst.Enabled = prev end)
                    end
                end
            end
            if not mam.fpsBoost then
                local lagMod = getModule("MineLagToggles")
                if type(lagMod) == "table" and type(lagMod.SetAll) == "function" then
                    pcall(lagMod.SetAll, false)
                end
            end
        end
    end

    -- In headless mode (_G.QBH_HEADLESS), immediately disable game-side visual FX via MineLagToggles
    -- without allocating a heavy workspace:GetDescendants() traversal.
    if (type(getgenv) == "function" and getgenv().QBH_HEADLESS == true) or _G.QBH_HEADLESS == true then
        STATE.spawn(function()
            task.wait(1)
            if not STATE.alive() then return end
            local lagMod = getModule("MineLagToggles")
            if type(lagMod) == "table" and type(lagMod.SetAll) == "function" then
                pcall(lagMod.SetAll, true)
            end
            pcall(function() game:GetService("Lighting").GlobalShadows = false end)
        end)
    end

    local function applyControls(controls)
        if type(controls) ~= "table" or not STATE.alive() then
            return
        end

        -- 1. Target Player (trim spaces and optional leading '@')
        local targetName = type(controls.targetPlayer) == "string"
            and controls.targetPlayer:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^@+", "")
            or ""
        mam.remoteTargetName = targetName
        if targetName ~= "" then
            local q = string.lower(targetName)
            local foundPlayer = nil
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LocalPlayer and (string.lower(p.Name) == q or string.lower(p.DisplayName) == q) then
                    foundPlayer = p
                    break
                end
            end
            if foundPlayer then
                mam.targetUserId = foundPlayer.UserId
                mam.targetLabel = formatPlayerOption(foundPlayer)
            else
                mam.targetUserId = nil
                mam.targetLabel = targetName .. " (Not in server)"
            end
        else
            mam.targetUserId = nil
            mam.targetLabel = "Not selected"
        end

        -- 1b. Auto Detect Player (Private Server) — target resolution runs after sections 4–7 so zones/rarities/toggles are ready
        mam.autoDetectPrivateServerPlayer = controls.autoDetectPrivateServerPlayer == true

        -- 2. Auto Accept Trade
        local nextAccept = controls.autoAcceptTrade == true
        mam.autoAcceptTrade = nextAccept
        if (nextAccept or mam.autoDetectPrivateServerPlayer) and #pendingRequestQueue > 0 then
            task.spawn(tryAutoAcceptPendingRequest)
        end

        -- 3. Auto Ready (also active when Auto Detect Private Server Player is ON)
        local nextReady = controls.autoReady == true
        local effectiveReady = nextReady or mam.autoDetectPrivateServerPlayer
        local prevEffectiveReady = mam.autoReady or false
        mam.autoReady = nextReady
        if effectiveReady and not prevEffectiveReady then
            startAutoReadyLoop()
        elseif not effectiveReady and prevEffectiveReady then
            stopAutoReadyLoop()
        end

        -- 4. Multi-Select Rarity Filters (empty = all rarities; normalize Mythic <-> Mythical)
        local nextRarities = {}
        if type(controls.rarityFilters) == "table" then
            for _, r in ipairs(controls.rarityFilters) do
                if type(r) == "string" and r ~= "" then
                    local low = string.lower(r:gsub("^%s+", ""):gsub("%s+$", ""))
                    if low == "mythic" then
                        low = "mythical"
                    end
                    nextRarities[low] = true
                end
            end
        end
        mam.selectedRarities = nextRarities

        -- 4b. Unit Send Quantity Per Unit ("1" safe default | "custom" | "all")
        local amtMode = type(controls.tradeIndexAmountMode) == "string" and string.lower(controls.tradeIndexAmountMode) or "1"
        if amtMode ~= "1" and amtMode ~= "custom" and amtMode ~= "all" then
            amtMode = "1"
        end
        mam.tradeIndexAmountMode = amtMode
        mam.tradeIndexAmount = math.max(1, math.floor(tonumber(controls.tradeIndexAmount) or 1))

        -- 4c. Trade Priority ("item_first" | "index_first")
        local rawPrio = type(controls.tradePriority) == "string" and string.lower(controls.tradePriority) or "index_first"
        mam.tradePriority = (rawPrio == "item_first") and "item_first" or "index_first"

        -- 5. Multi-Select Zones & Auto Trade Index (default = No Selected Zones)
        local nextZoneSet = {}
        local zoneLabels = {}
        if type(controls.tradeIndexZones) == "table" and #controls.tradeIndexZones > 0 then
            for _, zStr in ipairs(controls.tradeIndexZones) do
                local zk, zl = resolveZoneFromRemote(zStr)
                if zk ~= "NONE" then
                    nextZoneSet[zk] = true
                    table.insert(zoneLabels, zl)
                end
            end
        elseif type(controls.tradeIndexZone) == "string" and controls.tradeIndexZone ~= "" then
            local zk, zl = resolveZoneFromRemote(controls.tradeIndexZone)
            if zk ~= "NONE" then
                nextZoneSet[zk] = true
                table.insert(zoneLabels, zl)
            end
        end
        if next(nextZoneSet) == nil then
            mam.selectedZoneKey = "NONE"
            mam.selectedZoneKeys = {}
            mam.selectedZoneLabel = "No Selected Zones"
        elseif nextZoneSet.ALL then
            mam.selectedZoneKey = "ALL"
            mam.selectedZoneKeys = { ALL = true }
            mam.selectedZoneLabel = "All Zones"
        else
            mam.selectedZoneKeys = nextZoneSet
            mam.selectedZoneKey = next(nextZoneSet) or "NONE"
            mam.selectedZoneLabel = (#zoneLabels == 1) and zoneLabels[1] or (tostring(#zoneLabels) .. " Zones")
        end

        local nextIndex = controls.autoTradeIndex == true
        local prevWantIndex = mam.wantAutoTradeIndex == true
        mam.wantAutoTradeIndex = nextIndex
        if nextIndex and not prevWantIndex then
            -- Fresh harvest profile activation: clear cached traded-unit buckets so all selected zones run cleanly
            if type(mam.sentIndexByTarget) == "table" then
                table.clear(mam.sentIndexByTarget)
            end
        end
        if nextIndex and not mam.autoTradeIndex then
            mam.autoTradeIndex = true
            startAutoTradeLoop()
        elseif not nextIndex and mam.autoTradeIndex then
            stopAutoTrade("Turned off in the HUD")
        end

        -- 6. Auto Claimed Rewards Index
        local nextClaimIndex = controls.autoClaimIndexRewards == true
        if nextClaimIndex and not mam.autoClaimIndexRewards then
            mam.autoClaimIndexRewards = true
            startAutoClaimIndexRewardsLoop()
        elseif not nextClaimIndex and mam.autoClaimIndexRewards then
            stopAutoClaimIndexRewards("Turned off in the HUD")
        end

        -- 7. Profile Checklist Auto Trade Items (FIX 3: Qty = 0 -> Send All, Qty > 0 -> exact amount)
        local nextItemTrade = controls.autoTradeItems == true
        if type(controls.tradeItemRules) == "table" then
            -- Restart the queue only when the rules change or the toggle turns on. Any other HUD change
            -- must keep the remaining amounts, or a half-sent item would start over.
            local parts = {}
            for _, rule in ipairs(controls.tradeItemRules) do
                if type(rule) == "table" and rule.enabled == true then
                    table.insert(parts, tostring(rule.name) .. "=" .. tostring(rule.amount))
                end
            end
            local signature = table.concat(parts, "|")
            if signature ~= mam.tradeItemRulesSignature or (nextItemTrade and not mam.wantAutoTradeItem) then
                mam.tradeItemRulesSignature = signature
                mam.tradeItemRulesRaw = controls.tradeItemRules
                table.clear(mam.itemQueue)
                syncItemQueueFromProfileRules()
            end
        end

        mam.wantAutoTradeItem = nextItemTrade
        if nextItemTrade and not mam.autoTradeItem then
            mam.autoTradeItem = true
            startAutoTradeItemLoop()
        elseif not nextItemTrade and mam.autoTradeItem then
            stopAutoTradeItem("Turned off in the HUD")
        end

        -- Resolve Private Server Auto-Detect target AFTER rarities, zones, and trade toggles are applied
        if mam.autoDetectPrivateServerPlayer then
            refreshPlayerList()
        end

        -- 8. Mining Farm Controls
        local rawTapT = type(controls.tapTarget) == "string" and string.lower(controls.tapTarget) or "lowest_hp"
        mam.tapTarget = (rawTapT == "highest_hp") and "highest_hp" or "lowest_hp"
        mam.tapIntervalSec = math.max(0.2, math.min(5, tonumber(controls.tapIntervalSec) or 0.5))
        mam.takeChestIntervalSec = math.max(1, math.min(60, math.floor(tonumber(controls.takeChestIntervalSec) or 5)))

        local nextTap = controls.autoTapRock == true
        if nextTap and not mam.autoTapRock then
            mam.autoTapRock = true
            startAutoTapRockLoop()
        elseif not nextTap and mam.autoTapRock then
            stopAutoTapRock()
        end

        local nextChest = controls.autoTakeChest == true
        if nextChest and not mam.autoTakeChest then
            mam.autoTakeChest = true
            startAutoTakeChestLoop()
        elseif not nextChest and mam.autoTakeChest then
            stopAutoTakeChest()
        end

        local nextFocus = controls.autoFocusCrew == true
        if nextFocus and not mam.autoFocusCrew then
            mam.autoFocusCrew = true
            startAutoFocusCrewLoop()
        elseif not nextFocus and mam.autoFocusCrew then
            stopAutoFocusCrew()
        end

        local nextTut = controls.autoCompleteTutorial == true
        if nextTut and not mam.autoCompleteTutorial then
            mam.autoCompleteTutorial = true
            startAutoTutorialLoop()
        elseif not nextTut and mam.autoCompleteTutorial then
            stopAutoTutorial()
        end

        local nextPickstorm = controls.holdPickstorm == true
        if nextPickstorm and not mam.holdPickstorm then
            mam.holdPickstorm = true
            startHoldPickstormLoop()
        elseif not nextPickstorm and mam.holdPickstorm then
            stopHoldPickstorm()
        end

        -- 9. Auto Sell & Inventory Cleanup Controls
        local wasSellActive = isAnyAutoSellEnabled()
        mam.autoSellOres = controls.autoSellOres == true
        mam.autoSellJunk = controls.autoSellJunk == true
        mam.autoSellUnits = controls.autoSellUnits == true
        mam.sellIntervalSec = math.max(5, math.min(120, math.floor(tonumber(controls.sellIntervalSec) or 10)))
        mam.protectUpgradedUnits = controls.protectUpgradedUnits ~= false
        mam.pauseSellDuringTrade = controls.pauseSellDuringTrade ~= false

        local nextSellRarities = {}
        if type(controls.sellCharacterRarities) == "table" then
            for _, r in ipairs(controls.sellCharacterRarities) do
                if type(r) == "string" and r ~= "" then
                    local low = string.lower(r:gsub("^%s+", ""):gsub("%s+$", ""))
                    if low == "mythic" then low = "mythical" end
                    nextSellRarities[low] = true
                end
            end
        end
        mam.sellCharacterRarities = nextSellRarities

        local nextStaySell = controls.stayAtSellStand == true
        if nextStaySell and not mam.stayAtSellStand then
            mam.stayAtSellStand = true
            startStayAtSellStandLoop()
        elseif not nextStaySell and mam.stayAtSellStand then
            stopStayAtSellStand()
        end

        local nowSellActive = isAnyAutoSellEnabled()
        if nowSellActive and not wasSellActive then
            startAutoSellLoop()
        elseif not nowSellActive and wasSellActive then
            autoSellRunToken = autoSellRunToken + 1
        end

        -- 10. Crew Management & Auto Upgrade (Cheapest First) Controls
        mam.equipBestIntervalSec = math.max(5, math.min(120, math.floor(tonumber(controls.equipBestIntervalSec) or 15)))
        mam.maxOwnedPerPickaxe = math.max(1, math.min(50, math.floor(tonumber(controls.maxOwnedPerPickaxe) or 8)))
        mam.smartGrowthTrainOne = controls.smartGrowthTrainOne == true
        mam.keepMoneyReservePct = math.max(0, math.min(90, math.floor(tonumber(controls.keepMoneyReservePct) or 0)))
        mam.maxDamageLevel = math.max(0, math.min(500, math.floor(tonumber(controls.maxDamageLevel) or 0)))
        mam.maxWalkSpeedLevel = math.max(0, math.min(200, math.floor(tonumber(controls.maxWalkSpeedLevel) or 0)))
        mam.maxMiningSpeedLevel = math.max(0, math.min(200, math.floor(tonumber(controls.maxMiningSpeedLevel) or 0)))

        local nextPickaxesToBuy = {}
        if type(controls.pickaxesToBuy) == "table" then
            for _, pName in ipairs(controls.pickaxesToBuy) do
                if type(pName) == "string" and pName ~= "" then
                    nextPickaxesToBuy[string.lower(pName:gsub("^%s+", ""):gsub("%s+$", ""))] = true
                end
            end
        end
        mam.pickaxesToBuy = nextPickaxesToBuy

        local nextEquipBest = controls.autoEquipBestMiners == true
        if nextEquipBest and not mam.autoEquipBestMiners then
            mam.autoEquipBestMiners = true
            startAutoEquipBestMinersLoop()
        elseif not nextEquipBest and mam.autoEquipBestMiners then
            stopAutoEquipBestMiners()
        end

        local equipNowNonce = math.floor(tonumber(controls.equipBestNowNonce) or 0)
        if equipNowNonce > 0 and equipNowNonce ~= mam.lastEquipBestNonce then
            mam.lastEquipBestNonce = equipNowNonce
            STATE.spawn(function()
                runEquipBestMiners()
                queueNotify("Crew Management", "Equipped best miners.", 3)
            end)
        end

        local previewNonce = math.floor(tonumber(controls.previewBetterMinerNonce) or 0)
        if previewNonce > 0 and previewNonce ~= mam.lastPreviewMinerNonce then
            mam.lastPreviewMinerNonce = previewNonce
            STATE.spawn(function()
                runPreviewBetterMiner()
            end)
        end

        local nextBuyPick = controls.autoBuyPickaxes == true
        if nextBuyPick and not mam.autoBuyPickaxes then
            mam.autoBuyPickaxes = true
            startAutoBuyPickaxesLoop()
        elseif not nextBuyPick and mam.autoBuyPickaxes then
            stopAutoBuyPickaxes()
        end

        local nextEquipPick = controls.autoEquipBestPickaxes == true
        if nextEquipPick and not mam.autoEquipBestPickaxes then
            mam.autoEquipBestPickaxes = true
            startAutoEquipBestPickaxesLoop()
        elseif not nextEquipPick and mam.autoEquipBestPickaxes then
            stopAutoEquipBestPickaxes()
        end

        local nextEquipAces = controls.autoEquipBestAces == true
        if nextEquipAces and not mam.autoEquipBestAces then
            mam.autoEquipBestAces = true
            startAutoEquipBestAcesLoop()
        elseif not nextEquipAces and mam.autoEquipBestAces then
            stopAutoEquipBestAces()
        end

        local wasUpgradeActive = isAnyAutoUpgradeEnabled()
        mam.upgradeDamage = controls.upgradeDamage == true
        mam.upgradeWalkSpeed = controls.upgradeWalkSpeed == true
        mam.upgradeMiningSpeed = controls.upgradeMiningSpeed == true
        local nowUpgradeActive = isAnyAutoUpgradeEnabled()
        if nowUpgradeActive and not wasUpgradeActive then
            startAutoUpgradeLoop()
        elseif not nowUpgradeActive and wasUpgradeActive then
            autoUpgradeRunToken = autoUpgradeRunToken + 1
        end

        -- 10b. Auto Mutation Roll Controls
        mam.targetMutation = type(controls.targetMutation) == "string"
            and controls.targetMutation:gsub("^%s+", ""):gsub("%s+$", "")
            or ""
        local nextSlots = {}
        if type(controls.minerSlotsToRoll) == "table" then
            local seenSlot = {}
            for _, s in ipairs(controls.minerSlotsToRoll) do
                if type(s) == "string" then
                    local up = string.upper(s:gsub("^%s+", ""):gsub("%s+$", ""))
                    if up:match("^M%d+$") and not seenSlot[up] then
                        seenSlot[up] = true
                        table.insert(nextSlots, up)
                    end
                end
            end
        end
        mam.minerSlotsToRoll = nextSlots

        local nextRollMut = controls.autoRollMutation == true
        if nextRollMut and not mam.autoRollMutation then
            mam.autoRollMutation = true
            startAutoRollMutationLoop()
        elseif not nextRollMut and mam.autoRollMutation then
            stopAutoRollMutation()
        end

        -- 10c. Summon & Enchant Controls
        mam.targetEnchant = type(controls.targetEnchant) == "string"
            and controls.targetEnchant:gsub("^%s+", ""):gsub("%s+$", "")
            or ""
        mam.rollSummonX10 = controls.rollSummonX10 == true

        local nextAutoSummon = controls.autoSummon == true
        if nextAutoSummon and not mam.autoSummon then
            mam.autoSummon = true
            startAutoSummonLoop()
        elseif not nextAutoSummon and mam.autoSummon then
            stopAutoSummon()
        end

        local nextRollEnch = controls.autoRollEnchant == true
        if nextRollEnch and not mam.autoRollEnchant then
            mam.autoRollEnchant = true
            startAutoRollEnchantLoop()
        elseif not nextRollEnch and mam.autoRollEnchant then
            stopAutoRollEnchant()
        end

        local nextEquipEnch = controls.autoEquipBestEnchants == true
        if nextEquipEnch and not mam.autoEquipBestEnchants then
            mam.autoEquipBestEnchants = true
            startAutoEquipBestEnchantsLoop()
        elseif not nextEquipEnch and mam.autoEquipBestEnchants then
            stopAutoEquipBestEnchants()
        end

        -- 10d. Progress (Research, Upgrades, and Zones) Controls
        local wasProgressActive = PR.isAnyProgressEnabled()
        mam.autoResearch = controls.autoResearch == true
        mam.autoUpgradeTapPower = controls.autoUpgradeTapPower == true
        mam.autoBuyMinerSlots = controls.autoBuyMinerSlots == true
        mam.autoUnlockBestZone = controls.autoUnlockBestZone == true
        mam.autoColossusMaxLevel = controls.autoColossusMaxLevel == true
        mam.autoExpandPlotAnnex = controls.autoExpandPlotAnnex == true
        mam.autoEquipBestGear = controls.autoEquipBestGear == true
        if type(controls.travelZone) == "string" and controls.travelZone ~= "" then
            mam.travelZone = controls.travelZone:gsub("^%s+", ""):gsub("%s+$", "")
        end
        local nowProgressActive = PR.isAnyProgressEnabled()
        if nowProgressActive and not wasProgressActive then
            PR.startProgressLoop()
        elseif not nowProgressActive and wasProgressActive then
            PR.progressRunToken = PR.progressRunToken + 1
        end

        local travelNonce = math.floor(tonumber(controls.travelZoneNowNonce) or 0)
        if travelNonce > 0 and travelNonce ~= mam.lastTravelZoneNonce then
            mam.lastTravelZoneNonce = travelNonce
            local chosenZone = mam.travelZone
            STATE.spawn(function()
                PR.runTravelToZone(chosenZone)
            end)
        end

        local tpPlotNonce = math.floor(tonumber(controls.teleportToPlotNonce) or 0)
        if tpPlotNonce > 0 and tpPlotNonce ~= mam.lastTeleportPlotNonce then
            mam.lastTeleportPlotNonce = tpPlotNonce
            STATE.spawn(function()
                PR.runTeleportToPlot()
            end)
        end

        local tpHubNonce = math.floor(tonumber(controls.teleportToHubNonce) or 0)
        if tpHubNonce > 0 and tpHubNonce ~= mam.lastTeleportHubNonce then
            mam.lastTeleportHubNonce = tpHubNonce
            STATE.spawn(function()
                PR.runTeleportToHub()
            end)
        end

        -- 10e. Rewards (Claims, Daily Rewards, and Codes) Controls
        local wasRewardsActive = PR.isAnyRewardsEnabled()
        mam.autoRedeemCodes = controls.autoRedeemCodes == true
        mam.autoDailySpin = controls.autoDailySpin == true
        mam.autoClaimMailbox = controls.autoClaimMailbox == true
        mam.autoClaimDailyQuests = controls.autoClaimDailyQuests == true
        mam.autoClaimGroupBuff = controls.autoClaimGroupBuff == true
        mam.autoDeclineGiftRequests = controls.autoDeclineGiftRequests == true
        mam.autoEventClaim = controls.autoEventClaim == true
        mam.smartTrial = controls.smartTrial == true
        mam.autoClaimTrial = controls.autoClaimTrial == true
        mam.customCodeInput = type(controls.customCodeInput) == "string"
            and controls.customCodeInput:gsub("^%s+", ""):gsub("%s+$", "")
            or ""
        local nowRewardsActive = PR.isAnyRewardsEnabled()
        if nowRewardsActive and not wasRewardsActive then
            PR.startRewardsLoop()
        elseif not nowRewardsActive and wasRewardsActive then
            PR.rewardsRunToken = PR.rewardsRunToken + 1
        end

        local redeemNonce = math.floor(tonumber(controls.redeemCustomCodeNonce) or 0)
        if redeemNonce > 0 and redeemNonce ~= mam.lastRedeemCodeNonce then
            mam.lastRedeemCodeNonce = redeemNonce
            local codeToRedeem = mam.customCodeInput
            if codeToRedeem ~= "" then
                STATE.spawn(function()
                    PR.runRedeemCustomCode(codeToRedeem)
                end)
            end
        end

        -- 10f. Performance & Settings Controls (Anti AFK, FPS Boost, Low Graphics, Auto Reconnect)
        mam.antiAfk = controls.antiAfk == true
        syncAntiAfkIdledConnections(mam.antiAfk)
        mam.autoReconnect = controls.autoReconnect == true
        local nextFpsBoost = controls.fpsBoost == true
        if nextFpsBoost ~= mam.fpsBoost then
            mam.fpsBoost = nextFpsBoost
            STATE.spawn(function() PR.setFpsBoost(nextFpsBoost) end)
        end
        local nextLowGfx = controls.lowGraphics == true
        if nextLowGfx ~= mam.lowGraphics then
            mam.lowGraphics = nextLowGfx
            STATE.spawn(function() PR.setLowGraphics(nextLowGfx) end)
        end
    end

    -- Settings come only from the in-game HUD (saved per account in the executor workspace)
    startHudSettings(ctx, STATE, hudView, {
        fetch = httpGetWithRetry,
        zoneList = zoneList,
        apply = applyControls,
        notify = queueNotify,
    })

    -- =========================================================================
    -- Live Telemetry (Reuses Core Telemetry FPS — zero duplicate RenderStepped)
    -- =========================================================================
    STATE.spawn(function()
        while STATE.alive() do
            if Telemetry and type(Telemetry.getFps) == "function" then
                mam.fps = Telemetry.getFps()
            end
            task.wait(2.0)
        end
    end)

    STATE.connect(Players.PlayerAdded, function(joined)
        task.delay(0.5, function()
            if STATE.alive() then
                refreshPlayerList(joined)
            end
        end)
    end)

    STATE.connect(Players.PlayerRemoving, function(leaving)
        if leaving and leaving.UserId and type(mam.sentIndexByTarget) == "table" then
            mam.sentIndexByTarget[leaving.UserId] = nil
        end
        if leaving and mam.targetUserId == leaving.UserId then
            if mam.autoDetectPrivateServerPlayer then
                -- Private Server Auto-Detect: clear target and wait for next player without disabling toggles
                mam.targetUserId = nil
                mam.targetLabel = "Waiting for player in Private Server..."
            else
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
            local mg = getMineData()
            local cfg = getModule("MineConfig")
            local cashStr = "$0"
            local ls = LocalPlayer and LocalPlayer:FindFirstChild("leaderstats")
            local cashVal = ls and (ls:FindFirstChild("Cash") or ls:FindFirstChild("Money"))
            if cashVal and cashVal.Value ~= nil then
                if type(cashVal.Value) == "number" then
                    cashStr = "$" .. formatNumber(cashVal.Value)
                else
                    local s = tostring(cashVal.Value)
                    cashStr = (s ~= "" and s) or "$0"
                end
            elseif mg and tonumber(mg.Cash or mg.Money) then
                cashStr = "$" .. formatNumber(tonumber(mg.Cash or mg.Money))
            end

            local gems = (mg and cfg and type(cfg.GetGemCount) == "function" and select(2, pcall(cfg.GetGemCount, mg)))
                or (mg and tonumber(mg.Gems))
                or 0
            local dice = (mg and tonumber(mg.EnchantDice)) or 0
            local scrolls = (mg and tonumber(mg.SummonScrolls)) or 0

            -- Supplement Gems / Dice / Scrolls from live tradeable items scanner
            local tradeableItems = collectTradeableItems()
            for _, item in ipairs(tradeableItems) do
                local disp = string.lower(tostring(item.display or ""))
                local st = tonumber(item.stock) or 0
                if disp == "gems" and st > gems then
                    gems = st
                elseif disp:find("enchanted dice", 1, true) and st > dice then
                    dice = st
                elseif disp:find("summon scroll", 1, true) and st > scrolls then
                    scrolls = st
                end
            end

            local currentZone = (mg and tonumber(mg.CurrentZone)) or 1
            local foundCount = getIndexStats()
            local _, totalOwnedAll = collectTradeableUnits(mam.targetUserId, "ALL")
            local modeStr = mam.autoTradeItem and "ITEM TRADE"
                or (mam.autoTradeIndex and "INDEX TRADE" or "IDLE")
            local targetStr = mam.targetUserId and tostring(mam.targetLabel) or "Not selected"
            local flagsStr = string.format(
                "Auto Accept: %s  •  Auto Ready: %s",
                mam.autoAcceptTrade and "ON" or "OFF",
                mam.autoReady and "ON" or "OFF"
            )

            if hudView then
                if type(hudView.setStatTiles) == "function" then
                    hudView.setStatTiles({
                        { label = "Cash", value = cashStr, accent = "success" },
                        { label = "Gems", value = formatNumber(gems), accent = "pink" },
                        { label = "Units Owned", value = tostring(totalOwnedAll), accent = "blue" },
                        { label = "Enchanted Dice", value = formatNumber(dice), accent = "cyan" },
                        { label = "Summon Scrolls", value = formatNumber(scrolls), accent = "warn" },
                        { label = "Active Zone", value = string.format("Zone %d (%d Found)", currentZone, foundCount), accent = "cyan" },
                    }, modeStr, string.format("Target: %s   •   %s", targetStr, flagsStr))
                else
                    hudView.setStats({
                        string.format("Cash: %s   •   Gems: %s   •   Units Owned: %d", cashStr, formatNumber(gems), totalOwnedAll),
                        string.format("Enchanted Dice: %s   •   Summon Scrolls: %s", formatNumber(dice), formatNumber(scrolls)),
                        string.format("Active Zone: Zone %d (%d Found)   •   Target: %s", currentZone, foundCount, targetStr),
                        flagsStr,
                    }, modeStr)
                end
            end
        end)
        pcall(updateStatusQueueCard)
        pcall(updateItemQueueCard)
        pcall(updateHistoryUI)
    end

    -- Start Auto Ready loop if enabled by default
    if mam.autoReady then
        startAutoReadyLoop()
    end

    -- Loop 1 (Pure Executor Thread): Lightweight telemetry + UI flush (safe fallback if old hud.lua lacks isExpanded)
    local function isHudVisibleNow()
        if not hudView then
            return false
        end
        if type(hudView.isExpanded) == "function" then
            return hudView.isExpanded() == true
        end
        return true
    end

    if hudView and type(hudView.onExpand) == "function" then
        hudView.onExpand(function()
            if STATE.alive() then
                updateInventoryAndHistory()
                updateFastTelemetry()
            end
        end)
    end

    STATE.spawn(function()
        local lastFastAt = 0
        updateFastTelemetry()
        flushPendingUI()
        while STATE.alive() do
            local now = os.clock()
            local isTrading = mam.autoTradeIndex == true or mam.autoTradeItem == true or currentSession ~= nil
            local hudExpanded = isHudVisibleNow()
            if hudExpanded or isTrading then
                if now - lastFastAt >= 2.5 then
                    lastFastAt = now
                    updateFastTelemetry()
                end
                flushPendingUI()
                task.wait(0.75)
            else
                flushPendingUI()
                task.wait(2.5)
            end
        end
    end)

    -- Loop 2 (Game Data Thread): Always updates once immediately at startup + on HUD restore, then 3s trading / 10s expanded / 25s minimized
    STATE.spawn(function()
        syncSentFromRecentTrades()
        pcall(function()
            queueDropdown("itemDropdown", buildItemDropdownValues())
        end)
        local didInitialStats = false
        while STATE.alive() do
            local isTrading = mam.autoTradeIndex == true or mam.autoTradeItem == true or currentSession ~= nil
            local hudExpanded = isHudVisibleNow()
            if (not didInitialStats) or hudExpanded or isTrading then
                didInitialStats = true
                updateInventoryAndHistory()
            end
            if mam.autoAcceptTrade and pendingRequest then
                pcall(tryAutoAcceptPendingRequest)
            end
            task.wait(isTrading and 3.0 or (hudExpanded and 10.0 or 25.0))
        end
    end)

    STATE.onCleanup(function()
        stopAutoTrade("Module cleanup")
        stopAutoTradeItem("Module cleanup")
        stopAutoClaimIndexRewards("Module cleanup")
        stopAutoTapRock()
        stopAutoTakeChest()
        stopAutoFocusCrew()
        stopAutoTutorial()
        stopHoldPickstorm()
        stopStayAtSellStand()
        stopAutoSell()
        stopAutoEquipBestMiners()
        stopAutoBuyPickaxes()
        stopAutoEquipBestPickaxes()
        stopAutoEquipBestAces()
        stopAutoUpgrade()
        stopAutoRollMutation()
        stopAutoSummon()
        stopAutoRollEnchant()
        stopAutoEquipBestEnchants()
        PR.stopProgress()
        PR.stopRewards()
        PR.setFpsBoost(false)
        PR.setLowGraphics(false)
        syncAntiAfkIdledConnections(false)
        mam.antiAfk = false
        mam.fpsBoost = false
        mam.lowGraphics = false
        mam.autoReconnect = false
        mam._plotNodesFolder = nil
        table.clear(PR.sessionRedeemedCodes)
        stopAutoReadyLoop()
        tradeSessionOwner = nil
        currentSession = nil
        pendingRequest = nil
        lastSessionSnapshot = nil
        isAddingBatchItems = false
        clearLiveBatch(nil)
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

    -- Register isolated telemetry provider & automatic Changelogs version sync for My Anime Mine
    if Telemetry and type(Telemetry.onVersionSync) == "function" then
        Telemetry.onVersionSync(function(ver)
            if hudView and type(hudView.setVersion) == "function" then
                hudView.setVersion(ver)
            end
        end)
    end

    if Telemetry and type(Telemetry.registerProvider) == "function" then
        Telemetry.registerProvider("my-anime-mine", function()
            local mg = getMineData()
            local cfg = getModule("MineConfig")

            -- Strictly read Cash / Money ($) separately from Gems
            local cashStr = "$0"
            local cashNum = 0
            local ls = LocalPlayer and LocalPlayer:FindFirstChild("leaderstats")
            local cashVal = ls and (ls:FindFirstChild("Cash") or ls:FindFirstChild("Money"))
            if cashVal and cashVal.Value ~= nil then
                if type(cashVal.Value) == "number" then
                    cashNum = cashVal.Value
                    cashStr = "$" .. formatNumber(cashVal.Value)
                else
                    local s = tostring(cashVal.Value)
                    if s ~= "" then
                        cashStr = s
                    end
                end
            end
            local rawMgCash = mg and tonumber(mg.Cash or mg.Money)
            if rawMgCash and rawMgCash == rawMgCash and rawMgCash ~= math.huge and rawMgCash >= 0 then
                if cashNum == 0 then
                    cashNum = rawMgCash
                end
                if cashStr == "$0" and rawMgCash > 0 then
                    cashStr = "$" .. formatNumber(rawMgCash)
                end
            end

            local gems = (mg and cfg and type(cfg.GetGemCount) == "function" and select(2, pcall(cfg.GetGemCount, mg)))
                or (mg and tonumber(mg.Gems))
                or 0
            local dice = (mg and tonumber(mg.EnchantDice)) or 0
            local scrolls = (mg and tonumber(mg.SummonScrolls)) or 0

            -- Cache heavy inventory & unit scans (15s TTL) so telemetry heartbeats stay ultra-light on Android cloud phones
            local nowInv = os.clock()
            local invCache = mam._telemetryInvCache
            if not invCache or (nowInv - (invCache.at or 0)) >= 15 then
                local foundCount = getIndexStats()
                local _, totalOwnedAll = collectTradeableUnits(mam.targetUserId, "ALL")
                local tradeableItems = collectTradeableItems()
                local invCounts = {
                    Units = totalOwnedAll,
                    Artifacts = #tradeableItems,
                }
                local addedInv = 0
                local maxGems, maxDice, maxScrolls = gems, dice, scrolls
                for _, item in ipairs(tradeableItems) do
                    local disp = tostring(item.display or item.key or "")
                    local dispLow = string.lower(disp)
                    local st = math.max(0, math.floor(tonumber(item.stock) or 0))
                    if dispLow == "gems" and st > maxGems then
                        maxGems = st
                    elseif dispLow:find("enchanted dice", 1, true) and st > maxDice then
                        maxDice = st
                    elseif dispLow:find("summon scroll", 1, true) and st > maxScrolls then
                        maxScrolls = st
                    end
                    if disp ~= "" and #disp <= 48 and addedInv < 50 then
                        invCounts[disp] = st
                        addedInv = addedInv + 1
                    end
                end
                invCache = {
                    at = nowInv,
                    foundCount = foundCount,
                    totalOwnedAll = totalOwnedAll,
                    invCounts = invCounts,
                    gems = maxGems,
                    dice = maxDice,
                    scrolls = maxScrolls,
                }
                mam._telemetryInvCache = invCache
            end
            if invCache.gems and invCache.gems > gems then gems = invCache.gems end
            if invCache.dice and invCache.dice > dice then dice = invCache.dice end
            if invCache.scrolls and invCache.scrolls > scrolls then scrolls = invCache.scrolls end
            local foundCount = invCache.foundCount or 0
            local totalOwnedAll = invCache.totalOwnedAll or 0
            local invCounts = invCache.invCounts or {}
            invCounts["Gems"] = tonumber(gems) or 0
            invCounts["Enchanted Dice"] = tonumber(dice) or 0
            invCounts["Summon Scroll"] = tonumber(scrolls) or 0

            local currentZone = (mg and tonumber(mg.CurrentZone)) or 1
            local modeStr = (tradeSessionOwner == "ITEM" and "Auto Trade Item")
                or (tradeSessionOwner == "INDEX" and "Auto Trade Index")
                or (mam.autoTradeItem and mam.autoTradeIndex and (mam.tradePriority == "item_first" and "Auto Trade Item -> Index" or "Auto Trade Index -> Item"))
                or (mam.autoTradeItem and "Auto Trade Item")
                or (mam.autoTradeIndex and "Auto Trade Index")
                or "Idle"
            return {
                currency = cashNum,
                currencyFormatted = cashStr,
                specialCurrencies = {
                    gems = tonumber(gems) or 0,
                    enchantedDice = dice,
                    summonScroll = scrolls,
                    units = totalOwnedAll,
                },
                inventoryCounts = invCounts,
                progress = string.format("Zone %d • %d Found", currentZone, foundCount),
                activity = string.format("%s (%s)", modeStr, tostring(mam.selectedZoneLabel)),
                liveBatch = mam.liveBatch,
            }
        end)
    end

    print(string.format("[QBX] My Anime Mine %s (In-Game HUD Settings) initialized PlaceId=%s GameId=%s", HUB_VERSION, tostring(game.PlaceId), tostring(game.GameId)))
end

-- Standalone compatibility when executed directly without main.lua router
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
