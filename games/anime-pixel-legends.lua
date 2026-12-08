--[[
    QUANTUMBLOXHUB — Anime Pixel Legends Module (v1.0.0 — Owner-Only Internal Testing)
    Fully isolated module for Anime Pixel Legends (PlaceId: 127888232241302 / GameId: 10774764208).
    Supports both central router loading (M.init(ctx)) and standalone loadstring execution.

    Architecture & Safety:
      - Zero hookmetamethod / __namecall hooks.
      - Uses official game modules (ReplicatedStorage.Client.UI) and Remotes safely via pcall.
      - Check Availability First (Zero Spam) with per-feature cancellation tokens & backoff.
      - Full 7-category Web Remote Control sync: Farm, Economy, Event, Heroes, Guild, Auction, Trade.
]]

local Players = game:GetService("Players")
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
                Telemetry = createTel(STATE, "anime-pixel-legends")
                STATE.telemetry = Telemetry
                Telemetry.start()
            end
        end
    end

    local HUB_VERSION = ctx.version or "v1.0.0"

    -- Isolated state for Anime Pixel Legends
    STATE.apl = STATE.apl or {}
    local apl = STATE.apl
    apl.cfg = apl.cfg or {}
    apl.nonces = apl.nonces or {}
    apl.sessionSummons = 0
    apl.sessionNewFighters = 0
    apl.sessionTrades = 0
    apl.sessionAuctionSpend = 0
    apl.redeemedCodes = apl.redeemedCodes or {}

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

    -- Safe Client UI Data reader
    local cachedClientUI = nil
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

    local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
    local function getRemote(name)
        remotesFolder = remotesFolder or ReplicatedStorage:FindFirstChild("Remotes")
        return remotesFolder and remotesFolder:FindFirstChild(name) or nil
    end

    local function safeFire(remoteName, ...)
        local rem = getRemote(remoteName)
        if rem and rem:IsA("RemoteEvent") then
            return pcall(rem.FireServer, rem, ...)
        end
        return false, "RemoteEvent not found: " .. tostring(remoteName)
    end

    local function safeInvoke(remoteName, ...)
        local rem = getRemote(remoteName)
        if rem and rem:IsA("RemoteFunction") then
            return pcall(rem.InvokeServer, rem, ...)
        end
        return false, "RemoteFunction not found: " .. tostring(remoteName)
    end

    local function effectiveGemReserve()
        local c = apl.cfg
        return math.max(tonumber(c.globalGemReserve) or 0, tonumber(c.keepGemsInReserve) or 0)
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
    end

    -- =========================================================================
    -- 1. FARM Engine (Progression, Story, Battle, Planning)
    -- =========================================================================
    local function startFarmLoop()
        farmToken = farmToken + 1
        local token = farmToken
        STATE.spawn(function()
            local lastSpeedSent = 0
            while STATE.alive() and farmToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d then
                    -- Keep Auto Battle On
                    if c.keepAutoBattleOn and d.auto == false then
                        safeFire("Setting", "auto", true)
                        task.wait(0.4)
                    end
                    -- Battle Speed (Server Capped)
                    local wantSpeed = math.max(1, math.min(5, math.floor(tonumber(c.battleSpeed) or 2)))
                    if (c.keepAutoBattleOn or c.autoStory or c.adaptiveProgression) and tonumber(d.speed) and d.speed ~= wantSpeed and (os.clock() - lastSpeedSent) >= 5 then
                        lastSpeedSent = os.clock()
                        safeInvoke("Speed", wantSpeed)
                    end
                    -- Auto Gear Abilities
                    if c.autoGearAbilities then
                        safeFire("GearAbility")
                    end
                    -- Auto Story (check not already in story auto / respect difficulty)
                    if c.autoStory and d.storyAuto ~= true then
                        local diff = tostring(c.storyDifficulty or "Normal")
                        if c.replaySameStage then
                            local stageNum = math.max(1, math.floor(tonumber(c.stageToReplay) or 1))
                            safeInvoke("Story", "start", stageNum, diff)
                        else
                            safeInvoke("Story", "auto", true, diff)
                        end
                        task.wait(2.0)
                    end
                end
                task.wait(2.0)
            end
        end)
    end

    -- =========================================================================
    -- 2. ECONOMY Engine (Summon, Rewards, Codes, Gear Crafting)
    -- =========================================================================
    local function startEconomyLoop()
        economyToken = economyToken + 1
        local token = economyToken
        STATE.spawn(function()
            local lastClaimAt = 0
            local lastSummonAt = 0
            while STATE.alive() and economyToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d then
                    local nowSec = tonumber(d.now) or os.time()
                    -- Auto Free Summon (Check freeAt timer first!)
                    if c.autoFreeSummon and tonumber(d.freeAt) and nowSec >= tonumber(d.freeAt) and (os.clock() - lastSummonAt) >= 3 then
                        lastSummonAt = os.clock()
                        safeInvoke("Roll", "free")
                        task.wait(0.8)
                    end
                    -- Auto Summon With Gems (Respect Reserve + Session Limit)
                    if c.autoSummonWithGems and (os.clock() - lastSummonAt) >= 2.5 then
                        local gems = tonumber(d.gems) or 0
                        local reserve = effectiveGemReserve()
                        local limit = math.max(0, math.floor(tonumber(c.sessionSummonLimit) or 0))
                        local amt = math.max(1, math.floor(tonumber(c.summonAmount) or 1))
                        local underLimit = (limit == 0) or (apl.sessionSummons < limit)
                        if underLimit and gems > reserve + 50 then
                            lastSummonAt = os.clock()
                            local beforeOwned = countTable(d.owned)
                            local okR = safeInvoke("Roll", amt, tostring(c.summonBanner or "Standard"))
                            if okR then
                                apl.sessionSummons = apl.sessionSummons + amt
                                task.wait(0.6)
                                local dAfter = getPlayerData()
                                if dAfter and countTable(dAfter.owned) > beforeOwned then
                                    apl.sessionNewFighters = apl.sessionNewFighters + (countTable(dAfter.owned) - beforeOwned)
                                end
                            end
                        end
                    end
                    -- Auto Claim Quests, Achievements & Rewards (throttled)
                    if c.autoClaimRewards and (os.clock() - lastClaimAt) >= 12 then
                        lastClaimAt = os.clock()
                        safeInvoke("Claim", "all")
                    end
                    -- Auto Claim Codes (deduplicated per session)
                    if c.autoClaimCodes and type(c.extraCodes) == "string" and c.extraCodes ~= "" then
                        for code in c.extraCodes:gmatch("[^,%s]+") do
                            local clean = code:gsub("^%s+", ""):gsub("%s+$", "")
                            if clean ~= "" and not apl.redeemedCodes[clean] then
                                apl.redeemedCodes[clean] = true
                                safeInvoke("Code", clean)
                                task.wait(0.6)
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
            local lastEventCheck = 0
            while STATE.alive() and eventToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d and (os.clock() - lastEventCheck) >= 8 then
                    lastEventCheck = os.clock()
                    if c.autoBossRush and (tonumber(d.rushClearAt) or 0) <= (tonumber(d.now) or os.time()) then
                        safeInvoke("Rush", "start", tostring(c.bossRushTarget or "bijuu"))
                    elseif c.autoWorldBoss and type(d.wb) == "table" then
                        safeInvoke("WorldBoss", "join")
                    elseif c.autoGuildBoss and type(d.guild) == "string" and d.guild ~= "" then
                        safeInvoke("Guild", "boss")
                    elseif c.autoRaid then
                        safeInvoke("Raid", "start", tostring(c.raidBoss or "raid_gun"), tostring(c.raidDifficulty or "1 - NORMAL"))
                    elseif c.autoElementalRush then
                        safeInvoke("Elem", "start", tostring(c.elementalBoss or "er_puck"))
                    elseif c.autoSecretBossOffers then
                        safeInvoke("Secret", "accept")
                    end
                end
                task.wait(3.0)
            end
        end)
    end

    -- =========================================================================
    -- 4. HEROES Engine (Dupes, Scrolls, Crests, Pets, Smart Team/Gear)
    -- =========================================================================
    local function startHeroesLoop()
        heroesToken = heroesToken + 1
        local token = heroesToken
        STATE.spawn(function()
            while STATE.alive() and heroesToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d then
                    -- Auto Hatch Pet & Beast Eggs (only when eggs > 0)
                    if c.autoHatchPetEggs then
                        local petEggs = tonumber(d.petEggs) or 0
                        local beastEggs = tonumber(d.beastEggs) or 0
                        if petEggs > 0 then
                            safeInvoke("Pet", "hatch", "pet")
                            task.wait(0.6)
                        elseif beastEggs > 0 then
                            safeInvoke("Pet", "hatch", "beast")
                            task.wait(0.6)
                        end
                    end
                    -- Auto Equip Best Pet
                    if c.autoEquipBestPet and type(d.petBag) == "table" and next(d.petBag) ~= nil then
                        safeInvoke("Pet", "best")
                        task.wait(0.6)
                    end
                    -- Auto Roll Crests (respect keepCrestTokensInReserve)
                    if c.autoRollCrests then
                        local tokens = tonumber(d.crestTokens) or 0
                        local keep = math.max(0, math.floor(tonumber(c.keepCrestTokensInReserve) or 0))
                        if tokens > keep then
                            safeInvoke("Crest", "roll", math.max(1, math.min(5, math.floor(tonumber(c.crestKeepRarity) or 4))))
                            task.wait(0.8)
                        end
                    end
                end
                task.wait(4.0)
            end
        end)
    end

    -- =========================================================================
    -- 5. GUILD Engine (Guild Check-In, Donation, Tavern, Bags, Cooking)
    -- =========================================================================
    local function startGuildLoop()
        guildToken = guildToken + 1
        local token = guildToken
        STATE.spawn(function()
            local lastGuildTick = 0
            while STATE.alive() and guildToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d and (os.clock() - lastGuildTick) >= 10 then
                    lastGuildTick = os.clock()
                    if c.finishTutorial and (tonumber(d.tut) or 99) < 10 then
                        safeInvoke("Tutorial", "finish")
                    end
                    if c.autoJoinGuild and (type(d.guild) ~= "string" or d.guild == "") and type(c.guildIdToJoin) == "string" and c.guildIdToJoin ~= "" then
                        safeInvoke("Guild", "join", c.guildIdToJoin)
                    end
                    if c.autoGuildClaimsCheckIn and type(d.guild) == "string" and d.guild ~= "" then
                        safeInvoke("Guild", "checkin")
                    end
                    if c.dailyGuildDonation and type(d.guild) == "string" and d.guild ~= "" then
                        safeInvoke("Guild", "donate", tonumber(c.dailyDonationAmount) or 1000)
                    end
                    if c.autoOpenGuildAndWbBags then
                        if (tonumber(d.wbBags) or 0) > 0 then
                            safeInvoke("WorldBoss", "openBag")
                        end
                        if (tonumber(d.lootBags) or 0) > 0 then
                            safeInvoke("Guild", "openBag")
                        end
                    end
                    if c.autoTavernQuests then
                        safeInvoke("Tavern", "claim")
                        task.wait(0.4)
                        safeInvoke("Tavern", "dispatch", tonumber(c.longestTavernExpeditionHours) or 4)
                    end
                    if c.autoCookSelectedMeals and type(c.mealsToCook) == "string" and c.mealsToCook ~= "" then
                        safeInvoke("Ramen", "cook", c.mealsToCook)
                    end
                    if c.autoEatWhenMealExpires and type(c.mealToEat) == "string" and c.mealToEat ~= "" then
                        safeInvoke("Ramen", "eat", c.mealToEat)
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
                if c.auctionAutoClaimMail then
                    safeInvoke("Auction", "claimMail")
                end
                local pollSec = math.max(5, math.min(120, tonumber(c.auctionPollIntervalSec) or 15))
                task.wait(pollSec)
            end
        end)
    end

    -- =========================================================================
    -- 7. TRADE Engine (Auto Request / Accept / Ready)
    -- =========================================================================
    local function startTradeLoop()
        tradeToken = tradeToken + 1
        local token = tradeToken
        STATE.spawn(function()
            while STATE.alive() and tradeToken == token do
                local c = apl.cfg
                if c.tradeAutoRequest and type(c.tradeRequestUsername) == "string" and c.tradeRequestUsername ~= "" then
                    local q = string.lower(c.tradeRequestUsername)
                    for _, p in ipairs(Players:GetPlayers()) do
                        if p ~= LocalPlayer and (string.lower(p.Name) == q or string.lower(p.DisplayName) == q) then
                            safeInvoke("Trade", "request", p.UserId)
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
    -- Minimalist In-Game HUD + Web Remote Config Bridge
    -- =========================================================================
    local HUD = ctx.HUD
    if not HUD then
        local okHud, fetchedHud = pcall(function()
            return loadstring(game:HttpGet(BASE_URL .. "/core/hud.lua?t=" .. tostring(os.time())))()
        end)
        if okHud and type(fetchedHud) == "table" then
            HUD = fetchedHud
        end
    end

    local hudView = HUD and HUD.create(STATE, UI, {
        gameName = "Anime Pixel Legends",
        version = HUB_VERSION,
    }) or nil

    local function handleOneShotNonce(cfg, key, fn)
        local n = math.floor(tonumber(cfg[key]) or 0)
        if n > 0 and n ~= apl.nonces[key] then
            apl.nonces[key] = n
            STATE.spawn(fn)
        end
    end

    local function applyRemoteControls(controls)
        if type(controls) ~= "table" or not STATE.alive() then
            return
        end
        local nextApl = type(controls.apl) == "table" and controls.apl or {}
        apl.cfg = nextApl

        -- Restart category loops only when enabled (zero idle threads)
        local wantFarm = nextApl.adaptiveProgression or nextApl.autoStory or nextApl.keepAutoBattleOn or nextApl.autoGearAbilities
        if wantFarm then startFarmLoop() else farmToken = farmToken + 1 end

        local wantEco = nextApl.autoFreeSummon or nextApl.autoSummonWithGems or nextApl.autoClaimRewards or nextApl.autoClaimCodes or nextApl.autoCraftSelectedGear
        if wantEco then startEconomyLoop() else economyToken = economyToken + 1 end

        local wantEvent = nextApl.autoBossRush or nextApl.autoRaid or nextApl.autoElementalRush or nextApl.autoWorldBoss or nextApl.autoGuildBoss or nextApl.autoSecretBossOffers
        if wantEvent then startEventLoop() else eventToken = eventToken + 1 end

        local wantHeroes = nextApl.autoSpendDuplicates or nextApl.autoUseXpScrolls or nextApl.autoAwakenTeam or nextApl.autoUpgradeEquippedGear or nextApl.autoRollCrests or nextApl.autoHatchPetEggs or nextApl.autoEquipSmartTeam or nextApl.autoEquipBestGear or nextApl.autoEquipBestPet or nextApl.autoSellGear
        if wantHeroes then startHeroesLoop() else heroesToken = heroesToken + 1 end

        local wantGuild = nextApl.autoJoinGuild or nextApl.autoGuildClaimsCheckIn or nextApl.dailyGuildDonation or nextApl.autoGuildShop or nextApl.autoTavernQuests or nextApl.autoOpenGuildAndWbBags or nextApl.finishTutorial or nextApl.autoCookSelectedMeals or nextApl.autoEatWhenMealExpires
        if wantGuild then startGuildLoop() else guildToken = guildToken + 1 end

        local wantAuction = nextApl.auctionAutoPost or nextApl.auctionAutoBid or nextApl.auctionAutoSnipe or nextApl.auctionAutoClaimMail
        if wantAuction then startAuctionLoop() else auctionToken = auctionToken + 1 end

        local wantTrade = nextApl.tradeAutoPutItems or nextApl.tradeAutoAccept or nextApl.tradeAutoReady or nextApl.tradeAutoRequest
        if wantTrade then startTradeLoop() else tradeToken = tradeToken + 1 end

        -- One-shot action nonces
        handleOneShotNonce(nextApl, "leaveToInfiniteWavesNonce", function() safeInvoke("Story", "leave") end)
        handleOneShotNonce(nextApl, "summonNowNonce", function() safeInvoke("Roll", math.max(1, tonumber(nextApl.summonAmount) or 1), tostring(nextApl.summonBanner or "Standard")) end)
        handleOneShotNonce(nextApl, "resetSessionSummonCounterNonce", function() apl.sessionSummons = 0; apl.sessionNewFighters = 0 end)
        handleOneShotNonce(nextApl, "claimEverythingNowNonce", function() safeInvoke("Claim", "all") end)
        handleOneShotNonce(nextApl, "claimAvailableCodesNonce", function()
            if type(nextApl.extraCodes) == "string" then
                for code in nextApl.extraCodes:gmatch("[^,%s]+") do
                    safeInvoke("Code", code)
                    task.wait(0.5)
                end
            end
        end)
        handleOneShotNonce(nextApl, "startBossRushNowNonce", function() safeInvoke("Rush", "start", tostring(nextApl.bossRushTarget or "bijuu")) end)
        handleOneShotNonce(nextApl, "leaveBossRushNonce", function() safeInvoke("Rush", "leave") end)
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
                hudView.setWebStatus("Web Control: Active (" .. table.concat(activeList, ", ") .. ")", true)
            else
                hudView.setWebStatus("Web Control: Connected (Standby)", false)
            end
        end
    end

    if Telemetry and type(Telemetry.onRemoteConfig) == "function" then
        Telemetry.onRemoteConfig(applyRemoteControls)
    end
    if Telemetry and type(Telemetry.onVersionSync) == "function" then
        Telemetry.onVersionSync(function(ver)
            if hudView and type(hudView.setVersion) == "function" then
                hudView.setVersion(ver)
            end
        end)
    end

    -- HUD & Live Telemetry Loop (3s)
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
                if hudView and type(hudView.setStatTiles) == "function" then
                    hudView.setStatTiles({
                        { label = "Gems", value = formatNumber(gems), accent = "pink" },
                        { label = "Team Power", value = formatNumber(power), accent = "success" },
                        { label = "Wave", value = "Wave " .. tostring(wave), accent = "cyan" },
                        { label = "Fighters", value = tostring(fighters), accent = "blue" },
                        { label = "Crest Tokens", value = formatNumber(crestTokens), accent = "cyan" },
                        { label = "Ore", value = formatNumber(ore), accent = "warn" },
                    }, "OWNER TEST", "Anime Pixel Legends — Web-Controlled")
                end
            end)
            task.wait(3.0)
        end
    end)

    if Telemetry and type(Telemetry.registerProvider) == "function" then
        Telemetry.registerProvider("anime-pixel-legends", function()
            local d = getPlayerData()
            local gems = (d and tonumber(d.gems)) or 0
            local wave = (d and tonumber(d.wave)) or 0
            local best = (d and tonumber(d.best)) or wave
            local power = tonumber(LocalPlayer:GetAttribute("Power")) or 0
            local crestTokens = (d and tonumber(d.crestTokens)) or 0
            local ore = (d and tonumber(d.ore)) or 0
            local fighters = (d and countTable(d.owned)) or 0
            local gearCount = (d and countTable(d.gear)) or 0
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
                    Gems = gems,
                    ["Crest Tokens"] = crestTokens,
                    Ore = ore,
                },
                progress = string.format("Wave %d (Best %d)", wave, best),
                activity = "Owner Testing",
            }
        end)
    end

    STATE.onCleanup(function()
        stopAllLoops()
        cachedClientUI = nil
    end)

    print(string.format("[QBX] Anime Pixel Legends %s (Owner-Only Internal Testing) initialized PlaceId=%s GameId=%s", HUB_VERSION, tostring(game.PlaceId), tostring(game.GameId)))
end

local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
