-- QUANTUMBLOXHUB — My Anime Mine W Service SDK Automation Engine (Full Feature Parity)

local S = require("./state")
local DATA = S.DATA
local P = require("./planner")

local F = {}

function F.formatZoneProgressStatus(mg)
    local g = mg or S.getMineGame()
    local curZ = P.highestZone(g)
    local curKey = DATA.ZONE_KEYS[curZ]
    if P.isLearned(curKey) then
        return string.format("Z%d · New zone, learning", curZ), "New zone"
    end
    local _, done, total = P.researchLeft(g, curKey)
    local ratio = (total > 0) and math.clamp(done / total, 0, 1) or 1
    local nextKey = DATA.ZONE_KEYS[curZ + 1]
    if not nextKey then
        local pct = math.floor(ratio * 100 + 0.0001)
        if pct >= 100 then
            return string.format("Z%d Newest zone complete", curZ), "100%"
        end
        return string.format("Z%d Newest zone · PRG %d%%", curZ, pct), string.format("%d%%", pct)
    end
    local cashRatio = math.clamp(S.getMoney() / DATA.ZONE_COSTS[nextKey], 0, 1)
    local pct = math.clamp(math.floor(ratio * 50 + cashRatio * 50 + 0.0001), 0, 100)
    if pct >= 100 and (ratio < 1 or cashRatio < 1) then
        pct = 99
    end
    return string.format("Z%d → Z%d · PRG %d%%", curZ, curZ + 1, pct), string.format("%d%%", pct)
end

local function listContainsCI(list, val)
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

local function isSpecialRock(node)
    local function attr(k)
        local ok, v = pcall(api.get_attribute, node, k)
        return ok and v or nil
    end
    if attr("Motherlode") == true or attr("SuperBlock") == true or attr("Giant") == true or attr("Unreal") == true or attr("ColossusTitleProposal") ~= nil then
        return true
    end
    local title = string.lower(tostring(attr("NodeTitle") or ""))
    return title:find("colossus", 1, true) ~= nil
        or title:find("motherlode", 1, true) ~= nil
        or title:find("meteor", 1, true) ~= nil
        or title:find("giant", 1, true) ~= nil
        or title:find("geode", 1, true) ~= nil
end

local function pickRockNode(mode)
    local nodes = S.getMyPlotNodes()
    local bestNode, bestScore, bestIdx = nil, nil, nil
    local fallbackNode, fallbackScore, fallbackIdx = nil, nil, nil
    for _, node in ipairs(nodes) do
        local okHp, rawHp = pcall(api.get_attribute, node, "NodeHP")
        local hp = okHp and tonumber(rawHp) or 0
        local idx = tonumber(node:name():match("^Node(%d+)$"))
        if idx and hp > 0 then
            if mode == "special" then
                if isSpecialRock(node) then
                    return node, idx
                end
                local fbSc = -hp
                if fallbackScore == nil or fbSc > fallbackScore then
                    fallbackScore = fbSc
                    fallbackNode = node
                    fallbackIdx = idx
                end
            else
                local sc = (mode == "highest_hp") and hp or (-hp)
                if bestScore == nil or sc > bestScore then
                    bestScore = sc
                    bestNode = node
                    bestIdx = idx
                end
            end
        end
    end
    if bestNode then
        return bestNode, bestIdx
    end
    return fallbackNode, fallbackIdx
end

local function hasEquippedMiners(mg)
    if type(mg) ~= "table" or type(mg.Holders) ~= "table" then
        return false
    end
    for _, hv in pairs(mg.Holders) do
        if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
            return true
        end
    end
    return false
end

local function isFreshBootstrapNeeded(mg)
    local g = mg or S.getMineGame()
    if S.getZoneNum(g) > 1 then
        return false
    end
    local okPow, rawPow = pcall(api.get_attribute, S.lp, "MinePower")
    local myPow = (okPow and tonumber(rawPow)) or 0
    if myPow <= 0 and not hasEquippedMiners(g) then
        return true
    end
    if S.getMoney() <= 0 and (S.oresSoldCount or 0) == 0 then
        return true
    end
    return false
end

F.isFreshBootstrapNeeded = isFreshBootstrapNeeded

local function hasChestLoot(mg)
    if type(mg.Chest) ~= "table" or next(mg.Chest) == nil then
        return false
    end
    for _, v in pairs(mg.Chest) do
        if (type(v) == "number" and v > 0) or (type(v) == "table" and next(v) ~= nil) then
            return true
        end
    end
    return false
end

local HUB_SELL_STAND_FALLBACK = vector.create(-5982.7, 503.4, -5999.9)
local HUB_SELL_ANCHOR_FALLBACK = vector.create(-5977.7, 503.4, -5999.9)

local function isParkedAtSellStand()
    local info = S.getSellStandInfo()
    if info and S.isNearSellStand(info) then
        return true
    end
    local curPos = api.position()
    if curPos and vector.magnitude(curPos - HUB_SELL_ANCHOR_FALLBACK) <= 16 then
        return true
    end
    return false
end

local function isInsideHubRegion()
    local curPos = api.position()
    if curPos and vector.magnitude(curPos - HUB_SELL_ANCHOR_FALLBACK) <= 450 then
        return true
    end
    local okInHub, attrInHub = pcall(api.get_attribute, S.lp, "MineInTradeHub")
    return okInHub and attrInHub == true
end

local function travelToSellStand()
    if isParkedAtSellStand() then
        return true
    end
    -- Only fire MineTeleport("Hub") when actually away from Hub (avoid re-streaming Hub from Hub Spawn!)
    if not isInsideHubRegion() then
        S.sendGameEvent("MineTeleport", "Hub")
        api.wait(1.8)
    end
    local info = S.getSellStandInfo()
    local targetStandPos = (info and info.standPos) or HUB_SELL_STAND_FALLBACK
    local targetAnchorPos = (info and info.anchorPos) or HUB_SELL_ANCHOR_FALLBACK
    local targetRange = (info and info.range) or 16

    local function nearTarget()
        local pos = api.position()
        if not pos then return false end
        return vector.magnitude(pos - targetAnchorPos) <= math.max(6, targetRange - 1)
    end

    if nearTarget() then
        return true
    end

    pcall(api.place, targetStandPos)
    api.wait(0.75)
    if not nearTarget() then
        -- Retry once in case late Hub teleport snapped position back to Hub Spawn
        info = S.getSellStandInfo()
        targetStandPos = (info and info.standPos) or HUB_SELL_STAND_FALLBACK
        targetAnchorPos = (info and info.anchorPos) or HUB_SELL_ANCHOR_FALLBACK
        pcall(api.place, targetStandPos)
        api.wait(0.75)
    end
    return nearTarget()
