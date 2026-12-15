-- QUANTUMBLOXHUB — Anime Pixel Legends KAITUN SDK: Secret Hunter Autonomous Engine
-- Best method for Secret & Divine heroes: max Gem income + 100-Gem Normal-tier Limited 10x summons + full milestone push.

local S = require("./state")
local DATA = S.DATA

local F = {}

local function computePriorityRoster(d)
    local teamArr = type(d.team) == "table" and d.team or {}
    local scored = {}
    if type(d.owned) == "table" then
        for fid, grade in pairs(d.owned) do
            local dupes = type(d.dupes) == "table" and (tonumber(d.dupes[fid]) or 0) or 0
            local evo = type(d.evo) == "table" and d.evo[fid] == true and 500 or 0
            local rareBonus = (S.resolveDivineName(fid) and 2000)
                or (S.resolveSecretFighterName(fid) and 1200)
                or 0
            table.insert(scored, {
                id = fid,
                score = (tonumber(grade) or 1) * 100 + dupes * 5 + evo + rareBonus,
            })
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
    S.setStatus("Completing Tutorial (+500 Gems)")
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

local function runRedeemCodes(d)
    if S.isCooling("auto_codes") then
        return
    end
    S.setCooldown("auto_codes", 45)
    local curLv = S.getLevel(d)
    for _, code in ipairs(DATA.BUILTIN_CODES) do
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
            api.wait(0.6)
        end
    end
end

local function stepBattleAndMilestones(d)
    runAutoTutorial(d)
    runRedeemCodes(d)

    -- Keep Auto Battle ON and optimal speed
    if d.auto == false and not S.isCooling("auto_battle") then
        S.setCooldown("auto_battle", 4)
        S.safeFire("Setting", "auto", true)
    end
    local wantSpeed = math.max(1, math.min(5, math.floor(tonumber(config.BattleSpeed) or 2)))
    if tonumber(d.speed) and d.speed ~= wantSpeed and not S.isCooling("battle_speed") then
        S.setCooldown("battle_speed", 8)
        S.safeFire("Setting", "speed", wantSpeed)
    end
    if not S.isCooling("gear_ability") then
        S.setCooldown("gear_ability", 8)
        S.safeFire("GearAbility")
    end

    -- Auto Defeat Recovery
    if (S.pendingDefeat or d.defeated == true) and not S.isCooling("revive_check") then
        S.lossStreak = S.lossStreak + 1
        if S.lossStreak >= 3 then
            S.restUntil = api.now() + 30
            S.lossStreak = 0
            S.setCooldown("revive_check", 10)
            S.safeInvoke("Revive", "giveup")
        else
            S.setCooldown("revive_check", 5)
            S.safeInvoke("Revive", "again")
        end
        S.pendingDefeat = false
    end

    -- Push World 1 Story -> Stage 45+ & Trade Lv 25+ & Auction Lv 50+
    if S.activeBattleOwner == "EVENT" and S.eventStartedAt > 0 and (api.now() - S.eventStartedAt) > 160 then
        S.activeBattleOwner = nil
    end

    local resting = api.now() < S.restUntil
    if not resting and S.activeBattleOwner ~= "EVENT" and not S.isCooling("auto_story") then
        local diffId = 1 -- World 1 Normal fastest clear for Story 45+ & Gem milestones
        local cleared = S.getWorld1StoryStage(d)
        local targetStage = math.min(60, cleared + 1)
        if d.storyAuto ~= true and not S.isCooling("story_auto_set") then
            S.setCooldown("story_auto_set", 8)
            S.safeFire("Setting", "storyAuto", true)
        end
        S.setCooldown("auto_story", 12)
        if not d.inStory then
            local okS, resS = S.safeInvoke("Story", "start", targetStage, diffId)
            if okS and type(resS) == "table" and resS.ok then
                S.activeBattleOwner = "STORY"
            elseif targetStage > 1 then
                local okFb, resFb = S.safeInvoke("Story", "start", targetStage - 1, diffId)
                if okFb and type(resFb) == "table" and resFb.ok then
                    S.activeBattleOwner = "STORY"
                else
                    S.setCooldown("auto_story", 25)
                end
            else
                S.setCooldown("auto_story", 25)
            end
        else
            S.activeBattleOwner = "STORY"
        end
    end

    -- Secret Hunter High-Yield Events (Boss Rush + World Boss + Guild Boss + Secret Boss Offers)
    if not S.isCooling("event_tick") then
        S.setCooldown("event_tick", 14)
        if type(d.wb) == "table" then
            S.safeInvoke("WorldBoss", "fight")
        end
        local okBr, resBr = S.safeInvoke("Rush", "start", "bijuu")
        if okBr and type(resBr) == "table" and resBr.ok then
            S.eventStartedAt = api.now()
            S.activeBattleOwner = "EVENT"
        end
        if type(d.guild) == "string" and d.guild ~= "" then
            S.safeInvoke("Guild", "bossstart")
        end
        S.safeInvoke("Secret", "hold")
    end
