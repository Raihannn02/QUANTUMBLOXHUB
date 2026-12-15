-- QUANTUMBLOXHUB — Anime Pixel Legends KAITUN SDK v2.4: Complete 3-Pillar Secret Hunter Engine
-- Pillar 1: Secret & Divine Heroes (x50/x10/x1 Normal tier, Auto Limited banner, Online Codes, Auto Guild + Tavern, Active Bond Rotation)
-- Pillar 2: Scythe / Maw & Mythic+ Gear (Lv20+ Auto Raids, Lv15+ World Boss, Lv30+ Elemental Rush, 0-Gem Awakening, ScytheMaw Counter)
-- Pillar 3: Beast Eggs (Lv15+ Hourly Bijuu Boss Rush with calibrated Smart Banking + 100% zero-hatch Beast Egg & SellPetsUpTo hygiene)

local S = require("./state")
local DATA = S.DATA

local F = {}

local function getFarmingGoal()
    local raw = tostring(config.FarmingGoal or "Secret Hunter")
    if raw == "Progression (Farm)" then
        return "progression"
    elseif raw == "Gem Farm" then
        return "gem_farm"
    elseif raw == "Basic Rotation" then
        return "basic"
    end
    return "secret_hunter"
end

local function resolveActiveBannerId(d)
    local choice = string.lower(tostring(config.SummonBanner or "Auto"))
    if choice == "standard" then
        return nil
    end
    -- Detect live Limited banner from server data if present
    local liveId = nil
    if type(d.limitedBanner) == "string" and d.limitedBanner ~= "" then
        liveId = d.limitedBanner
    elseif type(d.activeBanner) == "string" and d.activeBanner ~= "" then
        liveId = d.activeBanner
    elseif type(d.banners) == "table" then
        for k, v in pairs(d.banners) do
            if type(v) == "table" and (v.active == true or v.live == true or (tonumber(v.endsAt) or 0) > api.time()) then
                liveId = tostring(v.id or k)
                break
            elseif type(v) == "string" and v ~= "" then
                liveId = v
                break
            end
        end
    end
    if choice == "limited" then
        return liveId
    end
    -- Auto: use live Limited banner when available, otherwise Standard (nil)
    return liveId
end

local function isRaidSetPiece(g)
    return S.isSpecialGearPiece(g)
end

local function getTeamHpRatio(d)
    if type(d) ~= "table" then
        return nil
    end
    local pct = tonumber(d.hpPct or d.teamHpPct)
    if pct then
        return pct > 1 and (pct / 100) or pct
    end
    local cur = tonumber(d.teamHp or d.hp)
    local mx = tonumber(d.teamMaxHp or d.maxHp)
    if cur and mx and mx > 0 then
        return cur / mx
    end
    if type(d.rush) == "table" then
        local rCur = tonumber(d.rush.hp or d.rush.teamHp)
        local rMax = tonumber(d.rush.maxHp or d.rush.teamMaxHp)
        if rCur and rMax and rMax > 0 then
            return rCur / rMax
        end
    end
    return nil
end

local function pickBondRotationFighter(d, coreSet, scoredList)
    if S.lossStreak > 0 or S.pendingDefeat or d.defeated == true then
        return nil
    end
    if type(d.owned) ~= "table" or #scoredList < 5 then
        return nil
    end
    local bondsMap = (type(d.bonds) == "table" and d.bonds)
        or (type(d.bond) == "table" and d.bond)
        or {}
    local bestFid = nil
    local bestRank = -1

    for _, entry in ipairs(scoredList) do
        local fid = entry.id
        if not coreSet[fid] and not S.bondMaxed[fid] then
            local b = bondsMap[fid]
            local isMaxed = false
            local bondProg = 0
            if type(b) == "table" then
                local claimed = tonumber(b.claimed or b.tier or b.lv or b.level) or 0
                local xp = tonumber(b.xp or b.exp or b.pts or b.points or b.val) or 0
                if b.max == true or b.maxed == true or claimed >= 3 then
                    isMaxed = true
                else
                    -- Prefer fighters closest to their next Bond milestone (+5K/+15K/+25K Gems)
                    bondProg = (claimed * 50000) + xp + 1000
                end
            elseif type(b) == "number" then
                if b >= 100000 then
                    isMaxed = true
                else
                    bondProg = b + 1000
                end
            else
                -- No Bond progress yet: eligible candidate (tie-broken by DPS score)
                bondProg = 500
            end

            if isMaxed then
                S.bondMaxed[fid] = true
            else
                -- Combine Bond closeness with a light DPS tie-breaker so slot 4 stays productive
                local rank = (bondProg * 10) + math.min(500, entry.score)
                if rank > bestRank then
                    bestRank = rank
                    bestFid = fid
                end
            end
        end
    end
    return bestFid
end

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
    return best, roster, scored
end