end

local function runSellPass()
    if S.sellTravelActive then
        return
    end
    local mg = S.getMineGame()

    -- Equip-Before-Sell Guarantee: if any unearthed/summoned characters are in bag, let the server equip
    -- any stronger miners/aces FIRST so current-zone Common/Uncommon/Rare upgrades are NEVER sold prematurely!
    if type(mg.Characters) == "table" and next(mg.Characters) ~= nil and mg.TutorialDone == true then
        S.sendGameEvent("MineEquipBest")
        api.wait(0.35)
        mg = S.getMineGame()
        if mg.AcesUnlocked == true then
            pcall(function()
                local openAce = math.max(0, math.floor(tonumber(mg.AceSlotsOpen) or 0))
                if openAce > 0 then
                    local acesArr = type(mg.Aces) == "table" and mg.Aces or {}
                    for i = 1, openAce do
                        if type(acesArr[i]) ~= "string" or acesArr[i] == "" then
                            for rk, rc in pairs(mg.Characters or {}) do
                                if (tonumber(rc) or 0) > 0 and type(rk) == "string" then
                                    local cn = S.parseCharStack(rk)
                                    if DATA.ACE_BONUS[cn] then
                                        S.sendGameEvent("MineAceSet", i, rk, "bag")
                                        api.wait(0.25)
                                        break
                                    end
                                end
                            end
                        end
                    end
                end
            end)
            mg = S.getMineGame()
        end
    end

    local batch = {}

    local wantOres = true
    local wantJunk = true
    local wantUnits = true

    local totalBefore = 0
    local function pushItems(tbl)
        if type(tbl) ~= "table" then return end
        for key, cnt in pairs(tbl) do
            local qty = math.floor(tonumber(cnt) or 0)
            if type(key) == "string" and qty > 0 then
                table.insert(batch, key)
                totalBefore = totalBefore + qty
            end
        end
    end

    if wantOres then
        pushItems(mg.Ores)
    end
    if wantJunk then
        pushItems(mg.CrateJunk)
    end

    if wantUnits and type(mg.Characters) == "table" then
        local protect = S.getControlVal("protectUpgradedUnits", true) ~= false
        local allowedRarities = { "Common", "Uncommon", "Rare" }
        local hasFilter = type(allowedRarities) == "table" and #allowedRarities > 0
        local acesSet = {}
        if type(mg.Aces) == "table" then
            for _, av in pairs(mg.Aces) do
                if type(av) == "string" and av ~= "" then acesSet[av] = true end
            end
        end
        for rawKey, cnt in pairs(mg.Characters) do
            local qty = math.floor(tonumber(cnt) or 0)
            if type(rawKey) == "string" and qty > 0 and not acesSet[rawKey] then
                local cname, lv, var, spd, mspd = S.parseCharStack(rawKey)
                local rar = S.getCharRarity(cname)
                local isProtectedSpecial = (rar == "Unknown") or (rar == "Scaled") or (DATA.ACE_BONUS[cname] ~= nil)
                local rarOk = (not isProtectedSpecial) and ((not hasFilter) or listContainsCI(allowedRarities, rar))
                local upgraded = (lv > 1) or (var ~= nil) or (spd > 1) or (mspd > 1)
                if rarOk and not (protect and upgraded) then
                    table.insert(batch, rawKey)
                    totalBefore = totalBefore + qty
                end
            end
        end
    end

    if #batch == 0 then
        return
    end
    local stayAtStand = (true)
        and (not false)
        and (not isFreshBootstrapNeeded(mg))

    -- Anti-Rejoin & Anti-Hub-Hop Flood (cheap-scripts):
    -- 1. If already parked at Sell Stand (or inside Hub), sell immediately with zero teleport.
    -- 2. If still at Plot on Z2+ with Cash > 0, avoid streaming the Hub map for tiny batches unless >= 180s elapsed.
    local alreadyInHub = isParkedAtSellStand() or isInsideHubRegion()
    local lastSellUnix = tonumber(api.recall("qbx_last_sell_ts")) or 0
    local sinceLastSell = (lastSellUnix > 0) and math.max(0, api.time() - lastSellUnix) or 999999
    if (not alreadyInHub) and S.getZoneNum(mg) >= 2 and S.getMoney() > 0 and (not isFreshBootstrapNeeded(mg)) then
        local minBatch = stayAtStand and 25 or 120
        if totalBefore < minBatch and sinceLastSell < 180 then
            return
        end
    end

    local function countRemainingSellable(mgCheck)
        local rem = 0
        if wantOres and type(mgCheck.Ores) == "table" then
            for _, v in pairs(mgCheck.Ores) do rem = rem + math.max(0, math.floor(tonumber(v) or 0)) end
        end
        if wantJunk and type(mgCheck.CrateJunk) == "table" then
            for _, v in pairs(mgCheck.CrateJunk) do rem = rem + math.max(0, math.floor(tonumber(v) or 0)) end
        end
        if wantUnits and type(mgCheck.Characters) == "table" then
            local protect = S.getControlVal("protectUpgradedUnits", true) ~= false
            local allowedRarities = { "Common", "Uncommon", "Rare" }
            local hasFilter = type(allowedRarities) == "table" and #allowedRarities > 0
            for rawKey, cnt in pairs(mgCheck.Characters) do
                local qty = math.floor(tonumber(cnt) or 0)
                if type(rawKey) == "string" and qty > 0 then
                    local cname, lv, var, spd, mspd = S.parseCharStack(rawKey)
                    local rar = S.getCharRarity(cname)
                    local rarOk = (not hasFilter) or listContainsCI(allowedRarities, rar)
                    local upgraded = (lv > 1) or (var ~= nil) or (spd > 1) or (mspd > 1)
                    if rarOk and not (protect and upgraded) then
                        rem = rem + qty
                    end
                end
            end
        end
        return rem
    end

    S.sellTravelActive = true
    pcall(api.hold_session, "selling ores", 20)
    S.setStatus("Selling Ores & Bag")
    local okReach = travelToSellStand()
    if okReach then
        local cashBefore = S.getMoney()
        for i = 1, #batch, 60 do
            local chunk = {}
            for j = i, math.min(#batch, i + 59) do
                table.insert(chunk, batch[j])
            end
            S.sendGameEvent("MineSellItems", chunk)
            api.wait(0.35)
        end
        api.wait(0.35)
        local mgAfter = S.getMineGame()
        local cashAfter = S.getMoney()
        local remAfter = countRemainingSellable(mgAfter)
        if cashAfter > cashBefore or remAfter < totalBefore then
            P.noteIncome(cashAfter - cashBefore)
            local soldDelta = math.max(#batch, totalBefore - remAfter)
            S.oresSoldCount = S.oresSoldCount + soldDelta
            S.lastSellSuccessAt = api.now()
            api.remember("qbx_last_sell_ts", tostring(math.floor(api.time())))
            S.setStat("OresSold", S.oresSoldCount)
        else
            S.setCooldown("auto_sell", 35)
        end
        if not stayAtStand then
            S.sendGameEvent("MineTeleport", "Plot")
            S.travelSettledAt = api.now() + 1.5
        end
    else
        S.setCooldown("auto_sell", 35)
    end
    pcall(api.hold_session, "", 0)
    S.sellTravelActive = false
    local stText, prgLbl = F.formatZoneProgressStatus(S.getMineGame())
    S.setStat("NextPRG", prgLbl)
    S.setStatus(stText)
end

local function hasBetterMinerAvailable(mg)
    if type(mg.Holders) ~= "table" or type(mg.Characters) ~= "table" then
        return false
    end
    local slots = math.max(1, math.min(13, tonumber(mg.MinerSlots) or 5))
    local weakest = nil
    local hasOpen = false
    for i = 1, slots do
        local hv = mg.Holders["M" .. i]
        if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
            if not DATA.ACE_BONUS[hv.CharName] then
                local sc = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant or hv.Variant, hv.CharMineSpeedLevel)
                if weakest == nil or sc < weakest then
                    weakest = sc
                end
            end
        else
            hasOpen = true
        end
    end
    for rawKey, cnt in pairs(mg.Characters) do
        if (tonumber(cnt) or 0) > 0 then
            local cname, lv, var, _, mspd = S.parseCharStack(tostring(rawKey))
            if not DATA.ACE_BONUS[cname] then
                if hasOpen then
                    return true
                end
                local sc = S.getCharScore(cname, lv, var, mspd)
                if weakest ~= nil and sc > weakest then
                    return true
                end
            end
        end
    end
    return false
end

local function runEquipAcesPass(mg)
    if mg.AcesUnlocked ~= true or type(mg.Characters) ~= "table" then
        return
    end
    local openSlots = math.max(0, math.floor(tonumber(mg.AceSlotsOpen) or 0))
    if openSlots <= 0 then
        return
    end
    local acesArr = type(mg.Aces) == "table" and mg.Aces or {}
    local equipped = {}
    for i = 1, openSlots do
        if type(acesArr[i]) == "string" and acesArr[i] ~= "" then
            equipped[acesArr[i]] = true
        end
    end
    local candidates = {}
    for rawKey, cnt in pairs(mg.Characters) do
        if (tonumber(cnt) or 0) > 0 and type(rawKey) == "string" and not equipped[rawKey] then
            local cname, lv, var, _, mspd = S.parseCharStack(rawKey)
            local bonus = DATA.ACE_BONUS[cname]
            if bonus then
                table.insert(candidates, {
                    key = rawKey,
                    score = bonus * 100000 + S.getCharScore(cname, lv, var, mspd),
                })
            end
        end
    end
    if #candidates == 0 then
        return
    end
    table.sort(candidates, function(a, b) return a.score > b.score end)
    local idx = 1
    for slotIdx = 1, openSlots do
        local cand = candidates[idx]
        if not cand then break end
        local curKey = acesArr[slotIdx]
        local curSc = -1
        if type(curKey) == "string" and curKey ~= "" then
            local cn, clv, cvar, _, cm = S.parseCharStack(curKey)
            curSc = (DATA.ACE_BONUS[cn] or 0) * 100000 + S.getCharScore(cn, clv, cvar, cm)
        end
        if cand.score > curSc then
            S.sendGameEvent("MineAceSet", slotIdx, cand.key, "bag")
            idx = idx + 1
            api.wait(0.25)
        end
    end
end

local function runEquipPickaxesPass()
    local mg = S.getMineGame()
    if type(mg.Holders) ~= "table" or type(mg.Pickaxes) ~= "table" then
        return
    end
    local multByName = {}
    for _, p in ipairs(DATA.PICKAXES) do
        multByName[p.name] = p.mult
    end
    local ownedPool = {}
    for name, cnt in pairs(mg.Pickaxes) do
        local n = math.floor(tonumber(cnt) or 0)
        if n > 0 and multByName[name] then
            table.insert(ownedPool, { name = name, count = n, mult = multByName[name] })
        end
    end
    table.sort(ownedPool, function(a, b) return a.mult > b.mult end)
    if #ownedPool == 0 then
        return
    end

    local worn = {}
    if type(mg.Hotbar) == "table" then
        for _, slotVal in pairs(mg.Hotbar) do
            if type(slotVal) == "string" and multByName[slotVal] then
                worn[slotVal] = (worn[slotVal] or 0) + 1
            end
        end
    end
    local holders = {}
    for hk, hv in pairs(mg.Holders) do
        if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
            local cur = type(hv.Pickaxe) == "string" and hv.Pickaxe or "Wooden Pickaxe"
            worn[cur] = (worn[cur] or 0) + 1
            table.insert(holders, {
                key = hk,
                cur = cur,
                mult = multByName[cur] or 1,
                power = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant, hv.CharMineSpeedLevel),
            })
        end
    end
    table.sort(holders, function(a, b)
        if a.power ~= b.power then return a.power > b.power end
        return tostring(a.key) < tostring(b.key)
    end)

    local rem = {}
    for _, op in ipairs(ownedPool) do
        rem[op.name] = op.count
    end
    local equippedAny = 0
    for _, h in ipairs(holders) do
        local best = nil
        for _, op in ipairs(ownedPool) do
            if (rem[op.name] or 0) > 0 then
                best = op
                rem[op.name] = rem[op.name] - 1
                break
            end
        end
        if best and h.cur ~= best.name and best.mult > h.mult and ((mg.Pickaxes[best.name] or 0) - (worn[best.name] or 0)) > 0 then
            if not S.isCooling("epick:" .. h.key) then
                S.setCooldown("epick:" .. h.key, 10)
                worn[h.cur] = math.max(0, (worn[h.cur] or 1) - 1)
                worn[best.name] = (worn[best.name] or 0) + 1
                S.sendGameEvent("MineEquipPickaxe", h.key, best.name)
                equippedAny = equippedAny + 1
                if equippedAny >= 8 then break end
                api.wait(0.16)
            end
        end
    end
