-- QUANTUMBLOXHUB — My Anime Mine W Service SDK Automation Engine (Full Feature Parity)

local S = require("./state")
local DATA = S.DATA
local SKILL_TREES = require("./skill_trees")

local F = {}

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
    for _, node in ipairs(nodes) do
        local okHp, rawHp = pcall(api.get_attribute, node, "NodeHP")
        local hp = okHp and tonumber(rawHp) or 0
        local idx = tonumber(node:name():match("^Node(%d+)$"))
        if idx and hp > 0 then
            if mode == "special" then
                if isSpecialRock(node) then
                    return node, idx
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
    return bestNode, bestIdx
end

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

local function travelToSellStand()
    local info = S.getSellStandInfo()
    if info and S.isNearSellStand(info) then
        return true
    end
    -- Always teleport to Hub first so StreamingEnabled streams SellStand in
    S.sendGameEvent("MineTeleport", "Hub")
    api.wait(1.0)
    info = S.getSellStandInfo()
    local targetStandPos = (info and info.standPos) or HUB_SELL_STAND_FALLBACK
    local targetAnchorPos = (info and info.anchorPos) or HUB_SELL_ANCHOR_FALLBACK
    local targetRange = (info and info.range) or 14

    local function nearTarget()
        local pos = api.position()
        if not pos then return false end
        return vector.magnitude(pos - targetAnchorPos) <= math.max(4, targetRange - 3)
    end

    if nearTarget() then
        return true
    end

    for attempt = 1, 2 do
        pcall(api.place, targetStandPos)
        api.wait(0.75)
        info = S.getSellStandInfo()
        if info then
            targetStandPos = info.standPos
            targetAnchorPos = info.anchorPos
            targetRange = info.range
        end
        if nearTarget() then
            return true
        end
        if attempt == 1 and not (info and info.prompt) then
            pcall(api.stream_around, targetStandPos, 4)
        end
    end
    return nearTarget()
end

local function runSellPass()
    if S.sellTravelActive then
        return
    end
    local mg = S.getMineGame()
    local batch = {}

    local wantOres = S.isControlEnabled("autoSellOres", config.AutoSellOres)
    local wantJunk = S.isControlEnabled("autoSellJunk", config.AutoSellJunk)
    local wantUnits = S.isControlEnabled("autoSellUnits", config.AutoSellUnits)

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
        local allowedRarities = S.getControlVal("sellCharacterRarities", config.SellUnitRarities)
        local hasFilter = type(allowedRarities) == "table" and #allowedRarities > 0
        for rawKey, cnt in pairs(mg.Characters) do
            local qty = math.floor(tonumber(cnt) or 0)
            if type(rawKey) == "string" and qty > 0 then
                local cname, lv, var, spd, mspd = S.parseCharStack(rawKey)
                local rar = S.getCharRarity(cname)
                local rarOk = (not hasFilter) or listContainsCI(allowedRarities, rar)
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

    local function countRemainingSellable(mgCheck)
        local rem = 0
        if wantOres and type(mgCheck.Ores) == "table" then
            for _, v in pairs(mgCheck.Ores) do rem = rem + math.max(0, math.floor(tonumber(v) or 0)) end
        end
        if wantJunk and type(mgCheck.CrateJunk) == "table" then
            for _, v in pairs(mgCheck.CrateJunk) do rem = rem + math.max(0, math.floor(tonumber(v) or 0)) end
        end
        return rem
    end

    S.sellTravelActive = true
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
            local soldDelta = math.max(#batch, totalBefore - remAfter)
            S.oresSoldCount = S.oresSoldCount + soldDelta
            S.setStat("OresSold", S.oresSoldCount)
        else
            S.setCooldown("auto_sell", 25)
        end
        S.sendGameEvent("MineTeleport", "Plot")
    else
        S.setCooldown("auto_sell", 25)
    end
    S.sellTravelActive = false
end

local function hasBetterMinerAvailable(mg)
    if type(mg.Holders) ~= "table" or type(mg.Characters) ~= "table" then
        return false
    end
    local slots = math.max(1, math.min(12, tonumber(mg.MinerSlots) or 5))
    local weakest = nil
    local hasOpen = false
    for i = 1, slots do
        local hv = mg.Holders["M" .. i]
        if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
            if not DATA.ACE_BONUS[hv.CharName] then
                local sc = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant, hv.CharMineSpeedLevel)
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

