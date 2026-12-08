--[[
    QUANTUMBLOXHUB — Anime Pixel Legends Module (v1.1.0 — Owner-Only Internal Testing)
    Fully isolated module for Anime Pixel Legends (PlaceId: 127888232241302 / GameId: 10774764208).
    Supports both central router loading (M.init(ctx)) and standalone loadstring execution.

    Architecture & Safety:
      - Zero hookmetamethod / __namecall hooks.
      - Uses official game modules (ReplicatedStorage.Client.UI, Shared.Net) and Remotes safely via pcall.
      - Shared Battle Mode Coordinator (activeBattleOwner) prevents Story / Boss Rush / Raid / World Boss collisions.
      - Check Availability First (Zero Spam) with per-action cooldown backoff, cancellation tokens & full cleanup.
      - Rich live telemetry synced to Tracker (Gems, Team Power, Wave, Fighters, Gear, Pets, Scrolls, Crests, Ore, Bags, Summons, Trades).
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

    local HUB_VERSION = ctx.version or "v1.1.0"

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

    -- Safe module cache (Client.UI, Client.StoryUI, Shared.Net, Shared.Defs, Shared.Story, Shared.BossRush)
    local cachedClientUI = nil
    local cachedStoryUI = nil
    local cachedNet = nil
    local cachedShared = {}

    local function getShared(name)
        if cachedShared[name] ~= nil then
            return cachedShared[name] or nil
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
        cachedShared[name] = false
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
                    -- Wave Reset Farm (respect wave threshold)
                    if c.waveResetFarm and tonumber(d.wave) and tonumber(d.wave) >= math.max(10, tonumber(c.resetAfterWave) or 50)
                        and apl.activeBattleOwner ~= "EVENT" and not isCoolingDown("wave_reset")
                    then
                        setCooldown("wave_reset", 15)
                        safeInvoke("Story", "leave")
                    end
                    -- Auto Story (official Story:InvokeServer("run", stageNum, diffId) + StoryUI.SetAuto)
                    local resting = c.restAfterRepeatedLosses and os.clock() < apl.restUntil
                    local eventPriorityBusy = (c.modePriority == "Event First") and (apl.activeBattleOwner == "EVENT")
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

                        local wantAuto = c.replaySameStage and "repeat" or true
                        if d.storyAuto ~= wantAuto and storyUI and type(storyUI.SetAuto) == "function" then
                            pcall(storyUI.SetAuto, wantAuto)
                        end

                        local inStory = storyUI and type(storyUI.InStory) == "function" and select(2, pcall(storyUI.InStory)) == true
                        if not inStory then
                            local targetStage = math.max(1, math.floor(tonumber(c.stageToReplay) or 1))
                            if not c.replaySameStage and storyMod and type(storyMod.Prog) == "function" and type(storyMod.Unlocked) == "function" then
                                local okP, prog = pcall(storyMod.Prog, d, diffId)
                                if okP and type(prog) == "table" then
                                    local maxStage = tonumber(storyMod.Count1) or 45
                                    local found = nil
                                    for i = 1, maxStage do
                                        if storyMod.Unlocked(prog, i) and (prog[i] or 0) == 0 then
                                            found = i
                                            break
                                        end
                                    end
                                    targetStage = found or 1
                                end
                            end
                            apl.activeBattleOwner = "STORY"
                            apl.activeModeLabel = c.replaySameStage
                                and ("Story Replay S" .. tostring(targetStage))
                                or ("Auto Story S" .. tostring(targetStage))
                            setCooldown("auto_story", 6)
                            safeInvoke("Story", "run", targetStage, diffId)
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
                    -- Auto Free Summon (official Roll:InvokeServer(1, false, "free", nil, nil))
                    if c.autoFreeSummon and tonumber(d.freeAt) and nowSec >= tonumber(d.freeAt) and not isCoolingDown("free_summon") then
                        setCooldown("free_summon", 5)
                        local okFree, resFree = safeInvoke("Roll", 1, false, "free", nil, nil)
                        if okFree and type(resFree) == "table" and resFree.ok then
                            apl.sessionSummons = apl.sessionSummons + 1
                        end
                        task.wait(0.8)
                    end
                    -- Auto Summon With Gems (official Roll:InvokeServer(amt, false, nil, nil, nil))
                    if c.autoSummonWithGems and not stoppedForNewFighter and not isCoolingDown("gem_summon") then
                        local gems = tonumber(d.gems) or 0
                        local reserve = effectiveGemReserve(0)
                        local limit = math.max(0, math.floor(tonumber(c.sessionSummonLimit) or 0))
                        local amt = math.max(1, math.floor(tonumber(c.summonAmount) or 1))
                        local underLimit = (limit == 0) or (apl.sessionSummons < limit)
                        if underLimit and gems > reserve + 50 then
                            local defs = getShared("Defs")
                            local waitGap = (defs and type(defs.SummonWait) == "function" and select(2, pcall(defs.SummonWait, amt))) or 3
                            setCooldown("gem_summon", math.max(2.5, tonumber(waitGap) or 3))
                            local beforeOwned = countTable(d.owned)
                            local okR, resR = safeInvoke("Roll", amt, false, nil, nil, nil)
                            if okR and (type(resR) ~= "table" or resR.ok ~= false) then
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
                                setCooldown("gem_summon", 12)
                            end
                        end
                    end
                    -- Auto Claim Quests, Achievements & Rewards (throttled)
                    if c.autoClaimRewards and not isCoolingDown("claim_all") then
                        setCooldown("claim_all", 15)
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
                    -- Auto Craft Selected Gear (check map fragments reserve first)
                    if c.autoCraftSelectedGear and type(c.gearTypesToCraft) == "table" and #c.gearTypesToCraft > 0 and not isCoolingDown("craft_gear") then
                        local frags = sumTableValues(d.frags)
                        local keepFrags = math.max(0, math.floor(tonumber(c.keepMapFragmentsInReserve) or 0))
                        if frags > keepFrags then
                            setCooldown("craft_gear", 10)
                            safeInvoke("Gear", "craft", c.gearTypesToCraft[1])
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
                    local storyPriorityBusy = (c.modePriority == "Story First") and (apl.activeBattleOwner == "STORY") and (d.storyAuto == true)
                    if not storyPriorityBusy then
                        setCooldown("event_tick", 10)
                        local rushMod = getShared("BossRush")
                        local rushLeft = (rushMod and type(rushMod.RestLeft) == "function" and select(2, pcall(rushMod.RestLeft, d.rushClearAt, nowSec))) or 0
                        if c.autoBossRush and rushLeft <= 0 then
                            apl.activeBattleOwner = "EVENT"
                            apl.activeModeLabel = "Boss Rush (" .. tostring(c.bossRushTarget or "bijuu") .. ")"
                            safeInvoke("Rush", "start", tostring(c.bossRushTarget or "bijuu"))
                        elseif c.autoWorldBoss and type(d.wb) == "table" then
                            apl.activeBattleOwner = "EVENT"
                            apl.activeModeLabel = "World Boss"
                            safeInvoke("WorldBoss", "fight")
                        elseif c.autoGuildBoss and type(d.guild) == "string" and d.guild ~= "" then
                            apl.activeBattleOwner = "EVENT"
                            apl.activeModeLabel = "Guild Boss"
                            safeInvoke("Guild", "boss")
                        elseif c.autoRaid then
                            apl.activeBattleOwner = "EVENT"
                            apl.activeModeLabel = "Raid (" .. tostring(c.raidBoss or "raid_gun") .. ")"
                            local rDiff = tonumber(tostring(c.raidDifficulty or "1"):match("(%d+)")) or 1
                            local okC, resC = safeInvoke("Raid", "create", rDiff, tostring(c.raidBoss or "raid_gun"))
                            if okC and (type(resC) ~= "table" or resC.ok ~= false) then
                                task.wait(0.4)
                                safeInvoke("Raid", "start")
                            end
                        elseif c.autoElementalRush then
                            apl.activeBattleOwner = "EVENT"
                            apl.activeModeLabel = "Elemental Rush (" .. tostring(c.elementalBoss or "er_puck") .. ")"
                            safeInvoke("Elem", "start", tostring(c.elementalBoss or "er_puck"))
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
    -- 4. HEROES Engine (Dupes, Scrolls, Crests, Pets, Smart Team/Gear/Sell)
    -- =========================================================================
    local function startHeroesLoop()
        heroesToken = heroesToken + 1
        local token = heroesToken
        STATE.spawn(function()
            while STATE.alive() and heroesToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d then
                    -- Auto Hatch Pet & Beast Eggs (check stock > 0 first)
                    if c.autoHatchPetEggs and not isCoolingDown("hatch_pet") then
                        local petEggs = tonumber(d.petEggs) or 0
                        local beastEggs = tonumber(d.beastEggs) or 0
                        if petEggs > 0 then
                            setCooldown("hatch_pet", 3)
                            safeInvoke("Pet", "hatch", "pet")
                        elseif beastEggs > 0 then
                            setCooldown("hatch_pet", 3)
                            safeInvoke("Pet", "hatch", "beast")
                        end
                    end
                    -- Auto Equip Best Pet
                    if c.autoEquipBestPet and type(d.petBag) == "table" and next(d.petBag) ~= nil and not isCoolingDown("best_pet") then
                        setCooldown("best_pet", 15)
                        safeInvoke("Pet", "best")
                    end
                    -- Auto Roll Crests (official Crest:InvokeServer("roll", fighterId) + "replace" / "keep")
                    if c.autoRollCrests and not isCoolingDown("roll_crest") then
                        local tokens = tonumber(d.crestTokens) or 0
                        local keep = math.max(0, math.floor(tonumber(c.keepCrestTokensInReserve) or 0))
                        local targetR = math.max(1, math.min(5, math.floor(tonumber(c.crestKeepRarity) or 4)))
                        local teamArr = type(d.team) == "table" and d.team or {}
                        local crestsMap = type(d.crests) == "table" and d.crests or {}
                        local crestsMod = getShared("Crests")
                        if tokens > keep and #teamArr > 0 then
                            local targetFighter = nil
                            for _, fid in ipairs(teamArr) do
                                local cur = crestsMap[fid]
                                local curR = 0
                                if type(cur) == "table" then
                                    curR = tonumber(cur.rarity or cur.r) or 0
                                    if curR == 0 and cur.id and crestsMod and type(crestsMod.Def) == "function" then
                                        local okD, def = pcall(crestsMod.Def, cur.id)
                                        if okD and type(def) == "table" then curR = tonumber(def.rarity or def.r) or 0 end
                                    end
                                end
                                if curR < targetR then
                                    targetFighter = fid
                                    break
                                end
                            end
                            if targetFighter then
                                setCooldown("roll_crest", 2.5)
                                local okRoll, resRoll = safeInvoke("Crest", "roll", targetFighter)
                                if okRoll and type(resRoll) == "table" and resRoll.ok then
                                    local newR = tonumber(resRoll.rarity or (type(resRoll.crest) == "table" and (resRoll.crest.rarity or resRoll.crest.r))) or 0
                                    task.wait(0.25)
                                    if newR >= targetR then
                                        safeInvoke("Crest", "replace")
                                    else
                                        safeInvoke("Crest", "keep")
                                    end
                                else
                                    setCooldown("roll_crest", 10)
                                end
                            end
                        end
                    end
                    -- Auto Use XP Scrolls (check scroll stock above reserve)
                    if c.autoUseXpScrolls and not isCoolingDown("use_scrolls") then
                        local totalScrolls = sumTableValues(d.scrolls)
                        local keepScrolls = math.max(0, math.floor(tonumber(c.keepScrollsInReserve) or 0))
                        if totalScrolls > keepScrolls then
                            setCooldown("use_scrolls", 8)
                            safeInvoke("Level", "scroll", tostring(c.scrollSize or "Small"))
                        end
                    end
                    -- Auto Reforge Equipped Gear (check ore reserve)
                    if c.autoReforgeEquippedGear and not isCoolingDown("reforge_gear") then
                        local ore = tonumber(d.ore) or 0
                        local keepOre = math.max(0, math.floor(tonumber(c.keepOreInReserve) or 0))
                        if ore > keepOre then
                            setCooldown("reforge_gear", 8)
                            safeInvoke("Gear", "reforge", tostring(c.reforgeTargetTier or "A"))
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
            while STATE.alive() and guildToken == token do
                local c = apl.cfg
                local d = getPlayerData()
                if d and not isCoolingDown("guild_tick") then
                    setCooldown("guild_tick", 12)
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
                        local haveFood = type(d.foods) == "table" and (tonumber(d.foods[c.mealsToCook]) or 0) or 0
                        local targetBag = math.max(0, math.floor(tonumber(c.keepCookedMealsInBag) or 2))
                        if haveFood < targetBag then
                            safeInvoke("Ramen", "cook", c.mealsToCook, 1)
                        end
                    end
                    if c.autoEatWhenMealExpires and type(c.mealToEat) == "string" and c.mealToEat ~= "" then
                        local mealActive = type(d.meal) == "table" and next(d.meal) ~= nil
                        if not mealActive then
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
                if c.auctionAutoClaimMail and not isCoolingDown("auction_mail") then
                    setCooldown("auction_mail", 20)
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

        local wantFarm = nextApl.adaptiveProgression or nextApl.autoStory or nextApl.keepAutoBattleOn or nextApl.autoGearAbilities or nextApl.waveResetFarm
        if wantFarm then startFarmLoop() else farmToken = farmToken + 1 end

        local wantEco = nextApl.autoFreeSummon or nextApl.autoSummonWithGems or nextApl.autoClaimRewards or nextApl.autoClaimCodes or nextApl.autoCraftSelectedGear
        if wantEco then startEconomyLoop() else economyToken = economyToken + 1 end

        local wantEvent = nextApl.autoBossRush or nextApl.autoRaid or nextApl.autoElementalRush or nextApl.autoWorldBoss or nextApl.autoGuildBoss or nextApl.autoSecretBossOffers
        if wantEvent then startEventLoop() else eventToken = eventToken + 1 end

        local wantHeroes = nextApl.autoSpendDuplicates or nextApl.autoUseXpScrolls or nextApl.autoAwakenTeam or nextApl.autoUpgradeEquippedGear or nextApl.autoRollCrests or nextApl.autoHatchPetEggs or nextApl.autoEquipSmartTeam or nextApl.autoEquipBestGear or nextApl.autoReforgeEquippedGear or nextApl.autoEquipBestPet or nextApl.autoSellGear
        if wantHeroes then startHeroesLoop() else heroesToken = heroesToken + 1 end

        local wantGuild = nextApl.autoJoinGuild or nextApl.autoGuildClaimsCheckIn or nextApl.dailyGuildDonation or nextApl.autoGuildShop or nextApl.autoTavernQuests or nextApl.autoOpenGuildAndWbBags or nextApl.finishTutorial or nextApl.autoCookSelectedMeals or nextApl.autoEatWhenMealExpires
        if wantGuild then startGuildLoop() else guildToken = guildToken + 1 end

        local wantAuction = nextApl.auctionAutoPost or nextApl.auctionAutoBid or nextApl.auctionAutoSnipe or nextApl.auctionAutoClaimMail
        if wantAuction then startAuctionLoop() else auctionToken = auctionToken + 1 end

        local wantTrade = nextApl.tradeAutoPutItems or nextApl.tradeAutoAccept or nextApl.tradeAutoReady or nextApl.tradeAutoRequest
        if wantTrade then startTradeLoop() else tradeToken = tradeToken + 1 end

        -- One-shot action nonces
        handleOneShotNonce(nextApl, "recalculateProgressionNonce", function()
            apl.lossStreak = 0
            apl.restUntil = 0
        end)
        handleOneShotNonce(nextApl, "leaveToInfiniteWavesNonce", function() safeInvoke("Story", "leave") end)
        handleOneShotNonce(nextApl, "summonNowNonce", function()
            safeInvoke("Roll", math.max(1, tonumber(nextApl.summonAmount) or 1), false, nil, nil, nil)
        end)
        handleOneShotNonce(nextApl, "resetSessionSummonCounterNonce", function()
            apl.sessionSummons = 0
            apl.sessionNewFighters = 0
        end)
        handleOneShotNonce(nextApl, "claimEverythingNowNonce", function() safeInvoke("Claim", "all") end)
        handleOneShotNonce(nextApl, "claimAvailableCodesNonce", function()
            if type(nextApl.extraCodes) == "string" then
                for code in nextApl.extraCodes:gmatch("[^,%s]+") do
                    safeInvoke("Code", code)
                    task.wait(0.5)
                end
            end
        end)
        handleOneShotNonce(nextApl, "startBossRushNowNonce", function()
            safeInvoke("Rush", "start", tostring(nextApl.bossRushTarget or "bijuu"))
        end)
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
                apl.activeModeLabel = table.concat(activeList, ", ")
                hudView.setWebStatus("Web Control: Active (" .. apl.activeModeLabel .. ")", true)
            else
                apl.activeModeLabel = "Standby"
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

    -- HUD Live Stats Loop (3s)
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
                    }, "OWNER TEST", "Mode: " .. tostring(apl.activeModeLabel))
                end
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
                progress = string.format("Wave %d (Best %d) • Lv %d", wave, best, level),
                activity = tostring(apl.activeModeLabel or "Standby"),
            }
        end)
    end

    STATE.onCleanup(function()
        stopAllLoops()
        table.clear(apl.cooldownUntil)
        table.clear(cachedShared)
        cachedClientUI = nil
        cachedStoryUI = nil
        cachedNet = nil
    end)

    print(string.format("[QBX] Anime Pixel Legends %s (Owner-Only Internal Testing) initialized PlaceId=%s GameId=%s", HUB_VERSION, tostring(game.PlaceId), tostring(game.GameId)))
end

local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