local function runAutoTutorial(d)
    local tutVal = tonumber(d.tut) or 0
    if tutVal >= 2 or S.isCooling("finish_tutorial") then
        return
    end
    S.setCooldown("finish_tutorial", 12)
    S.setStatus("Completing Tutorial (+500 Gems)")
    if tutVal < 1 then
        local okP, resP = S.safeInvoke("Tutorial", "pull")
        if okP and type(resP) == "table" then
            if resP.ok then
                d.tut = 1
                if type(resP.team) == "table" then d.team = resP.team end
                api.wait(0.35)
            elseif type(resP.msg) == "string" and (string.lower(resP.msg):find("already", 1, true) or resP.used == true) then
                d.tut = 1
            end
        end
    end
    if (tonumber(d.tut) or 0) < 2 then
        local okD, resD = S.safeInvoke("Tutorial", "done")
        if okD and type(resD) == "table" then
            if resD.ok then
                d.tut = 2
                if tonumber(resD.gems) and (tonumber(d.gems) or 0) < tonumber(resD.gems) then
                    d.gems = tonumber(resD.gems)
                end
            elseif type(resD.msg) == "string" and string.lower(resD.msg):find("already", 1, true) then
                d.tut = 2
            else
                S.setCooldown("finish_tutorial", 20)
            end
        end
    end
end

local ONLINE_CODES_URL = "https://quantumbloxhub.my.id/api/sdk/apl-codes"
local ONLINE_CODES_TTL_SEC = 1800

local function refreshOnlineCodesIfDue()
    if config.AutoFindCodesOnline == false then
        return
    end
    if api.now() < (S.onlineCodesJitterUntil or 0) then
        return
    end
    local nowWall = math.floor(api.time())
    local lastTs = tonumber(api.recall("qbx_aplk_codes_ts")) or 0
    if #S.onlineCodes == 0 then
        local cachedRaw = api.recall("qbx_aplk_codes_cache")
        if type(cachedRaw) == "string" and cachedRaw ~= "" then
            local okD, arr = pcall(api.json_decode, cachedRaw)
            if okD and type(arr) == "table" then
                S.onlineCodes = arr
            end
        end
    end
    if lastTs > 0 and (nowWall - lastTs) < ONLINE_CODES_TTL_SEC then
        return
    end
    if S.isCooling("online_codes_http") then
        return
    end
    S.setCooldown("online_codes_http", 300)
    api.remember("qbx_aplk_codes_ts", tostring(nowWall))
    local ok, reply = pcall(api.http, {
        url = ONLINE_CODES_URL,
        method = "GET",
        headers = {
            ["Accept"] = "application/json",
            ["x-qbh-client"] = "wsrb-sdk",
        },
    })
    if ok and type(reply) == "table" and tonumber(reply.status) == 200 and type(reply.body) == "string" then
        local okJ, parsed = pcall(api.json_decode, reply.body)
        if okJ and type(parsed) == "table" and type(parsed.codes) == "table" then
            S.onlineCodes = parsed.codes
            api.remember("qbx_aplk_codes_cache", api.json_encode(parsed.codes))
        end
    end
end

local function runRedeemCodes(d)
    if S.isCooling("auto_codes") then
        return
    end
    S.setCooldown("auto_codes", 45)
    refreshOnlineCodesIfDue()
    local curLv = S.getLevel(d)
    local candidates = {}
    local seen = {}
    local function pushCode(raw)
        if type(raw) ~= "string" then return end
        local up = string.upper(S.trim(raw))
        if up ~= "" and #up <= 24 and not seen[up] then
            seen[up] = true
            table.insert(candidates, up)
        end
    end
    for _, code in ipairs(DATA.BUILTIN_CODES) do
        pushCode(code)
    end
    for _, code in ipairs(S.onlineCodes) do
        pushCode(code)
    end
    local extraRaw = tostring(config.ExtraCodes or "")
    if extraRaw ~= "" then
        for tok in extraRaw:gmatch("[^,\r\n;]+") do
            pushCode(tok)
        end
    end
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
            api.wait(0.55)
        end
    end
end

local function pickNextStoryTarget(d)
    local normalCleared = math.max(S.getWorld1StoryStage(d), tonumber(S.localClearedStage) or 0)
    local diffId = 1
    local targetStage = math.min(60, normalCleared + 1)

    -- Advance to Hard (2) -> Nightmare (3) once Normal Stage 60 is cleared
    if normalCleared >= 60 and type(d.story) == "table" then
        for _, dId in ipairs({ 2, 3 }) do
            local prog = d.story[dId] or d.story[tostring(dId)]
            local cl = 0
            if type(prog) == "table" then
                for i = 1, 60 do
                    if (tonumber(prog[i] or prog[tostring(i)]) or 0) > 0 then
                        cl = i
                    end
                end
            end
            if cl < 60 then
                diffId = dId
                targetStage = cl + 1
                break
            end
        end
    end

    -- Respect 10-minute loss cooldown per stage: farm previous cleared stage while upgrading team
    local lossKey = tostring(diffId) .. ":" .. tostring(targetStage)
    if (S.stageLossCooldowns[lossKey] or 0) > api.now() and targetStage > 1 then
        targetStage = targetStage - 1
    end
    return targetStage, diffId