end

local function runEquipEnchantsPass(mg)
    if type(mg.Holders) ~= "table" or type(mg.EnchantItems) ~= "table" then
        return
    end
    local spares = {}
    for eName, cnt in pairs(mg.EnchantItems) do
        local n = math.floor(tonumber(cnt) or 0)
        if type(eName) == "string" and eName ~= "" and n > 0 then
            local tier = DATA.ENCHANT_ORDER[string.lower(eName)] or 1
            table.insert(spares, { name = eName, count = n, tier = tier })
        end
    end
    if #spares == 0 then return end
    table.sort(spares, function(a, b) return a.tier > b.tier end)
    local worn = type(mg.Enchants) == "table" and mg.Enchants or {}
    local holders = {}
    for hk, hv in pairs(mg.Holders) do
        if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
            table.insert(holders, {
                key = hk,
                power = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant, hv.CharMineSpeedLevel),
            })
        end
    end
    table.sort(holders, function(a, b) return a.power > b.power end)
    local enchEquipped = 0
    for _, h in ipairs(holders) do
        local hk = h.key
        local cur = type(worn[hk]) == "string" and worn[hk] or ""
        local curTier = DATA.ENCHANT_ORDER[string.lower(cur)] or 0
        local best = nil
        for _, sp in ipairs(spares) do
            if sp.count > 0 then
                best = sp
                break
            end
        end
        if best and best.tier > curTier and not S.isCooling("eench:" .. hk) then
            S.setCooldown("eench:" .. hk, 10)
            S.sendGameEvent("MineEquipEnchant", hk, best.name)
            best.count = best.count - 1
            enchEquipped = enchEquipped + 1
            if enchEquipped >= 4 then break end
            api.wait(0.16)
        end
    end