local function runPickaxeBuyPass()
    local mg = S.getMineGame()
    local sel = S.getControlVal("pickaxesToBuy", config.PickaxesToBuy)
    if type(sel) ~= "table" or #sel == 0 then
        return
    end
    local wantSet = {}
    for _, n in ipairs(sel) do
        if type(n) == "string" and n ~= "" then
            wantSet[string.lower(n)] = true
        end
    end
    local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or { Z1 = true }
    local ownedMap = type(mg.Pickaxes) == "table" and mg.Pickaxes or {}
    local maxOwned = math.max(1, math.min(30, math.floor(tonumber(S.getControlVal("maxOwnedPerPickaxe", config.MaxOwnedPerPickaxe)) or 8)))
    local spendable = S.computeSpendableMoney(S.getMoney())

    local sorted = {}
    for _, p in ipairs(DATA.PICKAXES) do
        if wantSet[string.lower(p.name)] then
            table.insert(sorted, p)
        end
    end
    table.sort(sorted, function(a, b)
        if a.mult ~= b.mult then return a.mult > b.mult end
        return a.idx > b.idx
    end)

    local function getPickaxeRemainingStock(pickName)
        local globalPick = S.stocks and S.stocks.Pickaxes
        local curStock = type(globalPick) == "table" and globalPick.CurrentStock
        local entry = type(curStock) == "table" and curStock[pickName]
        if type(entry) ~= "table" then
            return nil
        end
        local d2 = S.d2
        local overrides = d2 and d2.MineAdminStockOverrides
        local ov = type(overrides) == "table" and overrides[pickName]
        if type(ov) == "table" and ov.Window == globalPick.BeginningTimestamp then
            return math.max(0, tonumber(ov.Remaining) or 0)
        end
        local stock = tonumber(entry.Stock) or 0
        local purchased = 0
        local sp = d2 and d2.StockPurchases and d2.StockPurchases.Pickaxes
        if type(sp) == "table" and sp.Timestamp == globalPick.BeginningTimestamp and type(sp.Purchases) == "table" then
            purchased = tonumber(sp.Purchases[pickName]) or 0
        end
        return math.max(0, stock - purchased)
    end

    for _, p in ipairs(sorted) do
        if not S.isControlEnabled("autoBuyPickaxes", config.AutoBuyPickaxes) then
            break
        end
        local zoneOk = (p.zone == "Z1") or (unlocked[p.zone] == true)
        local owned = tonumber(ownedMap[p.name]) or 0
        local remStock = getPickaxeRemainingStock(p.name)
        local stockOk = (remStock == nil) or (remStock > 0)
        if zoneOk and stockOk and owned < maxOwned and spendable >= p.cost and not S.isCooling("buy:" .. p.name) then
            S.setCooldown("buy:" .. p.name, 15)
            S.sendGameEvent("MineBuyPickaxe", p.idx)
            break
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
                if equippedAny >= 3 then break end
                api.wait(0.22)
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
    for hk, hv in pairs(mg.Holders) do
        if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
            local cur = type(worn[hk]) == "string" and worn[hk] or ""
            local curTier = DATA.ENCHANT_ORDER[string.lower(cur)] or 0
            local best = spares[1]
            if best and best.count > 0 and best.tier > curTier and not S.isCooling("eench:" .. hk) then
                S.setCooldown("eench:" .. hk, 10)
                S.sendGameEvent("MineEquipEnchant", hk, best.name)
                best.count = best.count - 1
                break
            end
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
    for hk, hv in pairs(mg.Holders) do
        if type(hk) == "string" and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
            local worn = type(wornAll[hk]) == "table" and wornAll[hk] or {}
            for sIdx = 1, slotLimit do
                if worn[sIdx] == nil then
                    for _, sg in ipairs(gearPool) do
                        if sg.count > 0 then
                            S.sendGameEvent("MineEquipGear", hk, sIdx, sg.name)
                            sg.count = sg.count - 1
                            return
                        end
                    end
                end
            end
        end
    end
end

local function runEventsClaimPass(mg)
    if not S.isCooling("event_open") then
        S.setCooldown("event_open", 90)
        S.sendGameEvent("MineEventsOpen")
        api.wait(0.6)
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
                        for rIdx = 1, 2 do
                            local bitSet = mask > 0 and bit32.btest(mask, bit32.lshift(1, rIdx - 1))
                            local cdKey = "ev:" .. tostring(evId) .. ":" .. tostring(tierIdx) .. ":" .. tostring(rIdx)
                            if not bitSet and not S.sessionClaimedEvents[cdKey] then
                                S.sessionClaimedEvents[cdKey] = true
                                S.sendGameEvent("MineEventsClaim", evId, tierIdx, rIdx)
                                S.eventsClaimedCount = S.eventsClaimedCount + 1
                                S.setStat("EventsClaimed", S.eventsClaimedCount)
                                claimedAny = true
                                api.wait(0.3)
                            end
                        end
                    end
                end
            end
        end
    end
    return claimedAny
end