end

local function stepBattleAndMilestones(d)
    local goal = getFarmingGoal()
    runAutoTutorial(d)
    runRedeemCodes(d)

    -- Keep Auto Ults ON & Free 2x Battle Speed
    if d.auto == false and not S.isCooling("auto_battle") then
        S.setCooldown("auto_battle", 5)
        S.safeFire("Setting", "auto", true)
    end
    if tonumber(d.speed) and d.speed ~= 2 and not S.isCooling("battle_speed") then
        S.setCooldown("battle_speed", 10)
        S.safeFire("Setting", "speed", 2)
    end
    if not S.isCooling("gear_ability") then
        S.setCooldown("gear_ability", 8)
        S.safeFire("GearAbility")
    end

    -- Auto Defeat Recovery with 10-minute lost-stage cooldown
    if (S.pendingDefeat or d.defeated == true) and not S.isCooling("revive_check") then
        S.lossStreak = S.lossStreak + 1
        if S.lossStreak >= 2 then
            if S.lastStartedStage and S.lastStartedDiff then
                S.stageLossCooldowns[tostring(S.lastStartedDiff) .. ":" .. tostring(S.lastStartedStage)] = api.now() + 600
            end
            S.restUntil = api.now() + 20
            S.lossStreak = 0
            S.setCooldown("revive_check", 10)
            S.safeInvoke("Revive", "giveup")
        else
            S.setCooldown("revive_check", 5)
            S.safeInvoke("Revive", "again")
        end
        S.pendingDefeat = false
    end

    -- Active Boss Event Smart Banking & Cleanup Guard (separates Boss Rush vs Raid cleanly)
    if S.activeBattleOwner == "EVENT" then
        local elapsed = S.eventStartedAt > 0 and (api.now() - S.eventStartedAt) or 0
        local hpRatio = getTeamHpRatio(d)
        local unsafeHp = (hpRatio ~= nil and hpRatio <= 0.40)
        if S.activeEventKind == "RAID" then
            if S.pendingDefeat or d.defeated == true or elapsed > 150 then
                S.safeInvoke("Raid", "leave")
                S.activeBattleOwner = nil
                S.activeEventKind = nil
                S.eventStartedAt = 0
                S.setCooldown("raid_try", 180)
            end
        elseif S.activeEventKind == "ELEM" then
            if S.pendingDefeat or d.defeated == true or elapsed > 150 then
                S.activeBattleOwner = nil
                S.activeEventKind = nil
                S.eventStartedAt = 0
                S.setCooldown("elem_try", 300)
            end
        else
            -- Boss Rush Smart Banking: allow >= 20s for early wave kills unless HP <= 40% or defeated
            local timedOut = elapsed > 160
            if unsafeHp or S.pendingDefeat or d.defeated == true or timedOut then
                S.safeInvoke("Rush", "leave")
                S.activeBattleOwner = nil
                S.activeEventKind = nil
                S.eventStartedAt = 0
                S.setCooldown("boss_rush_try", 300)
            end
        end
    end

    -- Detect natural Story clear when inStory transitions true -> false without defeat
    if S.wasInStory and d.inStory == false and not S.pendingDefeat and d.defeated ~= true then
        S.wasInStory = false
        if S.lastStartedStage and S.lastStartedDiff == 1 and S.lastStartedStage > (S.localClearedStage or 0) then
            S.localClearedStage = S.lastStartedStage
            api.remember("qbx_aplk_story_stage", tostring(S.localClearedStage))
        end
    end

    local resting = api.now() < S.restUntil
    local battleStillRunning = d.inStory == true or ((S.storyInFlightUntil or 0) > api.now())
    if not resting and not battleStillRunning and S.activeBattleOwner ~= "EVENT" and not S.isCooling("auto_story") then
        -- 1-time startup discovery if d.story wasn't replicated yet: probe next unlocked Normal stages cleanly
        if not S.storyProbed and S.getWorld1StoryStage(d) == 0 then
            S.storyProbed = true
            local highestOk = 0
            for probeSt = 1, 45 do
                local okP, resP = S.safeInvoke("Story", "start", probeSt, 1)
                if okP and type(resP) == "table" and resP.ok == true then
                    highestOk = probeSt
                    if probeSt > 1 and (probeSt - 1) > (S.localClearedStage or 0) then
                        S.localClearedStage = probeSt - 1
                        api.remember("qbx_aplk_story_stage", tostring(S.localClearedStage))
                    end
                    api.wait(0.18)
                else
                    break
                end
            end
            if highestOk >= 1 then
                S.activeBattleOwner = "STORY"
                S.lastStartedStage = highestOk
                S.lastStartedDiff = 1
                S.storyInFlightUntil = api.now() + 45
                S.wasInStory = true
                d.inStory = true
                S.setCooldown("auto_story", 12)
                return
            end
        end

        local targetStage, diffId = pickNextStoryTarget(d)
        if d.storyAuto ~= true and not S.isCooling("story_auto_set") then
            S.setCooldown("story_auto_set", 10)
            S.safeFire("Setting", "storyAuto", true)
        end
        S.setCooldown("auto_story", 12)
        local okS, resS = S.safeInvoke("Story", "start", targetStage, diffId)
        if okS and type(resS) == "table" and resS.ok then
            S.activeBattleOwner = "STORY"
            S.lastStartedStage = targetStage
            S.lastStartedDiff = diffId
            S.storyInFlightUntil = api.now() + 45
            S.wasInStory = true
            d.inStory = true
            if diffId == 1 and targetStage > 1 and (targetStage - 1) > (S.localClearedStage or 0) then
                S.localClearedStage = targetStage - 1
                api.remember("qbx_aplk_story_stage", tostring(S.localClearedStage))
            end
        elseif targetStage > 1 then
            local okFb, resFb = S.safeInvoke("Story", "start", targetStage - 1, diffId)
            if okFb and type(resFb) == "table" and resFb.ok then
                S.activeBattleOwner = "STORY"
                S.lastStartedStage = targetStage - 1
                S.lastStartedDiff = diffId
                S.storyInFlightUntil = api.now() + 45
                S.wasInStory = true
                d.inStory = true
            else
                S.setCooldown("auto_story", 20)
            end
        else
            S.setCooldown("auto_story", 20)
        end
    end

    -- 3-Pillar Boss Events (never interrupts active Story battles or fresh Lv 1-14 bootstrap)
    -- Pillar 3: Lv 15+ Hourly Boss Rush (Beast Eggs + Gems, Smart Banking)
    -- Pillar 2: Lv 15+ World Boss (World Boss Bags + Gems) & Lv 20+ Auto Raids (Scythe / Maw Secret Raid Gear!)
    local curLv = S.getLevel(d)
    local cleared = math.max(S.getWorld1StoryStage(d), tonumber(S.localClearedStage) or 0)
    local nowSec = tonumber(d.now) or api.time()
    local eligibleForBossEvents = (curLv >= 15) or (goal ~= "secret_hunter" and cleared >= 10)
    if not resting and not battleStillRunning and S.activeBattleOwner ~= "EVENT" and eligibleForBossEvents then
        -- 1. Hourly Boss Rush (Lv 15+ live-verified! Primary Beast Eggs + Gems source)
        local rushReadyAt = tonumber(d.rushClearAt) or 0
        if curLv >= 15 and rushReadyAt <= nowSec and not S.isCooling("boss_rush_try") then
            S.setCooldown("boss_rush_try", 60)
            local okBr, resBr = S.safeInvoke("Rush", "start", "bijuu")
            if okBr and type(resBr) == "table" and resBr.ok == true then
                S.eventStartedAt = api.now()
                S.activeBattleOwner = "EVENT"
                S.activeEventKind = "RUSH"
                S.setStatus("Boss Rush · Hunting Beast Eggs")
                return
            else
                S.setCooldown("boss_rush_try", 300)
            end
        end

        -- 2. Auto Raids for Scythe / Maw & Secret Raid Gear (Lv 20+ for Secret Hunter & Progression, zero Gems spent!)
        if (goal == "secret_hunter" or goal == "progression") and curLv >= 20 and not S.isCooling("raid_try") then
            S.setCooldown("raid_try", 180)
            local wantDiff = (curLv >= 50 and 3) or (curLv >= 35 and 2) or 1
            local okC, resC = S.safeInvoke("Raid", "create", wantDiff, "raid_gun")
            if not (okC and type(resC) == "table" and resC.ok == true) and wantDiff > 1 then
                okC, resC = S.safeInvoke("Raid", "create", 1, "raid_gun")
            end
            if okC and type(resC) == "table" and resC.ok == true then
                api.wait(0.35)
                local okSt, resSt = S.safeInvoke("Raid", "start")
                if okSt and type(resSt) == "table" and resSt.ok == true then
                    S.eventStartedAt = api.now()
                    S.activeBattleOwner = "EVENT"
                    S.activeEventKind = "RAID"
                    S.setStatus("Raid · Hunting Scythe / Gear")
                    return
                else
                    -- Always clean up lobby so World Boss / Story are never blocked!
                    S.safeInvoke("Raid", "leave")
                    S.setCooldown("raid_try", 300)
                end
            else
                if okC and type(resC) == "table" and type(resC.msg) == "string" and string.lower(resC.msg):find("already in a party", 1, true) then
                    S.safeInvoke("Raid", "leave")
                end
                S.setCooldown("raid_try", 300)
            end
        end

        -- 3. World Boss (Lv 15+ extra Gems + World Boss Bags + Rare Gear)
        if type(d.wb) == "table" and not S.isCooling("wb_try") then
            S.setCooldown("wb_try", 60)
            local okWb, resWb = S.safeInvoke("WorldBoss", "fight")
            if not (okWb and type(resWb) == "table" and resWb.ok == true) then
                S.setCooldown("wb_try", 300)
            end
        end

        -- 4. Elemental Rush (Lv 30+ extra resources & power without interrupting Story/Boss Rush)
        if curLv >= 30 and not S.isCooling("elem_try") then
            S.setCooldown("elem_try", 300)
            local okEl, resEl = S.safeInvoke("Elem", "start", "er_puck")
            if okEl and type(resEl) == "table" and resEl.ok == true then
                S.eventStartedAt = api.now()
                S.activeBattleOwner = "EVENT"
                S.activeEventKind = "ELEM"
                S.setStatus("Elemental Rush")
                return
            end
        end

        -- 5. Guild Boss & Secret Hold (Progression / Gem Farm / Basic)
        if goal ~= "secret_hunter" and not S.isCooling("event_tick") then
            S.setCooldown("event_tick", 60)
            if type(d.guild) == "string" and d.guild ~= "" then
                S.safeInvoke("Guild", "bossstart")
            end
            S.safeInvoke("Secret", "hold")
        end
    end