end

local function runEquipGearPass(mg)
    if type(mg.Holders) ~= "table" or type(mg.GearItems) ~= "table" then
        return
    end
    local gearPool = {}
    for gName, cnt in pairs(mg.GearItems) do
        local n = math.floor(tonumber(cnt) or 0)
        if type(gName) == "string" and n > 0 then
            table.insert(gearPool, { name = gName, count = n })
        end
    end
    if #gearPool == 0 then return end
    local wornAll = type(mg.Gear) == "table" and mg.Gear or {}
    local slotLimit = math.max(1, tonumber(mg.GearSlots) or 1)
    local holders = {}
    for hk, hv in pairs(mg.Holders) do
        if type(hk) == "string" and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
            table.insert(holders, {
                key = hk,
                power = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant, hv.CharMineSpeedLevel),
            })
        end
    end
    table.sort(holders, function(a, b) return a.power > b.power end)
    local gearEquipped = 0
    for _, h in ipairs(holders) do
        local hk = h.key
        local worn = type(wornAll[hk]) == "table" and wornAll[hk] or {}
        for sIdx = 1, slotLimit do
            if worn[sIdx] == nil then
                for _, sg in ipairs(gearPool) do
                    if sg.count > 0 then
                        S.sendGameEvent("MineEquipGear", hk, sIdx, sg.name)
                        sg.count = sg.count - 1
                        gearEquipped = gearEquipped + 1
                        if gearEquipped >= 4 then return end
                        api.wait(0.16)
                        break
                    end
                end
            end
        end
    end
end

local function runEventsClaimPass(mg)
    local cacheEmpty = (type(S.eventStateCache) ~= "table") or (next(S.eventStateCache) == nil)
    if not S.isCooling("event_open") then
        S.setCooldown("event_open", cacheEmpty and 25 or 300)
        S.sendGameEvent("MineEventsOpen")
        api.wait(0.75)
        if type(S.eventStateCache) == "table" and next(S.eventStateCache) ~= nil then
            S.setCooldown("event_open", 300)
        end
    end
    local evRecs = type(mg.Events) == "table" and type(mg.Events.Recs) == "table" and mg.Events.Recs or {}
    local claimedAny = false
    -- Only claim live events returned in MineEventsState (zero ended-event or wrong-threshold toast spam)
    for evId, srvEv in pairs(S.eventStateCache) do
        local rec = evRecs[evId]
        if type(srvEv) == "table" and (not rec or rec.Done ~= true) then
            local pts = tonumber(srvEv.Points) or (type(rec) == "table" and tonumber(rec.P)) or 0
            local thresholds = type(srvEv.Thresholds) == "table" and srvEv.Thresholds or nil
            if pts > 0 and thresholds then
                local srvClaimed = type(srvEv.Claimed) == "table" and srvEv.Claimed or {}
                local srvGot = type(srvEv.Got) == "table" and srvEv.Got or {}
                local recC = (type(rec) == "table" and type(rec.C) == "table") and rec.C or {}
                local recCM = (type(rec) == "table" and type(rec.CM) == "table") and rec.CM or {}
                for tierIdx, reqPts in ipairs(thresholds) do
                    local need = tonumber(reqPts) or 0
                    local fullClaimed = srvClaimed[tierIdx] == true or recC[tierIdx] == true or recC[tostring(tierIdx)] == true
                    if need > 0 and pts >= need and not fullClaimed then
                        local mask = tonumber(srvGot[tierIdx]) or tonumber(recCM[tierIdx] or recCM[tostring(tierIdx)]) or 0
                        for rIdx = 1, 4 do
                            local bitSet = mask > 0 and bit32.btest(mask, bit32.lshift(1, rIdx - 1))
                            local cdKey = "ev:" .. tostring(evId) .. ":" .. tostring(tierIdx) .. ":" .. tostring(rIdx)
                            if not bitSet and not S.isCooling(cdKey) then
                                S.setCooldown(cdKey, 45)
                                S.sendGameEvent("MineEventsClaim", evId, tierIdx, rIdx)
                                S.eventsClaimedCount = S.eventsClaimedCount + 1
                                S.setStat("EventsClaimed", S.eventsClaimedCount)
                                claimedAny = true
                                api.wait(0.28)
                            end
                        end
                    end
                end
            end
        end
    end
    if claimedAny then
        -- Refresh MineEventsState shortly after claiming so Claimed/Got flags stay authoritative
        S.setCooldown("event_open", 8)
    end
    return claimedAny
