--[[
    QUANTUMBLOXHUB — Anime Pixel Legends Module (v1.4.0 — In-Game HUD Settings)
    Fully isolated module for Anime Pixel Legends (PlaceId: 127888232241302 / GameId: 10774764208).
    Supports both central router loading (M.init(ctx)) and standalone loadstring execution.

    Architecture & Safety:
      - Zero hookmetamethod / __namecall hooks.
      - Uses official game modules (ReplicatedStorage.Client.UI, StoryUI, Shared.Net, Story, Defs, Equip, Pets, Tavern, Balance).
      - Shared Battle Mode Coordinator (activeBattleOwner) prevents Story / Boss Rush / Raid / World Boss collisions.
      - Check Availability First (Zero Spam) with per-action cooldown backoff, cancellation tokens & full cleanup.
      - Rich live telemetry synced to Tracker (Gems, Team Power, Wave, Fighters, Gear, Pets, Scrolls, Crests, Ore, Bags, Summons, Trades).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"

-- =============================================================================
-- In-game HUD settings (rendered and saved by core/settings.lua).
-- Only settings the engines below really read are listed. Keys match apl.cfg.
-- =============================================================================
local function buildSettingsSchema()
    local RARITIES = { "Common", "Rare", "Epic", "Legendary", "Mythic", "Secret" }
    local GRADES = { "D", "C", "B", "A", "S", "SS" }
    local MEALS = { "taiyaki", "onigiri", "dango", "ramen", "meatbone", "sushi", "firecurry", "shavedice", "dragonbun", "parfait" }
    return {
        { id = "starter", title = "Starter", sub = "Tutorial and codes", sections = {
            { title = "Auto Tutorial", fields = {
                { kind = "toggle", key = "finishTutorial", label = "Auto Tutorial", desc = "Runs the free x10 summon, claims the +500 Gems and closes the tutorial." },
            } },
            { title = "Auto Claim Codes", fields = {
                { kind = "toggle", key = "autoClaimCodes", label = "Auto Claim Codes", desc = "Claims the known active codes and your extra codes. Retries level-locked codes when you level up." },
                { kind = "text", key = "extraCodes", label = "Extra Codes (Optional)", max = 200, placeholder = "CODE1, CODE2, CODE3" },
                { kind = "action", key = "claimAvailableCodesNonce", label = "Claim Available Codes", button = "Claim" },
            } },
        } },
        { id = "farm", title = "Farm", sub = "Story, battle and recovery", sections = {
            { title = "Autonomous Progression", fields = {
                { kind = "toggle", key = "adaptiveProgression", label = "Adaptive Progression", desc = "Keeps battles running and pushes your progression." },
                { kind = "action", key = "recalculateProgressionNonce", label = "Reset Loss Counter And Rest", desc = "Clears the loss streak and any active rest.", button = "Reset" },
            } },
            { title = "Auto Story", fields = {
                { kind = "toggle", key = "autoStory", label = "Auto Story (Clears + Advances Stages)" },
                { kind = "choice", key = "storyDifficulty", label = "Difficulty", options = { "Normal", "Hard", "Nightmare", "Abyss" }, default = "Normal" },
                { kind = "toggle", key = "replaySameStage", label = "Replay Same Stage", desc = "Farms the stage selected below instead of advancing." },
                { kind = "toggle", key = "fallbackInfiniteWaves", label = "Fall Back To Infinite Waves" },
                { kind = "number", key = "stageToReplay", label = "Stage To Replay", min = 1, max = 200, default = 1 },
            } },
            { title = "Battle", fields = {
                { kind = "number", key = "battleSpeed", label = "Battle Speed (Server Capped)", min = 1, max = 5, unit = "x", default = 2 },
                { kind = "toggle", key = "keepAutoBattleOn", label = "Keep Auto Battle On" },
                { kind = "action", key = "leaveToInfiniteWavesNonce", label = "Leave To Infinite Waves", desc = "Exit current story/event battle and return to Infinite Waves.", button = "Leave" },
            } },
            { title = "Battle Planning", fields = {
                { kind = "choice", key = "modePriority", label = "Mode Priority", options = { "Story First", "Infinite First", "Event First", "Balanced" }, default = "Story First" },
                { kind = "toggle", key = "storyPowerGate", label = "Story Power Gate" },
                { kind = "number", key = "storyRecommendedPowerPct", label = "Story Recommended Power (%)", min = 50, max = 300, step = 5, unit = "%", default = 100 },
                { kind = "toggle", key = "retryDefeat", label = "Retry Defeat (Native Try Again)" },
                { kind = "toggle", key = "useOwnedReviveTokens", label = "Use Owned Revive Tokens" },
                { kind = "number", key = "keepReviveTokens", label = "Keep Revive Tokens", min = 0, max = 500, default = 0 },
                { kind = "toggle", key = "restAfterRepeatedLosses", label = "Rest After Repeated Losses" },
                { kind = "number", key = "lossesBeforeRest", label = "Losses Before Rest", min = 1, max = 20, default = 3 },
                { kind = "number", key = "restDurationSec", label = "Rest Duration (Seconds)", min = 15, max = 1800, step = 10, unit = "s", default = 120 },
                { kind = "toggle", key = "waveResetFarm", label = "Wave Reset Farm" },
                { kind = "number", key = "resetAfterWave", label = "Reset After Wave", min = 5, max = 500, step = 10, default = 50 },
                { kind = "toggle", key = "autoGearAbilities", label = "Auto Gear Abilities" },
            } },
        } },
        { id = "economy", title = "Economy", sub = "Summon, rewards, gem reserve and crafting", sections = {
            { title = "Summon", fields = {
                { kind = "toggle", key = "autoFreeSummon", label = "Auto Free Summon (When Ready)" },
                { kind = "toggle", key = "autoSummonWithGems", label = "Auto Summon With Gems" },
                { kind = "choice", key = "summonAmount", label = "Summon Amount", options = { "1", "3", "10" }, default = "1" },
                { kind = "number", key = "keepGemsInReserve", label = "Keep Gems In Reserve", min = 0, max = 10000000, step = 500, default = 0 },
                { kind = "action", key = "summonNowNonce", label = "Summon Now", desc = "Trigger one immediate summon using current banner & amount.", button = "Summon" },
                { kind = "number", key = "sessionSummonLimit", label = "Session Summon Limit", min = 0, max = 10000, step = 50, zero = "Unlimited", default = 0 },
                { kind = "toggle", key = "stopGemSummonsOnNewFighter", label = "Stop Gem Summons On A New Fighter" },
                { kind = "action", key = "resetSessionSummonCounterNonce", label = "Reset Session Summon Limit Counter", button = "Reset" },
                { kind = "choice", key = "summonBanner", label = "Summon Banner", options = { "Standard", "Limited", "Secret" }, default = "Standard" },
                { kind = "choice", key = "limitedBanner", label = "Limited Banner", options = { "Auto (First Live Banner)", "Banner 1", "Banner 2", "Banner 3" }, default = "Auto (First Live Banner)" },
            } },
            { title = "Rewards", fields = {
                { kind = "toggle", key = "autoClaimRewards", label = "Auto Claim Quests, Achievements And Rewards" },
                { kind = "action", key = "claimEverythingNowNonce", label = "Claim Everything Now", button = "Claim" },
            } },
            { title = "Resource Reserves", fields = {
                { kind = "number", key = "globalGemReserve", label = "Global Gem Reserve", desc = "Gems that no summon or upgrade may spend.", min = 0, max = 10000000, step = 500, default = 0 },
            } },
            { title = "Gear Crafting", fields = {
                { kind = "toggle", key = "autoCraftSelectedGear", label = "Auto Craft Selected Gear" },
                { kind = "multi", key = "gearTypesToCraft", label = "Gear Types To Craft", options = { "Weapon", "Armor", "Helmet", "Boots", "Accessory", "Relic" } },
                { kind = "number", key = "ownedCopiesToKeepPerGearType", label = "Owned Copies To Keep Per Selected Type", min = 1, max = 50, default = 2 },
                { kind = "number", key = "keepMapFragmentsInReserve", label = "Keep Map Fragments In Reserve", min = 0, max = 100000, step = 100, default = 0 },
            } },
        } },
        { id = "event", title = "Event", sub = "Boss Rush, raids and world bosses", sections = {
            { title = "Boss Rush", fields = {
                { kind = "toggle", key = "autoBossRush", label = "Auto Boss Rush (When Off Cooldown)" },
                { kind = "choice", key = "bossRushTarget", label = "Boss Rush", options = { "bijuu", "hollow", "titan", "demon", "yonko" }, default = "bijuu" },
                { kind = "action", key = "startBossRushNowNonce", label = "Start Boss Rush Now", button = "Start" },
                { kind = "action", key = "leaveBossRushNonce", label = "Leave Boss Rush", button = "Leave" },
            } },
            { title = "Automatic Events", fields = {
                { kind = "toggle", key = "autoRaid", label = "Auto Raid (Solo Or Your Party)" },
                { kind = "toggle", key = "autoElementalRush", label = "Auto Elemental Rush (Free Wins Only)" },
                { kind = "toggle", key = "autoWorldBoss", label = "Auto World Boss" },
                { kind = "toggle", key = "autoGuildBoss", label = "Auto Guild Boss (3 Daily Attempts)" },
                { kind = "toggle", key = "autoSecretBossOffers", label = "Auto Secret Boss Offers" },
                { kind = "choice", key = "raidBoss", label = "Raid Boss", options = { "raid_gun", "raid_flame", "raid_frost", "raid_shadow", "raid_void" }, default = "raid_gun" },
                { kind = "choice", key = "raidDifficulty", label = "Raid Difficulty", options = { "1 - NORMAL", "2 - HARD", "3 - NIGHTMARE", "4 - ABYSS" }, default = "1 - NORMAL" },
                { kind = "choice", key = "elementalBoss", label = "Elemental Boss", options = { "er_puck", "er_ignis", "er_volt", "er_terra", "er_umbra" }, default = "er_puck" },
            } },
        } },
        { id = "heroes", title = "Heroes", sub = "Grades, crests, pets, team and gear", sections = {
            { title = "Grades + Levels", fields = {
                { kind = "toggle", key = "autoSpendDuplicates", label = "Auto Spend Duplicates (+1 Grade)" },
                { kind = "toggle", key = "autoUseXpScrolls", label = "Auto Use XP Scrolls On Team" },
                { kind = "choice", key = "scrollSize", label = "Scroll Size", options = { "Small", "Medium", "Large" }, default = "Small" },
                { kind = "number", key = "keepScrollsInReserve", label = "Keep Scrolls In Reserve", min = 0, max = 100000, step = 100, default = 0 },
                { kind = "number", key = "scrollTargetLevel", label = "Scroll Target Level", min = 0, max = 500, step = 10, zero = "No target", default = 0 },
                { kind = "toggle", key = "spendDuplicatesOnTeamOnly", label = "Spend Duplicates On Team Only", default = true, guard = true },
                { kind = "number", key = "keepDuplicatesPerFighter", label = "Keep Duplicates Per Fighter", min = 0, max = 50, default = 0 },
                { kind = "toggle", key = "autoAwakenTeam", label = "Auto Awaken Team (Uses Evolution Materials)" },
                { kind = "number", key = "keepGemsForAutoUpgrades", label = "Keep Gems For Auto Upgrades", min = 0, max = 10000000, step = 500, default = 0 },
                { kind = "toggle", key = "autoUpgradeEquippedGear", label = "Auto Upgrade Equipped Team Gear" },
                { kind = "number", key = "gearUpgradeTarget", label = "Gear Upgrade Target", min = 1, max = 100, default = 10 },
            } },
            { title = "Crests", fields = {
                { kind = "toggle", key = "autoRollCrests", label = "Auto Roll Crests For Your Team" },
                { kind = "number", key = "crestKeepRarity", label = "Keep At Rarity", desc = "1 Common, 2 Epic, 3 Legendary, 4 Mythic, 5 Secret.", min = 1, max = 5, default = 4 },
                { kind = "number", key = "keepCrestTokensInReserve", label = "Keep Crest Tokens In Reserve", min = 0, max = 100000, step = 100, default = 0 },
            } },
            { title = "Pets", fields = {
                { kind = "toggle", key = "autoHatchPetEggs", label = "Auto Hatch Pet And Beast Eggs" },
            } },
            { title = "Smart Team", fields = {
                { kind = "toggle", key = "autoEquipSmartTeam", label = "Auto Equip Smart Team" },
                { kind = "number", key = "minTeamPowerGainPct", label = "Minimum Team Power Gain (%)", min = 0, max = 100, unit = "%", default = 1 },
                { kind = "action", key = "equipSmartTeamNowNonce", label = "Equip Smart Team Now", button = "Equip" },
            } },
            { title = "Smart Gear + Blacksmith", fields = {
                { kind = "toggle", key = "autoEquipBestGear", label = "Auto Equip Best Gear (Native Team Power)" },
                { kind = "toggle", key = "autoReforgeEquippedGear", label = "Auto Reforge Equipped Gear" },
                { kind = "choice", key = "reforgeTargetTier", label = "Reforge Target Tier", options = GRADES, default = "A" },
                { kind = "number", key = "keepOreInReserve", label = "Keep Ore In Reserve", min = 0, max = 100000, step = 100, default = 0 },
                { kind = "toggle", key = "autoCraftAwakeningMedals", label = "Auto Craft Awakening Medals For Team" },
                { kind = "toggle", key = "autoSalvageExtraGear", label = "Auto Salvage Extra Unupgraded Gear" },
                { kind = "multi", key = "gearSalvageRarities", label = "Gear Salvage Rarities", options = RARITIES },
            } },
            { title = "Smart Pets", fields = {
                { kind = "toggle", key = "autoEquipBestPet", label = "Auto Equip Best Pet (Native Team Power)" },
                { kind = "toggle", key = "autoFuseLowRarityPets", label = "Auto Fuse Extra Low-Rarity Pets" },
                { kind = "multi", key = "petFuseFodderRarities", label = "Pet Fuse Fodder Rarities", options = RARITIES },
                { kind = "toggle", key = "autoSellLowRarityPets", label = "Auto Sell Extra Low-Rarity Pets" },
                { kind = "multi", key = "petSaleRarities", label = "Pet Sale Rarities", options = RARITIES },
            } },
            { title = "Best Potential Training", fields = {
                { kind = "toggle", key = "trainFutureUpgradeWithScrolls", label = "Train A Future Upgrade With Owned Scrolls" },
                { kind = "number", key = "potentialTrainingTargetLevel", label = "Potential Training Target Level", min = 1, max = 500, step = 10, default = 60 },
            } },
            { title = "Auto Sell Gear", fields = {
                { kind = "toggle", key = "autoSellGear", label = "Auto Sell Gear By Rarity And Grade" },
                { kind = "multi", key = "gearRaritiesToSell", label = "Gear Rarities To Sell", options = RARITIES },
                { kind = "multi", key = "gearGradesToSell", label = "Gear Grades To Sell", options = GRADES },
                { kind = "toggle", key = "keepBestCopyPerGearType", label = "Keep Best Copy Per Gear Type", default = true, guard = true },
                { kind = "toggle", key = "keepUpgradedGear", label = "Keep Upgraded Gear", default = true, guard = true },
            } },
        } },
        { id = "guild", title = "Guild", sub = "Guild, tavern and cooking", sections = {
            { title = "Guild Automation", fields = {
                { kind = "toggle", key = "autoJoinGuild", label = "Auto Join Configured Guild" },
                { kind = "text", key = "guildIdToJoin", label = "Guild ID To Join", max = 64, placeholder = "Enter Guild ID..." },
                { kind = "toggle", key = "autoGuildClaimsCheckIn", label = "Auto Guild Check-In, Quests, Milestones & Chest" },
                { kind = "toggle", key = "dailyGuildDonation", label = "Daily Guild Donation" },
                { kind = "choice", key = "dailyDonationAmount", label = "Daily Donation Amount (Gems)", options = { "1000", "10000", "100000" }, default = "1000" },
                { kind = "toggle", key = "autoGuildShop", label = "Auto Guild Shop" },
                { kind = "multi", key = "guildShopItems", label = "Guild Shop Items", options = { "25 Crest Tokens", "5 Large XP Scrolls", "500 Ore", "Pet Egg", "Elemental Key", "Guild Loot Bag", "Mythic Token" } },
                { kind = "number", key = "keepGuildTokens", label = "Keep Guild Tokens", min = 0, max = 100000, step = 100, default = 0 },
            } },
            { title = "Tavern and Rewards", fields = {
                { kind = "toggle", key = "autoTavernQuests", label = "Auto Tavern Quests (Bench Fighters)" },
                { kind = "choice", key = "longestTavernExpeditionHours", label = "Longest Tavern Expedition (Hours)", options = { "1", "2", "4", "8", "12" }, default = "4" },
                { kind = "toggle", key = "autoOpenGuildAndWbBags", label = "Auto Open Guild And World Boss Bags" },
            } },
            { title = "Cooking", fields = {
                { kind = "toggle", key = "autoCookSelectedMeals", label = "Auto Cook Selected Meals" },
                { kind = "choice", key = "mealsToCook", label = "Meals To Cook", options = MEALS, default = "onigiri" },
                { kind = "number", key = "keepCookedMealsInBag", label = "Keep Cooked Meals In Bag", min = 0, max = 100, default = 2 },
                { kind = "toggle", key = "autoEatWhenMealExpires", label = "Auto Eat When Meal Expires" },
                { kind = "choice", key = "mealToEat", label = "Meal To Eat", options = MEALS, default = "onigiri" },
            } },
        } },
        { id = "auction", title = "Auction", sub = "Auction mail", sections = {
            { title = "Auction Mail", fields = {
                { kind = "toggle", key = "auctionAutoClaimMail", label = "Auto Claim Auction Mail" },
                { kind = "number", key = "auctionPollIntervalSec", label = "Mail Check Interval", min = 5, max = 120, step = 5, unit = "s", default = 15 },
            } },
        } },
        { id = "trade", title = "Trade", sub = "Accept, ready and request", sections = {
            { title = "Auto Accept", fields = {
                { kind = "toggle", key = "tradeAutoAccept", label = "Auto Accept Trade Requests" },
                { kind = "choice", key = "tradeAcceptFrom", label = "Accept From", options = { "Whitelist", "Anyone" }, default = "Whitelist" },
                { kind = "text", key = "tradeWhitelistUsernames", label = "Whitelist Usernames", desc = "Separate names with commas.", max = 300, placeholder = "username1, username2" },
                { kind = "toggle", key = "tradeAutoDeclineOutsideWhitelist", label = "Auto Decline Players Outside Whitelist" },
            } },
            { title = "Auto Ready", fields = {
                { kind = "toggle", key = "tradeAutoReady", label = "Auto Ready" },
                { kind = "number", key = "tradeTradesBeforeReset", label = "Trades Before Reset", min = 0, max = 100, zero = "Unlimited", default = 0 },
                { kind = "action", key = "resetTradeReadyCounterNonce", label = "Reset Ready Counter", button = "Reset" },
            } },
            { title = "Auto Request", fields = {
                { kind = "toggle", key = "tradeAutoRequest", label = "Auto Request Trade" },
                { kind = "player", key = "tradeRequestUsername", label = "Trade Request Username" },
                { kind = "number", key = "tradeRequestIntervalSec", label = "Trade Request Interval", min = 10, max = 300, step = 5, unit = "s", default = 60 },
            } },
        } },
        { id = "system", title = "System", sub = "AFK protection", sections = {
            { title = "General", fields = {
                { kind = "toggle", key = "antiAfk", label = "Anti AFK", desc = "Prevents the 20-minute idle kick." },
            } },
        } },
    }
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
                Telemetry = createTel(STATE, "anime-pixel-legends")
                STATE.telemetry = Telemetry
                Telemetry.start()
            end
        end
    end

    if not game:IsLoaded() then
        pcall(function()
            game.Loaded:Wait()
        end)
    end
    do
        local startClk = os.clock()
        local deadline = startClk + 60
        while STATE.alive() and os.clock() < deadline do
            local lp = Players.LocalPlayer
            local pg = lp and lp:FindFirstChild("PlayerGui")
            local shared = ReplicatedStorage:FindFirstChild("Shared")
            local client = ReplicatedStorage:FindFirstChild("Client")
            local guiReadyOrTimedOut = (pg ~= nil) or ((os.clock() - startClk) >= 15)
            if lp and guiReadyOrTimedOut and shared and client then
                break
            end
            task.wait(0.25)
        end
    end

    local HUB_VERSION = ctx.version or "v1.4.0"

    -- Isolated state for Anime Pixel Legends
    STATE.apl = STATE.apl or {}
    local apl = STATE.apl
    apl.cfg = apl.cfg or {}
    apl.nonces = apl.nonces or {}
    apl.sessionSummons = 0
    apl.sessionNewFighters = 0
    apl.sessionTrades = 0
    apl.sessionAuctionSpend = 0
    apl.lossStreak = 0
    apl.restUntil = 0
    apl.activeBattleOwner = nil -- nil | "STORY" | "EVENT"
    apl.activeModeLabel = "Standby"
    apl.redeemedCodes = apl.redeemedCodes or {}
    apl.codeReqLevel = apl.codeReqLevel or {}
    apl.pendingDismissTutorial = false
    apl.cooldownUntil = {}

    local function formatNumber(n)
        local v = tonumber(n) or 0
        if v >= 1e12 then
            return string.format("%.2fT", v / 1e12)
        elseif v >= 1e9 then
            return string.format("%.2fB", v / 1e9)
        elseif v >= 1e6 then
            return string.format("%.2fM", v / 1e6)
        elseif v >= 1e3 then
            return string.format("%.1fK", v / 1e3)
        end
        return tostring(math.floor(v))
    end

    local function countTable(t)
        if type(t) ~= "table" then
            return 0
        end
        local c = 0
        for _ in pairs(t) do
            c = c + 1
        end
        return c
    end

    local function sumTableValues(t)
        if type(t) ~= "table" then
            return tonumber(t) or 0
        end
        local s = 0
        for _, v in pairs(t) do
            if type(v) == "number" and v > 0 then
                s = s + v
            end
        end
        return s
    end

    local function isCoolingDown(key)
        return (apl.cooldownUntil[key] or 0) > os.clock()
    end

    local function setCooldown(key, sec)
        apl.cooldownUntil[key] = os.clock() + math.max(1, tonumber(sec) or 10)
    end

    -- Safe module cache (Client.UI, Client.StoryUI, Client.*UI, Shared.Net, Shared.Defs, Shared.Story, Shared.BossRush)
    local cachedClientUI = nil
    local cachedStoryUI = nil
    local cachedNet = nil
    local cachedShared = {}
    local cachedClientMods = {}

    local function getClientMod(name)
        if cachedClientMods[name] then
            return cachedClientMods[name]
        end
        local clientFolder = ReplicatedStorage:FindFirstChild("Client")
        local modScript = clientFolder and clientFolder:FindFirstChild(name)
        if modScript then
            local ok, mod = pcall(require, modScript)
            if ok and type(mod) == "table" then
                cachedClientMods[name] = mod
                return mod
            end
        end
        return nil
    end

    local function getShared(name)
        if cachedShared[name] then
            return cachedShared[name]
        end
        local shared = ReplicatedStorage:FindFirstChild("Shared")
        local modScript = shared and shared:FindFirstChild(name)
        if modScript then
            local ok, mod = pcall(require, modScript)
            if ok and type(mod) == "table" then
                cachedShared[name] = mod
                return mod
            end
        end
        return nil
    end

    local function getServerNow(d)
        local defs = getShared("Defs")
        if defs and type(defs.ServerNow) == "function" then
            local ok, t = pcall(defs.ServerNow)
            if ok and type(t) == "number" and t > 0 then
                return t
            end
        end
        return (type(d) == "table" and tonumber(d.now)) or os.time()
    end

    local function getStoryUI()
        if cachedStoryUI ~= nil then
            return cachedStoryUI or nil
        end
        local clientFolder = ReplicatedStorage:FindFirstChild("Client")
        local modScript = clientFolder and clientFolder:FindFirstChild("StoryUI")
        if modScript then
            local ok, mod = pcall(require, modScript)
            if ok and type(mod) == "table" then
                cachedStoryUI = mod
                return mod
            end
        end
        cachedStoryUI = false
        return nil
    end

    local function getPlayerData()
        if not cachedClientUI then
            local clientFolder = ReplicatedStorage:FindFirstChild("Client")
            local uiMod = clientFolder and clientFolder:FindFirstChild("UI")
            if uiMod then
                local ok, mod = pcall(require, uiMod)
                if ok and type(mod) == "table" then
                    cachedClientUI = mod
                end
            end
        end
        if cachedClientUI and type(cachedClientUI.Data) == "function" then
            local ok, d = pcall(cachedClientUI.Data)
            if ok and type(d) == "table" then
                return d
            end
        end
        return nil
    end

    local function titleCase(str)
        if type(str) ~= "string" or str == "" then return "" end
        return (str:lower():gsub("(%a)([%w_']*)", function(a, b)
            return a:upper() .. b
        end))
    end

    -- O(1) live reader for the game's top-center battle banner (PlayerGui.RollBrawl.HUD.panel)
    -- Captures the exact live stage code (e.g. "STAGE 8-5"), wave ("WAVE 1/3"), map ("DEATH CITY"), or boss/event title
    -- even when the user switches stages or modes manually.
    local function readTopBattleBanner()
        local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
        local rb = pg and pg:FindFirstChild("RollBrawl")
        local hud = rb and rb:FindFirstChild("HUD")
        local panel = hud and hud:FindFirstChild("panel")
        if not panel or not panel.Visible then
            return nil
        end
        local title, waveTxt, mapTxt = nil, nil, nil
        for _, ch in ipairs(panel:GetChildren()) do
            if ch:IsA("TextLabel") and ch.Visible then
                local txt = tostring(ch.Text or ""):gsub("^%s+", ""):gsub("%s+$", "")
                if txt ~= "" then
                    local up = string.upper(txt)
                    if up:find("^WAVE%s+%d+/%d+") then
                        waveTxt = txt
                    elseif up:find("^STAGE%s+") or up:find("^HARD%s+") or up:find("^NIGHTMARE%s+") or up:find("^ABYSS%s+") or up:find("BOSS") or up:find("RAID") or up:find("RUSH") or up:find("DUMMY") or up:find("DUNGEON") or up:find("ARENA") or up:find("^WAVE%s+%d+") then
                        if not title then title = txt end
                    elseif not up:find("^BEST%s+") and not up:find("^%d+[,%d]*$") then
                        if not mapTxt then mapTxt = txt end
                    end
                end
            end
        end
        return { title = title, wave = waveTxt, map = mapTxt }
    end

    local function formatOfficialStage(stageIdx, diffName)
        local storyMod = getShared("Story")
        if storyMod and type(storyMod.Stage) == "function" and tonumber(stageIdx) then
            local okS, st = pcall(storyMod.Stage, tonumber(stageIdx))
            if okS and type(st) == "table" and st.code then
                local ch = (type(storyMod.Chapters) == "table" and st.chapter) and storyMod.Chapters[st.chapter] or nil
                local mapName = (type(ch) == "table" and ch.name) and titleCase(ch.name) or nil
                local diffPrefix = (diffName and diffName ~= "" and diffName ~= "Normal") and (tostring(diffName) .. " ") or "Stage "
                if mapName and mapName ~= "" then
                    return diffPrefix .. tostring(st.code) .. " • " .. mapName, diffPrefix .. tostring(st.code)
                end
                return diffPrefix .. tostring(st.code), diffPrefix .. tostring(st.code)
            end
        end
        if tonumber(stageIdx) then
            return "Stage " .. tostring(stageIdx), "Stage " .. tostring(stageIdx)
        end
        return "Active Stage", "Active Stage"
    end

    local function detectPlayMode(d)
        local okB, banner = pcall(readTopBattleBanner)
        banner = (okB and type(banner) == "table") and banner or nil
        local bTitle = banner and banner.title or nil
        local bTitleUp = bTitle and string.upper(bTitle) or ""
        local bWave = banner and banner.wave or nil
        local bMap = (banner and banner.map and banner.map ~= "") and titleCase(banner.map) or nil

        local storyUI = getStoryUI()
        if storyUI and type(storyUI.InStory) == "function" then
            local ok, inS = pcall(storyUI.InStory)
            if ok and inS == true then
                if bTitle and (bTitleUp:find("STAGE") or bTitleUp:find("HARD") or bTitleUp:find("NIGHTMARE") or bTitleUp:find("ABYSS")) then
                    local cleanTitle = titleCase(bTitle)
                    local detail = bMap and (cleanTitle .. " • " .. bMap) or cleanTitle
                    return "Story", detail, cleanTitle, bWave
                end
                local fullStage, shortStage = formatOfficialStage(apl.lastStoryStage, apl.lastStoryDiffName)
                return "Story", fullStage, shortStage, bWave
            end
        end

        local rushUI = getClientMod("BossRushUI")
        if rushUI and type(rushUI.InRush) == "function" then
            local ok, inR = pcall(rushUI.InRush)
            if ok and inR == true then
                return "Boss Rush", bMap or titleCase(tostring(apl.cfg.bossRushTarget or "Active")), "Boss Rush", bWave
            end
        end

        local raidUI = getClientMod("RaidUI")
        if raidUI and type(raidUI.InRaid) == "function" then
            local ok, inRaid = pcall(raidUI.InRaid)
            if ok and inRaid == true then
                return "Raids", bMap or titleCase(tostring(apl.cfg.raidBoss or "Active")), "Raids", bWave
            end
        end

        local elemUI = getClientMod("ElemRushUI")
        if elemUI and type(elemUI.InFight) == "function" then
            local ok, inElem = pcall(elemUI.InFight)
            if ok and inElem == true then
                return "Elemental Rush", bMap or titleCase(tostring(apl.cfg.elementalBoss or "Active")), "Elemental Rush", bWave
            end
        end

        local dungUI = getClientMod("DungeonUI")
        if dungUI and type(dungUI.InFight) == "function" then
            local ok, inDung = pcall(dungUI.InFight)
            if ok and inDung == true then
                return "Dungeon", bMap or "Active", "Dungeon", bWave
            end
        end

        local arenaUI = getClientMod("ArenaUI")
        if arenaUI and type(arenaUI.InArena) == "function" then
            local ok, inArena = pcall(arenaUI.InArena)
            if ok and inArena == true then
                return "Arena", bMap or "Active", "Arena", bWave
            end
        end

        -- Direct top-center banner detection for World Boss, Guild Boss, DPS Dummy (works for manual OR auto)
        if bTitleUp:find("WORLD BOSS") and not bTitleUp:find(" IN ") then
            return "World Boss", bMap or "Active Fight", "World Boss", bWave
        elseif bTitleUp:find("GUILD BOSS") and not bTitleUp:find(" IN ") then
            return "Guild Boss", bMap or "Active Fight", "Guild Boss", bWave
        elseif bTitleUp:find("DPS DUMMY") or bTitleUp:find("DUMMY") then
            return "DPS Dummy", bMap or "Testing", "DPS Dummy", bWave
        end

        if apl.activeBattleOwner == "EVENT" and type(apl.activeModeLabel) == "string" then
            local low = string.lower(apl.activeModeLabel)
            if low:find("world boss") then
                return "World Boss", "Active Fight", "World Boss", bWave
            elseif low:find("guild boss") then
                return "Guild Boss", "Active Fight", "Guild Boss", bWave
            elseif low:find("dummy") then
                return "DPS Dummy", "Testing", "DPS Dummy", bWave
            end
        end

        local wave = d and tonumber(d.wave) or 0
        if wave > 0 then
            local wStr = "Wave " .. tostring(math.floor(wave))
            return "Infinite", wStr, wStr, nil
        end

        return "Idle / Lobby", "Standby", "Lobby", nil
    end

    local function getNet()
        if cachedNet ~= nil then
            return cachedNet or nil
        end
        local shared = ReplicatedStorage:FindFirstChild("Shared")
        local netMod = shared and shared:FindFirstChild("Net")
        if netMod then
            local ok, mod = pcall(require, netMod)
            if ok and type(mod) == "table" then
                cachedNet = mod
                return mod
            end
        end
        cachedNet = false
        return nil
    end

    local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
    local function getRemote(name, kind)
        local net = getNet()
        if net then
            if kind == "Func" and type(net.Func) == "function" then
                local ok, r = pcall(net.Func, name)
                if ok and r then return r end
            elseif kind == "Event" and type(net.Event) == "function" then
                local ok, r = pcall(net.Event, name)
                if ok and r then return r end
            end
        end
        remotesFolder = remotesFolder or ReplicatedStorage:FindFirstChild("Remotes")
        return remotesFolder and remotesFolder:FindFirstChild(name) or nil
    end

    local function safeFire(remoteName, ...)
        local rem = getRemote(remoteName, "Event")
        if rem and rem:IsA("RemoteEvent") then
            return pcall(rem.FireServer, rem, ...)
        end
        return false, "RemoteEvent not found: " .. tostring(remoteName)
    end

    local function safeInvoke(remoteName, ...)
        local rem = getRemote(remoteName, "Func")
        if rem and rem:IsA("RemoteFunction") then
            return pcall(rem.InvokeServer, rem, ...)
        end
        return false, "RemoteFunction not found: " .. tostring(remoteName)
    end

    local function effectiveGemReserve(extraReserve)
        local c = apl.cfg
        return math.max(
            tonumber(c.globalGemReserve) or 0,
            tonumber(c.keepGemsInReserve) or 0,
            tonumber(extraReserve) or 0
        )
    end

    -- =========================================================================
    -- Per-Category Run Tokens (Clean Cancellation & Zero Zombie Threads)
    -- =========================================================================
    local farmToken = 0
    local economyToken = 0
    local eventToken = 0
    local heroesToken = 0
    local guildToken = 0
    local auctionToken = 0
    local tradeToken = 0

    local function stopAllLoops()
        farmToken = farmToken + 1
        economyToken = economyToken + 1
        eventToken = eventToken + 1
        heroesToken = heroesToken + 1
        guildToken = guildToken + 1
        auctionToken = auctionToken + 1
        tradeToken = tradeToken + 1
        apl.activeBattleOwner = nil
        apl.activeModeLabel = "Standby"
    end

    -- =========================================================================
    -- 1. FARM Engine (Progression, Story, Battle, Planning)
    -- =========================================================================
    local function startFarmLoop()
        farmToken = farmToken + 1
        local token = farmToken
        STATE.spawn(function()
            while STATE.alive() and farmToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d then
                    -- Keep Auto Battle On (official Setting RemoteEvent)
                    if c.keepAutoBattleOn and d.auto == false and not isCoolingDown("auto_battle") then
                        setCooldown("auto_battle", 3)
                        safeFire("Setting", "auto", true)
                    end
                    -- Battle Speed (official Setting RemoteEvent, server-capped)
                    local wantSpeed = math.max(1, math.min(5, math.floor(tonumber(c.battleSpeed) or 2)))
                    if (c.keepAutoBattleOn or c.autoStory or c.adaptiveProgression)
                        and tonumber(d.speed) and d.speed ~= wantSpeed
                        and not isCoolingDown("battle_speed")
                    then
                        setCooldown("battle_speed", 6)
                        safeFire("Setting", "speed", wantSpeed)
                    end
                    -- Auto Gear Abilities (throttled to respect 25s AbilityCd)
                    if c.autoGearAbilities and not isCoolingDown("gear_ability") then
                        setCooldown("gear_ability", 8)
                        safeFire("GearAbility")
                    end
                    -- Auto Revive / Retry Defeat (official Revive:InvokeServer("token" | "again"))
                    if (c.useOwnedReviveTokens or c.retryDefeat) and not isCoolingDown("revive_check") then
                        local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
                        local rb = pg and pg:FindFirstChild("RollBrawl")
                        local revPrompt = rb and (rb:FindFirstChild("Revive", true) or rb:FindFirstChild("Defeat", true))
                        local revVisible = revPrompt and revPrompt:IsA("GuiObject") and revPrompt.Visible
                        if revVisible then
                            local revTokens = tonumber(d.reviveTokens) or 0
                            local keepRev = math.max(0, math.floor(tonumber(c.keepReviveTokens) or 0))
                            if c.useOwnedReviveTokens and revTokens > keepRev then
                                setCooldown("revive_check", 6)
                                safeInvoke("Revive", "token")
                            elseif c.retryDefeat then
                                apl.lossStreak = apl.lossStreak + 1
                                local maxLosses = math.max(1, math.floor(tonumber(c.lossesBeforeRest) or 3))
                                if c.restAfterRepeatedLosses and apl.lossStreak >= maxLosses then
                                    apl.restUntil = os.clock() + math.max(10, tonumber(c.restDurationSec) or 45)
                                    apl.lossStreak = 0
                                    setCooldown("revive_check", 10)
                                    safeInvoke("Revive", "giveup")
                                else
                                    setCooldown("revive_check", 6)
                                    safeInvoke("Revive", "again")
                                end
                            end
                        end
                    end
                    -- Wave Reset Farm (respect wave threshold)
                    if c.waveResetFarm and tonumber(d.wave) and tonumber(d.wave) >= math.max(10, tonumber(c.resetAfterWave) or 50)
                        and apl.activeBattleOwner ~= "EVENT" and not isCoolingDown("wave_reset")
                    then
                        setCooldown("wave_reset", 15)
                        safeInvoke("Story", "leave")
                    end
                    -- Auto Story (official Story:InvokeServer("start", stageNum, diffId) + StoryUI.SetAuto)
                    -- Respects Story Power Gate, Fallback to Infinite Waves, World 2 stages, active Boss/Event fights, and Mode Priority.
                    local resting = c.restAfterRepeatedLosses and os.clock() < apl.restUntil
                    local curLiveMode = detectPlayMode(d)
                    local inActiveBossEvent = (curLiveMode == "World Boss" or curLiveMode == "Boss Rush" or curLiveMode == "Raids" or curLiveMode == "Elemental Rush" or curLiveMode == "Guild Boss")
                    local eventPriorityBusy = inActiveBossEvent or ((c.modePriority == "Event First") and (apl.activeBattleOwner == "EVENT"))
                    if c.autoStory and not resting and not eventPriorityBusy and not isCoolingDown("auto_story") then
                        local storyMod = getShared("Story")
                        local storyUI = getStoryUI()
                        local diffMap = { normal = 1, hard = 2, nightmare = 3, abyss = 4 }
                        local diffId = diffMap[string.lower(tostring(c.storyDifficulty or "Normal"))] or 1
                        if storyMod and type(storyMod.DiffUnlocked) == "function" then
                            local okU, unlocked = pcall(storyMod.DiffUnlocked, d, diffId)
                            if okU and not unlocked then
                                diffId = 1
                            end
                        end

                        local inStory = storyUI and type(storyUI.InStory) == "function" and select(2, pcall(storyUI.InStory)) == true
                        local prog = nil
                        local targetStage = math.max(1, math.floor(tonumber(c.stageToReplay) or 1))
                        if not c.replaySameStage and storyMod and type(storyMod.Prog) == "function" and type(storyMod.Unlocked) == "function" then
                            local okP, p = pcall(storyMod.Prog, d, diffId)
                            if okP and type(p) == "table" then
                                prog = p
                                local w2Open = type(storyMod.World2Open) == "function" and select(2, pcall(storyMod.World2Open, d)) == true
                                local maxStage = (w2Open and tonumber(storyMod.Count)) or tonumber(storyMod.Count1) or 45
                                local found = nil
                                for i = 1, maxStage do
                                    if storyMod.Unlocked(prog, i) and (prog[i] or 0) == 0 then
                                        found = i
                                        break
                                    end
                                end
                                -- If all unlocked stages cleared, pick last unlocked stage or stage 1
                                if not found then
                                    for i = maxStage, 1, -1 do
                                        if storyMod.Unlocked(prog, i) then
                                            found = i
                                            break
                                        end
                                    end
                                end
                                targetStage = found or 1
                            end
                        end

                        -- Story Power Gate helper
                        local curPow = tonumber(LocalPlayer:GetAttribute("Power")) or 0
                        local minPct = math.max(10, math.min(300, tonumber(c.storyRecommendedPowerPct) or 95))
                        local function passesPowerGate(stageNum)
                            if not c.storyPowerGate then
                                return true
                            end
                            if storyMod and type(storyMod.RecPower) == "function" and curPow > 0 then
                                local okRec, recPow = pcall(storyMod.RecPower, stageNum, diffId)
                                if okRec and type(recPow) == "number" and recPow > 0 then
                                    return curPow >= (recPow * (minPct / 100))
                                end
                            end
                            return true
                        end

                        local powerGateBlocked = not passesPowerGate(targetStage)
                        local farmFallbackStage = nil
                        if powerGateBlocked and not c.replaySameStage and c.modePriority == "Story First" and prog and storyMod and type(storyMod.Unlocked) == "function" then
                            -- Smart Story First Farm: pick highest unlocked Story stage that passes Power Gate
                            -- so the player keeps farming XP Scrolls, Gems, Ore & Boss Gear in Story until ready for targetStage!
                            for s = targetStage - 1, 1, -1 do
                                if storyMod.Unlocked(prog, s) and passesPowerGate(s) then
                                    farmFallbackStage = s
                                    break
                                end
                            end
                        end

                        local effectiveStage = farmFallbackStage or targetStage
                        local effectiveAuto = (c.replaySameStage or farmFallbackStage ~= nil) and "repeat" or true
                        if d.storyAuto ~= effectiveAuto and storyUI and type(storyUI.SetAuto) == "function" then
                            pcall(storyUI.SetAuto, effectiveAuto)
                        end

                        if powerGateBlocked and not farmFallbackStage then
                            if inStory and c.fallbackInfiniteWaves then
                                setCooldown("auto_story", 10)
                                safeInvoke("Story", "leave")
                                apl.activeBattleOwner = nil
                                apl.activeModeLabel = "Infinite Waves (Power Gate)"
                            elseif not inStory then
                                apl.activeBattleOwner = nil
                                apl.activeModeLabel = c.fallbackInfiniteWaves
                                    and ("Infinite Waves (Power Gate S" .. tostring(targetStage) .. ")")
                                    or ("Story Standby (Power Gate S" .. tostring(targetStage) .. ")")
                                setCooldown("auto_story", 8)
                            end
                        elseif not inStory or (apl.lastStoryStage and apl.lastStoryStage ~= effectiveStage and not farmFallbackStage) then
                            apl.lastStoryStage = effectiveStage
                            apl.lastStoryDiffName = tostring(c.storyDifficulty or "Normal")
                            apl.activeBattleOwner = "STORY"
                            apl.activeModeLabel = farmFallbackStage
                                and ("Story Farm S" .. tostring(farmFallbackStage) .. " (Gate S" .. tostring(targetStage) .. ")")
                                or (c.replaySameStage and ("Story Replay S" .. tostring(effectiveStage)) or ("Auto Story S" .. tostring(effectiveStage)))
                            setCooldown("auto_story", 6)
                            local okS, resS = safeInvoke("Story", "start", effectiveStage, diffId)
                            if okS and type(resS) == "table" and resS.ok == false then
                                -- Server rejected start (e.g. locked or busy); backoff cleanly
                                setCooldown("auto_story", 10)
                                apl.activeBattleOwner = nil
                            end
                        else
                            apl.lastStoryStage = effectiveStage
                            apl.lastStoryDiffName = tostring(c.storyDifficulty or "Normal")
                            apl.activeBattleOwner = "STORY"
                            apl.activeModeLabel = farmFallbackStage
                                and ("In Story Farm S" .. tostring(farmFallbackStage) .. " (Gate S" .. tostring(targetStage) .. ")")
                                or (c.replaySameStage and ("In Story Replay S" .. tostring(effectiveStage)) or ("In Story S" .. tostring(effectiveStage)))
                        end
                    end
                end
                task.wait(2.0)
            end
            if apl.activeBattleOwner == "STORY" then
                apl.activeBattleOwner = nil
            end
        end)
    end

    -- =========================================================================
    -- 2. ECONOMY Engine (Summon, Rewards, Codes, Gear Crafting)
    -- =========================================================================
    local function resolveSummonArgs(c, isFree)
        local bannerUI = getClientMod("BannerUI")
        local featuredNow = nil
        if bannerUI and type(bannerUI.FeaturedNow) == "function" then
            local okF, f = pcall(bannerUI.FeaturedNow)
            if okF and f ~= nil then featuredNow = f end
        end

        if isFree then
            return 10, nil, "free", featuredNow, nil
        end

        local amt = math.max(1, math.floor(tonumber(c.summonAmount) or 10))
        local bannerId = nil
        local wantBanner = string.lower(tostring(c.summonBanner or "Standard"))
        if wantBanner == "limited" or wantBanner == "featured" then
            local liveList = (bannerUI and type(bannerUI.Live) == "function" and select(2, pcall(bannerUI.Live))) or {}
            local pref = tostring(c.limitedBanner or "")
            if pref ~= "" and not string.lower(pref):find("auto") then
                for _, b in ipairs(liveList) do
                    if b.id == pref or string.lower(tostring(b.name or "")) == string.lower(pref) then
                        bannerId = b.id
                        break
                    end
                end
            end
            if not bannerId and type(liveList) == "table" and liveList[1] and liveList[1].id then
                bannerId = liveList[1].id
            end
        end

        local featuredArg = (bannerId == nil) and featuredNow or nil
        local tierId = nil
        local wantTier = string.lower(tostring(c.luckTier or "Game Selected"))
        if wantTier == "" or wantTier:find("game") then
            if bannerUI and type(bannerUI.TierId) == "function" then
                local okT, tid = pcall(bannerUI.TierId)
                if okT and tid ~= nil then tierId = tid end
            end
        elseif wantTier:find("diamond") or wantTier:find("ultra") or wantTier:find("secret") then
            tierId = "diamond"
        elseif wantTier:find("gold") or wantTier:find("super") or wantTier:find("mythic") then
            tierId = "gold"
        else
            tierId = "normal"
        end
        return amt, bannerId, nil, featuredArg, tierId
    end

    local function startEconomyLoop()
        economyToken = economyToken + 1
        local token = economyToken
        STATE.spawn(function()
            local stoppedForNewFighter = false
            while STATE.alive() and economyToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d then
                    local nowSec = getServerNow(d)
                    -- Auto Free Summon (official Roll:InvokeServer(10, nil, "free", featuredNow, nil))
                    if c.autoFreeSummon and tonumber(d.freeAt) and nowSec >= tonumber(d.freeAt) and not isCoolingDown("free_summon") then
                        setCooldown("free_summon", 6)
                        local a1, a2, a3, a4, a5 = resolveSummonArgs(c, true)
                        local okFree, resFree = safeInvoke("Roll", a1, a2, a3, a4, a5)
                        if okFree and type(resFree) == "table" and resFree.ok then
                            apl.sessionSummons = apl.sessionSummons + 10
                        end
                        task.wait(0.8)
                    end
                    -- Auto Summon With Gems (official Roll:InvokeServer(amt, bannerId, nil, featuredNow, tierId))
                    if c.autoSummonWithGems and not stoppedForNewFighter and not isCoolingDown("gem_summon") then
                        local gems = tonumber(d.gems) or 0
                        local reserve = effectiveGemReserve(0)
                        local limit = math.max(0, math.floor(tonumber(c.sessionSummonLimit) or 0))
                        local amt, bannerId, modeArg, featuredArg, tierId = resolveSummonArgs(c, false)
                        local underLimit = (limit == 0) or (apl.sessionSummons < limit)
                        local defs = getShared("Defs")
                        local tierObj = (defs and type(defs.Tier) == "function" and tierId) and select(2, pcall(defs.Tier, tierId)) or nil
                        local minGemCost = amt * ((defs and tonumber(defs.RollCost)) or 100)
                        if defs and type(defs.SummonCost) == "function" then
                            local okC, exactCost = pcall(defs.SummonCost, d, amt, nil, tierObj)
                            if okC and type(exactCost) == "number" and exactCost > 0 then
                                minGemCost = exactCost
                            end
                        end
                        if underLimit and gems >= (reserve + minGemCost) then
                            local waitGap = (defs and type(defs.SummonWait) == "function" and select(2, pcall(defs.SummonWait, amt))) or 3
                            setCooldown("gem_summon", math.max(2.5, tonumber(waitGap) or 3))
                            local beforeOwned = countTable(d.owned)
                            local okR, resR = safeInvoke("Roll", amt, bannerId, modeArg, featuredArg, tierId)
                            if okR and type(resR) == "table" and resR.ok == true then
                                apl.sessionSummons = apl.sessionSummons + amt
                                task.wait(0.6)
                                local dAfter = getPlayerData()
                                if dAfter and countTable(dAfter.owned) > beforeOwned then
                                    apl.sessionNewFighters = apl.sessionNewFighters + (countTable(dAfter.owned) - beforeOwned)
                                    if c.stopGemSummonsOnNewFighter then
                                        stoppedForNewFighter = true
                                    end
                                end
                            else
                                setCooldown("gem_summon", 8)
                            end
                        end
                    end
    -- Verified official active Anime Pixel Legends codes (level-gated codes auto-unlock when player levels up)
    local BUILTIN_CODES = {
        "50KCCU",
        "100KCCU",
        "150KCCU",
        "200KCCU",
        "310KCCU",
    }

    local function redeemAvailableCodes(c, d, forceRetry)
        if forceRetry then
            table.clear(apl.codeReqLevel)
            for k, state in pairs(apl.redeemedCodes) do
                if state ~= "claimed" then
                    apl.redeemedCodes[k] = nil
                end
            end
        end
        local candidates = {}
        local seen = {}
        local function addCode(raw)
            if type(raw) ~= "string" then return end
            local up = string.upper((raw:gsub("^%s+", ""):gsub("%s+$", "")))
            if up ~= "" and #up <= 20 and not seen[up] then
                seen[up] = true
                table.insert(candidates, up)
            end
        end
        for _, bc in ipairs(BUILTIN_CODES) do
            addCode(bc)
        end
        if type(c.extraCodes) == "string" and c.extraCodes ~= "" then
            for code in c.extraCodes:gmatch("[^,%s;]+") do
                addCode(code)
            end
        end
        local curLv = (type(d) == "table" and tonumber(d.level)) or tonumber(LocalPlayer and LocalPlayer:GetAttribute("Level")) or 1
        for _, code in ipairs(candidates) do
            if not STATE.alive() then break end
            local state = apl.redeemedCodes[code]
            local reqLv = tonumber(apl.codeReqLevel[code]) or 0
            if not state and (reqLv == 0 or curLv >= reqLv) then
                local okC, resC = safeInvoke("Code", code)
                if okC and type(resC) == "table" and resC.ok == true then
                    apl.redeemedCodes[code] = "claimed"
                    apl.codeReqLevel[code] = nil
                elseif okC and type(resC) == "table" and type(resC.msg) == "string" then
                    local low = string.lower(resC.msg)
                    local neededLv = tonumber(low:match("level%s+(%d+)"))
                    if neededLv and neededLv > curLv then
                        apl.codeReqLevel[code] = neededLv
                    else
                        -- Permanent per-session skip on already redeemed / invalid / expired
                        apl.redeemedCodes[code] = "permanent"
                    end
                else
                    apl.redeemedCodes[code] = "permanent"
                end
                task.wait(0.85)
            end
        end
    end

    -- Auto Claim Quests, Achievements, Daily, Bonus & Offline Rewards (throttled)
                    if c.autoClaimRewards and not isCoolingDown("claim_all") then
                        setCooldown("claim_all", 30)
                        safeInvoke("Claim", "all")
                        task.wait(0.25)
                        safeInvoke("Claim", "daily")
                        task.wait(0.25)
                        safeInvoke("Claim", "bonus")
                        task.wait(0.25)
                        safeInvoke("Claim", "offline")
                    end
                    -- Auto Claim Redeem Codes (built-in active codes + user Extra Codes, level-aware zero-spam deduplication)
                    if c.autoClaimCodes and not isCoolingDown("auto_codes") then
                        setCooldown("auto_codes", 20)
                        redeemAvailableCodes(c, d, false)
                    end
                    -- Auto Craft Selected Gear (check map fragments reserve, owned copies limit & bag capacity first)
                    if c.autoCraftSelectedGear and type(c.gearTypesToCraft) == "table" and #c.gearTypesToCraft > 0 and not isCoolingDown("craft_gear") then
                        local frags = sumTableValues(d.frags)
                        local keepFrags = math.max(0, math.floor(tonumber(c.keepMapFragmentsInReserve) or 0))
                        local bagCount = countTable(d.gear)
                        local maxCopies = math.max(1, math.floor(tonumber(c.ownedCopiesToKeepPerGearType) or 2))
                        if frags > keepFrags and bagCount < 95 then
                            local ownedByType = {}
                            if type(d.gear) == "table" then
                                for _, g in pairs(d.gear) do
                                    if type(g) == "table" and g.t then
                                        local tk = tostring(g.t)
                                        ownedByType[tk] = (ownedByType[tk] or 0) + 1
                                    end
                                end
                            end
                            local craftTarget = nil
                            for _, gt in ipairs(c.gearTypesToCraft) do
                                local key = tostring(gt or "")
                                if key ~= "" and (ownedByType[key] or 0) < maxCopies then
                                    craftTarget = key
                                    break
                                end
                            end
                            if craftTarget then
                                setCooldown("craft_gear", 12)
                                local okCr, resCr = safeInvoke("Gear", "craft", craftTarget)
                                if not (okCr and type(resCr) == "table" and resCr.ok) then
                                    setCooldown("craft_gear", 30)
                                end
                            else
                                setCooldown("craft_gear", 25)
                            end
                        end
                    end
                end
                task.wait(2.5)
            end
        end)
    end

    -- =========================================================================
    -- 3. EVENT Engine (Boss Rush, Raid, Elemental Rush, World/Guild Boss)
    -- =========================================================================
    local function startEventLoop()
        eventToken = eventToken + 1
        local token = eventToken
        STATE.spawn(function()
            while STATE.alive() and eventToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d and not isCoolingDown("event_tick") then
                    local nowSec = getServerNow(d)
                    local storyPriorityBusy = (c.modePriority == "Story First") and (apl.activeBattleOwner == "STORY") and (d.storyAuto == true or d.storyAuto == "repeat")
                    if not storyPriorityBusy then
                        setCooldown("event_tick", 10)
                        local rushMod = getShared("BossRush")
                        local rushLeft = (rushMod and type(rushMod.RestLeft) == "function" and select(2, pcall(rushMod.RestLeft, d.rushClearAt, nowSec))) or 0
                        if c.autoBossRush and rushLeft <= 0 then
                            local okR, resR = safeInvoke("Rush", "start", tostring(c.bossRushTarget or "bijuu"))
                            if okR and type(resR) == "table" and resR.ok == true then
                                apl.activeBattleOwner = "EVENT"
                                apl.activeModeLabel = "Boss Rush (" .. tostring(c.bossRushTarget or "bijuu") .. ")"
                            end
                        elseif c.autoWorldBoss and type(d.wb) == "table" then
                            local wbMod = getShared("WorldBoss")
                            local wbIsUp = (not wbMod) or (type(wbMod.Up) ~= "function") or (select(2, pcall(wbMod.Up, nowSec)) == true)
                            local curModeNow = detectPlayMode(d)
                            if wbIsUp and curModeNow ~= "World Boss" then
                                local okW, resW = safeInvoke("WorldBoss", "fight")
                                if okW and type(resW) == "table" and resW.ok == true then
                                    apl.activeBattleOwner = "EVENT"
                                    apl.activeModeLabel = "World Boss"
                                elseif apl.activeBattleOwner == "EVENT" and apl.activeModeLabel == "World Boss" then
                                    apl.activeBattleOwner = nil
                                end
                            elseif not wbIsUp and apl.activeBattleOwner == "EVENT" and apl.activeModeLabel == "World Boss" then
                                apl.activeBattleOwner = nil
                            end
                        elseif c.autoGuildBoss and type(d.guild) == "string" and d.guild ~= "" and not isCoolingDown("guild_boss") then
                            local curModeNow = detectPlayMode(d)
                            if curModeNow ~= "Guild Boss" then
                                local gBoss = apl.lastGuildBossView
                                local canFight = true
                                if type(gBoss) == "table" then
                                    canFight = (gBoss.dead ~= true) and ((tonumber(gBoss.tries) or 0) > 0)
                                end
                                if canFight then
                                    setCooldown("guild_boss", 20)
                                    local okG, resG = safeInvoke("Guild", "bossstart")
                                    if okG and type(resG) == "table" and resG.ok == true then
                                        apl.activeBattleOwner = "EVENT"
                                        apl.activeModeLabel = "Guild Boss"
                                        apl.lastGuildBossView = nil
                                    elseif apl.activeBattleOwner == "EVENT" and apl.activeModeLabel == "Guild Boss" then
                                        apl.activeBattleOwner = nil
                                    end
                                else
                                    if apl.activeBattleOwner == "EVENT" and apl.activeModeLabel == "Guild Boss" then
                                        apl.activeBattleOwner = nil
                                    end
                                    setCooldown("guild_boss", 60)
                                end
                            end
                        elseif c.autoRaid then
                            local rDiff = tonumber(tostring(c.raidDifficulty or "1"):match("(%d+)")) or 1
                            local okC, resC = safeInvoke("Raid", "create", rDiff, tostring(c.raidBoss or "raid_gun"))
                            if okC and (type(resC) ~= "table" or resC.ok ~= false) then
                                task.wait(0.4)
                                local okS, resS = safeInvoke("Raid", "start")
                                if okS and type(resS) == "table" and resS.ok == true then
                                    apl.activeBattleOwner = "EVENT"
                                    apl.activeModeLabel = "Raid (" .. tostring(c.raidBoss or "raid_gun") .. ")"
                                end
                            end
                        elseif c.autoElementalRush then
                            local okE, resE = safeInvoke("Elem", "start", tostring(c.elementalBoss or "er_puck"))
                            if okE and type(resE) == "table" and resE.ok == true then
                                apl.activeBattleOwner = "EVENT"
                                apl.activeModeLabel = "Elemental Rush (" .. tostring(c.elementalBoss or "er_puck") .. ")"
                            end
                        elseif c.autoSecretBossOffers then
                            safeInvoke("Secret", "hold")
                        end
                    end
                end
                task.wait(3.0)
            end
            if apl.activeBattleOwner == "EVENT" then
                apl.activeBattleOwner = nil
            end
        end)
    end

    -- =========================================================================
    -- 4. HEROES Engine (Dupes, Scrolls, Awaken, Crests, Pets, Smart Team/Gear/Sell)
    -- =========================================================================
    local function listContainsIgnoreCase(list, value)
        if type(list) ~= "table" or not value then return false end
        local q = string.lower(tostring(value))
        for _, v in ipairs(list) do
            if string.lower(tostring(v)) == q then
                return true
            end
        end
        return false
    end

    local function getFighterScore(d, fid)
        local defs = getShared("Defs")
        if not defs then return 0 end
        local lv = 1
        if type(defs.LevelOf) == "function" then
            local okL, l = pcall(defs.LevelOf, d, fid)
            if okL and type(l) == "number" then lv = l end
        end
        local rarityScore = 1
        if type(defs.SortRarity) == "function" then
            local okR, r = pcall(defs.SortRarity, fid)
            if okR and type(r) == "number" then rarityScore = r end
        elseif type(defs.RarityOf) == "function" then
            local okR, r = pcall(defs.RarityOf, fid)
            if okR and type(r) == "table" then rarityScore = tonumber(r.order or r.rank or r.id) or 1 end
        end
        local evoBonus = (type(d.evo) == "table" and d.evo[fid] == true) and 1.45 or 1.0
        local dupesBonus = 1 + math.min(20, (type(d.owned) == "table" and tonumber(d.owned[fid]) or 0)) * 0.04
        -- Cubic rarity weighting guarantees higher tiers (Divine > Secret > Mythic > Legendary > Epic)
        -- always enter the best lineup even at Lv 1, while lv/evo/dupes rank fighters within the same tier.
        return (rarityScore * rarityScore * rarityScore * 300 + lv * 4.0) * evoBonus * dupesBonus
    end

    local function computeBestTeam(d)
        if type(d) ~= "table" or type(d.owned) ~= "table" then
            return {}, 0
        end
        local teamArr = type(d.team) == "table" and d.team or {}
        local scored = {}
        for fid in pairs(d.owned) do
            table.insert(scored, { id = fid, score = getFighterScore(d, fid) })
        end
        table.sort(scored, function(a, b) return a.score > b.score end)
        local maxSlots = math.max(4, #teamArr)
        local bestTeam = {}
        local bestScore = 0
        for i = 1, math.min(maxSlots, #scored) do
            table.insert(bestTeam, scored[i].id)
            bestScore = bestScore + scored[i].score
        end
        return bestTeam, bestScore
    end

    local function equipSmartTeamIfBetter(d, c, force)
        if type(d) ~= "table" or type(d.owned) ~= "table" then
            return false
        end
        local teamArr = type(d.team) == "table" and d.team or {}
        local bestTeam, bestScore = computeBestTeam(d)
        if #bestTeam == 0 then
            return false
        end
        local curScore = 0
        local curSet = {}
        for _, fid in ipairs(teamArr) do
            curSet[fid] = true
            curScore = curScore + getFighterScore(d, fid)
        end
        local differs = (#bestTeam ~= #teamArr)
        if not differs then
            for _, fid in ipairs(bestTeam) do
                if not curSet[fid] then
                    differs = true
                    break
                end
            end
        end
        local minGainPct = math.max(0, tonumber(c.minTeamPowerGainPct) or 1)
        local gainOk = force or (curScore <= 0) or ((bestScore - curScore) / curScore * 100 >= minGainPct)
        if differs and gainOk then
            safeFire("SetTeam", bestTeam)
            return true
        end
        return false
    end

    local function startHeroesLoop()
        heroesToken = heroesToken + 1
        local token = heroesToken
        STATE.spawn(function()
            while STATE.alive() and heroesToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d then
                    local defs = getShared("Defs")
                    local equipMod = getShared("Equip")
                    local petsMod = getShared("Pets")
                    local teamArr = type(d.team) == "table" and d.team or {}
                    local bestTeamArr = computeBestTeam(d)
                    -- Priority roster = bestTeam first (so brand-new Mythic/Secret units get trained, duped & awakened immediately), then current team
                    local priorityRoster = {}
                    local seenPri = {}
                    for _, fid in ipairs(bestTeamArr) do
                        if not seenPri[fid] then
                            seenPri[fid] = true
                            table.insert(priorityRoster, fid)
                        end
                    end
                    for _, fid in ipairs(teamArr) do
                        if not seenPri[fid] then
                            seenPri[fid] = true
                            table.insert(priorityRoster, fid)
                        end
                    end

                    -- 4A. Auto Spend Duplicates (official Level:InvokeServer("dupe", fighterId) — respects MaxGrade cap)
                    if c.autoSpendDuplicates and type(d.dupes) == "table" and not isCoolingDown("spend_dupes") then
                        local balanceMod = getShared("Balance")
                        local maxGrade = (balanceMod and tonumber(balanceMod.MaxGrade)) or 5
                        local keepDupes = math.max(0, math.floor(tonumber(c.keepDuplicatesPerFighter) or 0))
                        local candidates = c.spendDuplicatesOnTeamOnly and priorityRoster or nil
                        local targetFid = nil
                        local function isDupeEligible(fid)
                            local curGrade = (type(d.owned) == "table" and tonumber(d.owned[fid])) or 0
                            return (tonumber(d.dupes[fid]) or 0) > keepDupes and curGrade < maxGrade
                        end
                        if candidates then
                            for _, fid in ipairs(candidates) do
                                if isDupeEligible(fid) then
                                    targetFid = fid
                                    break
                                end
                            end
                        else
                            for fid, _ in pairs(d.dupes) do
                                if type(d.owned) == "table" and d.owned[fid] ~= nil and isDupeEligible(fid) then
                                    targetFid = fid
                                    break
                                end
                            end
                        end
                        if targetFid then
                            setCooldown("spend_dupes", 2.5)
                            local okD, resD = safeInvoke("Level", "dupe", targetFid)
                            if not (okD and type(resD) == "table" and resD.ok) then
                                setCooldown("spend_dupes", 10)
                            end
                        else
                            setCooldown("spend_dupes", 10)
                        end
                    end

                    -- 4B. Auto Use XP Scrolls + Best Potential Training (official Level:InvokeServer("scroll", fighterId, scrollId, qty))
                    if (c.autoUseXpScrolls or c.trainFutureUpgradeWithScrolls) and type(d.scrolls) == "table" and #priorityRoster > 0 and not isCoolingDown("use_scrolls") then
                        local keepScrolls = math.max(0, math.floor(tonumber(c.keepScrollsInReserve) or 0))
                        local targetLv = math.max(1, math.floor(tonumber(c.scrollTargetLevel) or 60))
                        local potTarget = math.max(targetLv, math.floor(tonumber(c.potentialTrainingTargetLevel) or 80))
                        local prefMap = { small = "s", medium = "m", large = "l" }
                        local prefId = prefMap[string.lower(tostring(c.scrollSize or "Small"))] or "s"
                        local scrollOrder = { prefId, "s", "m", "l" }
                        local chosenScrollId, availScrolls = nil, 0
                        for _, sid in ipairs(scrollOrder) do
                            local cnt = tonumber(d.scrolls[sid]) or 0
                            if cnt > keepScrolls then
                                chosenScrollId = sid
                                availScrolls = cnt - keepScrolls
                                break
                            end
                        end
                        if chosenScrollId and availScrolls > 0 then
                            local targetFid = nil
                            -- Feed highest-priority (Mythic/Secret/Divine in bestTeam) fighters FIRST!
                            for _, fid in ipairs(priorityRoster) do
                                local curLv, capLv = 1, 60
                                if defs and type(defs.LevelOf) == "function" then
                                    local okL, l, cap = pcall(defs.LevelOf, d, fid)
                                    if okL then
                                        curLv = tonumber(l) or 1
                                        capLv = tonumber(cap) or 60
                                    end
                                end
                                local desiredLv = c.trainFutureUpgradeWithScrolls and potTarget or targetLv
                                if curLv < math.min(capLv, desiredLv) then
                                    targetFid = fid
                                    break
                                end
                            end
                            if targetFid then
                                local useQty = availScrolls >= 10 and 10 or 1
                                setCooldown("use_scrolls", 2.0)
                                local okSc, resSc = safeInvoke("Level", "scroll", targetFid, chosenScrollId, useQty)
                                if not (okSc and type(resSc) == "table" and resSc.ok) then
                                    setCooldown("use_scrolls", 8)
                                end
                            end
                        end
                    end

                    -- 4C. Auto Craft Awakening Medals & Auto Awaken Team (official Evolve remote — verifies MedalCraftCost, owned medals, Ore/Gem reserves)
                    if (c.autoCraftAwakeningMedals or c.autoAwakenTeam) and #priorityRoster > 0 and not isCoolingDown("awaken_team") then
                        local didEvolveAction = false
                        local curOre = tonumber(d.ore) or 0
                        local keepOre = math.max(0, math.floor(tonumber(c.keepOreInReserve) or 0))
                        local curGems = tonumber(d.gems) or 0
                        local gemRes = effectiveGemReserve(c.keepGemsForAutoUpgrades)
                        for _, fid in ipairs(priorityRoster) do
                            if not (type(d.evo) == "table" and d.evo[fid] == true) then
                                if c.autoAwakenTeam and defs and type(defs.CanAwaken) == "function" then
                                    local okC, canAw = pcall(defs.CanAwaken, d, fid)
                                    local awGemCost = 0
                                    if type(defs.AwakenReq) == "function" then
                                        local okReq, reqTab = pcall(defs.AwakenReq, fid)
                                        if okReq and type(reqTab) == "table" then
                                            awGemCost = tonumber(reqTab.gems) or 0
                                        end
                                    end
                                    if okC and canAw and curGems >= (gemRes + awGemCost) then
                                        setCooldown("awaken_team", 5)
                                        safeInvoke("Evolve", fid)
                                        didEvolveAction = true
                                        break
                                    end
                                end
                                if c.autoCraftAwakeningMedals and defs and type(defs.MedalCraftCost) == "function" then
                                    local hasMedal = type(d.medals) == "table" and (tonumber(d.medals[fid]) or 0) > 0
                                    if not hasMedal then
                                        local okMC, craftOreCost = pcall(defs.MedalCraftCost, fid)
                                        if okMC and type(craftOreCost) == "number" and craftOreCost > 0 and curOre >= (keepOre + craftOreCost) then
                                            setCooldown("awaken_team", 10)
                                            local okCraft, resCraft = safeInvoke("Evolve", fid, "craftmedal")
                                            if not (okCraft and type(resCraft) == "table" and resCraft.ok) then
                                                setCooldown("awaken_team", 20)
                                            end
                                            didEvolveAction = true
                                            break
                                        end
                                    end
                                end
                            end
                        end
                        if not didEvolveAction then
                            setCooldown("awaken_team", 15)
                        end
                    end

                    -- 4D. Auto Equip Smart Team (official SetTeam:FireServer(teamArray))
                    -- Runs safely in Story & Infinite Waves; only pauses during timed Boss/Event fights.
                    if c.autoEquipSmartTeam and type(d.owned) == "table" and not isCoolingDown("smart_team") then
                        local curModeNow = detectPlayMode(d)
                        local inTimedEvent = (curModeNow == "World Boss" or curModeNow == "Boss Rush" or curModeNow == "Raids" or curModeNow == "Elemental Rush" or curModeNow == "Guild Boss" or curModeNow == "Dungeon" or curModeNow == "Arena")
                        if not inTimedEvent or #teamArr < 4 then
                            local swapped = equipSmartTeamIfBetter(d, c, false)
                            setCooldown("smart_team", swapped and 25 or 15)
                        end
                    end

                    -- 4E. Auto Equip Best Gear (transfers strong gear off benched fighters -> equips highest-power gear on active team)
                    if c.autoEquipBestGear and equipMod and type(d.gear) == "table" and #teamArr > 0 and not isCoolingDown("best_gear") then
                        setCooldown("best_gear", 10)
                        local equipMap = type(d.equip) == "table" and d.equip or {}
                        local teamSet = {}
                        for _, fid in ipairs(teamArr) do teamSet[fid] = true end

                        -- First unequip any gear left on benched fighters so newly swapped Mythics/Secrets inherit the strongest upgraded gear!
                        local unequippedBench = false
                        for wearerFid, slots in pairs(equipMap) do
                            if not teamSet[wearerFid] and type(slots) == "table" then
                                for slotIdx, gid in pairs(slots) do
                                    if type(gid) == "string" and gid ~= "" then
                                        safeInvoke("Gear", "unequip", wearerFid, slotIdx)
                                        unequippedBench = true
                                        break
                                    end
                                end
                                if unequippedBench then break end
                            end
                        end

                        if not unequippedBench then
                            local wornSet = {}
                            for _, slots in pairs(equipMap) do
                                if type(slots) == "table" then
                                    for _, gid in pairs(slots) do
                                        if type(gid) == "string" then wornSet[gid] = true end
                                    end
                                end
                            end
                            local freeGear = {}
                            for gid, g in pairs(d.gear) do
                                if not wornSet[gid] and type(g) == "table" then
                                    local okP, pw = pcall(equipMod.Power, g)
                                    table.insert(freeGear, { id = gid, power = (okP and tonumber(pw)) or 0 })
                                end
                            end
                            table.sort(freeGear, function(a, b) return a.power > b.power end)
                            if #freeGear > 0 then
                                local bestFree = freeGear[1]
                                local targetFid, targetSlot, weakestPow = nil, nil, bestFree.power
                                for _, fid in ipairs(teamArr) do
                                    local slots = type(equipMap[fid]) == "table" and equipMap[fid] or {}
                                    for slotIdx = 1, 2 do
                                        local curGid = slots[slotIdx]
                                        local curPow = -1
                                        if curGid and curGid ~= "" and d.gear[curGid] then
                                            local okCP, cp = pcall(equipMod.Power, d.gear[curGid])
                                            curPow = (okCP and tonumber(cp)) or 0
                                        end
                                        if curPow < weakestPow then
                                            weakestPow = curPow
                                            targetFid = fid
                                            targetSlot = slotIdx
                                        end
                                    end
                                end
                                if targetFid and targetSlot then
                                    safeInvoke("Gear", "equip", targetFid, targetSlot, bestFree.id)
                                end
                            end
                        end
                    end

                    -- 4F. Auto Upgrade Equipped Gear (official Gear:InvokeServer("upgrade", gearId) — enforces Meta.UpgradeCost + Gem Reserve)
                    if c.autoUpgradeEquippedGear and type(d.equip) == "table" and type(d.gear) == "table" and not isCoolingDown("upgrade_gear") then
                        local gems = tonumber(d.gems) or 0
                        local reserve = effectiveGemReserve(c.keepGemsForAutoUpgrades)
                        local spendable = gems - reserve
                        local targetLv = math.max(1, math.min(20, math.floor(tonumber(c.gearUpgradeTarget) or 8)))
                        if spendable > 0 then
                            local metaMod = getShared("Meta")
                            local candidates = {}
                            for _, fid in ipairs(teamArr) do
                                local slots = type(d.equip[fid]) == "table" and d.equip[fid] or {}
                                for _, gid in pairs(slots) do
                                    local g = d.gear[gid]
                                    if type(g) == "table" and (tonumber(g.l) or 0) < targetLv then
                                        local cost = 1
                                        if metaMod and type(metaMod.UpgradeCost) == "function" then
                                            local okCost, uc = pcall(metaMod.UpgradeCost, g)
                                            if okCost and type(uc) == "number" then
                                                cost = uc
                                            end
                                        end
                                        if cost > 0 and spendable >= cost then
                                            table.insert(candidates, { id = gid, rarity = tonumber(g.r) or 1, cost = cost })
                                        end
                                    end
                                end
                            end
                            table.sort(candidates, function(a, b)
                                if a.rarity ~= b.rarity then return a.rarity > b.rarity end
                                return a.cost < b.cost
                            end)
                            if candidates[1] then
                                setCooldown("upgrade_gear", 3)
                                local okU, resU = safeInvoke("Gear", "upgrade", candidates[1].id)
                                if not (okU and type(resU) == "table" and resU.ok) then
                                    setCooldown("upgrade_gear", 15)
                                end
                            else
                                setCooldown("upgrade_gear", 12)
                            end
                        else
                            setCooldown("upgrade_gear", 12)
                        end
                    end

                    -- 4G. Auto Sell / Salvage Unwanted Gear (official Gear:InvokeServer("salvagemany", idList))
                    if (c.autoSellGear or c.autoSalvageExtraGear) and equipMod and type(d.gear) == "table" and not isCoolingDown("sell_gear") then
                        local equipMap = type(d.equip) == "table" and d.equip or {}
                        local wornSet = {}
                        for _, slots in pairs(equipMap) do
                            if type(slots) == "table" then
                                for _, gid in pairs(slots) do
                                    if type(gid) == "string" then wornSet[gid] = true end
                                end
                            end
                        end
                        local rarityNames = {
                            [1] = "Common", [2] = "Rare", [3] = "Epic",
                            [4] = "Legendary", [5] = "Mythic", [6] = "Secret",
                            [7] = "Divine", [8] = "Limited",
                        }
                        local totalBagGear = 0
                        local byType = {}
                        for gid, g in pairs(d.gear) do
                            if type(g) == "table" then
                                totalBagGear = totalBagGear + 1
                                local tKey = tostring(g.t or "unknown")
                                byType[tKey] = byType[tKey] or {}
                                local okP, pw = pcall(equipMod.Power, g)
                                table.insert(byType[tKey], { id = gid, g = g, power = (okP and tonumber(pw)) or 0 })
                            end
                        end
                        -- Keep ONLY 1 best copy per gear type when keepBestCopyPerGearType is ON (never multiply by Crafting's ownedCopiesToKeepPerGearType)
                        local protectedIds = {}
                        if c.keepBestCopyPerGearType then
                            for _, list in pairs(byType) do
                                table.sort(list, function(a, b) return a.power > b.power end)
                                if list[1] then
                                    protectedIds[list[1].id] = true
                                end
                            end
                        end
                        -- Overflow safety valve: if bag >= 85/100, allow clearing unworn/unlocked/un-upgraded Common (r==1) pieces even if only 1 copy exists
                        local bagCrowded = totalBagGear >= 85
                        local sellList = {}
                        for gid, g in pairs(d.gear) do
                            if type(g) == "table" and not wornSet[gid] and not g.lk then
                                local rNum = tonumber(g.r) or 1
                                local isProtected = protectedIds[gid] and not (bagCrowded and rNum == 1)
                                local isUpgraded = (tonumber(g.l) or 0) > 0
                                if not isProtected and not (c.keepUpgradedGear and isUpgraded) then
                                    local rName = rarityNames[rNum] or "Common"
                                    local okGr, gr = pcall(equipMod.Grade, g)
                                    local grId = (okGr and type(gr) == "table" and gr.id) or "D"
                                    local hasRarityFilter = c.autoSellGear and type(c.gearRaritiesToSell) == "table" and #c.gearRaritiesToSell > 0
                                    local hasGradeFilter = c.autoSellGear and type(c.gearGradesToSell) == "table" and #c.gearGradesToSell > 0
                                    local matchSellRarity = hasRarityFilter and listContainsIgnoreCase(c.gearRaritiesToSell, rName)
                                    local matchSellGrade = hasGradeFilter and listContainsIgnoreCase(c.gearGradesToSell, grId)
                                    local matchSalvageRarity = c.autoSalvageExtraGear and listContainsIgnoreCase(c.gearSalvageRarities, rName)

                                    local shouldSell = false
                                    if matchSalvageRarity then
                                        shouldSell = true
                                    elseif c.autoSellGear then
                                        if hasRarityFilter and hasGradeFilter then
                                            -- If bag is crowded and item is Common (r==1) in selected rarities, clear regardless of grade; otherwise match rarity & grade
                                            shouldSell = (matchSellRarity and matchSellGrade) or (bagCrowded and rNum == 1 and matchSellRarity)
                                        elseif hasRarityFilter then
                                            shouldSell = matchSellRarity
                                        elseif hasGradeFilter then
                                            shouldSell = matchSellGrade
                                        end
                                    end
                                    if shouldSell then
                                        table.insert(sellList, gid)
                                        if #sellList >= 40 then break end
                                    end
                                end
                            end
                        end
                        if #sellList > 0 then
                            setCooldown("sell_gear", 10)
                            safeInvoke("Gear", "salvagemany", sellList)
                        else
                            setCooldown("sell_gear", 20)
                        end
                    end

                    -- 4H. Auto Hatch Pet & Beast Eggs (official Pet:InvokeServer("hatch"|"beast", count))
                    if c.autoHatchPetEggs and not isCoolingDown("hatch_pet") then
                        local petEggs = tonumber(d.petEggs) or 0
                        local beastEggs = tonumber(d.beastEggs) or 0
                        if petEggs > 0 then
                            setCooldown("hatch_pet", 3)
                            safeInvoke("Pet", "hatch", math.min(10, petEggs))
                        elseif beastEggs > 0 then
                            setCooldown("hatch_pet", 3)
                            safeInvoke("Pet", "beast", math.min(10, beastEggs))
                        end
                    end

                    -- 4I. Auto Equip Best Pet (official Pet:InvokeServer("equip", petId))
                    if c.autoEquipBestPet and type(d.petBag) == "table" and next(d.petBag) ~= nil and not isCoolingDown("best_pet") then
                        setCooldown("best_pet", 20)
                        local bestId, bestScore = nil, -1
                        for pid, p in pairs(d.petBag) do
                            if type(p) == "table" then
                                local q = (petsMod and type(petsMod.Quality) == "function" and select(2, pcall(petsMod.Quality, p))) or 0
                                local sc = (tonumber(p.r) or 1) * 1000 + (tonumber(p.st) or 0) * 100 + (tonumber(q) or 0) * 50 + (p.sh and 250 or 0)
                                if sc > bestScore then
                                    bestScore = sc
                                    bestId = pid
                                end
                            end
                        end
                        if bestId and bestId ~= d.petId then
                            safeInvoke("Pet", "equip", bestId)
                        end
                    end

                    -- 4J. Auto Sell Low Rarity Pets (official Pet:InvokeServer("sellmany", petIds))
                    if c.autoSellLowRarityPets and type(d.petBag) == "table" and type(c.petSaleRarities) == "table" and #c.petSaleRarities > 0 and not isCoolingDown("sell_pets") then
                        setCooldown("sell_pets", 20)
                        local rMap = { [1] = "Common", [2] = "Rare", [3] = "Epic", [4] = "Legendary", [5] = "Mythic", [6] = "Secret" }
                        local toSell = {}
                        for pid, p in pairs(d.petBag) do
                            if type(p) == "table" and pid ~= d.petId and not p.lk and not p.sh then
                                local rName = rMap[tonumber(p.r) or 1] or "Common"
                                if listContainsIgnoreCase(c.petSaleRarities, rName) then
                                    table.insert(toSell, pid)
                                    if #toSell >= 20 then break end
                                end
                            end
                        end
                        if #toSell > 0 then
                            safeInvoke("Pet", "sellmany", toSell)
                        end
                    end

                    -- 4J-B. Auto Fuse Low Rarity Pets (official Pet:InvokeServer("fuse", targetPetId, fodderPetId))
                    if c.autoFuseLowRarityPets and petsMod and type(d.petBag) == "table" and not isCoolingDown("fuse_pets") then
                        local rMap = { [1] = "Common", [2] = "Rare", [3] = "Epic", [4] = "Legendary", [5] = "Mythic", [6] = "Secret" }
                        local maxStars = tonumber(petsMod.MaxStars) or 5
                        local fused = false
                        local targetIds = {}
                        if type(d.petId) == "string" and d.petBag[d.petId] then
                            table.insert(targetIds, d.petId)
                        end
                        for pid, p in pairs(d.petBag) do
                            if pid ~= d.petId and type(p) == "table" and (tonumber(p.st) or 0) < maxStars then
                                table.insert(targetIds, pid)
                            end
                        end
                        for _, tid in ipairs(targetIds) do
                            local tp = d.petBag[tid]
                            if type(tp) == "table" and (tonumber(tp.st) or 0) < maxStars then
                                local okF, fodder = pcall(petsMod.Fodder, d, tid)
                                if okF and type(fodder) == "table" then
                                    for _, fidPet in ipairs(fodder) do
                                        local fId = type(fidPet) == "table" and fidPet.id or fidPet
                                        local fp = type(fId) == "string" and d.petBag[fId] or nil
                                        if fp and fId ~= tid and fId ~= d.petId and not fp.lk and not fp.sh then
                                            local rName = rMap[tonumber(fp.r) or 1] or "Common"
                                            local hasFilter = type(c.petFuseFodderRarities) == "table" and #c.petFuseFodderRarities > 0
                                            if (not hasFilter) or listContainsIgnoreCase(c.petFuseFodderRarities, rName) then
                                                setCooldown("fuse_pets", 4)
                                                safeInvoke("Pet", "fuse", tid, fId)
                                                fused = true
                                                break
                                            end
                                        end
                                    end
                                end
                            end
                            if fused then break end
                        end
                        if not fused then
                            setCooldown("fuse_pets", 20)
                        end
                    end

                    -- 4K. Auto Roll Crests (official Crest:InvokeServer("roll", fighterId) + immediate "replace" / "keep")
                    -- Verified via CrestsUI:
                    --   - Crests.Rarities has 5 tiers: 1 Common, 2 Epic, 3 Legendary, 4 Mythic, 5 Secret.
                    --   - Crest:InvokeServer("roll", fid) returns { ok = true, res = { key, crest, pending, old, skipped, same } } (payload is in .res!).
                    --   - Resolving .res.pending IMMEDIATELY with "replace"/"keep" clears d.crestPending before CrestsUI.WatchPending's 2s timer pops HUD.CrestRoll.
                    if c.autoRollCrests and not isCoolingDown("roll_crest") then
                        local tokens = tonumber(d.crestTokens) or 0
                        local keep = math.max(0, math.floor(tonumber(c.keepCrestTokensInReserve) or 0))
                        local targetR = math.max(1, math.min(5, math.floor(tonumber(c.crestKeepRarity) or 4)))
                        local crestsMap = type(d.crests) == "table" and d.crests or {}
                        local crestsMod = getShared("Crests")
                        local rollCost = (crestsMod and tonumber(crestsMod.RollCost)) or 1
                        local function resolveCrestRarity(entry)
                            if type(entry) == "string" and entry ~= "" then
                                if crestsMod and type(crestsMod.Defs) == "table" and type(crestsMod.Defs[entry]) == "table" then
                                    return tonumber(crestsMod.Defs[entry].r or crestsMod.Defs[entry].rarity) or 0
                                end
                                if crestsMod and type(crestsMod.Def) == "function" then
                                    local okD, def = pcall(crestsMod.Def, entry)
                                    if okD and type(def) == "table" then
                                        return tonumber(def.r or def.rarity) or 0
                                    end
                                end
                                return 0
                            elseif type(entry) == "table" then
                                local r = tonumber(entry.r or entry.rarity) or 0
                                if r == 0 and type(entry.id) == "string" then
                                    return resolveCrestRarity(entry.id)
                                end
                                return r
                            end
                            return 0
                        end
                        local function dismissCrestOverlay()
                            pcall(function()
                                local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
                                local rb = pg and pg:FindFirstChild("RollBrawl")
                                local hud = rb and rb:FindFirstChild("HUD")
                                if hud then
                                    local ov = hud:FindFirstChild("CrestRoll")
                                    if ov then
                                        ov:Destroy()
                                    end
                                end
                            end)
                        end
                        -- Step 1: Resolve any existing d.crestPending ({ k = fighterId, c = newCrestId }) immediately (even at 0 tokens)
                        if type(d.crestPending) == "table" and d.crestPending.k and d.crestPending.c then
                            local pFid = d.crestPending.k
                            local pCrest = d.crestPending.c
                            local oldR = resolveCrestRarity(crestsMap[pFid])
                            local newR = resolveCrestRarity(pCrest)
                            local action = (newR > oldR) and "replace" or "keep"
                            setCooldown("roll_crest", 2.0)
                            local okRes, resRes = safeInvoke("Crest", action)
                            if okRes and type(resRes) == "table" and resRes.ok then
                                d.crestPending = nil
                                if action == "replace" then
                                    crestsMap[pFid] = pCrest
                                end
                                dismissCrestOverlay()
                            else
                                setCooldown("roll_crest", 6)
                            end
                        elseif tokens >= (keep + rollCost) and #priorityRoster > 0 then
                            local targetFighter, targetCurR = nil, 0
                            for _, fid in ipairs(priorityRoster) do
                                local curR = resolveCrestRarity(crestsMap[fid])
                                if curR < targetR then
                                    targetFighter = fid
                                    targetCurR = curR
                                    break
                                end
                            end
                            if targetFighter then
                                setCooldown("roll_crest", 2.5)
                                local okRoll, resRoll = safeInvoke("Crest", "roll", targetFighter)
                                if okRoll and type(resRoll) == "table" and resRoll.ok then
                                    local rollRes = type(resRoll.res) == "table" and resRoll.res or resRoll
                                    local rolledCrest = rollRes.crest
                                    local rolledRarity = tonumber(rollRes.rarity) or resolveCrestRarity(rolledCrest)
                                    if rollRes.pending or type(d.crestPending) == "table" then
                                        local action = (rolledRarity > targetCurR) and "replace" or "keep"
                                        local okPick, resPick = safeInvoke("Crest", action)
                                        if okPick and type(resPick) == "table" and resPick.ok then
                                            d.crestPending = nil
                                            if action == "replace" and type(rolledCrest) == "string" then
                                                crestsMap[targetFighter] = rolledCrest
                                            end
                                            dismissCrestOverlay()
                                        end
                                    elseif type(rolledCrest) == "string" and not rollRes.skipped and not rollRes.same then
                                        crestsMap[targetFighter] = rolledCrest
                                    end
                                else
                                    setCooldown("roll_crest", 10)
                                end
                            else
                                setCooldown("roll_crest", 15)
                            end
                        else
                            dismissCrestOverlay()
                            setCooldown("roll_crest", 12)
                        end
                    end

                    -- 4L. Auto Reforge Equipped Gear (official Gear:InvokeServer("reforge", gearId) + compare Quality -> "take" vs "keep")
                    -- Always resolves any leftover d.smithPending FIRST so Blacksmith never gets stuck.
                    if c.autoReforgeEquippedGear and equipMod and type(d.equip) == "table" and type(d.gear) == "table" and not isCoolingDown("reforge_gear") then
                        if type(d.smithPending) == "table" and d.smithPending.id and d.smithPending.s then
                            local pGear = d.gear[d.smithPending.id]
                            local shouldTake = false
                            if type(pGear) == "table" and type(equipMod.Quality) == "function" then
                                local okOQ, oldQ = pcall(equipMod.Quality, pGear)
                                local cand = { t = pGear.t, r = pGear.r, l = pGear.l, s = d.smithPending.s }
                                local okNQ, newQ = pcall(equipMod.Quality, cand)
                                if okOQ and okNQ and type(newQ) == "number" and newQ > (tonumber(oldQ) or 0) + 1e-6 then
                                    shouldTake = true
                                end
                            end
                            setCooldown("reforge_gear", 3)
                            local okSp, resSp = safeInvoke("Gear", shouldTake and "take" or "keep")
                            if okSp and type(resSp) == "table" and resSp.ok then
                                d.smithPending = nil
                            else
                                setCooldown("reforge_gear", 10)
                            end
                        else
                            local ore = tonumber(d.ore) or 0
                            local keepOre = math.max(0, math.floor(tonumber(c.keepOreInReserve) or 0))
                            local metaMod = getShared("Meta")
                            if ore > keepOre then
                                local gradeOrder = { D = 1, C = 2, B = 3, A = 4, S = 5, X = 6 }
                                local wantRank = gradeOrder[string.upper(tostring(c.reforgeTargetTier or "A"))] or 4
                                local targetGid, targetGear, reforgeOreCost = nil, nil, 1
                                for _, fid in ipairs(teamArr) do
                                    local slots = type(d.equip[fid]) == "table" and d.equip[fid] or {}
                                    for _, gid in pairs(slots) do
                                        local g = d.gear[gid]
                                        if type(g) == "table" then
                                            local okGr, gr = pcall(equipMod.Grade, g)
                                            local grRank = gradeOrder[(okGr and type(gr) == "table" and gr.id) or "D"] or 1
                                            if grRank < wantRank then
                                                local rCost = 1
                                                if metaMod and type(metaMod.ReforgeCostOf) == "function" then
                                                    local okRC, rcTab = pcall(metaMod.ReforgeCostOf, g)
                                                    if okRC and type(rcTab) == "table" and tonumber(rcTab.ore) then
                                                        rCost = tonumber(rcTab.ore)
                                                    end
                                                end
                                                if ore >= (keepOre + rCost) then
                                                    targetGid = gid
                                                    targetGear = g
                                                    reforgeOreCost = rCost
                                                    break
                                                end
                                            end
                                        end
                                    end
                                    if targetGid then break end
                                end
                                if targetGid and targetGear then
                                    setCooldown("reforge_gear", 6)
                                    local oldQ = (type(equipMod.Quality) == "function" and select(2, pcall(equipMod.Quality, targetGear))) or 0
                                    local okRf, resRf = safeInvoke("Gear", "reforge", targetGid)
                                    if okRf and type(resRf) == "table" and resRf.ok then
                                        local dNow = getPlayerData()
                                        local pending = (dNow and type(dNow.smithPending) == "table" and dNow.smithPending)
                                            or (type(resRf.pending) == "table" and resRf.pending)
                                            or (type(resRf.extra) == "table" and resRf.extra.s and resRf.extra)
                                            or nil
                                        local shouldTake = false
                                        if pending and pending.s and type(equipMod.Quality) == "function" then
                                            local cand = { t = targetGear.t, r = targetGear.r, l = targetGear.l, s = pending.s }
                                            local okNQ, newQ = pcall(equipMod.Quality, cand)
                                            if okNQ and type(newQ) == "number" and newQ > (tonumber(oldQ) or 0) + 1e-6 then
                                                shouldTake = true
                                            end
                                        end
                                        local okFin, resFin = safeInvoke("Gear", shouldTake and "take" or "keep")
                                        if okFin and type(resFin) == "table" and resFin.ok and dNow then
                                            dNow.smithPending = nil
                                        end
                                    else
                                        setCooldown("reforge_gear", 15)
                                    end
                                else
                                    setCooldown("reforge_gear", 15)
                                end
                            else
                                setCooldown("reforge_gear", 15)
                            end
                        end
                    end
                end
                task.wait(3.0)
            end
        end)
    end

    -- =========================================================================
    -- 5. GUILD Engine (Auto Tutorial, Check-In, Donation, Tavern, Bags, Cooking)
    -- =========================================================================
    local function runAutoTutorial(d)
        if type(d) ~= "table" then return end
        local tutVal = tonumber(d.tut) or 0
        local tutUI = getClientMod("TutorialUI")
        local tutActive = (tutUI and type(tutUI.Active) == "function" and select(2, pcall(tutUI.Active)) == true) or false

        if tutVal < 2 then
            if isCoolingDown("finish_tutorial") then return end
            setCooldown("finish_tutorial", 6)

            if tutVal < 1 then
                local okP, resP = safeInvoke("Tutorial", "pull")
                if okP and type(resP) == "table" and resP.ok then
                    d.tut = 1
                    tutVal = 1
                    if cachedClientUI and type(cachedClientUI.RebuildCards) == "function" then
                        pcall(cachedClientUI.RebuildCards)
                    end
                    task.wait(0.35)
                end
            end

            if tutVal < 2 then
                local okD, resD = safeInvoke("Tutorial", "done")
                if okD and type(resD) == "table" and resD.ok then
                    d.tut = 2
                    tutVal = 2
                    if tutUI and type(tutUI.OnData) == "function" then
                        local curStep = (type(tutUI.Step) == "function" and select(2, pcall(tutUI.Step))) or nil
                        if curStep ~= "done" then
                            pcall(tutUI.OnData, { tut = 2 })
                        end
                    end
                    apl.pendingDismissTutorial = true
                else
                    setCooldown("finish_tutorial", 12)
                end
            end
        elseif tutActive then
            if tutUI and type(tutUI.OnData) == "function" then
                local curStep = (type(tutUI.Step) == "function" and select(2, pcall(tutUI.Step))) or nil
                if curStep ~= "done" then
                    pcall(tutUI.OnData, d)
                end
            end
            apl.pendingDismissTutorial = true
        end
    end

    local function startGuildLoop()
        guildToken = guildToken + 1
        local token = guildToken
        STATE.spawn(function()
            while STATE.alive() and guildToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d and c.finishTutorial then
                    runAutoTutorial(d)
                end
                if d and not isCoolingDown("guild_tick") then
                    setCooldown("guild_tick", 12)
                    if c.autoJoinGuild and (type(d.guild) ~= "string" or d.guild == "") and type(c.guildIdToJoin) == "string" and c.guildIdToJoin ~= "" then
                        safeInvoke("Guild", "join", c.guildIdToJoin)
                    end
                    local inGuild = type(d.guild) == "string" and d.guild ~= ""
                    if inGuild and (c.autoGuildClaimsCheckIn or c.autoGuildBoss) and not isCoolingDown("guild_view") then
                        setCooldown("guild_view", 45)
                        local okV, resV = safeInvoke("Guild", "view")
                        if okV and type(resV) == "table" and resV.ok == true then
                            local g = type(resV.guild) == "table" and resV.guild or {}
                            apl.lastGuildBossView = type(g.boss) == "table" and g.boss or nil
                            if c.autoGuildClaimsCheckIn then
                                if resV.checked == false then
                                    safeInvoke("Guild", "checkin")
                                    task.wait(0.25)
                                end
                                if type(g.boss) == "table" and (g.boss.claim == true or (tonumber(g.boss.pend) or 0) > 0) then
                                    safeInvoke("Guild", "bossclaim")
                                    task.wait(0.25)
                                end
                                if type(g.quests) == "table" and type(g.quests.list) == "table" then
                                    for _, q in ipairs(g.quests.list) do
                                        if type(q) == "table" and not q.got and (tonumber(q.have) or 0) >= (tonumber(q.goal) or 1) and q.id then
                                            safeInvoke("Guild", "quest", q.id)
                                            task.wait(0.25)
                                        end
                                    end
                                end
                                if type(g.milestones) == "table" then
                                    for _, m in ipairs(g.milestones) do
                                        if type(m) == "table" and not m.got and (tonumber(m.have) or 0) >= (tonumber(m.goal) or 1) and m.id then
                                            safeInvoke("Guild", "milestone", m.id)
                                            task.wait(0.25)
                                        end
                                    end
                                end
                                if type(g.chest) == "table" and g.chest.claim == true then
                                    safeInvoke("Guild", "claim")
                                    task.wait(0.25)
                                end
                            end
                        end
                    end
                    if c.dailyGuildDonation and inGuild and not isCoolingDown("guild_donate") then
                        local amt = math.max(1000, math.floor(tonumber(c.dailyDonationAmount) or 1000))
                        if (tonumber(d.gems) or 0) >= (effectiveGemReserve(0) + amt) then
                            local okD, resD = safeInvoke("Guild", "donate", amt)
                            setCooldown("guild_donate", (okD and type(resD) == "table" and resD.ok) and 600 or 180)
                        else
                            setCooldown("guild_donate", 60)
                        end
                    end
                    if c.autoGuildShop and inGuild and type(c.guildShopItems) == "table" and #c.guildShopItems > 0 and not isCoolingDown("guild_shop") then
                        local tokMod = getShared("TokenShop")
                        local guildMod = getShared("Guild")
                        local metaMod = getShared("Meta")
                        local tavMod = getShared("Tavern")
                        local keepTok = math.max(0, math.floor(tonumber(c.keepGuildTokens) or 0))
                        local curTok = (tokMod and type(tokMod.Coins) == "function" and select(2, pcall(tokMod.Coins, d, "guild"))) or tonumber(d.guildTokens) or 0
                        local shopAliasMap = {
                            ["xp scroll"] = "scroll",
                            ["5 large xp scrolls"] = "scroll",
                            ["scroll"] = "scroll",
                            ["crest token"] = "crest",
                            ["25 crest tokens"] = "crest",
                            ["crest"] = "crest",
                            ["ore pack"] = "ore",
                            ["500 ore"] = "ore",
                            ["ore"] = "ore",
                            ["pet egg"] = "egg",
                            ["egg"] = "egg",
                            ["elemental key"] = "ekey",
                            ["ekey"] = "ekey",
                            ["guild loot bag"] = "bag",
                            ["bag"] = "bag",
                            ["mythic token"] = "mtoken",
                            ["mtoken"] = "mtoken",
                        }
                        if curTok > keepTok then
                            setCooldown("guild_shop", 30)
                            local nowUnix = (tavMod and type(tavMod.Now) == "function" and select(2, pcall(tavMod.Now))) or getServerNow(d)
                            local weekId = (guildMod and metaMod and type(guildMod.Week) == "function" and type(metaMod.Day) == "function" and select(2, pcall(guildMod.Week, metaMod.Day(nowUnix)))) or nil
                            local shopItems = (tokMod and type(tokMod.Shops) == "table" and type(tokMod.Shops.guild) == "table" and tokMod.Shops.guild.items) or {}
                            local priceById = {}
                            for _, it in ipairs(shopItems) do
                                if type(it) == "table" and it.id then
                                    priceById[it.id] = tonumber(it.price) or 0
                                end
                            end
                            for _, rawName in ipairs(c.guildShopItems) do
                                local mappedId = shopAliasMap[string.lower(tostring(rawName or ""))] or tostring(rawName or "")
                                local itemPrice = priceById[mappedId]
                                if mappedId ~= "" and itemPrice and curTok >= (keepTok + itemPrice) then
                                    local stockLeft = 1
                                    if tokMod and type(tokMod.Left) == "function" and weekId then
                                        local okL, leftCnt = pcall(tokMod.Left, d, "guild", mappedId, weekId, d.day)
                                        stockLeft = (okL and tonumber(leftCnt)) or 0
                                    end
                                    if stockLeft > 0 then
                                        local okBuy, resBuy = safeInvoke("TokenShop", "buy", "guild", mappedId)
                                        if okBuy and type(resBuy) == "table" and resBuy.ok == true then
                                            curTok = curTok - itemPrice
                                        end
                                        task.wait(0.35)
                                    end
                                end
                            end
                        else
                            setCooldown("guild_shop", 30)
                        end
                    end
                    if c.autoOpenGuildAndWbBags then
                        -- Verified via Client.UI: official action is lowercase "openbag" on both WorldBoss and Guild
                        if (tonumber(d.wbBags) or 0) > 0 then
                            safeInvoke("WorldBoss", "openbag")
                        end
                        if (tonumber(d.lootBags) or 0) > 0 then
                            safeInvoke("Guild", "openbag")
                        end
                    end
                    if c.autoTavernQuests and type(d.guild) == "string" and d.guild ~= "" then
                        local tavMod = getShared("Tavern")
                        local nowSec = getServerNow(d)
                        if tavMod and type(tavMod.Runs) == "function" then
                            local okR, runs = pcall(tavMod.Runs, d, nowSec)
                            if okR and type(runs) == "table" then
                                for _, run in ipairs(runs) do
                                    if (tonumber(run.left) or 1) <= 0 and run.i then
                                        safeInvoke("Tavern", "collect", run.i)
                                        task.wait(0.35)
                                    end
                                end
                            end
                            local maxSlots = (type(tavMod.SlotCount) == "function" and select(2, pcall(tavMod.SlotCount, d))) or 1
                            local activeCount = (okR and type(runs) == "table") and #runs or 0
                            if activeCount < maxSlots and type(tavMod.Board) == "function" and type(tavMod.Met) == "function" then
                                local okB, board = pcall(tavMod.Board, d, nowSec)
                                local maxHours = tonumber(c.longestTavernExpeditionHours) or 4
                                if okB and type(board) == "table" then
                                    local busy = {}
                                    if okR and type(runs) == "table" then
                                        for _, r in ipairs(runs) do
                                            if type(r.run) == "table" and type(r.run.f) == "table" then
                                                for _, fid in ipairs(r.run.f) do busy[fid] = true end
                                            end
                                        end
                                    end
                                    local teamSet = {}
                                    for _, fid in ipairs(type(d.team) == "table" and d.team or {}) do teamSet[fid] = true end
                                    -- Prefer bench fighters first so we don't lock active team if not needed
                                    local idlePool = {}
                                    for fid in pairs(type(d.owned) == "table" and d.owned or {}) do
                                        if not busy[fid] and not teamSet[fid] then
                                            table.insert(idlePool, fid)
                                        end
                                    end
                                    for _, m in ipairs(board) do
                                        if (tonumber(m.hours) or 1) <= maxHours and not m.sent and (tonumber(m.size) or 1) <= #idlePool then
                                            local party = {}
                                            for i = 1, m.size do
                                                table.insert(party, idlePool[i])
                                            end
                                            local okM, met = pcall(tavMod.Met, d, m, party)
                                            if okM and type(met) == "table" and met.full and met.all then
                                                safeInvoke("Tavern", "send", m.idx, party)
                                                break
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                    local ramenMod = getShared("Ramen")
                    if c.autoCookSelectedMeals and type(c.mealsToCook) == "string" and c.mealsToCook ~= "" then
                        local haveFood = (ramenMod and type(ramenMod.Food) == "function" and select(2, pcall(ramenMod.Food, d, c.mealsToCook)))
                            or (type(d.foods) == "table" and (tonumber(d.foods[c.mealsToCook]) or 0)) or 0
                        local targetBag = math.max(0, math.floor(tonumber(c.keepCookedMealsInBag) or 2))
                        local maxCookable = (ramenMod and type(ramenMod.MaxCook) == "function" and select(2, pcall(ramenMod.MaxCook, d, c.mealsToCook))) or 0
                        if haveFood < targetBag and maxCookable >= 1 then
                            safeInvoke("Ramen", "cook", c.mealsToCook, 1)
                        end
                    end
                    if c.autoEatWhenMealExpires and type(c.mealToEat) == "string" and c.mealToEat ~= "" then
                        local curActiveMeal = ramenMod and type(ramenMod.Meal) == "function" and select(2, pcall(ramenMod.Meal, d)) or nil
                        local haveFood = (ramenMod and type(ramenMod.Food) == "function" and select(2, pcall(ramenMod.Food, d, c.mealToEat)))
                            or (type(d.foods) == "table" and (tonumber(d.foods[c.mealToEat]) or 0)) or 0
                        if not curActiveMeal and haveFood >= 1 then
                            safeInvoke("Ramen", "eat", c.mealToEat, 1)
                        end
                    end
                end
                task.wait(4.0)
            end
        end)
    end

    -- =========================================================================
    -- 6. AUCTION Engine (Mail Claim + Market Poll)
    -- =========================================================================
    local function startAuctionLoop()
        auctionToken = auctionToken + 1
        local token = auctionToken
        STATE.spawn(function()
            while STATE.alive() and auctionToken == token do
                local c = apl.cfg
                -- Verified via AuctionUI: official action is Auction:InvokeServer("claim", "all")
                if c.auctionAutoClaimMail and not isCoolingDown("auction_mail") then
                    setCooldown("auction_mail", 25)
                    safeInvoke("Auction", "claim", "all")
                end
                local pollSec = math.max(5, math.min(120, tonumber(c.auctionPollIntervalSec) or 15))
                task.wait(pollSec)
            end
        end)
    end

    -- =========================================================================
    -- 7. TRADE Engine (Auto Request / Accept / Decline / Ready)
    -- =========================================================================
    local function isWhitelistedTrader(c, name)
        if type(name) ~= "string" or name == "" then return false end
        local raw = tostring(c.tradeWhitelistUsernames or "")
        if raw == "" then return false end
        local lowName = string.lower(name)
        for tokenName in raw:gmatch("[^,%s;]+") do
            if string.lower(tokenName) == lowName then
                return true
            end
        end
        return false
    end

    -- TradeEv binding is deferred inside STATE.spawn AFTER HUD.create so requiring
    -- game ModuleScripts never downgrades the main M.init() executor thread identity.
    local function bindTradeEvents()
        STATE.spawn(function()
            local remFolder = ReplicatedStorage:FindFirstChild("Remotes")
            local tradeEvRemote = (remFolder and remFolder:FindFirstChild("TradeEv")) or getRemote("TradeEv", "Event")
            if tradeEvRemote and tradeEvRemote:IsA("RemoteEvent") then
                STATE.connect(tradeEvRemote.OnClientEvent, function(evType, payload)
                    if not STATE.alive() then return end
                    local c = apl.cfg or {}
                    if evType == "request" and type(payload) == "table" and payload.fromId then
                        local fromName = tostring(payload.from or "")
                        local acceptMode = string.lower(tostring(c.tradeAcceptFrom or "Whitelist"))
                        local allowed = (acceptMode == "anyone" or acceptMode == "all") or isWhitelistedTrader(c, fromName)
                        if c.tradeAutoAccept and allowed then
                            STATE.spawn(function()
                                task.wait(0.35)
                                safeInvoke("Trade", "yes", payload.fromId)
                            end)
                        elseif c.tradeAutoDeclineOutsideWhitelist and not allowed then
                            STATE.spawn(function()
                                task.wait(0.35)
                                safeInvoke("Trade", "no", payload.fromId)
                            end)
                        end
                    elseif (evType == "open" or evType == "update") and type(payload) == "table" then
                        local maxTrades = math.max(0, math.floor(tonumber(c.tradeTradesBeforeReset) or 0))
                        local underCap = (maxTrades == 0) or (apl.sessionTrades < maxTrades)
                        if c.tradeAutoReady and underCap and payload.youReady == false then
                            STATE.spawn(function()
                                task.wait(0.45)
                                safeInvoke("Trade", "ready", true)
                            end)
                        end
                    elseif evType == "done" then
                        apl.sessionTrades = apl.sessionTrades + 1
                    end
                end)
            end
        end)
    end

    local function startTradeLoop()
        tradeToken = tradeToken + 1
        local token = tradeToken
        STATE.spawn(function()
            while STATE.alive() and tradeToken == token do
                local c = apl.cfg
                -- Verified via TradeUI: official action is Trade:InvokeServer("ask", userId)
                if c.tradeAutoRequest and type(c.tradeRequestUsername) == "string" and c.tradeRequestUsername ~= "" then
                    local q = string.lower(c.tradeRequestUsername)
                    for _, p in ipairs(Players:GetPlayers()) do
                        if p ~= LocalPlayer and (string.lower(p.Name) == q or string.lower(p.DisplayName) == q) then
                            safeInvoke("Trade", "ask", p.UserId)
                            break
                        end
                    end
                end
                local waitSec = math.max(10, math.min(300, tonumber(c.tradeRequestIntervalSec) or 60))
                task.wait(waitSec)
            end
        end)
    end

    -- =========================================================================
    -- Global Anti-AFK (Wired cleanly to controls.antiAfk via STATE.connect)
    -- =========================================================================
    apl.antiAfkEnabled = false
    local VirtualUser = nil
    pcall(function() VirtualUser = game:GetService("VirtualUser") end)
    if LocalPlayer then
        STATE.connect(LocalPlayer.Idled, function()
            if not STATE.alive() or not apl.antiAfkEnabled then return end
            pcall(function()
                if VirtualUser then
                    VirtualUser:CaptureController()
                    VirtualUser:ClickButton2(Vector2.new())
                end
            end)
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
        gameName = "Anime Pixel Legends",
        version = HUB_VERSION,
    }) or nil
    if hudView and type(hudView.toast) == "function" then
        STATE.notify = hudView.toast
    end

    local function handleOneShotNonce(cfg, key, fn)
        local n = math.floor(tonumber(cfg[key]) or 0)
        if n > 0 and n ~= apl.nonces[key] then
            apl.nonces[key] = n
            STATE.spawn(fn)
        end
    end

    local settingsSchema = buildSettingsSchema()

    -- True when a setting on one of these pages changed since the last apply. Engine loops read
    -- apl.cfg live, so an unrelated change must not restart them (a restart acts immediately).
    local function pagesChanged(name, cfg, pageIds)
        local parts = {}
        for _, page in ipairs(settingsSchema) do
            if table.find(pageIds, page.id) then
                for _, section in ipairs(page.sections) do
                    for _, field in ipairs(section.fields) do
                        if field.key and field.kind ~= "action" then
                            local v = cfg[field.key]
                            table.insert(parts, type(v) == "table" and table.concat(v, ",") or tostring(v))
                        end
                    end
                end
            end
        end
        local signature = table.concat(parts, "|")
        apl.pageSignatures = apl.pageSignatures or {}
        local differs = apl.pageSignatures[name] ~= signature
        apl.pageSignatures[name] = signature
        return differs
    end

    local function applyControls(controls)
        if type(controls) ~= "table" or not STATE.alive() then
            return
        end
        local nextApl = type(controls.apl) == "table" and controls.apl or {}
        apl.cfg = nextApl
        apl.antiAfkEnabled = (controls.antiAfk == true)

        local wantFarm = nextApl.adaptiveProgression or nextApl.autoStory or nextApl.keepAutoBattleOn or nextApl.autoGearAbilities or nextApl.waveResetFarm or nextApl.retryDefeat or nextApl.useOwnedReviveTokens
        if pagesChanged("farm", nextApl, { "farm" }) then
            if wantFarm then startFarmLoop() else farmToken = farmToken + 1 end
        end

        local wantEco = nextApl.autoFreeSummon or nextApl.autoSummonWithGems or nextApl.autoClaimRewards or nextApl.autoClaimCodes or nextApl.autoCraftSelectedGear
        if pagesChanged("economy", nextApl, { "starter", "economy" }) then
            if wantEco then startEconomyLoop() else economyToken = economyToken + 1 end
        end

        local wantEvent = nextApl.autoBossRush or nextApl.autoRaid or nextApl.autoElementalRush or nextApl.autoWorldBoss or nextApl.autoGuildBoss or nextApl.autoSecretBossOffers
        if pagesChanged("event", nextApl, { "event" }) then
            if wantEvent then startEventLoop() else eventToken = eventToken + 1 end
        end

        local wantHeroes = nextApl.autoSpendDuplicates or nextApl.autoUseXpScrolls or nextApl.trainFutureUpgradeWithScrolls or nextApl.autoAwakenTeam or nextApl.autoCraftAwakeningMedals or nextApl.autoUpgradeEquippedGear or nextApl.autoRollCrests or nextApl.autoHatchPetEggs or nextApl.autoEquipSmartTeam or nextApl.autoEquipBestGear or nextApl.autoReforgeEquippedGear or nextApl.autoEquipBestPet or nextApl.autoFuseLowRarityPets or nextApl.autoSellGear or nextApl.autoSalvageExtraGear or nextApl.autoSellLowRarityPets
        if pagesChanged("heroes", nextApl, { "heroes" }) then
            if wantHeroes then startHeroesLoop() else heroesToken = heroesToken + 1 end
        end

        local wantGuild = nextApl.autoJoinGuild or nextApl.autoGuildClaimsCheckIn or nextApl.dailyGuildDonation or nextApl.autoGuildShop or nextApl.autoTavernQuests or nextApl.autoOpenGuildAndWbBags or nextApl.finishTutorial or nextApl.autoCookSelectedMeals or nextApl.autoEatWhenMealExpires
        if pagesChanged("guild", nextApl, { "starter", "guild" }) then
            if wantGuild then startGuildLoop() else guildToken = guildToken + 1 end
        end

        local wantAuction = nextApl.auctionAutoPost or nextApl.auctionAutoBid or nextApl.auctionAutoSnipe or nextApl.auctionAutoClaimMail
        if pagesChanged("auction", nextApl, { "auction" }) then
            if wantAuction then startAuctionLoop() else auctionToken = auctionToken + 1 end
        end

        local wantTrade = nextApl.tradeAutoPutItems or nextApl.tradeAutoAccept or nextApl.tradeAutoReady or nextApl.tradeAutoRequest
        if pagesChanged("trade", nextApl, { "trade" }) then
            if wantTrade then startTradeLoop() else tradeToken = tradeToken + 1 end
        end

        -- One-shot action nonces
        handleOneShotNonce(nextApl, "recalculateProgressionNonce", function()
            apl.lossStreak = 0
            apl.restUntil = 0
        end)
        handleOneShotNonce(nextApl, "leaveToInfiniteWavesNonce", function() safeInvoke("Story", "leave") end)
        handleOneShotNonce(nextApl, "summonNowNonce", function()
            local a1, a2, a3, a4, a5 = resolveSummonArgs(nextApl, false)
            safeInvoke("Roll", a1, a2, a3, a4, a5)
        end)
        handleOneShotNonce(nextApl, "resetSessionSummonCounterNonce", function()
            apl.sessionSummons = 0
            apl.sessionNewFighters = 0
        end)
        handleOneShotNonce(nextApl, "claimEverythingNowNonce", function() safeInvoke("Claim", "all") end)
        handleOneShotNonce(nextApl, "claimAvailableCodesNonce", function()
            local d = getPlayerData()
            redeemAvailableCodes(nextApl, d, true)
        end)
        handleOneShotNonce(nextApl, "startBossRushNowNonce", function()
            safeInvoke("Rush", "start", tostring(nextApl.bossRushTarget or "bijuu"))
        end)
        handleOneShotNonce(nextApl, "leaveBossRushNonce", function() safeInvoke("Rush", "leave") end)
        handleOneShotNonce(nextApl, "equipSmartTeamNowNonce", function()
            local d = getPlayerData()
            if d then
                equipSmartTeamIfBetter(d, nextApl, true)
            end
        end)
        handleOneShotNonce(nextApl, "refreshAuctionMarketNonce", function() safeInvoke("Auction", "mine") end)
        handleOneShotNonce(nextApl, "resetAuctionSpendCounterNonce", function() apl.sessionAuctionSpend = 0 end)
        handleOneShotNonce(nextApl, "resetTradeReadyCounterNonce", function() apl.sessionTrades = 0 end)

        if hudView then
            local activeList = {}
            if wantFarm then table.insert(activeList, "Farm") end
            if wantEco then table.insert(activeList, "Economy") end
            if wantEvent then table.insert(activeList, "Event") end
            if wantHeroes then table.insert(activeList, "Heroes") end
            if wantGuild then table.insert(activeList, "Guild") end
            if wantAuction then table.insert(activeList, "Auction") end
            if wantTrade then table.insert(activeList, "Trade") end
            if #activeList > 0 then
                apl.activeModeLabel = table.concat(activeList, ", ")
            else
                apl.activeModeLabel = "Standby"
            end
        end
    end

    -- Settings come only from the in-game HUD (saved per account in the executor workspace)
    local function startHudSettings()
        local Settings = ctx.Settings
        if not Settings then
            local ok, fetched = pcall(function()
                return loadstring(httpGetWithRetry(BASE_URL .. "/core/settings.lua", 5, 0.8))()
            end)
            Settings = ok and fetched or nil
        end
        if type(Settings) ~= "table" then
            warn("[QBX] core/settings.lua could not be loaded")
            STATE.notify("Settings", "Settings could not be loaded. Run the script again.", 8)
            return
        end
        Settings.create(STATE, hudView, {
            gameId = "anime-pixel-legends",
            schema = settingsSchema,
            apply = applyControls,
            toControls = function(values)
                return { apl = values, antiAfk = values.antiAfk }
            end,
            fromControls = function(controls)
                local flat = {}
                for key, value in pairs(type(controls.apl) == "table" and controls.apl or {}) do
                    flat[key] = value
                end
                flat.antiAfk = controls.antiAfk
                return flat
            end,
            notify = function(...)
                STATE.notify(...)
            end,
        })
    end
    startHudSettings()

    if Telemetry and type(Telemetry.onVersionSync) == "function" then
        Telemetry.onVersionSync(function(ver)
            -- Informational only (zero forced reconnect; old sessions stay active until user reconnects)
            if hudView and type(hudView.setVersion) == "function" and type(ver) == "string" and ver ~= "" then
                apl.pendingHudVersion = ver
            end
        end)
    end

    -- Bind game TradeEv listener AFTER HUD.create in an isolated coroutine (never downgrades M.init() identity)
    bindTradeEvents()

    -- Pure-Executor HUD Bridge:
    -- 1) Worker coroutine reads game ModuleScript data into a plain Lua table (may lower worker thread identity to 2).
    -- 2) Pure-executor RenderStepped flushes queued HUD updates at executor identity 8 (zero 'lacking capability Plugin').
    apl.hudSnapshot = nil
    apl.hudSnapshotDirty = false
    apl.pendingHudVersion = nil

    STATE.connect(RunService.RenderStepped, function()
        if not (apl.hudSnapshotDirty or apl.pendingHudVersion or apl.pendingDismissTutorial) then return end
        if not STATE.alive() then return end
        if apl.pendingDismissTutorial then
            apl.pendingDismissTutorial = false
            pcall(function()
                local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
                local rb = pg and pg:FindFirstChild("RollBrawl")
                local hud = rb and rb:FindFirstChild("HUD")
                local tutRoot = hud and hud:FindFirstChild("Tutorial")
                if tutRoot and tutRoot:IsA("GuiObject") then
                    tutRoot.Visible = false
                end
            end)
        end
        if not hudView then return end
        if apl.pendingHudVersion then
            local v = apl.pendingHudVersion
            apl.pendingHudVersion = nil
            if type(hudView.setVersion) == "function" then
                pcall(hudView.setVersion, v)
            end
        end
        if apl.hudSnapshotDirty and type(apl.hudSnapshot) == "table" then
            apl.hudSnapshotDirty = false
            local snap = apl.hudSnapshot
            if type(hudView.setStatTiles) == "function" then
                pcall(hudView.setStatTiles, snap.tiles, snap.badge, snap.sub)
            end
        end
    end)

    -- HUD Live Stats Collector Loop (3s, isolated worker thread)
    STATE.spawn(function()
        while STATE.alive() do
            pcall(function()
                local d = getPlayerData()
                local gems = (d and tonumber(d.gems)) or 0
                local wave = (d and tonumber(d.wave)) or 0
                local power = tonumber(LocalPlayer:GetAttribute("Power")) or 0
                local crestTokens = (d and tonumber(d.crestTokens)) or 0
                local ore = (d and tonumber(d.ore)) or 0
                local fighters = (d and countTable(d.owned)) or 0
                local playMode, playDetail = detectPlayMode(d)
                local playModeLabel = playDetail and (playMode .. " — " .. playDetail) or playMode
                apl.hudSnapshot = {
                    tiles = {
                        { label = "Gems", value = formatNumber(gems), accent = "pink" },
                        { label = "Team Power", value = formatNumber(power), accent = "success" },
                        { label = "Wave", value = "Wave " .. tostring(wave), accent = "cyan" },
                        { label = "Fighters", value = tostring(fighters), accent = "blue" },
                        { label = "Crest Tokens", value = formatNumber(crestTokens), accent = "cyan" },
                        { label = "Ore", value = formatNumber(ore), accent = "warn" },
                    },
                    badge = "OWNER TEST",
                    sub = "Play Mode: " .. playModeLabel,
                }
                apl.hudSnapshotDirty = true
            end)
            task.wait(3.0)
        end
    end)

    -- Rich Telemetry Provider for Anime Pixel Legends Tracker Live Monitoring
    if Telemetry and type(Telemetry.registerProvider) == "function" then
        Telemetry.registerProvider("anime-pixel-legends", function()
            local d = getPlayerData()
            local gems = (d and tonumber(d.gems)) or 0
            local wave = (d and tonumber(d.wave)) or 0
            local best = (d and tonumber(d.best)) or wave
            local level = (d and tonumber(d.level)) or tonumber(LocalPlayer:GetAttribute("Level")) or 1
            local power = tonumber(LocalPlayer:GetAttribute("Power")) or 0
            local crestTokens = (d and tonumber(d.crestTokens)) or 0
            local ore = (d and tonumber(d.ore)) or 0
            local fighters = (d and countTable(d.owned)) or 0
            local gearCount = (d and countTable(d.gear)) or 0
            local petsCount = (d and countTable(d.petBag)) or 0
            local scrollsCount = d and sumTableValues(d.scrolls) or 0
            local fragsCount = d and sumTableValues(d.frags) or 0
            local reviveTokens = (d and tonumber(d.reviveTokens)) or 0
            local petEggs = (d and tonumber(d.petEggs)) or 0
            local beastEggs = (d and tonumber(d.beastEggs)) or 0
            local guildBags = (d and tonumber(d.lootBags)) or 0
            local wbBags = (d and tonumber(d.wbBags)) or 0
            local totalSummons = (d and tonumber(d.rolls)) or 0
            local totalKills = (d and tonumber(d.totalKills)) or 0
            local tradesCount = (d and tonumber(d.trades)) or apl.sessionTrades
            local playMode, playDetail, shortStage, liveWave = detectPlayMode(d)
            local playModeFull = playDetail and (playMode .. " — " .. playDetail) or playMode
            local progressStr
            if playMode == "Story" then
                local wTag = (liveWave and liveWave ~= "") and (" (" .. liveWave:gsub("^WAVE%s+", "W"):gsub("^Wave%s+", "W") .. ")") or ""
                progressStr = string.format("%s%s • Best W%d • Lv %d", tostring(shortStage or "Story"), wTag, best, level)
            else
                progressStr = string.format("Wave %d (Best %d) • Lv %d", wave, best, level)
            end
            return {
                currency = gems,
                currencyFormatted = formatNumber(gems) .. " G",
                specialCurrencies = {
                    power = power,
                    crestTokens = crestTokens,
                    ore = ore,
                    fighters = fighters,
                },
                inventoryCounts = {
                    Fighters = fighters,
                    Gear = gearCount,
                    Pets = petsCount,
                    Scrolls = scrollsCount,
                    ["Crest Tokens"] = crestTokens,
                    Ore = ore,
                    ["Map Fragments"] = fragsCount,
                    ["Revive Tokens"] = reviveTokens,
                    ["Pet Eggs"] = petEggs,
                    ["Beast Eggs"] = beastEggs,
                    ["Guild Bags"] = guildBags,
                    ["WB Bags"] = wbBags,
                    ["Total Summons"] = totalSummons,
                    ["Total Kills"] = totalKills,
                    Trades = tradesCount,
                },
                progress = progressStr,
                activity = playModeFull,
            }
        end)
    end

    STATE.onCleanup(function()
        stopAllLoops()
        table.clear(apl.cooldownUntil)
        table.clear(cachedShared)
        table.clear(cachedClientMods)
        cachedClientUI = nil
        cachedStoryUI = nil
        cachedNet = nil
    end)

    print(string.format("[QBX] Anime Pixel Legends %s (In-Game HUD Settings) initialized PlaceId=%s GameId=%s", HUB_VERSION, tostring(game.PlaceId), tostring(game.GameId)))
end

local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