end

local function stepSecretHunterSummonsAndRewards(d)
    local nowSec = tonumber(d.now) or api.time()

    -- 1. Free Summon x10 immediately whenever ready
    if tonumber(d.freeAt) and nowSec >= tonumber(d.freeAt) and not S.isCooling("free_summon") then
        S.setCooldown("free_summon", 8)
        S.setStatus("Secret Hunter · Free Summon x10")
        local okFree, resFree = S.safeInvoke("Roll", 10, nil, "free", nil, nil)
        if okFree and type(resFree) == "table" and resFree.ok then
            S.sessionSummons = S.sessionSummons + 10
            api.remember("qbx_aplk_summons", tostring(S.sessionSummons))
            S.setStat("Summons", S.sessionSummons)
        end
    end

    -- 2. Best Method Secret Hunter Gem Summon: 10x Normal tier (100 Gems/pull = 1,000/10x) on Limited/Standard banner
    -- Maximizes total rolls per Gem for Secret & Divine (Soul King) pity & drop probability!
    if not S.isCooling("gem_summon") then
        local gems = tonumber(d.gems) or 0
        local reserve = math.max(0, math.floor(tonumber(config.KeepGemsReserve) or 0))
        local bannerChoice = string.lower(tostring(config.SummonBanner or "Limited"))
        local bannerId = (bannerChoice == "limited") and nil or nil
        local cost10 = 1000
        if gems >= (reserve + cost10) then
            S.setCooldown("gem_summon", 3.5)
            S.setStatus("Secret Hunter · Summoning x10")
            local okR, resR = S.safeInvoke("Roll", 10, bannerId, nil, nil, "normal")
            if okR and type(resR) == "table" and resR.ok then
                S.sessionSummons = S.sessionSummons + 10
                api.remember("qbx_aplk_summons", tostring(S.sessionSummons))
                S.setStat("Summons", S.sessionSummons)
            else
                S.setCooldown("gem_summon", 10)
            end
        end
    end

    -- 3. Claim all rewards (Daily, Bonus, Offline, Quests, Auction Mail, Guild)
    if not S.isCooling("claim_all") then
        S.setCooldown("claim_all", 35)
        S.safeInvoke("Claim", "all")
        api.wait(0.2)
        S.safeInvoke("Claim", "daily")
        api.wait(0.2)
        S.safeInvoke("Claim", "bonus")
        api.wait(0.2)
        S.safeInvoke("Claim", "offline")
    end

    if not S.isCooling("auction_mail") then
        S.setCooldown("auction_mail", 40)
        S.safeInvoke("Auction", "claim", "all")
    end

    if type(d.guild) == "string" and d.guild ~= "" and not S.isCooling("guild_view") then
        S.setCooldown("guild_view", 50)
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

    -- 4. World Boss Bags & Guild Loot Bags: World Boss bags open ONLY if NOT reserved for Trade to Main
    if not S.isCooling("open_bags") then
        S.setCooldown("open_bags", 20)
        local reserveWbBags = S.isDeliveryCategoryEnabled("World Boss Bags")
        if (not reserveWbBags) and (tonumber(d.wbBags) or 0) > 0 then
            S.safeInvoke("WorldBoss", "openbag")
        end
        if (tonumber(d.lootBags) or 0) > 0 then
            S.safeInvoke("Guild", "openbag")
        end
    end
end