end

local function runRewardsPass()
    local mg = S.getMineGame()
    local d2 = S.d2

    -- 1. Auto Claim Mailbox (checks both d2.Mailbox and mg.Mailbox; supports array & dictionary Messages/Rewards)
    if true and not S.isCooling("claim_mail") then
        local claimedMail = false
        local function processMailboxContainer(mb)
            if type(mb) ~= "table" then return end
            local msgs = type(mb.Messages) == "table" and mb.Messages or mb
            for mKey, msg in pairs(msgs) do
                if type(msg) == "table" and msg.Claimed ~= true then
                    local mailId = msg.Id or msg.id or msg.MailId or (type(mKey) == "string" and mKey or nil)
                    if mailId ~= nil then
                        local claimedFlags = type(msg.ClaimedRewards) == "table" and msg.ClaimedRewards or {}
                        if type(msg.Rewards) == "table" then
                            local triedAny = false
                            for rKey, _ in pairs(msg.Rewards) do
                                local rIdx = tonumber(rKey) or rKey
                                if claimedFlags[rIdx] ~= true and claimedFlags[tostring(rIdx)] ~= true then
                                    local cdKey = "mail:" .. tostring(mailId) .. ":" .. tostring(rIdx)
                                    if not S.isCooling(cdKey) then
                                        S.setCooldown(cdKey, 30)
                                        S.sendGameEvent("ClaimMailboxReward", mailId, rIdx)
                                        claimedMail = true
                                        triedAny = true
                                        api.wait(0.28)
                                    end
                                end
                            end
                            if not triedAny and #msg.Rewards == 0 then
                                local cdKey = "mail:" .. tostring(mailId) .. ":1"
                                if not S.isCooling(cdKey) then
                                    S.setCooldown(cdKey, 60)
                                    S.sendGameEvent("ClaimMailboxReward", mailId, 1)
                                    claimedMail = true
                                    api.wait(0.28)
                                end
                            end
                        else
                            local cdKey = "mail:" .. tostring(mailId) .. ":1"
                            if not S.isCooling(cdKey) then
                                S.setCooldown(cdKey, 60)
                                S.sendGameEvent("ClaimMailboxReward", mailId, 1)
                                claimedMail = true
                                api.wait(0.28)
                            end
                        end
                    end
                end
            end
        end
        processMailboxContainer(d2.Mailbox)
        if mg.Mailbox ~= d2.Mailbox then
            processMailboxContainer(mg.Mailbox)
        end
        S.setCooldown("claim_mail", claimedMail and 8 or 90)
    end
    if true and not S.isCooling("claim_dq") then
        local dq = type(mg.DailyQuests) == "table" and mg.DailyQuests or nil
        local claimedDq = false
        if dq then
            local slots = type(dq.Slots) == "table" and dq.Slots
                or (type(dq.Quests) == "table" and dq.Quests)
                or (type(dq.Tasks) == "table" and dq.Tasks)
                or dq
            for slotKey, entry in pairs(slots) do
                if type(entry) == "table" and entry.Claimed ~= true and entry.C ~= true then
                    local prog = tonumber(entry.Progress or entry.P or entry.Current or entry.Count) or 0
                    local goal = tonumber(entry.Goal or entry.G or entry.Target or entry.Required) or 0
                    local isDone = entry.Done == true or entry.Completed == true or (goal > 0 and prog >= goal)
                    if isDone and not S.isCooling("dq:" .. tostring(slotKey)) then
                        S.setCooldown("dq:" .. tostring(slotKey), 30)
                        S.sendGameEvent("MineDailyQuestClaim", slotKey)
                        claimedDq = true
                        api.wait(0.35)
                    end
                end
            end
        end
        S.setCooldown("claim_dq", claimedDq and 8 or 90)
    end
    if true and not S.isCooling("daily_spin") then
        local ds = type(mg.DailySpin) == "table" and mg.DailySpin or {}
        local nextAt = tonumber(ds.NextAt or ds.nextAt) or 0
        local extraSpins = tonumber(ds.Spins or ds.FreeSpins or ds.Available or ds.Count or ds.ExtraSpins) or 0
        local nowUnix = api.time()
        if nextAt <= nowUnix or extraSpins > 0 then
            S.sendGameEvent("MineDailySpin")
            S.setCooldown("daily_spin", extraSpins > 1 and 4 or 90)
        else
            S.setCooldown("daily_spin", math.min(600, math.max(30, nextAt - nowUnix + 5)))
        end
    end
    -- 2. Auto Claim Index Rewards (game tiers: Z1-Z3 {"1"}, Z4-Z6 {"0.75","1"}, Z7-Z9 {"0.6","0.85","1"}, Z10 and later {"0.5","0.7","0.85","1"} + R1..R4, 0.85s spacing)
    if true and not S.isCooling("claim_index") then
        local discMap = (type(mg.Found) == "table" and next(mg.Found) ~= nil and mg.Found)
            or (type(mg.CharacterIndex) == "table" and next(mg.CharacterIndex) ~= nil and mg.CharacterIndex)
            or (type(mg.Index) == "table" and next(mg.Index) ~= nil and mg.Index)
            or nil
        local claimedMap = type(mg.IndexRewards) == "table" and mg.IndexRewards
            or (type(mg.IndexClaimed) == "table" and mg.IndexClaimed)
            or {}
        local sentIdx = 0
        if type(discMap) == "table" then
            local totalFound = 0
            for _, val in pairs(discMap) do
                if val == true or (tonumber(val) or 0) > 0 then
                    totalFound = totalFound + 1
                end
            end
            -- Clear non-permanent index cooldowns immediately whenever a new character is discovered
            if S.lastIndexFoundCount ~= nil and totalFound > S.lastIndexFoundCount then
                for ck in pairs(S.cooldowns) do
                    if type(ck) == "string" and ck:sub(1, 5) == "idxr:" then
                        S.cooldowns[ck] = nil
                    end
                end
            end
            S.lastIndexFoundCount = totalFound

            local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or { Z1 = true }
            local highestZ = S.getZoneNum(mg)
            for i = 1, #DATA.ZONE_KEYS do
                local zk = DATA.ZONE_KEYS[i]
                if unlocked[zk] == true or unlocked[i] == true then
                    if i > highestZ then highestZ = i end
                end
            end
            local categories = {}
            for i = 1, math.max(1, highestZ) do
                local zTiers, maxR
                if i <= 3 then
                    zTiers, maxR = { "1" }, 2
                elseif i <= 6 then
                    zTiers, maxR = { "0.75", "1" }, 2
                elseif i <= 9 then
                    zTiers, maxR = { "0.6", "0.85", "1" }, 2
                else
                    zTiers, maxR = { "0.5", "0.7", "0.85", "1" }, 4
                end
                table.insert(categories, { key = "Z" .. tostring(i), tiers = zTiers, maxR = maxR })
            end
            table.insert(categories, { key = "Limited", tiers = { "1" }, maxR = 2 })
            table.insert(categories, { key = "Exclusive", tiers = { "1" }, maxR = 2 })
            table.insert(categories, { key = "Scaled", tiers = { "1" }, maxR = 2 })

            for _, cat in ipairs(categories) do
                if sentIdx >= 10 then break end
                local catKey = cat.key
                local catClaimed = type(claimedMap[catKey]) == "table" and claimedMap[catKey] or nil
                for _, tKey in ipairs(cat.tiers) do
                    if sentIdx >= 10 then break end
                    local tierTbl = catClaimed and (catClaimed[tKey] or catClaimed[tonumber(tKey)]) or nil
                    if tierTbl ~= true then
                        local rLimit = cat.maxR or 2
                        for rIdx = 1, rLimit do
                            if sentIdx >= 10 then break end
                            local rKey = "R" .. tostring(rIdx)
                            local already = type(tierTbl) == "table"
                                and (tierTbl[rKey] == true or tierTbl[rIdx] == true or tierTbl[tostring(rIdx)] == true)
                            local sig = catKey .. ":" .. tKey .. ":" .. tostring(rIdx)
                            local cdKey = "idxr:" .. sig
                            if not already and not (S.indexSkipPermanent and S.indexSkipPermanent[sig]) and not S.isCooling(cdKey) then
                                S.setCooldown(cdKey, 180)
                                S.sendGameEvent("MineIndexClaim", catKey, tKey, rIdx)
                                sentIdx = sentIdx + 1
                                -- Server enforces "One claim at a time." -> wait 0.85s so every claim succeeds cleanly
                                api.wait(0.85)
                            end
                        end
                    end
                end
            end
        end
        S.setCooldown("claim_index", sentIdx > 0 and 4 or 60)
    end
    if true and not S.isCooling("event_claim") then
        local did = runEventsClaimPass(mg)
        S.setCooldown("event_claim", did and 12 or 35)
    end
    if (true or true) and not S.isCooling("trial_claim") then
        local trial = type(mg.Trial) == "table" and mg.Trial or nil
        local unlockedMap = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
        local isTrialOpen = unlockedMap.Z10 == true or S.getZoneNum(mg) >= 10
        local claimedAny = false
        if isTrialOpen and trial then
            local ladderKey = tostring(trial.Ladder or ("Z" .. tostring(math.max(10, S.getZoneNum(mg)))))
            local ladder = { prefix = (ladderKey == "Z10") and "T" or (ladderKey .. "T") }
            local bestPts = tonumber(trial.BestPoints or trial.Points or trial.DayBest) or 0
            local claimedMap = type(trial.Claimed) == "table" and trial.Claimed or {}
            local thresholds = DATA.TRIAL_THRESHOLDS or {}
            for tIdx, need in ipairs(thresholds) do
                local cKey = ladder.prefix .. tostring(tIdx)
                local already = claimedMap[cKey] == true or claimedMap[tIdx] == true or claimedMap[tostring(tIdx)] == true
                if bestPts >= need and not already and not S.isCooling("trial_c:" .. cKey) then
                    S.setCooldown("trial_c:" .. cKey, 35)
                    S.sendGameEvent("MineTrialClaim", cKey)
                    claimedAny = true
                    api.wait(0.3)
                end
            end
        end
        S.setCooldown("trial_claim", claimedAny and 8 or 25)
    end
    if true and not S.isCooling("trial_start") then
        local unlockedMap = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
        local isTrialOpen = unlockedMap.Z10 == true or S.getZoneNum(mg) >= 10
        if not isTrialOpen then
            S.setCooldown("trial_start", 60)
        else
            local nowUnix = api.time()
            local dayIdx = math.floor(nowUnix / 86400)
            local secsToReset = 86400 - (nowUnix % 86400)
            local trial = type(mg.Trial) == "table" and mg.Trial or {}
            local attempt = type(trial.Attempt) == "table" and trial.Attempt or nil
            local endsAt = attempt and tonumber(attempt.EndsAt) or 0
            local attemptDay = attempt and tonumber(attempt.Day or attempt.DayIndex) or nil
            local trialDay = tonumber(trial.Day or trial.DayIndex or trial.LastDay)
            local dayBest = tonumber(trial.DayBest) or 0
            local dayRuns = tonumber(trial.DayRuns) or 0
            local rememberedDay = tonumber(api.recall("qbx_trial_done_day"))
            local alreadyRanToday = (S.smartTrialDoneDay == dayIdx)
                or (rememberedDay == dayIdx)
                or (attemptDay == dayIdx)
                or (dayRuns > 0 and (trialDay == nil or trialDay == dayIdx))
                or (dayBest > 0 and (trialDay == nil or trialDay == dayIdx))

            if endsAt > nowUnix then
                S.smartTrialDoneDay = dayIdx
                api.remember("qbx_trial_done_day", tostring(dayIdx))
                S.setCooldown("trial_start", math.min(60, math.max(12, endsAt - nowUnix + 3)))
            elseif alreadyRanToday then
                S.smartTrialDoneDay = dayIdx
                api.remember("qbx_trial_done_day", tostring(dayIdx))
                S.setCooldown("trial_start", math.min(300, math.max(15, secsToReset + 2)))
            else
                S.sendGameEvent("MineTrialStart")
                S.smartTrialDoneDay = dayIdx
                api.remember("qbx_trial_done_day", tostring(dayIdx))
                S.setCooldown("trial_start", 120)
            end
        end
    end
    if true and not S.isCooling("codes") then
        S.setCooldown("codes", 300)
        local redeemed = type(d2.RedeemedCodes) == "table" and d2.RedeemedCodes or {}
        if type(d2.Codes) == "table" then
            for k, v in pairs(d2.Codes) do
                local cname = type(v) == "string" and v or (type(v) == "table" and (v.Code or k)) or (type(k) == "string" and k or nil)
                if type(cname) == "string" and cname ~= "" and not redeemed[cname] and not S.sessionRedeemedCodes[string.lower(cname)] then
                    S.sessionRedeemedCodes[string.lower(cname)] = true
                    S.sendGameEvent("UseCode", cname)
                    api.wait(0.45)
                end
            end
        end
        local nowCodes = api.time()
        local lastBuiltinCodesTs = tonumber(api.recall("qbx_codes_v1_ts")) or 0
        if (nowCodes - lastBuiltinCodesTs) >= 21600 then
            api.remember("qbx_codes_v1_ts", tostring(math.floor(nowCodes)))
            for _, cname in ipairs(DATA.BUILTIN_CODES) do
                if not redeemed[cname] and not S.sessionRedeemedCodes[string.lower(cname)] then
                    S.sessionRedeemedCodes[string.lower(cname)] = true
                    S.sendGameEvent("UseCode", cname)
                    api.wait(0.45)
                end
            end
        end
    end