local function runRewardsAndTradePass()
    local mg = S.getMineGame()
    local d2 = S.d2

    if S.isControlEnabled("autoClaimMailbox", config.AutoClaimRewards) and not S.isCooling("claim_mail") then
        local msgs = type(d2.Mailbox) == "table" and type(d2.Mailbox.Messages) == "table" and d2.Mailbox.Messages or nil
        if msgs then
            for _, msg in ipairs(msgs) do
                if type(msg) == "table" and msg.Claimed ~= true and msg.Id ~= nil and type(msg.Rewards) == "table" then
                    for rIdx = 1, #msg.Rewards do
                        S.sendGameEvent("ClaimMailboxReward", msg.Id, rIdx)
                        api.wait(0.2)
                    end
                end
            end
        end
        S.setCooldown("claim_mail", 45)
    end
    if S.isControlEnabled("autoClaimDailyQuests", config.AutoClaimRewards) and not S.isCooling("claim_dq") then
        local dq = type(mg.DailyQuests) == "table" and mg.DailyQuests or nil
        if dq then
            local slots = type(dq.Slots) == "table" and dq.Slots or dq
            for slotKey, entry in pairs(slots) do
                if type(entry) == "table" and entry.Claimed ~= true then
                    local prog = tonumber(entry.Progress or entry.Current or entry.Count) or 0
                    local goal = tonumber(entry.Goal or entry.Target or entry.Required) or 0
                    if goal > 0 and prog >= goal then
                        S.sendGameEvent("MineDailyQuestClaim", slotKey)
                        api.wait(0.25)
                    end
                end
            end
        end
        S.setCooldown("claim_dq", 45)
    end
    if S.isControlEnabled("autoDailySpin", config.AutoClaimRewards) and not S.isCooling("daily_spin") then
        local nextAt = type(mg.DailySpin) == "table" and tonumber(mg.DailySpin.NextAt) or 0
        local nowUnix = api.time()
        if nextAt <= nowUnix then
            S.sendGameEvent("MineDailySpin")
            S.setCooldown("daily_spin", 90)
        else
            S.setCooldown("daily_spin", math.min(300, math.max(30, nextAt - nowUnix)))
        end
    end
    if S.isControlEnabled("autoClaimGroupBuff", false) and mg.BuffModeClaimed ~= true and not S.isCooling("group_buff") then
        S.setCooldown("group_buff", 180)
        S.sendGameEvent("MineBuffModeClaim")
    end
    if S.isControlEnabled("autoClaimIndexRewards", config.AutoClaimIndexRewards) and not S.isCooling("claim_index") then
        local idxKeys = {
            "Z1", "Z2", "Z3", "Z4", "Z5", "Z6", "Z7", "Z8",
            "Z9", "Z10", "Z11", "Z12", "Z13", "Z14", "Z15", "Z16",
            "Limited", "Exclusive", "Scaled",
        }
        local claimedMap = type(mg.IndexRewards) == "table" and mg.IndexRewards
            or (type(mg.IndexClaimed) == "table" and mg.IndexClaimed)
            or {}
        local discMap = type(mg.CharacterIndex) == "table" and mg.CharacterIndex
            or (type(mg.Index) == "table" and mg.Index)
            or nil
        local hasAnyDisc = type(discMap) == "table" and next(discMap) ~= nil
        local sentIdx = 0
        if hasAnyDisc then
            S.claimedIndexKeys = S.claimedIndexKeys or {}
            for _, catKey in ipairs(idxKeys) do
                if sentIdx >= 4 then break end
                local catClaimed = type(claimedMap[catKey]) == "table" and claimedMap[catKey] or nil
                for rIdx = 1, 2 do
                    local cSig = catKey .. ":1:" .. tostring(rIdx)
                    local already = S.claimedIndexKeys[cSig] == true
                        or (catClaimed and type(catClaimed["1"]) == "table" and catClaimed["1"][rIdx] == true)
                    if not already then
                        S.claimedIndexKeys[cSig] = true
                        S.sendGameEvent("MineIndexClaim", catKey, "1", rIdx)
                        sentIdx = sentIdx + 1
                        api.wait(0.25)
                    end
                end
            end
        end
        S.setCooldown("claim_index", sentIdx > 0 and 15 or 90)
    end
    if S.isControlEnabled("autoEventClaim", config.AutoEventClaim) and not S.isCooling("event_claim") then
        local did = runEventsClaimPass(mg)
        S.setCooldown("event_claim", did and 12 or 35)
    end
    if (S.isControlEnabled("smartTrial", config.SmartTrial) or S.isControlEnabled("autoClaimRewards", config.AutoClaimRewards)) and not S.isCooling("trial_claim") then
        local trial = type(mg.Trial) == "table" and mg.Trial or nil
        local unlockedMap = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
        local isTrialOpen = unlockedMap.Z10 == true or S.getZoneNum(mg) >= 10
        local claimedAny = false
        if isTrialOpen and trial then
            local ladderKey = tostring(trial.Ladder or ("Z" .. tostring(math.max(10, math.min(16, S.getZoneNum(mg))))))
            local ladder = (DATA.TRIAL_LADDERS and DATA.TRIAL_LADDERS[ladderKey]) or { prefix = "T" }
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
    if S.isControlEnabled("smartTrial", config.SmartTrial) and not S.isCooling("trial_start") then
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
            local rememberedDay = tonumber(api.recall("qbx_trial_done_day"))
            local alreadyRanToday = (S.smartTrialDoneDay == dayIdx)
                or (rememberedDay == dayIdx)
                or (attemptDay == dayIdx)
                or (dayBest > 0 and (trialDay == nil or trialDay == dayIdx))
                or (trialDay == dayIdx and (tonumber(trial.BestPoints) or 0) > 0)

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
    if S.isControlEnabled("autoRedeemCodes", config.AutoRedeemCodes) and not S.isCooling("codes") then
        S.setCooldown("codes", 90)
        local redeemed = type(d2.RedeemedCodes) == "table" and d2.RedeemedCodes or {}
        if type(d2.Codes) == "table" then
            for k, v in pairs(d2.Codes) do
                local cname = type(v) == "string" and v or (type(v) == "table" and (v.Code or k)) or (type(k) == "string" and k or nil)
                if type(cname) == "string" and cname ~= "" and not redeemed[cname] and not S.sessionRedeemedCodes[string.lower(cname)] then
                    S.sessionRedeemedCodes[string.lower(cname)] = true
                    S.sendGameEvent("UseCode", cname)
                    api.wait(0.4)
                end
            end
        end
        for _, cname in ipairs(DATA.BUILTIN_CODES) do
            if not redeemed[cname] and not S.sessionRedeemedCodes[string.lower(cname)] then
                S.sessionRedeemedCodes[string.lower(cname)] = true
                S.sendGameEvent("UseCode", cname)
                api.wait(0.4)
            end
        end
    end

    -- Auto Trade Request, FIFO Accept, Offer (Auto Trade Index + Auto Trade Items Qty 0=All), Ready & Confirm
    local wantTradeIndex = config.AutoTradeIndex == true
    local wantTradeItems = config.AutoTradeItems == true
    local targetTradeName = string.lower(S.trim(tostring(config.TargetTradePlayer or "")))

    local function resolveTradeTarget()
        if not S.playersSvc or targetTradeName == "" then return nil, nil end
        for _, p in ipairs(S.playersSvc:children()) do
            if p ~= S.lp and string.lower(p:name()) == targetTradeName then
                local okUid, uid = pcall(function() return p:get("UserId") end)
                if okUid and tonumber(uid) then
                    return tonumber(uid), p:name()
                end
            end
        end
        return nil, nil
    end

    -- Drain FIFO pendingTradeRequests first (prevents simultaneous-request deadlock)
    if config.AutoAcceptTrade == true and not S.currentTradeSession then
        local nowT = api.now()
        for i = #S.pendingTradeRequests, 1, -1 do
            if nowT - (S.pendingTradeRequests[i].ReceivedAt or 0) > 25 then
                table.remove(S.pendingTradeRequests, i)
            end
        end
        if #S.pendingTradeRequests > 0 then
            local req = table.remove(S.pendingTradeRequests, 1)
            local senderName = string.lower(tostring(req.SenderName or ""))
            if targetTradeName == "" or senderName == targetTradeName then
                S.sendGameEvent("MineTradeRespond", true, req.RequestId)
                return
            end
        end
    end

    if (wantTradeIndex or wantTradeItems) and not S.currentTradeSession and not S.isCooling("trade_req") then
        local tUid = resolveTradeTarget()
        if tUid then
            S.setCooldown("trade_req", 6)
            S.activeOutgoingTradeTargetId = tUid
            S.sendGameEvent("MineTradeRequest", tUid)
        end
    end

    if type(S.currentTradeSession) == "table" and S.currentTradeSession.SessionId then
        local s = S.currentTradeSession
        local stage = tostring(s.Stage or "negotiate")
        if stage == "negotiate" and (wantTradeItems or wantTradeIndex) and not s.MeReady and not S.isCooling("trade_offer") then
            local offered = false
            local function countGiveSlots(gMap)
                local c = 0
                for _ in pairs(gMap) do c = c + 1 end
                return c
            end
            local function tryOfferItems()
                if not wantTradeItems then return false end
                local itemsList = type(config.TradeItemsToSend) == "table" and config.TradeItemsToSend or {}
                if #itemsList == 0 then return false end
                local giveMap = type(s.Give) == "table" and s.Give or {}
                if countGiveSlots(giveMap) >= 8 then return false end
                local reqAmt = math.max(0, math.floor(tonumber(config.TradeItemAmount) or 0))
                for _, itemName in ipairs(itemsList) do
                    if type(itemName) == "string" and itemName ~= "" and not giveMap[itemName] then
                        local have = (type(mg.Items) == "table" and tonumber(mg.Items[itemName]))
                            or (type(mg.Potions) == "table" and tonumber(mg.Potions[itemName]))
                            or (itemName == "Gems" and tonumber(mg.Gems))
                            or (itemName == "Enchanted Dice" and tonumber(mg.EnchantDice))
                            or (itemName == "Summon Scroll" and tonumber(mg.SummonScrolls))
                            or 0
                        local avail = math.floor(have)
                        local desired = (reqAmt <= 0) and avail or math.min(reqAmt, avail)
                        if desired > 0 then
                            S.setCooldown("trade_offer", 1.0)
                            S.sendGameEvent("MineTradeSetItem", itemName, desired, s.SessionId, (tonumber(s.LastEditId) or 0) + 1)
                            return true
                        end
                    end
                end
                return false
            end
            local function tryOfferUnits()
                if not wantTradeIndex or type(mg.Characters) ~= "table" then return false end
                local filters = type(config.TradeIndexRarities) == "table" and config.TradeIndexRarities or {}
                local hasF = #filters > 0
                local zoneFilters = type(config.TradeIndexZones) == "table" and config.TradeIndexZones or {}
                local hasZ = #zoneFilters > 0
                local qtyReq = math.max(0, math.floor(tonumber(config.TradeIndexAmount) or 1))
                local giveMap = type(s.Give) == "table" and s.Give or {}
                if countGiveSlots(giveMap) >= 8 then return false end
                for rawKey, cnt in pairs(mg.Characters) do
                    local qty = math.floor(tonumber(cnt) or 0)
                    if type(rawKey) == "string" and qty > 0 and not giveMap[rawKey] then
                        local cname = S.parseCharStack(rawKey)
                        local rar = S.getCharRarity(cname)
                        local cInfo = DATA.CHARS and DATA.CHARS[cname]
                        local cZone = cInfo and cInfo.z or nil
                        local rarOk = (not hasF) or listContainsCI(filters, rar)
                        local zoneOk = (not hasZ) or (cZone ~= nil and listContainsCI(zoneFilters, cZone))
                        if rarOk and zoneOk then
                            local sendQty = (qtyReq <= 0) and qty or math.min(qty, qtyReq)
                            if sendQty > 0 then
                                S.indexDoneAt = 0
                                S.setCooldown("trade_offer", 1.0)
                                S.sendGameEvent("MineTradeSetItem", rawKey, sendQty, s.SessionId, (tonumber(s.LastEditId) or 0) + 1)
                                return true
                            end
                        end
                    end
                end
                return false
            end
            offered = tryOfferUnits()
            if not offered and wantTradeItems then
                if not wantTradeIndex then
                    offered = tryOfferItems()
                else
                    if not S.indexDoneAt or S.indexDoneAt == 0 then
                        S.indexDoneAt = api.now()
                    elseif (api.now() - S.indexDoneAt) >= 12 then
                        offered = tryOfferItems()
                    end
                end
            end
            if not offered then
                S.setCooldown("trade_offer", 2.0)
            end
        end
        if config.AutoAcceptTrade == true or wantTradeIndex or wantTradeItems then
            if stage == "negotiate" and not s.MeReady and not S.isCooling("trade_ready") then
                S.setCooldown("trade_ready", 1.5)
                S.sendGameEvent("MineTradeReady", true, s.SessionId, s.Revision)
            elseif stage == "confirm" and not s.MeConfirmed and not S.isCooling("trade_confirm") then
                S.setCooldown("trade_confirm", 1.5)
                S.sendGameEvent("MineTradeConfirm", s.SessionId, s.Revision)
            end
        end
    end