local function stepProtectedCrewGearPets(d)
    local teamArr = type(d.team) == "table" and d.team or {}
    local bestTeam, priorityRoster = computePriorityRoster(d)

    -- 1. Equip strongest team
    if #bestTeam > 0 and not S.isCooling("smart_team") then
        S.setCooldown("smart_team", 20)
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

    -- 2. Spend duplicates ONLY on fighters NOT reserved for Trade to Main (Secret/Divine copies stay protected!)
    if type(d.dupes) == "table" and not S.isCooling("spend_dupes") then
        for _, fid in ipairs(priorityRoster) do
            if not S.isFighterCopyReservedForTrade(fid) then
                local cnt = tonumber(d.dupes[fid]) or 0
                local curGrade = type(d.owned) == "table" and tonumber(d.owned[fid]) or 0
                if cnt > 0 and curGrade > 0 and curGrade < 5 then
                    S.setCooldown("spend_dupes", 3)
                    S.safeInvoke("Level", "dupe", fid)
                    break
                end
            end
        end
    end

    -- 3. Use XP Scrolls & Awaken team (zero Gems spent)
    if type(d.scrolls) == "table" and #priorityRoster > 0 and not S.isCooling("use_scrolls") then
        for _, sid in ipairs({ "s", "m", "l" }) do
            local have = tonumber(d.scrolls[sid]) or 0
            if have > 0 then
                S.setCooldown("use_scrolls", 3)
                S.safeInvoke("Level", "scroll", priorityRoster[1], sid, math.min(10, have))
                break
            end
        end
    end

    if #priorityRoster > 0 and not S.isCooling("awaken_team") then
        S.setCooldown("awaken_team", 15)
        for _, fid in ipairs(priorityRoster) do
            if not (type(d.evo) == "table" and d.evo[fid] == true) then
                local hasMedal = type(d.medals) == "table" and (tonumber(d.medals[fid]) or 0) > 0
                if hasMedal then
                    S.safeInvoke("Evolve", fid)
                    break
                end
            end
        end
    end

    -- 4. Auto Equip Best Gear (RESPECTS GearRaritiesToSend reservation BEFORE equipping!)
    if type(d.gear) == "table" and #teamArr > 0 and not S.isCooling("best_gear") then
        S.setCooldown("best_gear", 12)
        local equipMap = type(d.equip) == "table" and d.equip or {}
        local worn = S.getWornGearSet(d)
        local free = {}
        for gid, g in pairs(d.gear) do
            if type(g) == "table" and not worn[gid] and not S.isGearReservedForTrade(gid, g, d, worn) then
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

    -- 5. Auto Salvage Common/Rare extra gear (NEVER touches locked, worn, pending-reforge, or reserved Mythic+ gear!)
    if type(d.gear) == "table" and not S.isCooling("sell_gear") then
        local worn = S.getWornGearSet(d)
        local pendingId = type(d.smithPending) == "table" and d.smithPending.id or nil
        local sellIds = {}
        for gid, g in pairs(d.gear) do
            if type(g) == "table" and not worn[gid] and not g.lk and tostring(gid) ~= tostring(pendingId or "") then
                if not S.isGearReservedForTrade(gid, g, d, worn) and (tonumber(g.l) or 0) == 0 then
                    local rNum = tonumber(g.r) or 1
                    if rNum <= 2 then -- Common & Rare only
                        table.insert(sellIds, gid)
                        if #sellIds >= 40 then break end
                    end
                end
            end
        end
        if #sellIds > 0 then
            S.setCooldown("sell_gear", 15)
            S.safeInvoke("Gear", "salvagemany", sellIds)
        else
            S.setCooldown("sell_gear", 25)
        end
    end

    -- 6. Pet Egg & Beast Egg Policy:
    -- Regular Pet Eggs auto-open if AutoOpenPetEggs is ON and Pet Eggs are NOT reserved for delivery.
    -- Beast Eggs NEVER auto-open when reserved in ItemsToSend.
    if not S.isCooling("hatch_pet") then
        local pe = math.floor(tonumber(d.petEggs) or 0)
        local be = math.floor(tonumber(d.beastEggs) or 0)
        local reservePetEggs = S.isDeliveryCategoryEnabled("Pet Eggs")
        local reserveBeastEggs = S.isDeliveryCategoryEnabled("Beast Eggs")
        if config.AutoOpenPetEggs ~= false and (not reservePetEggs) and pe > 0 then
            S.setCooldown("hatch_pet", 4)
            S.safeInvoke("Pet", "hatch", math.min(10, pe))
        elseif config.AutoOpenBeastEggs == true and (not reserveBeastEggs) and be > 0 then
            S.setCooldown("hatch_pet", 4)
            S.safeInvoke("Pet", "beast", math.min(10, be))
        end
    end

    -- 7. Auto Equip Best Retained Pet (prefers non-reserved pets so reserved Secret Pets stay ready for Trade to Main)
    if type(d.petBag) == "table" and not S.isCooling("best_pet") then
        S.setCooldown("best_pet", 20)
        local bestRetId, bestRetSc = nil, -1
        for pid, p in pairs(d.petBag) do
            if type(p) == "table" and not S.isPetReservedForTrade(pid, p) then
                local sc = (tonumber(p.r) or 1) * 1000 + (tonumber(p.st) or 0) * 100 + (p.sh and 250 or 0)
                if sc > bestRetSc then
                    bestRetSc = sc
                    bestRetId = tostring(pid)
                end
            end
        end
        if bestRetId and bestRetId ~= tostring(d.petId or "") then
            S.safeInvoke("Pet", "equip", bestRetId)
        end
    end
end

function F.step()
    if S.licenseRevoked or not S.dataReady then
        return
    end
    local d = S.d

    -- 24h+ memory hygiene sweep (every 120s)
    if not S.isCooling("gc_cooldowns") then
        local nowT = api.now()
        for ck, exp in pairs(S.cooldowns) do
            if type(exp) == "number" and exp <= nowT then
                S.cooldowns[ck] = nil
            end
        end
        S.setCooldown("gc_cooldowns", 120)
    end

    stepBattleAndMilestones(d)
    stepSecretHunterSummonsAndRewards(d)
    stepProtectedCrewGearPets(d)
end

return F