end

function F.stepFast()
    if S.licenseRevoked or not (S.handshakeDone and S.dataReady) then
        return
    end
    local mgFast = S.getMineGame()
    local wantTap = false or isFreshBootstrapNeeded(mgFast)
    if wantTap and not S.sellTravelActive then
        if (S.travelSettledAt or 0) > api.now() then
            return
        end
        local okHub, attrHub = pcall(api.get_attribute, S.lp, "MineInTradeHub")
        if okHub and attrHub == true then
            return
        end
        local tapTarget = tostring("lowest_hp")
        local node = pickRockNode(tapTarget)
        if not node then
            return
        end
        local okHp, curHp = pcall(api.get_attribute, node, "NodeHP")
        if not okHp or (tonumber(curHp) or 0) <= 0 then
            return
        end
        local cd = node:child("NodeClick")
        if cd then
            pcall(api.click, cd)
            S.bumpActions()
        end
    end
end

function F.stepSlow()
    if S.licenseRevoked or not (S.handshakeDone and S.dataReady) then
        return
    end
    local mg = S.getMineGame()
    local zKey = S.getZoneKey(mg)
    local freshBoot = isFreshBootstrapNeeded(mg)

    if true and mg.TutorialDone ~= true and not S.isCooling("tutorial") then
        S.setCooldown("tutorial", freshBoot and 8 or 20)
        S.sendGameEvent("MineTutorialDone", "complete")
        api.wait(0.35)
        S.sendGameEvent("MineTutorialGoalsDone")
    end

    if true and not S.sellTravelActive and not S.isCooling("take_chest") then
        local sec = freshBoot and 8 or math.max(5, math.min(60, tonumber(S.getControlVal("takeChestIntervalSec", 15)) or 15))
        if freshBoot or hasChestLoot(mg) or not next(mg.Pickaxes or {}) then
            S.sendGameEvent("MineTakeChest")
            api.wait(0.35)
            mg = S.getMineGame()
            if mg.TutorialDone == true and type(mg.Characters) == "table" and next(mg.Characters) ~= nil then
                S.sendGameEvent("MineEquipBest")
                S.setCooldown("equip_best", 12)
                api.wait(0.25)
                mg = S.getMineGame()
            end
        end
        S.setCooldown("take_chest", sec)
    end

    -- Periodic 24h+ memory hygiene sweep (prune expired cooldowns & zero-count ore/junk/character delta keys)
    if not S.isCooling("gc_cooldowns") then
        local nowT = api.now()
        for ck, exp in pairs(S.cooldowns) do
            if type(exp) == "number" and exp <= nowT then
                S.cooldowns[ck] = nil
            end
        end
        local function pruneZeroMap(tbl)
            if type(tbl) ~= "table" then return end
            for k, v in pairs(tbl) do
                if type(v) == "number" and v <= 0 then
                    tbl[k] = nil
                end
            end
        end
        pruneZeroMap(mg.Ores)
        pruneZeroMap(mg.CrateJunk)
        pruneZeroMap(mg.Characters)
        S.setCooldown("gc_cooldowns", 120)
    end

    local tutorialBlockingSell = true and mg.TutorialDone ~= true
    if not tutorialBlockingSell and (true or true or true) then
        if not S.isCooling("auto_sell") then
            local cfgIv = math.max(15, math.min(300, tonumber(120) or 120))
            local isZ1Zero = freshBoot or (S.getZoneNum(mg) == 1 and S.getMoney() <= 0)
            local parkedInHub = isParkedAtSellStand() or isInsideHubRegion()
            -- When already parked at Sell Stand / inside Hub (no MineTeleport, no streaming cost), sell every 15s so Cash compounds faster
            local iv = isZ1Zero and 15 or (parkedInHub and math.min(cfgIv, 15) or cfgIv)
            -- Staggered Anti-Rejoin Stream Guard: wait 45-70s after join before Hub teleport so mass restarts stay at 1.0 tab
            local okUidS, uidS = pcall(api.get, S.lp, "UserId")
            local joinGrace = 45 + (math.abs(math.floor(tonumber(uidS) or 0)) % 26)
            local sessionAge = api.now() - (S.sessionStartedAt or 0)
            local lastSellUnix = tonumber(api.recall("qbx_last_sell_ts")) or 0
            local elapsedSinceSell = (lastSellUnix > 0) and math.max(0, api.time() - lastSellUnix) or 999999
            if (not isZ1Zero) and (not parkedInHub) and sessionAge < joinGrace then
                S.setCooldown("auto_sell", math.max(5, joinGrace - sessionAge))
            elseif (not isZ1Zero) and (not parkedInHub) and elapsedSinceSell < cfgIv then
                S.setCooldown("auto_sell", math.max(10, cfgIv - elapsedSinceSell))
            else
                S.setCooldown("auto_sell", iv)
                pcall(runSellPass)
                S.sellTravelActive = false
            end
        end
    end

    -- Zone first, then research / pickaxes / levels / slots by payback time (see planner.lua)
    P.unlockZones()
    P.spend()
    P.learnZone()

    -- Use Free Summon Scrolls ONLY (strict 0-Gems circuit breaker; uses x10 batch when >= 10 scrolls available!)
    if mg.TutorialDone == true and not S.sellTravelActive and not S.isCooling("free_summon") then
        local scrollsNow = math.floor(tonumber(mg.SummonScrolls) or 0)
        if scrollsNow >= 1 then
            local summonedAny = false
            for _ = 1, 2 do
                local mgBeforeSum = S.getMineGame()
                local sBefore = math.floor(tonumber(mgBeforeSum.SummonScrolls) or 0)
                local gBefore = tonumber(mgBeforeSum.Gems) or 0
                if sBefore < 1 then
                    break
                end
                local batchQty = (sBefore >= 10) and 10 or 1
                S.sendGameEvent("MineSummon", batchQty)
                api.wait(0.65)
                local mgAfterSum = S.getMineGame()
                local sAfter = math.floor(tonumber(mgAfterSum.SummonScrolls) or sBefore)
                local gAfter = tonumber(mgAfterSum.Gems) or gBefore
                if gAfter < gBefore then
                    -- Strict 0-Gem safety stop
                    S.setCooldown("free_summon", 180)
                    break
                end
                if sAfter >= sBefore then
                    -- If x10 isn't unlocked yet on early zone, fall back cleanly to x1
                    if batchQty == 10 then
                        S.sendGameEvent("MineSummon", 1)
                        api.wait(0.65)
                        local mgFb = S.getMineGame()
                        local sFb = math.floor(tonumber(mgFb.SummonScrolls) or sBefore)
                        local gFb = tonumber(mgFb.Gems) or gBefore
                        if gFb < gBefore or sFb >= sBefore then
                            S.setCooldown("free_summon", 120)
                            break
                        end
                    else
                        S.setCooldown("free_summon", 120)
                        break
                    end
                end
                summonedAny = true
            end
            if summonedAny then
                -- Immediately trigger Best Miner equip & Index Gem reward scan
                S.cooldowns["equip_best"] = nil
                S.cooldowns["claim_index"] = nil
                S.setCooldown("free_summon", 3)
            end
        else
            S.setCooldown("free_summon", 45)
        end
    end

    -- 1x Group/Like Buff Claim check (persisted 6h cooldown when ineligible -> zero spam)
    if mg.TutorialDone == true and mg.BuffModeClaimed ~= true and not S.isCooling("buff_mode") then
        local lastIneligTs = tonumber(api.recall("qbx_buff_inelig_ts")) or 0
        if (api.time() - lastIneligTs) >= 21600 then
            S.sendGameEvent("MineBuffModeClaim")
            api.wait(0.8)
            if S.getMineGame().BuffModeClaimed == true then
                S.setCooldown("buff_mode", 180)
            else
                api.remember("qbx_buff_inelig_ts", tostring(math.floor(api.time())))
                S.setCooldown("buff_mode", 600)
            end
        else
            S.setCooldown("buff_mode", 600)
        end
    end

    if true and not S.sellTravelActive and not S.isCooling("equip_best") then
        local iv = freshBoot and 5 or math.max(5, math.min(120, tonumber(S.getControlVal("equipBestIntervalSec", 15)) or 15))
        S.setCooldown("equip_best", iv)
        -- Always run authoritative server MineEquipBest whenever bag has characters or during fresh bootstrap
        if freshBoot or (type(mg.Characters) == "table" and next(mg.Characters) ~= nil) or hasBetterMinerAvailable(mg) then
            S.sendGameEvent("MineEquipBest")
        end
    end

    if (mg.AcesUnlocked == true or S.getZoneNum(mg) >= 13) and not S.sellTravelActive and not S.isCooling("equip_aces") then
        S.setCooldown("equip_aces", 10)
        runEquipAcesPass(mg)
    end

    if true and not S.isCooling("equip_pickaxes") then
        S.setCooldown("equip_pickaxes", 5)
        runEquipPickaxesPass()
    end

    if true and not S.isCooling("equip_enchants") then
        S.setCooldown("equip_enchants", 8)
        runEquipEnchantsPass(mg)
    end

    if true and not S.isCooling("equip_gear") then
        S.setCooldown("equip_gear", 10)
        runEquipGearPass(mg)
    end

    if true and not S.isCooling("colossus") then
        local zSkills = type(mg.Skills) == "table" and type(mg.Skills[zKey]) == "table" and mg.Skills[zKey] or {}
        local ownedLv = math.max(
            tonumber(mg.BigNodeLevel or mg.ColossusLevel) or 0,
            tonumber(zSkills.BigNode) or 0
        )
        local runLv = tonumber(mg.BigNodeRunLevel) or 0
        if ownedLv > 0 and runLv < ownedLv then
            S.sendGameEvent("MineBigNodeToggle", ownedLv)
        end
        S.setCooldown("colossus", 12)
    end

    runRewardsPass()
    S.flushActions()
end

return F