end

function F.stepFast()
    if S.isControlEnabled("autoTapRock", config.AutoTapRocks) and not S.sellTravelActive then
        local okHub, attrHub = pcall(api.get_attribute, S.lp, "MineInTradeHub")
        if okHub and attrHub == true then
            return
        end
        local tapTarget = tostring(S.getControlVal("tapTarget", config.TapTarget or "lowest_hp"))
        local node = pickRockNode(tapTarget)
        local cd = node and node:child("NodeClick") or nil
        if cd then
            pcall(api.click, cd)
            S.bumpActions()
        end
    end
end

function F.stepSlow()
    local mg = S.getMineGame()
    local zKey = S.getZoneKey(mg)

    if S.isControlEnabled("autoCompleteTutorial", config.AutoCompleteTutorial) and mg.TutorialDone ~= true and not S.isCooling("tutorial") then
        S.setCooldown("tutorial", 20)
        S.sendGameEvent("MineTutorialGoalsDone")
        S.sendGameEvent("MineTutorialDone", "complete")
    end

    if S.isControlEnabled("autoTakeChest", config.AutoTakeChest) and not S.isCooling("take_chest") then
        local sec = math.max(1, math.min(60, tonumber(S.getControlVal("takeChestIntervalSec", 15)) or 15))
        if hasChestLoot(mg) or not next(mg.Pickaxes or {}) then
            S.sendGameEvent("MineTakeChest")
        end
        S.setCooldown("take_chest", sec)
    end

    if S.isControlEnabled("autoFocusCrew", config.AutoFocusCrew) and not S.sellTravelActive and not S.isCooling("focus_crew") then
        local sNode, sIdx = pickRockNode("special")
        if sNode and sIdx and type(mg.Holders) == "table" then
            local keys = {}
            for hk, hv in pairs(mg.Holders) do
                if type(hv) == "table" and hv.CharName then
                    table.insert(keys, hk)
                end
            end
            if #keys > 0 then
                S.sendGameEvent("MineFocusMany", keys, sIdx)
            end
        end
        S.setCooldown("focus_crew", 6)
    end

    local pauseSell = S.getControlVal("pauseSellDuringTrade", true) == true and S.currentTradeSession ~= nil
    if not pauseSell and (S.isControlEnabled("autoSellOres", config.AutoSellOres) or S.isControlEnabled("autoSellJunk", config.AutoSellJunk) or S.isControlEnabled("autoSellUnits", config.AutoSellUnits)) then
        if not S.isCooling("auto_sell") then
            local iv = math.max(5, math.min(120, tonumber(S.getControlVal("sellIntervalSec", config.SellInterval)) or 30))
            S.setCooldown("auto_sell", iv)
            runSellPass()
        end
    end

    if S.isControlEnabled("autoEquipBestMiners", config.AutoEquipBestMiners) and not S.sellTravelActive and not S.isCooling("equip_best") then
        local iv = math.max(5, math.min(120, tonumber(S.getControlVal("equipBestIntervalSec", 15)) or 15))
        S.setCooldown("equip_best", iv)
        if hasBetterMinerAvailable(mg) then
            S.sendGameEvent("MineEquipBest")
        end
    end

    if S.isControlEnabled("autoEquipBestAces", config.AutoEquipBestAces) and not S.sellTravelActive and not S.isCooling("equip_aces") then
        S.setCooldown("equip_aces", 10)
        runEquipAcesPass(mg)
    end

    if S.isControlEnabled("autoBuyPickaxes", config.AutoBuyPickaxes) and not S.isCooling("buy_pickaxes") then
        S.setCooldown("buy_pickaxes", 5)
        runPickaxeBuyPass()
    end

    if S.isControlEnabled("autoEquipBestPickaxes", config.AutoEquipBestPickaxes) and not S.isCooling("equip_pickaxes") then
        S.setCooldown("equip_pickaxes", 8)
        runEquipPickaxesPass()
    end

    -- Upgrades ("Damage", "Speed", "Mining") respecting Keep Money Reserve & Smart Growth
    if (S.isControlEnabled("upgradeDamage", config.UpgradeDamage) or S.isControlEnabled("upgradeWalkSpeed", config.UpgradeWalkSpeed) or S.isControlEnabled("upgradeMiningSpeed", config.UpgradeMiningSpeed)) and not S.isCooling("auto_upgrade") then
        S.setCooldown("auto_upgrade", 4)
        local spendable = S.computeSpendableMoney(S.getMoney())
        if spendable > 0 and type(mg.Holders) == "table" then
            local holders = {}
            for hk, hv in pairs(mg.Holders) do
                if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                    table.insert(holders, {
                        key = hk,
                        hv = hv,
                        sc = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant, hv.CharMineSpeedLevel),
                    })
                end
            end
            if S.isControlEnabled("smartGrowthTrainOne", config.SmartGrowthTrainOne) and #holders > 1 then
                table.sort(holders, function(a, b) return a.sc > b.sc end)
            end
            local candidates = {}
            local wantDmg = S.isControlEnabled("upgradeDamage", config.UpgradeDamage)
            local wantSpd = S.isControlEnabled("upgradeWalkSpeed", config.UpgradeWalkSpeed)
            local wantMine = S.isControlEnabled("upgradeMiningSpeed", config.UpgradeMiningSpeed)
            local maxDmg = math.floor(tonumber(S.getControlVal("maxDamageLevel", 0)) or 0)
            local maxSpd = math.floor(tonumber(S.getControlVal("maxWalkSpeedLevel", 0)) or 0)
            local maxMine = math.floor(tonumber(S.getControlVal("maxMiningSpeedLevel", 0)) or 0)
            local dmgCap = (maxDmg > 0) and maxDmg or 200
            local spdCap = (maxSpd > 0) and maxSpd or 100
            local mineCap = (maxMine > 0) and maxMine or 100
            for _, h in ipairs(holders) do
                if wantDmg then
                    local lv = tonumber(h.hv.CharLevel or h.hv.Level) or 1
                    if lv < dmgCap and not S.isCooling("upg:" .. h.key .. ":Damage") then
                        table.insert(candidates, { key = h.key, hv = h.hv, stat = "Damage", lv = lv })
                    end
                end
                if wantSpd then
                    local lv = tonumber(h.hv.CharSpeedLevel) or 0
                    if lv < spdCap and not S.isCooling("upg:" .. h.key .. ":Speed") then
                        table.insert(candidates, { key = h.key, hv = h.hv, stat = "Speed", lv = lv })
                    end
                end
                if wantMine then
                    local lv = tonumber(h.hv.CharMineSpeedLevel) or 0
                    if lv < mineCap and not S.isCooling("upg:" .. h.key .. ":Mining") then
                        table.insert(candidates, { key = h.key, hv = h.hv, stat = "Mining", lv = lv })
                    end
                end
            end
            if not S.isControlEnabled("smartGrowthTrainOne", config.SmartGrowthTrainOne) then
                table.sort(candidates, function(a, b) return a.lv < b.lv end)
            end
            for _, c in ipairs(candidates) do
                local before = c.lv
                S.sendGameEvent("MineUpgradeCharacter", c.key, c.stat, 1)
                api.wait(0.35)
                local hvAfter = (S.getMineGame().Holders or {})[c.key]
                local after = before
                if type(hvAfter) == "table" then
                    if c.stat == "Damage" then after = tonumber(hvAfter.CharLevel or hvAfter.Level) or before
                    elseif c.stat == "Speed" then after = tonumber(hvAfter.CharSpeedLevel) or before
                    else after = tonumber(hvAfter.CharMineSpeedLevel) or before end
                end
                if after <= before then
                    S.setCooldown("upg:" .. c.key .. ":" .. c.stat, 15)
                end
                break
            end
        end
    end

    if S.isControlEnabled("autoRollEnchant", config.AutoRollEnchant) and not S.isCooling("roll_enchant") then
        local dice = tonumber(mg.EnchantDice) or 0
        local wantEnch = string.lower(S.trim(S.getControlVal("targetEnchant", config.TargetEnchant)))
        local wantTier = DATA.ENCHANT_ORDER[wantEnch] or 5
        local bestTier = 0
        if type(mg.Enchants) == "table" then
            for _, eName in pairs(mg.Enchants) do
                local t = DATA.ENCHANT_ORDER[string.lower(tostring(eName))] or 0
                if t > bestTier then bestTier = t end
            end
        end
        if type(mg.EnchantItems) == "table" then
            for eName, qty in pairs(mg.EnchantItems) do
                if (tonumber(qty) or 0) > 0 then
                    local t = DATA.ENCHANT_ORDER[string.lower(tostring(eName))] or 0
                    if t > bestTier then bestTier = t end
                end
            end
        end
        if bestTier < wantTier and dice >= 1 then
            S.setCooldown("roll_enchant", 4.5)
            S.sendGameEvent("MineRollEnchant", 1, nil)
        else
            S.setCooldown("roll_enchant", 12)
        end
    end

    if S.isControlEnabled("autoEquipBestEnchants", config.AutoEquipBestEnchants) and not S.isCooling("equip_enchants") then
        S.setCooldown("equip_enchants", 8)
        runEquipEnchantsPass(mg)
    end

    if S.isControlEnabled("autoEquipBestGear", config.AutoEquipBestGear) and not S.isCooling("equip_gear") then
        S.setCooldown("equip_gear", 10)
        runEquipGearPass(mg)
    end

    if S.isControlEnabled("autoUpgradeTapPower", config.AutoUpgradeTapPower) and not S.isCooling("tap_upg") then
        local curTap = tonumber(mg.TapLevel) or 0
        if curTap < ((DATA.CORE_MAX and DATA.CORE_MAX.Tap) or 48) and S.computeSpendableMoney(S.getMoney()) > 0 then
            S.setCooldown("tap_upg", 12)
            S.sendGameEvent("MineUpgradeTap")
        else
            S.setCooldown("tap_upg", 25)
        end
    end

    if S.isControlEnabled("autoBuyMinerSlots", config.AutoBuyMinerSlots) and not S.isCooling("buy_slot") then
        local curSlots = tonumber(mg.MinerSlots) or 5
        if curSlots < 13 and S.computeSpendableMoney(S.getMoney()) > 0 then
            S.setCooldown("buy_slot", 15)
            S.sendGameEvent("MineBuyMinerSlot")
        else
            S.setCooldown("buy_slot", 30)
        end
    end

    local function getSkillNodePips(zSkills, node)
        local famLv = tonumber(zSkills and zSkills[node.fam]) or 0
        return math.clamp(famLv - (tonumber(node.off) or 0), 0, tonumber(node.pips) or 1)
    end

    local function isSkillNodeMaxed(zSkills, node)
        return getSkillNodePips(zSkills, node) >= (tonumber(node.pips) or 1)
    end

    local function isSkillNodeOpen(nodeById, zSkills, node)
        if type(node.par) ~= "table" or #node.par == 0 then
            return true
        end
        for _, pId in ipairs(node.par) do
            local pNode = nodeById[pId]
            if not pNode or not isSkillNodeMaxed(zSkills, pNode) then
                return false
            end
        end
        return true
    end

    local function getSkillMax(zKey, fam)
        local zm = SKILL_TREES.MAX and SKILL_TREES.MAX[zKey]
        return (zm and zm[fam]) or 999
    end

    local function getSkillCost(zKey, curFamLv, fam)
        local zc = SKILL_TREES.COSTS and SKILL_TREES.COSTS[zKey]
        local arr = zc and zc[fam]
        if type(arr) ~= "table" or #arr == 0 then
            return math.huge
        end
        local idx = math.min(math.max(1, math.floor(tonumber(curFamLv) or 0) + 1), #arr)
        return tonumber(arr[idx]) or math.huge
    end

    local function powerGateOpen(zKey, fam, nextLv)
        local okP, rawP = pcall(api.get_attribute, S.lp, "MinePower")
        local myPow = (okP and tonumber(rawP)) or 0
        if fam == "NodeLevel" then
            local reqTbl = SKILL_TREES.NL_REQ and SKILL_TREES.NL_REQ[zKey]
            local req = reqTbl and reqTbl[nextLv]
            if req and myPow < req then
                return false
            end
        elseif fam == "BigNode" then
            local reqTbl = SKILL_TREES.BN_REQ and SKILL_TREES.BN_REQ[zKey]
            local req = reqTbl and reqTbl[nextLv]
            if req and myPow < req then
                return false
            end
        end
        return true
    end

    local function isZoneResearchComplete(skillsMap, zKey)
        local nodes = SKILL_TREES.TREES and SKILL_TREES.TREES[zKey]
        if type(nodes) ~= "table" or #nodes == 0 then
            return false
        end
        local zSkills = type(skillsMap and skillsMap[zKey]) == "table" and skillsMap[zKey] or {}
        local famTotals = {}
        local famComp = {}
        for _, node in ipairs(nodes) do
            famTotals[node.fam] = (famTotals[node.fam] or 0) + (tonumber(node.pips) or 1)
            if node.comp ~= nil then
                local prevC = famComp[node.fam]
                local nc = tonumber(node.comp) or 0
                famComp[node.fam] = prevC and math.min(prevC, nc) or nc
            end
        end
        local done = 0
        local total = 0
        for fam, pipSum in pairs(famTotals) do
            local target = math.min(pipSum, getSkillMax(zKey, fam))
            if famComp[fam] ~= nil then
                target = math.min(target, famComp[fam])
            end
            if target > 0 then
                total = total + target
                done = done + math.min(math.floor(tonumber(zSkills[fam]) or 0), target)
            end
        end
        return total > 0 and done >= total
    end

    if S.isControlEnabled("autoResearch", config.AutoResearch) and not S.isCooling("research") then
        local spendable = S.computeSpendableMoney(S.getMoney())
        if spendable > 0 then
            local unlockedMap = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or { Z1 = true }
            local skillsMap = type(mg.Skills) == "table" and mg.Skills or {}
            local bestPick = nil
            for i = 1, #DATA.ZONE_KEYS do
                local zk = DATA.ZONE_KEYS[i]
                if i == 1 or unlockedMap[zk] == true or unlockedMap[i] == true then
                    local nodes = SKILL_TREES.TREES and SKILL_TREES.TREES[zk]
                    if type(nodes) == "table" then
                        local zSkills = type(skillsMap[zk]) == "table" and skillsMap[zk] or {}
                        local nodeById = {}
                        for _, n in ipairs(nodes) do
                            nodeById[n.id] = n
                        end
                        for _, n in ipairs(nodes) do
                            local coolKey = "res_node:" .. zk .. ":" .. n.id
                            if not S.isCooling(coolKey)
                                and not isSkillNodeMaxed(zSkills, n)
                                and isSkillNodeOpen(nodeById, zSkills, n)
                            then
                                local curFamLv = math.floor(tonumber(zSkills[n.fam]) or 0)
                                local famMax = getSkillMax(zk, n.fam)
                                if curFamLv < famMax and powerGateOpen(zk, n.fam, curFamLv + 1) then
                                    local cost = getSkillCost(zk, curFamLv, n.fam)
                                    if cost <= spendable then
                                        if not bestPick or cost < bestPick.cost then
                                            bestPick = { zk = zk, node = n, curFamLv = curFamLv, cost = cost, coolKey = coolKey }
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
            if bestPick then
                S.setCooldown("research", 2.0)
                local okBuy = S.sendGameEvent("MineBuySkill", bestPick.zk, bestPick.node.fam, bestPick.node.id)
                if okBuy then
                    api.wait(0.35)
                    local newMg = S.getMineGame()
                    local newZs = type(newMg.Skills) == "table" and type(newMg.Skills[bestPick.zk]) == "table" and newMg.Skills[bestPick.zk] or {}
                    local afterLv = math.floor(tonumber(newZs[bestPick.node.fam]) or 0)
                    if afterLv > bestPick.curFamLv then
                        S.setCooldown("research", 0.35)
                    else
                        S.setCooldown(bestPick.coolKey, 15)
                        S.setCooldown("research", 1.5)
                    end
                else
                    S.setCooldown(bestPick.coolKey, 15)
                end
            else
                S.setCooldown("research", 6)
            end
        else
            S.setCooldown("research", 6)
        end
    end

    if S.isControlEnabled("autoUnlockBestZone", config.AutoUnlockBestZone) and not S.isCooling("unlock_zone") then
        S.setCooldown("unlock_zone", 6)
        local highestIdx = 1
        for _ = 1, 4 do
            local mgZ = S.getMineGame()
            local unlocked = type(mgZ.UnlockedZones) == "table" and mgZ.UnlockedZones or { Z1 = true }
            highestIdx = 1
            local nextLocked = nil
            local nextIdx = nil
            local nextCost = nil
            for i = 1, #DATA.ZONE_KEYS do
                local zk = DATA.ZONE_KEYS[i]
                if i == 1 or unlocked[zk] == true or unlocked[i] == true then
                    highestIdx = i
                elseif not nextLocked then
                    nextLocked = zk
                    nextIdx = i
                    nextCost = DATA.ZONE_COSTS[zk]
                end
            end
            if nextLocked and nextCost and nextCost > 0 and S.getMoney() >= nextCost and not S.isCooling("zone_buy:" .. nextLocked) then
                S.setCooldown("zone_buy:" .. nextLocked, 12)
                S.sendGameEvent("MineSelectZone", nextLocked)
                api.wait(0.5)
                local afterUnl = (S.getMineGame().UnlockedZones) or {}
                if afterUnl[nextLocked] == true or afterUnl[nextIdx] == true then
                    highestIdx = nextIdx
                else
                    break
                end
            else
                break
            end
        end
        local curZ = S.getZoneNum(S.getMineGame())
        if highestIdx > curZ then
            S.sendGameEvent("MineSelectZone", "Z" .. tostring(highestIdx))
        end
    end

    if S.isControlEnabled("autoExpandPlotAnnex", config.AutoExpandPlotAnnex) and mg.PlotExpanded ~= true and not S.isCooling("expand_plot") then
        S.setCooldown("expand_plot", 25)
        S.sendGameEvent("MineExpandPlot")
    end

    if S.isControlEnabled("autoColossusMaxLevel", config.AutoColossusMaxLevel) and not S.isCooling("colossus") then
        local ownedLv = tonumber(mg.BigNodeLevel or mg.ColossusLevel) or 0
        local runLv = tonumber(mg.BigNodeRunLevel) or 0
        if ownedLv > 0 and runLv < ownedLv then
            S.sendGameEvent("MineBigNodeToggle", ownedLv)
        end
        S.setCooldown("colossus", 10)
    end

    if S.isControlEnabled("autoRollMutation", config.AutoRollMutation) and type(mg.Holders) == "table" and not S.isCooling("roll_mut") then
        local slots = S.getControlVal("minerSlotsToRoll", config.MinerSlotsToRoll)
        local wantMut = string.lower(S.trim(S.getControlVal("targetMutation", config.TargetMutation)))
        local wantRank = DATA.MUTATION_ORDER[wantMut] or 5
        if type(slots) == "table" and #slots > 0 and S.computeSpendableMoney(S.getMoney()) > 0 then
            for _, sk in ipairs(slots) do
                local hv = mg.Holders[sk]
                if type(hv) == "table" and hv.CharName and not S.isCooling("mut_slot:" .. sk) then
                    local curMut = string.lower(tostring(hv.CharVariant or hv.Mutation or "normal"))
                    local curRank = DATA.MUTATION_ORDER[curMut] or 1
                    if curRank < wantRank then
                        S.setCooldown("roll_mut", 2.0)
                        S.sendGameEvent("MineRollMutation", sk)
                        api.wait(0.4)
                        local hvAfter = (S.getMineGame().Holders or {})[sk]
                        local nextMut = type(hvAfter) == "table" and string.lower(tostring(hvAfter.CharVariant or hvAfter.Mutation or "normal")) or curMut
                        if nextMut == curMut then
                            S.setCooldown("mut_slot:" .. sk, 15)
                        end
                        break
                    end
                end
            end
        end
    end

    if S.isControlEnabled("holdPickstorm", false) and not S.isCooling("pickstorm") then
        S.setCooldown("pickstorm", 10)
        local staffKey = nil
        if type(mg.Staffs) == "table" then
            for k, cnt in pairs(mg.Staffs) do
                if type(k) == "string" and (tonumber(cnt) or 0) > 0 and string.lower(k):find("pickstorm", 1, true) then
                    staffKey = k
                    break
                end
            end
        end
        if staffKey then
            local hb = type(mg.Hotbar) == "table" and mg.Hotbar or {}
            local slotKey = nil
            for sk, item in pairs(hb) do
                if item == staffKey then
                    slotKey = tostring(sk)
                    break
                end
            end
            if not slotKey then
                for i = 1, 9 do
                    local sk = tostring(i)
                    if not hb[sk] or hb[sk] == "" then
                        slotKey = sk
                        break
                    end
                end
                slotKey = slotKey or "9"
                S.sendGameEvent("MineAssignHotbar", slotKey, staffKey)
                api.wait(0.35)
            end
            if slotKey and tostring(mg.Equipped or "") ~= slotKey then
                S.sendGameEvent("MineEquipSlot", slotKey)
            end
        end
    end

    runRewardsAndTradePass()
    S.flushActions()
end

return F