end

local function stepSummonsBondsAndRewards(d)
    local nowSec = tonumber(d.now) or api.time()
    local goal = getFarmingGoal()
    local bannerId = resolveActiveBannerId(d)

    -- 1. Free Summon x10 immediately whenever ready
    if (tonumber(d.freeAt) or 0) <= nowSec and not S.isCooling("free_summon") then
        S.setCooldown("free_summon", 15)
        S.setStatus("Free Summon x10")
        local okFree, resFree = S.safeInvoke("Roll", 10, bannerId, "free", nil, nil)
        if okFree and type(resFree) == "table" and resFree.ok then
            S.sessionSummons = S.sessionSummons + 10
            api.remember("qbx_aplk_summons", tostring(S.sessionSummons))
            S.setStat("Summons", S.sessionSummons)
        else
            S.setCooldown("free_summon", 300)
        end
    end

    -- 2. Adaptive x50 / x10 / x1 Summoning (Best Method: +57% faster pulls, 100 Gems/hero Normal tier!)
    if goal ~= "gem_farm" and not S.isCooling("gem_summon") then
        local gems = tonumber(d.gems) or 0
        local reserve = math.max(0, math.floor(tonumber(config.KeepGemsReserve) or 0))
        local spendable = math.max(0, gems - reserve)
        local pullAmt = 0
        if S.hasGemsSync then
            if spendable >= 5000 then
                pullAmt = 50
            elseif spendable >= 1000 then
                pullAmt = 10
            elseif goal == "secret_hunter" and spendable >= 100 then
                pullAmt = 1
            end
        elseif reserve == 0 then
            pullAmt = 10
        end

        if pullAmt > 0 then
            S.setCooldown("gem_summon", 3.5)
            S.setStatus(goal == "secret_hunter"
                and ("Secret Hunter · Roll x" .. tostring(pullAmt))
                or ("Summoning x" .. tostring(pullAmt)))
            local okR, resR = S.safeInvoke("Roll", pullAmt, bannerId, nil, nil, "normal")
            if okR and type(resR) == "table" and resR.ok then
                S.sessionSummons = S.sessionSummons + pullAmt
                api.remember("qbx_aplk_summons", tostring(S.sessionSummons))
                S.setStat("Summons", S.sessionSummons)
                if type(resR.results) == "table" then
                    d.owned = type(d.owned) == "table" and d.owned or {}
                    d.dupes = type(d.dupes) == "table" and d.dupes or {}
                    for _, item in ipairs(resR.results) do
                        if type(item) == "table" and item.key then
                            local fk = tostring(item.key)
                            if not d.owned[fk] then d.owned[fk] = 1 end
                            if tonumber(item.dupe) and tonumber(item.dupe) > 0 then
                                d.dupes[fk] = (tonumber(d.dupes[fk]) or 0) + tonumber(item.dupe)
                            end
                        end
                    end
                end
            else
                -- Fallback from x50 -> x10 if server caps pull size
                if pullAmt == 50 then
                    local ok10, res10 = S.safeInvoke("Roll", 10, bannerId, nil, nil, "normal")
                    if ok10 and type(res10) == "table" and res10.ok then
                        S.sessionSummons = S.sessionSummons + 10
                        api.remember("qbx_aplk_summons", tostring(S.sessionSummons))
                        S.setStat("Summons", S.sessionSummons)
                    else
                        S.setCooldown("gem_summon", 20)
                    end
                else
                    S.setCooldown("gem_summon", S.hasGemsSync and 12 or 25)
                end
            end
        end
    end

    -- 3. Auto Bond Focus & Claims (+5K, +15K, +25K Free Gems!)
    if not S.isCooling("bond_claim") and type(d.team) == "table" and #d.team > 0 then
        S.setCooldown("bond_claim", 60)
        for _, fid in ipairs(d.team) do
            local okB, resB = S.safeInvoke("Bond", "claim", fid)
            if okB and type(resB) == "table" then
                if resB.maxed == true or resB.max == true then
                    S.bondMaxed[fid] = true
                elseif type(resB.msg) == "string" then
                    local lm = string.lower(resB.msg)
                    if lm:find("max", 1, true) or lm:find("all claimed", 1, true) then
                        S.bondMaxed[fid] = true
                    end
                end
            end
            api.wait(0.15)
        end
    end

    -- 4. Claim all free rewards (Daily, Bonus, Offline, Quests, Auction Mail, Guild & Tavern)
    if not S.isCooling("claim_all") then
        S.setCooldown("claim_all", 35)
        S.safeInvoke("Claim", "all")
        api.wait(0.18)
        S.safeInvoke("Claim", "daily")
        api.wait(0.18)
        S.safeInvoke("Claim", "bonus")
        api.wait(0.18)
        S.safeInvoke("Claim", "offline")
    end

    if not S.isCooling("auction_mail") then
        S.setCooldown("auction_mail", 45)
        S.safeInvoke("Auction", "claim", "all")
    end

    -- 4b. Auto Join Open Guild (0 Gems) so Secret Hunter unlocks Guild Rewards + Tavern Quests (up to 300K Gems!)
    local inGuild = type(d.guild) == "string" and d.guild ~= ""
    if not inGuild and not S.isCooling("auto_join_guild") then
        S.setCooldown("auto_join_guild", 180)
        local okBr, resBr = S.safeInvoke("Guild", "browse")
        if okBr and type(resBr) == "table" and resBr.ok == true and type(resBr.list) == "table" then
            local myPower = tonumber(d.power) or 0
            local joined = false
            for _, g in ipairs(resBr.list) do
                if type(g) == "table" and g.id and g.mode == "open" then
                    local cnt = tonumber(g.count) or 0
                    local cap = tonumber(g.cap) or 60
                    local reqPow = tonumber(g.minPower) or 0
                    if cnt < cap and (reqPow <= 0 or myPower >= reqPow) then
                        local okJ, resJ = S.safeInvoke("Guild", "join", g.id)
                        if okJ and type(resJ) == "table" and resJ.ok == true then
                            d.guild = tostring(g.id)
                            inGuild = true
                            joined = true
                            break
                        end
                    end
                end
            end
            if not joined then
                S.setCooldown("auto_join_guild", 600)
            end
        else
            S.setCooldown("auto_join_guild", 600)
        end
    end

    if inGuild and not S.isCooling("guild_view") then
        S.setCooldown("guild_view", 55)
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

    -- 4c. Auto Tavern Quests (Collect + Send Bench Fighters for up to 300K Free Gems — active for ALL goals!)
    if inGuild and not S.isCooling("tavern_tick") then
        S.setCooldown("tavern_tick", 120)
        for slot = 1, 4 do
            S.safeInvoke("Tavern", "collect", slot)
            api.wait(0.12)
        end
        -- Send idle bench fighters (never touches active 4-fighter team) on available Tavern slots
        if type(d.owned) == "table" then
            local teamSet = {}
            for _, fid in ipairs(type(d.team) == "table" and d.team or {}) do
                teamSet[tostring(fid)] = true
            end
            local bench = {}
            for fid, _ in pairs(d.owned) do
                if not teamSet[tostring(fid)] then
                    table.insert(bench, tostring(fid))
                end
            end
            if #bench >= 2 then
                for idx = 1, 4 do
                    local party = { bench[1], bench[2] }
                    local okT, resT = S.safeInvoke("Tavern", "send", idx, party)
                    if okT and type(resT) == "table" and resT.ok == true then
                        break
                    end
                    api.wait(0.12)
                end
            end
        end
    end

    -- 5. World Boss Bags & Guild Bags (open ONLY when NOT reserved for Trade to Main)
    if not S.isCooling("open_bags") then
        S.setCooldown("open_bags", 25)
        if (not S.isDeliveryCategoryEnabled("World Boss Bags")) and (tonumber(d.wbBags) or 0) > 0 then
            S.safeInvoke("WorldBoss", "openbag")
        end
        if (not S.isDeliveryCategoryEnabled("Guild Bags")) and (tonumber(d.lootBags) or 0) > 0 then
            S.safeInvoke("Guild", "openbag")
        end
    end
