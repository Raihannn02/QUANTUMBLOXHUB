-- QUANTUMBLOXHUB — Anime Pixel Legends W Service SDK Automation Engine (Full Feature Parity)

local S = require("./state")
local DATA = S.DATA

local F = {}

local function listContains(list, val)
    if type(list) ~= "table" or not val then
        return false
    end
    local q = string.lower(tostring(val))
    for _, v in ipairs(list) do
        if string.lower(tostring(v)) == q then
            return true
        end
    end
    return false
end

local function sumValues(t)
    if type(t) ~= "table" then
        return 0
    end
    local total = 0
    for _, v in pairs(t) do
        total = total + (tonumber(v) or 0)
    end
    return total
end

local function computePriorityRoster(d)
    local teamArr = type(d.team) == "table" and d.team or {}
    local scored = {}
    if type(d.owned) == "table" then
        for fid, grade in pairs(d.owned) do
            local dupes = type(d.dupes) == "table" and (tonumber(d.dupes[fid]) or 0) or 0
            local evo = type(d.evo) == "table" and d.evo[fid] == true and 500 or 0
            table.insert(scored, { id = fid, score = (tonumber(grade) or 1) * 100 + dupes * 5 + evo })
        end
    end
    table.sort(scored, function(a, b) return a.score > b.score end)
    local maxSlots = math.max(4, #teamArr)
    local best = {}
    local seen = {}
    for i = 1, math.min(maxSlots, #scored) do
        table.insert(best, scored[i].id)
        seen[scored[i].id] = true
    end
    local roster = {}
    for _, id in ipairs(best) do table.insert(roster, id) end
    for _, id in ipairs(teamArr) do
        if not seen[id] then
            seen[id] = true
            table.insert(roster, id)
        end
    end
    return best, roster
end

local function runAutoTutorial(d)
    local tutVal = tonumber(d.tut) or 0
    if tutVal >= 2 or S.isCooling("finish_tutorial") then
        return
    end
    S.setCooldown("finish_tutorial", 8)
    S.setStatus("Completing Tutorial")
    if tutVal < 1 then
        local okP, resP = S.safeInvoke("Tutorial", "pull")
        if okP and type(resP) == "table" and resP.ok then
            d.tut = 1
            api.wait(0.35)
        end
    end
    if (tonumber(d.tut) or 0) < 2 then
        local okD, resD = S.safeInvoke("Tutorial", "done")
        if okD and type(resD) == "table" and resD.ok then
            d.tut = 2
        else
            S.setCooldown("finish_tutorial", 15)
        end
    end
end

function F.redeemCodes(forceRetry)
    local d = S.d
    if forceRetry then
        table.clear(S.codeReqLevel)
        for k, st in pairs(S.redeemedCodes) do
            if st ~= "claimed" then
                S.redeemedCodes[k] = nil
            end
        end
    end
    local candidates = {}
    local seen = {}
    local function addCode(raw)
        if type(raw) ~= "string" then return end
        local up = string.upper(S.trim(raw))
        if up ~= "" and #up <= 20 and not seen[up] then
            seen[up] = true
            table.insert(candidates, up)
        end
    end
    for _, bc in ipairs(DATA.BUILTIN_CODES) do
        addCode(bc)
    end
    local okLv, lvAttr = pcall(api.get_attribute, S.lp, "Level")
    local curLv = tonumber(d.level) or (okLv and tonumber(lvAttr)) or 1
    for _, code in ipairs(candidates) do
        local st = S.redeemedCodes[code]
        local reqLv = tonumber(S.codeReqLevel[code]) or 0
        if not st and (reqLv == 0 or curLv >= reqLv) then
            local okC, resC = S.safeInvoke("Code", code)
            if okC and type(resC) == "table" and resC.ok == true then
                S.redeemedCodes[code] = "claimed"
                S.codeReqLevel[code] = nil
            elseif okC and type(resC) == "table" and type(resC.msg) == "string" then
                local low = string.lower(resC.msg)
                local needed = tonumber(low:match("level%s+(%d+)"))
                if needed and needed > curLv then
                    S.codeReqLevel[code] = needed
                else
                    S.redeemedCodes[code] = "permanent"
                end
            else
                S.redeemedCodes[code] = "permanent"
            end
            api.wait(0.7)
        end
    end
end

local function stepStarterAndFarm(d)
    if S.isAplEnabled("finishTutorial", config.FinishTutorial) then
        runAutoTutorial(d)
    end
    if S.isAplEnabled("autoClaimCodes", config.AutoClaimCodes) and not S.isCooling("auto_codes") then
        S.setCooldown("auto_codes", 25)
        F.redeemCodes(false)
    end

    if S.isAplEnabled("keepAutoBattleOn", config.AutoBattle) and d.auto == false and not S.isCooling("auto_battle") then
        S.setCooldown("auto_battle", 4)
        S.safeFire("Setting", "auto", true)
    end
    local wantSpeed = math.max(1, math.min(5, math.floor(tonumber(S.getAplVal("battleSpeed", config.BattleSpeed)) or 2)))
    if (S.isAplEnabled("keepAutoBattleOn", config.AutoBattle) or S.isAplEnabled("autoStory", config.AutoStory))
        and tonumber(d.speed) and d.speed ~= wantSpeed and not S.isCooling("battle_speed")
    then
        S.setCooldown("battle_speed", 6)
        S.safeFire("Setting", "speed", wantSpeed)
    end
    if S.isAplEnabled("autoGearAbilities", true) and not S.isCooling("gear_ability") then
        S.setCooldown("gear_ability", 8)
        S.safeFire("GearAbility")
    end

    -- Auto Revive / Retry Defeat
    if (S.pendingDefeat or d.defeated == true) and (S.isAplEnabled("retryDefeat", config.RetryDefeat) or S.isAplEnabled("useOwnedReviveTokens", false)) and not S.isCooling("revive_check") then
        local revTokens = tonumber(d.reviveTokens) or 0
        local keepRev = math.max(0, math.floor(tonumber(S.getAplVal("keepReviveTokens", 0)) or 0))
        if S.isAplEnabled("useOwnedReviveTokens", false) and revTokens > keepRev then
            S.setCooldown("revive_check", 6)
            S.safeInvoke("Revive", "token")
            S.pendingDefeat = false
        elseif S.isAplEnabled("retryDefeat", config.RetryDefeat) then
            S.lossStreak = S.lossStreak + 1
            local maxLosses = math.max(1, math.floor(tonumber(S.getAplVal("lossesBeforeRest", 3)) or 3))
            if S.isAplEnabled("restAfterRepeatedLosses", true) and S.lossStreak >= maxLosses then
                S.restUntil = api.now() + math.max(10, tonumber(S.getAplVal("restDurationSec", 45)) or 45)
                S.lossStreak = 0
                S.setCooldown("revive_check", 10)
                S.safeInvoke("Revive", "giveup")
            else
                S.setCooldown("revive_check", 6)
                S.safeInvoke("Revive", "again")
            end
            S.pendingDefeat = false
        end
    end

    local waveThreshold = 50
    if S.isAplEnabled("waveResetFarm", config.WaveResetFarm) and (tonumber(d.wave) or 0) >= waveThreshold and S.activeBattleOwner ~= "EVENT" and not S.isCooling("wave_reset") then
        S.setCooldown("wave_reset", 15)
        S.safeInvoke("Story", "leave")
    end

    local resting = S.isAplEnabled("restAfterRepeatedLosses", true) and api.now() < S.restUntil
    if S.isAplEnabled("autoStory", config.AutoStory) and not resting and S.activeBattleOwner ~= "EVENT" and not S.isCooling("auto_story") then
        local diffKey = string.lower(tostring(S.getAplVal("storyDifficulty", config.StoryDifficulty or "Normal")))
        local diffId = DATA.DIFF_MAP[diffKey] or 1
        local replay = S.isAplEnabled("replaySameStage", false)
        local targetStage = math.max(1, math.floor(tonumber(S.getAplVal("stageToReplay", 1)) or 1))
        if not replay and type(d.story) == "table" and type(d.story[diffId]) == "table" then
            local prog = d.story[diffId]
            local nextIdx = 1
            for i = 1, 60 do
                if (tonumber(prog[i]) or 0) > 0 then
                    nextIdx = i + 1
                else
                    break
                end
            end
            targetStage = nextIdx
        end
        local wantStoryAuto = replay and "repeat" or true
        if d.storyAuto ~= wantStoryAuto and not S.isCooling("story_auto_set") then
            S.setCooldown("story_auto_set", 8)
            S.safeFire("Setting", "storyAuto", wantStoryAuto)
        end
        S.setCooldown("auto_story", 12)
        if not d.inStory then
            local okS, resS = S.safeInvoke("Story", "start", targetStage, diffId)
            if okS and type(resS) == "table" and resS.ok then
                S.activeBattleOwner = "STORY"
                S.activeModeLabel = "Story S" .. tostring(targetStage)
            elseif not replay and targetStage > 1 then
                local fallbackStage = targetStage - 1
                local okFb, resFb = S.safeInvoke("Story", "start", fallbackStage, diffId)
                if okFb and type(resFb) == "table" and resFb.ok then
                    S.activeBattleOwner = "STORY"
                    S.activeModeLabel = "Story S" .. tostring(fallbackStage)
                else
                    S.setCooldown("auto_story", 25)
                end
            else
                S.setCooldown("auto_story", 25)
            end
        else
            S.activeBattleOwner = "STORY"
            S.activeModeLabel = "Story S" .. tostring(targetStage)
        end
    end
end

local function stepEconomyAndEvents(d)
    local nowSec = tonumber(d.now) or api.time()

    if S.isAplEnabled("autoFreeSummon", config.AutoFreeSummon) and tonumber(d.freeAt) and nowSec >= tonumber(d.freeAt) and not S.isCooling("free_summon") then
        S.setCooldown("free_summon", 8)
        S.setStatus("Free Summoning")
        local okFree, resFree = S.safeInvoke("Roll", 10, nil, "free", nil, nil)
        if okFree and type(resFree) == "table" and resFree.ok then
            S.sessionSummons = S.sessionSummons + 10
            S.setStat("Summons", S.sessionSummons)
            pcall(api.report_item, "Free Summon x10", "Summon", 0, 10)
        end
    end

    if S.isAplEnabled("autoSummonWithGems", config.AutoSummonWithGems) and not S.isCooling("gem_summon") then
        local gems = tonumber(d.gems) or 0
        local reserve = S.effectiveGemReserve(0)
        local isDivineFocus = S.getProgressMode() == "Summon Focus (Divine & Secret)"
        local amt = isDivineFocus and 10 or math.max(1, math.floor(tonumber(S.getAplVal("summonAmount", config.SummonAmount)) or 10))
        local limit = math.max(0, math.floor(tonumber(S.getAplVal("sessionSummonLimit", 0)) or 0))
        -- Normal tier (100 Gems/pull = 1,000 per 10x) yields the highest Divine (Soul King) & Secret rolls per Gem
        local wantTier = isDivineFocus and "normal" or string.lower(tostring(S.getAplVal("luckTier", "Normal")))
        local tierId = (wantTier:find("diamond") and "diamond") or (wantTier:find("gold") and "gold") or "normal"
        local bannerChoice = isDivineFocus and "limited" or string.lower(tostring(S.getAplVal("summonBanner", config.SummonBanner or "Limited")))
        local bannerId = (bannerChoice == "limited") and S.getAplVal("limitedBanner", nil) or nil
        if type(bannerId) == "string" and string.lower(bannerId):find("auto") then
            bannerId = nil
        end
        local costEstimate = amt * (tierId == "diamond" and 7500 or (tierId == "gold" and 1500 or 100))
        if (limit == 0 or S.sessionSummons < limit) and gems >= (reserve + costEstimate) then
            S.setCooldown("gem_summon", 5)
            S.setStatus(isDivineFocus and "Summon Focus (Divine/Secret)" or ("Summoning x" .. tostring(amt)))
            local okR, resR = S.safeInvoke("Roll", amt, bannerId, nil, nil, tierId)
            if okR and type(resR) == "table" and resR.ok then
                S.sessionSummons = S.sessionSummons + amt
                S.setStat("Summons", S.sessionSummons)
                pcall(api.report_item, "Gem Summon x" .. tostring(amt), "Summon", 0, amt)
            else
                S.setCooldown("gem_summon", 12)
            end
        end
    end

    if S.isAplEnabled("autoClaimRewards", config.AutoClaimRewards) and not S.isCooling("claim_all") then
        S.setCooldown("claim_all", 35)
        S.safeInvoke("Claim", "all")
        api.wait(0.2)
        S.safeInvoke("Claim", "daily")
        api.wait(0.2)
        S.safeInvoke("Claim", "bonus")
        api.wait(0.2)
        S.safeInvoke("Claim", "offline")
    end

    if S.isAplEnabled("autoCraftSelectedGear", config.AutoCraftGear) and not S.isCooling("craft_gear") then
        local gearTypes = S.getAplVal("gearTypesToCraft", { "weapon" })
        local frags = sumValues(d.frags)
        local keepFrags = math.max(0, math.floor(tonumber(S.getAplVal("keepMapFragmentsInReserve", 0)) or 0))
        if type(gearTypes) == "table" and #gearTypes > 0 and frags > keepFrags and S.countTable(d.gear) < 95 then
            S.setCooldown("craft_gear", 15)
            S.safeInvoke("Gear", "craft", tostring(gearTypes[1]))
        end
    end

    -- Event Loop (with 180s stale EVENT guard so Story never locks permanently)
    if S.activeBattleOwner == "EVENT" and S.eventStartedAt and (api.now() - S.eventStartedAt) > 180 then
        S.activeBattleOwner = nil
    end
    if not S.isCooling("event_tick") then
        S.setCooldown("event_tick", 12)
        if S.isAplEnabled("autoBossRush", config.AutoBossRush) then
            local okBr, resBr = S.safeInvoke("Rush", "start", "bijuu")
            if okBr and type(resBr) == "table" and resBr.ok then
                S.eventStartedAt = api.now()
                S.activeBattleOwner = "EVENT"
                S.activeModeLabel = "Boss Rush"
            end
        elseif S.isAplEnabled("autoWorldBoss", config.AutoWorldBoss) and type(d.wb) == "table" then
            S.safeInvoke("WorldBoss", "fight")
            S.activeModeLabel = "World Boss"
        elseif S.isAplEnabled("autoGuildBoss", config.AutoGuildBoss) and type(d.guild) == "string" and d.guild ~= "" then
            S.safeInvoke("Guild", "bossstart")
            S.activeModeLabel = "Guild Boss"
        elseif S.isAplEnabled("autoRaid", config.AutoRaid) then
            local rDiff = tonumber(tostring(S.getAplVal("raidDifficulty", "1")):match("(%d+)")) or 1
            local okC = S.safeInvoke("Raid", "create", rDiff, tostring(S.getAplVal("raidBoss", "raid_gun")))
            if okC then
                api.wait(0.35)
                S.safeInvoke("Raid", "start")
                S.activeModeLabel = "Raids"
            end
        elseif S.isAplEnabled("autoElementalRush", config.AutoElementalRush) then
            S.safeInvoke("Elem", "start", tostring(S.getAplVal("elementalBoss", "er_puck")))
            S.activeModeLabel = "Elemental Rush"
        elseif S.isAplEnabled("autoSecretBossOffers", config.AutoSecretBoss) then
            S.safeInvoke("Secret", "hold")
        end
    end
end

local function stepHeroes(d)
    local teamArr = type(d.team) == "table" and d.team or {}
    local bestTeam, priorityRoster = computePriorityRoster(d)

    if S.isAplEnabled("autoEquipSmartTeam", config.AutoEquipSmartTeam) and #bestTeam > 0 and not S.isCooling("smart_team") then
        S.setCooldown("smart_team", 25)
        local curSet = {}
        for _, fid in ipairs(teamArr) do curSet[fid] = true end
        local diff = (#bestTeam ~= #teamArr)
        if not diff then
            for _, fid in ipairs(bestTeam) do
                if not curSet[fid] then diff = true break end
            end
        end
        if diff then
            S.safeFire("SetTeam", bestTeam)
        end
    end

    if S.isAplEnabled("autoSpendDuplicates", config.AutoSpendDupes) and type(d.dupes) == "table" and not S.isCooling("spend_dupes") then
        local keep = math.max(0, math.floor(tonumber(S.getAplVal("keepDuplicatesPerFighter", 0)) or 0))
        for _, fid in ipairs(priorityRoster) do
            local cnt = tonumber(d.dupes[fid]) or 0
            local curGrade = type(d.owned) == "table" and tonumber(d.owned[fid]) or 0
            if cnt > keep and curGrade > 0 and curGrade < 5 then
                S.setCooldown("spend_dupes", 3)
                S.safeInvoke("Level", "dupe", fid)
                break
            end
        end
    end

    if (S.isAplEnabled("autoUseXpScrolls", config.AutoUseXpScrolls) or S.isAplEnabled("trainFutureUpgradeWithScrolls", false)) and type(d.scrolls) == "table" and #priorityRoster > 0 and not S.isCooling("use_scrolls") then
        local keep = math.max(0, math.floor(tonumber(S.getAplVal("keepScrollsInReserve", 0)) or 0))
        for _, sid in ipairs({ "s", "m", "l" }) do
            local have = tonumber(d.scrolls[sid]) or 0
            if have > keep then
                S.setCooldown("use_scrolls", 3)
                S.safeInvoke("Level", "scroll", priorityRoster[1], sid, math.min(10, have - keep))
                break
            end
        end
    end

    -- Awaken & Craft Medals
    if (S.isAplEnabled("autoAwakenTeam", config.AutoAwakenTeam) or S.isAplEnabled("autoCraftAwakeningMedals", false)) and #priorityRoster > 0 and not S.isCooling("awaken_team") then
        S.setCooldown("awaken_team", 12)
        for _, fid in ipairs(priorityRoster) do
            if not (type(d.evo) == "table" and d.evo[fid] == true) then
                local hasMedal = type(d.medals) == "table" and (tonumber(d.medals[fid]) or 0) > 0
                if hasMedal and S.isAplEnabled("autoAwakenTeam", config.AutoAwakenTeam) then
                    S.safeInvoke("Evolve", fid)
                    break
                elseif S.isAplEnabled("autoCraftAwakeningMedals", false) and (tonumber(d.ore) or 0) > (tonumber(S.getAplVal("keepOreInReserve", 0)) or 0) then
                    S.safeInvoke("Evolve", fid, "craftmedal")
                    break
                end
            end
        end
    end

    -- Auto Equip Best Gear (includes bench unequip)
    if S.isAplEnabled("autoEquipBestGear", config.AutoEquipBestGear) and type(d.gear) == "table" and #teamArr > 0 and not S.isCooling("best_gear") then
        S.setCooldown("best_gear", 10)
        local equipMap = type(d.equip) == "table" and d.equip or {}
        local teamSet = {}
        for _, fid in ipairs(teamArr) do teamSet[fid] = true end
        local unequippedBench = false
        for wearerFid, slots in pairs(equipMap) do
            if not teamSet[wearerFid] and type(slots) == "table" then
                for slotIdx, gid in pairs(slots) do
                    if type(gid) == "string" and gid ~= "" then
                        S.safeInvoke("Gear", "unequip", wearerFid, slotIdx)
                        unequippedBench = true
                        break
                    end
                end
                if unequippedBench then break end
            end
        end
        if not unequippedBench then
            local worn = {}
            for _, slots in pairs(equipMap) do
                if type(slots) == "table" then
                    for _, gid in pairs(slots) do
                        if type(gid) == "string" then worn[gid] = true end
                    end
                end
            end
            local free = {}
            for gid, g in pairs(d.gear) do
                if type(g) == "table" and not worn[gid] then
                    local sc = (tonumber(g.r) or 1) * 1000 + (tonumber(g.l) or 0) * 40
                    table.insert(free, { id = gid, sc = sc })
                end
            end
            table.sort(free, function(a, b) return a.sc > b.sc end)
            if free[1] then
                local bf = free[1]
                for _, fid in ipairs(teamArr) do
                    local slots = type(equipMap[fid]) == "table" and equipMap[fid] or {}
                    for slotIdx = 1, 2 do
                        local curGid = slots[slotIdx]
                        local curSc = -1
                        if curGid and curGid ~= "" and d.gear[curGid] then
                            local cg = d.gear[curGid]
                            curSc = (tonumber(cg.r) or 1) * 1000 + (tonumber(cg.l) or 0) * 40
                        end
                        if bf.sc > curSc then
                            S.safeInvoke("Gear", "equip", fid, slotIdx, bf.id)
                            return
                        end
                    end
                end
            end
        end
    end

    if S.isAplEnabled("autoUpgradeEquippedGear", config.AutoUpgradeGear) and type(d.equip) == "table" and type(d.gear) == "table" and not S.isCooling("upg_gear") then
        local gems = tonumber(d.gems) or 0
        local reserve = S.effectiveGemReserve(S.getAplVal("keepGemsForAutoUpgrades", 0))
        local targetLv = math.max(1, math.min(20, math.floor(tonumber(S.getAplVal("gearUpgradeTarget", 8)) or 8)))
        if gems > reserve then
            for _, fid in ipairs(teamArr) do
                local slots = d.equip[fid]
                if type(slots) == "table" then
                    for _, gid in pairs(slots) do
                        local g = d.gear[gid]
                        if type(g) == "table" and (tonumber(g.l) or 0) < targetLv then
                            S.setCooldown("upg_gear", 4)
                            S.safeInvoke("Gear", "upgrade", gid)
                            return
                        end
                    end
                end
            end
        end
    end

    -- Auto Reforge Equipped Gear (Resolves d.smithPending first with sub-stat check)
    if S.isAplEnabled("autoReforgeEquippedGear", false) and type(d.equip) == "table" and type(d.gear) == "table" and not S.isCooling("reforge_gear") then
        if type(d.smithPending) == "table" and d.smithPending.id then
            S.setCooldown("reforge_gear", 4)
            local pGear = d.gear[d.smithPending.id]
            local oldSum = type(pGear) == "table" and sumValues(pGear.s) or 0
            local newSum = sumValues(d.smithPending.s)
            local act = (newSum > oldSum) and "take" or "keep"
            local okRf, resRf = S.safeInvoke("Gear", act)
            if okRf and type(resRf) == "table" and resRf.ok then
                d.smithPending = nil
            else
                S.setCooldown("reforge_gear", 10)
            end
        else
            local ore = tonumber(d.ore) or 0
            local keepOre = math.max(0, math.floor(tonumber(S.getAplVal("keepOreInReserve", 0)) or 0))
            if ore > keepOre and #teamArr > 0 then
                for _, fid in ipairs(teamArr) do
                    local slots = type(d.equip[fid]) == "table" and d.equip[fid] or {}
                    for _, gid in pairs(slots) do
                        local g = d.gear[gid]
                        if type(g) == "table" and (tonumber(g.r) or 1) >= 3 and not S.isCooling("reforge_gid_" .. tostring(gid)) then
                            S.setCooldown("reforge_gear", 8)
                            S.setCooldown("reforge_gid_" .. tostring(gid), 20)
                            local okR, resR = S.safeInvoke("Gear", "reforge", gid)
                            if okR and type(resR) == "table" and resR.ok then
                                local pending = type(d.smithPending) == "table" and d.smithPending or (type(resR.res) == "table" and resR.res or nil)
                                local oldSum = sumValues(g.s)
                                local newSum = pending and sumValues(pending.s) or 0
                                api.wait(0.2)
                                S.safeInvoke("Gear", (newSum > oldSum) and "take" or "keep")
                                d.smithPending = nil
                            else
                                S.setCooldown("reforge_gid_" .. tostring(gid), 45)
                            end
                            return
                        end
                    end
                end
            end
        end
    end

    if (S.isAplEnabled("autoSellGear", config.AutoSalvageGear) or S.isAplEnabled("autoSalvageExtraGear", config.AutoSalvageGear)) and type(d.gear) == "table" and not S.isCooling("sell_gear") then
        local worn = {}
        if type(d.equip) == "table" then
            for _, slots in pairs(d.equip) do
                if type(slots) == "table" then
                    for _, gid in pairs(slots) do worn[gid] = true end
                end
            end
        end
        local rarities = S.getAplVal("gearSalvageRarities", S.getAplVal("gearRaritiesToSell", { "Common", "Rare" }))
        local keepUpgraded = S.getAplVal("keepUpgradedGear", true) == true
        local sellIds = {}
        for gid, g in pairs(d.gear) do
            if type(g) == "table" and not worn[gid] and not g.lk then
                if not (keepUpgraded and (tonumber(g.l) or 0) > 0) then
                    local rName = DATA.RARITY_NAMES[tonumber(g.r) or 1] or "Common"
                    if listContains(rarities, rName) then
                        table.insert(sellIds, gid)
                        if #sellIds >= 40 then break end
                    end
                end
            end
        end
        if #sellIds > 0 then
            S.setCooldown("sell_gear", 12)
            S.safeInvoke("Gear", "salvagemany", sellIds)
        else
            S.setCooldown("sell_gear", 20)
        end
    end

    -- Resolve Crest Pending safely + Roll Crests up to target rarity
    if S.isAplEnabled("autoRollCrests", config.AutoRollCrests) and not S.isCooling("roll_crest") then
        local function resolveCrestR(entry)
            if type(entry) == "number" then
                return entry
            elseif type(entry) == "string" and entry ~= "" then
                return tonumber(S.crestRarityById[entry]) or 0
            elseif type(entry) == "table" then
                local r = tonumber(entry.r or entry.rarity) or 0
                if r == 0 and type(entry.id) == "string" then
                    r = tonumber(S.crestRarityById[entry.id]) or 0
                end
                return r
            end
            return 0
        end
        local targetR = math.max(1, math.min(5, math.floor(tonumber(S.getAplVal("crestKeepRarity", config.CrestKeepRarity)) or 4)))
        local crestsMap = type(d.crests) == "table" and d.crests or {}
        if type(d.crestPending) == "table" and d.crestPending.k and d.crestPending.c then
            S.setCooldown("roll_crest", 2.5)
            local pFid = d.crestPending.k
            local oldR = resolveCrestR(crestsMap[pFid])
            local newR = resolveCrestR(d.crestPending.c)
            local act = (not crestsMap[pFid] or (newR > oldR and newR >= 1) or newR >= targetR) and "replace" or "keep"
            local okRes, resRes = S.safeInvoke("Crest", act)
            if okRes and type(resRes) == "table" and resRes.ok then
                if act == "replace" and d.crests then
                    d.crests[pFid] = d.crestPending.c
                end
                d.crestPending = nil
            else
                S.setCooldown("roll_crest", 8)
            end
        else
            local tokens = tonumber(d.crestTokens) or 0
            local keep = math.max(0, math.floor(tonumber(S.getAplVal("keepCrestTokensInReserve", 0)) or 0))
            if tokens > keep and #priorityRoster > 0 then
                for _, fid in ipairs(priorityRoster) do
                    local curR = resolveCrestR(crestsMap[fid])
                    if curR < targetR and not S.isCooling("crest_fid_" .. tostring(fid)) then
                        S.setCooldown("roll_crest", 3)
                        local okRoll, resRoll = S.safeInvoke("Crest", "roll", fid)
                        if okRoll and type(resRoll) == "table" and resRoll.ok then
                            local r = type(resRoll.res) == "table" and resRoll.res or resRoll
                            local rolledCrest = r.crest
                            local pickR = tonumber(r.rarity) or 0
                            if type(rolledCrest) == "string" and rolledCrest ~= "" and pickR > 0 then
                                S.crestRarityById[rolledCrest] = pickR
                            end
                            if r.pending or type(d.crestPending) == "table" then
                                local pickAct = (not crestsMap[fid] or pickR > curR or pickR >= targetR) and "replace" or "keep"
                                local okPick, resPick = S.safeInvoke("Crest", pickAct)
                                if okPick and type(resPick) == "table" and resPick.ok then
                                    d.crestPending = nil
                                    if pickAct == "replace" and d.crests and rolledCrest then
                                        d.crests[fid] = rolledCrest
                                    end
                                end
                            elseif type(rolledCrest) == "string" and not r.skipped and not r.same then
                                if d.crests then
                                    d.crests[fid] = rolledCrest
                                end
                            end
                        else
                            S.setCooldown("roll_crest", 10)
                            S.setCooldown("crest_fid_" .. tostring(fid), 15)
                        end
                        break
                    end
                end
            end
        end
    end

    if S.isAplEnabled("autoHatchPetEggs", config.AutoHatchPets) and not S.isCooling("hatch_pet") then
        local pe = tonumber(d.petEggs) or 0
        local be = tonumber(d.beastEggs) or 0
        if pe > 0 then
            S.setCooldown("hatch_pet", 4)
            S.safeInvoke("Pet", "hatch", math.min(10, pe))
        elseif be > 0 then
            S.setCooldown("hatch_pet", 4)
            S.safeInvoke("Pet", "beast", math.min(10, be))
        end
    end

    if S.isAplEnabled("autoEquipBestPet", config.AutoEquipBestPet) and type(d.petBag) == "table" and not S.isCooling("best_pet") then
        S.setCooldown("best_pet", 20)
        local bestId, bestSc = nil, -1
        for pid, p in pairs(d.petBag) do
            if type(p) == "table" then
                local sc = (tonumber(p.r) or 1) * 1000 + (tonumber(p.st) or 0) * 100 + (p.sh and 250 or 0)
                if sc > bestSc then bestSc = sc; bestId = pid end
            end
        end
        if bestId and bestId ~= d.petId then
            S.safeInvoke("Pet", "equip", bestId)
        end
    end

    if S.isAplEnabled("autoFuseLowRarityPets", config.AutoFusePets) and type(d.petBag) == "table" and type(d.petId) == "string" and not S.isCooling("fuse_pets") then
        S.setCooldown("fuse_pets", 12)
        local tp = d.petBag[d.petId]
        if type(tp) == "table" and (tonumber(tp.st) or 0) < 5 then
            local rarFilter = S.getAplVal("petFuseFodderRarities", { "Common", "Rare" })
            for pid, p in pairs(d.petBag) do
                if pid ~= d.petId and type(p) == "table" and not p.lk and not p.sh and p.id == tp.id then
                    local rName = DATA.PET_RARITY_NAMES[tonumber(p.r) or 1] or "Common"
                    if listContains(rarFilter, rName) then
                        S.safeInvoke("Pet", "fuse", d.petId, pid)
                        break
                    end
                end
            end
        end
    end

    if S.isAplEnabled("autoSellLowRarityPets", false) and type(d.petBag) == "table" and not S.isCooling("sell_pets") then
        S.setCooldown("sell_pets", 20)
        local rarFilter = S.getAplVal("petSaleRarities", { "Common", "Rare" })
        local toSell = {}
        for pid, p in pairs(d.petBag) do
            if type(p) == "table" and pid ~= d.petId and not p.lk and not p.sh then
                local rName = DATA.PET_RARITY_NAMES[tonumber(p.r) or 1] or "Common"
                if listContains(rarFilter, rName) then
                    table.insert(toSell, pid)
                    if #toSell >= 20 then break end
                end
            end
        end
        if #toSell > 0 then
            S.safeInvoke("Pet", "sellmany", toSell)
        end
    end
end

local function stepGuildAuctionTrade(d)
    if S.isAplEnabled("autoJoinGuild", false) and (type(d.guild) ~= "string" or d.guild == "") and not S.isCooling("guild_join") then
        local gid = S.trim(S.getAplVal("guildIdToJoin", ""))
        if gid ~= "" then
            S.setCooldown("guild_join", 30)
            S.safeInvoke("Guild", "join", gid)
        end
    end

    local inGuild = type(d.guild) == "string" and d.guild ~= ""
    if inGuild and S.isAplEnabled("autoGuildClaimsCheckIn", config.AutoGuildCheckIn) and not S.isCooling("guild_view") then
        S.setCooldown("guild_view", 45)
        local okV, resV = S.safeInvoke("Guild", "view")
        if okV and type(resV) == "table" and resV.ok == true then
            local g = type(resV.guild) == "table" and resV.guild or {}
            if resV.checked == false then S.safeInvoke("Guild", "checkin") end
            if type(g.boss) == "table" and (g.boss.claim == true or (tonumber(g.boss.pend) or 0) > 0) then
                S.safeInvoke("Guild", "bossclaim")
            end
            if type(g.quests) == "table" and type(g.quests.list) == "table" then
                for _, q in ipairs(g.quests.list) do
                    if type(q) == "table" and not q.got and (tonumber(q.have) or 0) >= (tonumber(q.goal) or 1) and q.id then
                        S.safeInvoke("Guild", "quest", q.id)
                    end
                end
            end
            if type(g.milestones) == "table" then
                for _, m in ipairs(g.milestones) do
                    if type(m) == "table" and not m.got and (tonumber(m.have) or 0) >= (tonumber(m.goal) or 1) and m.id then
                        S.safeInvoke("Guild", "milestone", m.id)
                    end
                end
            end
            if type(g.chest) == "table" and g.chest.claim == true then
                S.safeInvoke("Guild", "claim")
            end
        end
    end

    if inGuild and S.isAplEnabled("dailyGuildDonation", config.DailyGuildDonation) and not S.isCooling("guild_donate") then
        local amt = math.max(1000, math.floor(tonumber(S.getAplVal("dailyDonationAmount", 1000)) or 1000))
        if (tonumber(d.gems) or 0) >= (S.effectiveGemReserve(0) + amt) then
            local okD, resD = S.safeInvoke("Guild", "donate", amt)
            S.setCooldown("guild_donate", (okD and type(resD) == "table" and resD.ok) and 600 or 180)
        else
            S.setCooldown("guild_donate", 60)
        end
    end

    if inGuild and S.isAplEnabled("autoGuildShop", config.AutoGuildShop) and not S.isCooling("guild_shop") then
        local items = S.getAplVal("guildShopItems", { "scroll", "crest" })
        if type(items) == "table" and #items > 0 then
            S.setCooldown("guild_shop", 45)
            for _, raw in ipairs(items) do
                local mapped = DATA.GUILD_SHOP_ALIASES[string.lower(tostring(raw or ""))] or tostring(raw or "")
                if mapped ~= "" then
                    S.safeInvoke("TokenShop", "buy", "guild", mapped)
                    api.wait(0.25)
                end
            end
        end
    end

    if inGuild and S.isAplEnabled("autoTavernQuests", config.AutoTavernQuests) and not S.isCooling("tavern") then
        S.setCooldown("tavern", 45)
        for slot = 1, 4 do
            S.safeInvoke("Tavern", "collect", slot)
        end
    end

    if S.isAplEnabled("autoOpenGuildAndWbBags", config.AutoOpenBags) and not S.isCooling("open_bags") then
        S.setCooldown("open_bags", 20)
        if (tonumber(d.wbBags) or 0) > 0 then S.safeInvoke("WorldBoss", "openbag") end
        if (tonumber(d.lootBags) or 0) > 0 then S.safeInvoke("Guild", "openbag") end
    end

    if (S.isAplEnabled("autoCookSelectedMeals", config.AutoCookEatMeals) or S.isAplEnabled("autoEatWhenMealExpires", config.AutoCookEatMeals)) and not S.isCooling("ramen") then
        S.setCooldown("ramen", 30)
        local cookMeal = tostring(S.getAplVal("mealsToCook", "ramen"))
        local eatMeal = tostring(S.getAplVal("mealToEat", "ramen"))
        if cookMeal ~= "" and S.isAplEnabled("autoCookSelectedMeals", config.AutoCookEatMeals) then
            S.safeInvoke("Ramen", "cook", cookMeal, 1)
        end
        if eatMeal ~= "" and S.isAplEnabled("autoEatWhenMealExpires", config.AutoCookEatMeals) and type(d.foods) == "table" and (tonumber(d.foods[eatMeal]) or 0) > 0 then
            S.safeInvoke("Ramen", "eat", eatMeal, 1)
        end
    end

    if S.isAplEnabled("auctionAutoClaimMail", config.AutoAuctionClaimMail) and not S.isCooling("auction_mail") then
        local iv = math.max(15, math.min(120, tonumber(S.getAplVal("auctionPollIntervalSec", 30)) or 30))
        S.setCooldown("auction_mail", iv)
        S.safeInvoke("Auction", "claim", "all")
    end

    -- Harvest / Transfer Gems via Auction House Buy Now (buy listings from TargetUsername)
    if config.AutoBuyTargetAuction == true and not S.isCooling("auction_buy_target") then
        local targetSeller = string.lower(S.trim(tostring(config.TargetUsername or "")))
        local gems = tonumber(d.gems) or 0
        local reserve = S.effectiveGemReserve(0)
        local maxBuy = math.max(100, math.floor(tonumber(config.MaxAuctionBuyPrice) or 1000000))
        local searchQ = ""
        if targetSeller ~= "" and gems > reserve then
            S.setCooldown("auction_buy_target", 25)
            local bought = false
            for page = 1, 5 do
                local okB, resB = S.safeInvoke("Auction", "browse", {
                    cat = "all",
                    sort = "end",
                    page = page,
                    buy = true,
                    q = searchQ,
                })
                if not okB or type(resB) ~= "table" or type(resB.list) ~= "table" then
                    break
                end
                for _, item in ipairs(resB.list) do
                    if type(item) == "table" and item.id then
                        local seller = string.lower(tostring(item.n or ""))
                        local buyout = tonumber(item.bo) or 0
                        if seller == targetSeller and buyout > 0 and buyout <= maxBuy and gems >= (reserve + buyout) then
                            S.setStatus("Buying Target Auction (" .. S.formatNumber(buyout) .. " Gems)")
                            local okBuy, resBuy = S.safeInvoke("Auction", "buynow", item.id)
                            if okBuy and type(resBuy) == "table" and resBuy.ok then
                                gems = gems - buyout
                                S.sessionTrades = S.sessionTrades + 1
                                S.setStat("Trades", S.sessionTrades)
                                S.cooldowns["auction_mail"] = 0
                                bought = true
                                break
                            end
                        end
                    end
                end
                local totalPages = tonumber(resB.pages) or 1
                if bought or page >= totalPages then
                    break
                end
                api.wait(0.25)
            end
        else
            S.setCooldown("auction_buy_target", 30)
        end
    end

    -- Direct Trade Request to TargetUsername (when in same server)
    if config.AutoSendTrade == true and not S.isCooling("trade_req") then
        local targetName = string.lower(S.trim(tostring(config.TargetUsername or "")))
        S.setCooldown("trade_req", 30)
        if targetName ~= "" and S.playersSvc then
            for _, p in ipairs(S.playersSvc:children()) do
                if p ~= S.lp and string.lower(p:name()) == targetName then
                    local okUid, uid = pcall(function() return p:get("UserId") end)
                    if okUid and tonumber(uid) then
                        S.setStatus("Sending Trade to " .. p:name())
                        S.safeInvoke("Trade", "ask", tonumber(uid))
                        break
                    end
                end
            end
        end
    end
end

function F.step()
    local d = S.d
    if not S.isCooling("gc_cooldowns") then
        local nowT = api.now()
        for ck, exp in pairs(S.cooldowns) do
            if type(exp) == "number" and exp <= nowT then
                S.cooldowns[ck] = nil
            end
        end
        S.setCooldown("gc_cooldowns", 300)
    end
    stepStarterAndFarm(d)
    stepEconomyAndEvents(d)
    stepHeroes(d)
    stepGuildAuctionTrade(d)
    S.flushActions()
end

return F