end

local function stepZeroGemPowerAndBagHygiene(d)
    local goal = getFarmingGoal()
    local teamArr = type(d.team) == "table" and d.team or {}
    local bestTeam, priorityRoster, scoredRoster = computePriorityRoster(d)

    -- 1. Equip strongest 3 core fighters + Active Bond Farming Rotation on Slot 4
    -- Automatically reverts Slot 4 to 4th strongest DPS if a loss occurs (S.lossStreak >= 1)
    if #bestTeam > 0 and not S.isCooling("smart_team") then
        S.setCooldown("smart_team", 20)
        local targetTeam = {}
        for _, fid in ipairs(bestTeam) do
            table.insert(targetTeam, fid)
        end
        if goal ~= "basic" and #targetTeam >= 4 then
            local coreSet = {
                [targetTeam[1]] = true,
                [targetTeam[2]] = true,
                [targetTeam[3]] = true,
            }
            local bondFid = pickBondRotationFighter(d, coreSet, scoredRoster)
            if bondFid then
                targetTeam[4] = bondFid
            end
        end
        local curSet = {}
        for _, fid in ipairs(teamArr) do curSet[fid] = true end
        local diff = (#targetTeam ~= #teamArr)
        if not diff then
            for _, fid in ipairs(targetTeam) do
                if not curSet[fid] then diff = true break end
            end
        end
        if diff then
            S.safeFire("SetTeam", targetTeam)
        end
    end

    -- 2. Merge non-reserved duplicates (NEVER touches Secret/Divine copies reserved for Trade!)
    if type(d.dupes) == "table" and not S.isCooling("spend_dupes") then
        for _, fid in ipairs(priorityRoster) do
            if not S.isFighterCopyReservedForTrade(fid) and not S.resolveDivineName(fid) and not S.resolveSecretFighterName(fid) then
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

    -- 3. XP Scrolls & 0-Gem Awakening (when medal owned)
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

    -- 0-Gem Awakening (ONLY when free Awakening Medal is already owned — active for Secret Hunter too!)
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

    -- 4. Auto Crest (0 Gems — rolls free Crest Tokens and keeps higher rarity)
    if not S.isCooling("roll_crest") then
        local crestsMap = type(d.crests) == "table" and d.crests or {}
        local function resolveCrestR(entry)
            if type(entry) == "number" then return entry end
            if type(entry) == "string" then return tonumber(S.crestRarityById[entry]) or 0 end
            if type(entry) == "table" then return tonumber(entry.r or entry.rarity) or 0 end
            return 0
        end
        if type(d.crestPending) == "table" and d.crestPending.k and d.crestPending.c then
            S.setCooldown("roll_crest", 3)
            local pFid = d.crestPending.k
            local act = (not crestsMap[pFid] or resolveCrestR(d.crestPending.c) > resolveCrestR(crestsMap[pFid])) and "replace" or "keep"
            local okRes, resRes = S.safeInvoke("Crest", act)
            if okRes and type(resRes) == "table" and resRes.ok then d.crestPending = nil end
        elseif (tonumber(d.crestTokens) or 0) > 0 and #priorityRoster > 0 then
            for _, fid in ipairs(priorityRoster) do
                if resolveCrestR(crestsMap[fid]) < 4 and not S.isCooling("crest_fid_" .. tostring(fid)) then
                    S.setCooldown("roll_crest", 4)
                    local okRoll, resRoll = S.safeInvoke("Crest", "roll", fid)
                    if okRoll and type(resRoll) == "table" and resRoll.ok then
                        local r = type(resRoll.res) == "table" and resRoll.res or resRoll
                        if type(r.crest) == "string" and tonumber(r.rarity) then
                            S.crestRarityById[r.crest] = tonumber(r.rarity)
                        end
                        if r.pending or type(d.crestPending) == "table" then
                            local pickAct = (not crestsMap[fid] or (tonumber(r.rarity) or 0) > resolveCrestR(crestsMap[fid])) and "replace" or "keep"
                            S.safeInvoke("Crest", pickAct)
                            d.crestPending = nil
                        end
                    else
                        S.setCooldown("crest_fid_" .. tostring(fid), 30)
                    end
                    break
                end
            end
        end
    end

    -- 5. Auto Ramen (0 Gems — cooks & eats best meal for stronger team clear speed)
    if not S.isCooling("ramen") then
        S.setCooldown("ramen", 60)
        S.safeInvoke("Ramen", "cook", "ramen", 1)
        if type(d.foods) == "table" and (tonumber(d.foods.ramen) or 0) > 0 then
            S.safeInvoke("Ramen", "eat", "ramen", 1)
        end
    end

    -- 6. Auto Equip Best Non-Reserved Gear (reserves selected delivery rarities BEFORE auto-equip!)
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

    -- 6b. Progression Mode Gear Upgrades (only when FarmingGoal == Progression, above reserve)
    if goal == "progression" and type(d.equip) == "table" and type(d.gear) == "table" and not S.isCooling("upg_gear") then
        local gems = tonumber(d.gems) or 0
        local reserve = math.max(0, math.floor(tonumber(config.KeepGemsReserve) or 0))
        if gems > (reserve + 500) then
            for _, fid in ipairs(teamArr) do
                local slots = d.equip[fid]
                if type(slots) == "table" then
                    for _, gid in pairs(slots) do
                        local g = d.gear[gid]
                        if type(g) == "table" and (tonumber(g.l) or 0) < 8 then
                            S.setCooldown("upg_gear", 6)
                            S.safeInvoke("Gear", "upgrade", gid)
                            return
                        end
                    end
                end
            end
        end
    end

    -- 7. Auto Salvage Weak Gear (Epic & below once bag >= 70; NEVER touches worn, locked, upgraded, Limited/Secret/Divine, raid sets, or reserved gear!)
    if type(d.gear) == "table" and S.countTable(d.gear) >= 70 and not S.isCooling("sell_gear") then
        local worn = S.getWornGearSet(d)
        local pendingId = type(d.smithPending) == "table" and d.smithPending.id or nil
        local sellIds = {}
        for gid, g in pairs(d.gear) do
            if type(g) == "table" and not worn[gid] and not g.lk and tostring(gid) ~= tostring(pendingId or "") then
                if not S.isGearReservedForTrade(gid, g, d, worn) and not isRaidSetPiece(g) and (tonumber(g.l) or 0) == 0 then
                    local rNum = tonumber(g.r) or 1
                    if rNum <= 3 then -- Common, Rare, Epic only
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
            S.setCooldown("sell_gear", 30)
        end
    end

    -- 8. Pet Eggs & Pet Bag Hygiene (Hatch regular Pet Eggs if not reserved; Beast Eggs stay protected when reserved!)
    if not S.isCooling("hatch_pet") then
        local pe = math.floor(tonumber(d.petEggs) or 0)
        if (not S.isDeliveryCategoryEnabled("Pet Eggs")) and pe > 0 then
            S.setCooldown("hatch_pet", 4)
            S.safeInvoke("Pet", "hatch", math.min(10, pe))
        end
    end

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

    -- Auto Sell Spare Pets up to configured SellPetsUpTo ("Off" / "Legendary" / "Mythical")
    -- Always keeps 1 of each kind; NEVER sells Secret/Divine/shiny/starred/locked/equipped/reserved pets!
    local sellPetMode = string.lower(tostring(config.SellPetsUpTo or "Legendary"))
    local maxSellPetRarity = (sellPetMode == "mythical" and 5) or (sellPetMode == "legendary" and 4) or 0
    if maxSellPetRarity > 0 and type(d.petBag) == "table" and not S.isCooling("sell_pets") then
        S.setCooldown("sell_pets", 30)
        local seenKind = {}
        if d.petId and type(d.petBag[d.petId]) == "table" and d.petBag[d.petId].id then
            seenKind[tostring(d.petBag[d.petId].id)] = true
        end
        local toSell = {}
        for pid, p in pairs(d.petBag) do
            if type(p) == "table" and tostring(pid) ~= tostring(d.petId or "") then
                local kindKey = tostring(p.id or p.name or pid)
                local rNum = tonumber(p.r) or 1
                local isSafeToSell = (rNum <= maxSellPetRarity)
                    and (not p.lk)
                    and (not p.sh)
                    and ((tonumber(p.st) or 0) == 0)
                    and (S.resolveSecretPetName(p, pid) == nil)
                    and (not S.isPetReservedForTrade(pid, p))
                if not seenKind[kindKey] then
                    seenKind[kindKey] = true
                elseif isSafeToSell then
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

function F.step()
    if S.licenseRevoked then
        return
    end
    local d = S.d

    if not S.dataReady and not S.isCooling("resync_kick") then
        S.setCooldown("resync_kick", 15)
        S.safeFire("Resync")
    end

    -- 24h+ memory hygiene sweep (every 120s)
    if not S.isCooling("gc_cooldowns") then
        local nowT = api.now()
        for ck, exp in pairs(S.cooldowns) do
            if type(exp) == "number" and exp <= nowT then
                S.cooldowns[ck] = nil
            end
        end
        for sk, exp in pairs(S.stageLossCooldowns) do
            if type(exp) == "number" and exp <= nowT then
                S.stageLossCooldowns[sk] = nil
            end
        end
        S.setCooldown("gc_cooldowns", 120)
    end

    stepBattleAndMilestones(d)
    stepSummonsBondsAndRewards(d)
    stepZeroGemPowerAndBagHygiene(d)
end

return F
