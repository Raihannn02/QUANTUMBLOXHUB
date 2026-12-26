-- QUANTUMBLOXHUB — My Anime Mine Dedicated Trade SDK Engine (v12)
-- Strict 4-Phase Priority (100% Concept Preserved — Zero Items Skipped):
--   Phase 1: INDEX_TRADE_BACK (Accept + Simultaneous 2-Way Ping-Pong Return Per Session, Zero Leftover Units, Crew/Hotbar Lock Guard)
--   Phase 2: CLAIM_INDEX_REWARDS (Smart Exact-Completion Sweep Across Z1-Z16 + Limited/Exclusive/Scaled Before Items)
--   Phase 3: TRADE_ITEMS (Send Selected Items, Default Gems/Dice/Scrolls, 0 = ALL)
--   Phase 4: COMPLETED (Double-Verified Zero Remaining -> Auto Leave & OFF via api.finish)

local S = require("./state")
local DATA = S.DATA

local F = {}

-- Pre-compute static character pool sizes per Index category for smart completion filtering
local CATEGORY_POOL_COUNTS = {}
local SPECIAL_INDEX_CATS = { Limited = true, Exclusive = true, Scaled = true }
do
    if type(DATA.CHARS) == "table" then
        for _, meta in pairs(DATA.CHARS) do
            if type(meta) == "table" then
                local rar = tostring(meta.r or "Common")
                if SPECIAL_INDEX_CATS[rar] then
                    CATEGORY_POOL_COUNTS[rar] = (CATEGORY_POOL_COUNTS[rar] or 0) + 1
                else
                    local zk = meta.z
                    if not zk and tonumber(meta.t) and tonumber(meta.t) > 0 then
                        local zNum = math.max(1, math.min(16, math.floor((tonumber(meta.t) - 1) / 8) + 1))
                        zk = "Z" .. tostring(zNum)
                    end
                    if type(zk) == "string" and zk ~= "" then
                        CATEGORY_POOL_COUNTS[zk] = (CATEGORY_POOL_COUNTS[zk] or 0) + 1
                    end
                end
            end
        end
    end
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

local function countMapKeys(tbl)
    if type(tbl) ~= "table" then return 0 end
    local c = 0
    for _ in pairs(tbl) do c = c + 1 end
    return c
end

local function countLedgerUnits(tbl)
    if type(tbl) ~= "table" then return 0 end
    local total = 0
    for _, v in pairs(tbl) do
        total = total + math.max(0, math.floor(tonumber(v) or 0))
    end
    return total
end

-- Build Crew (Holders / Aces / Untradeable) & Hotbar lock maps so native Kaitun crew units never block Phase 1
local function getCrewAndHotbarLocks(mg)
    local lockedCounts = {}
    local hotbarSlots = {}
    local equippedKey = (type(mg) == "table" and type(mg.Equipped) == "string") and mg.Equipped or nil

    if type(mg) == "table" then
        if type(mg.Aces) == "table" then
            for _, v in pairs(mg.Aces) do
                if type(v) == "string" and v ~= "" then
                    lockedCounts[v] = (lockedCounts[v] or 0) + 1
                end
            end
        end
        if type(mg.Holders) == "table" then
            for _, hv in pairs(mg.Holders) do
                if type(hv) == "table" then
                    local hk = hv.Key or hv.CharKey or hv.Unit or hv.Char
                    if type(hk) == "string" and hk ~= "" then
                        lockedCounts[hk] = (lockedCounts[hk] or 0) + 1
                    end
                elseif type(hv) == "string" and hv ~= "" then
                    lockedCounts[hv] = (lockedCounts[hv] or 0) + 1
                end
            end
        end
        local untradeTbl = (type(mg.Untradeable) == "table" and mg.Untradeable)
            or (type(mg.UntradeableCharacters) == "table" and mg.UntradeableCharacters)
            or nil
        if type(untradeTbl) == "table" then
            for uk, uv in pairs(untradeTbl) do
                if type(uk) == "string" then
                    local n = (uv == true) and 999 or math.max(0, math.floor(tonumber(uv) or 0))
                    if n > 0 then
                        lockedCounts[uk] = (lockedCounts[uk] or 0) + n
                    end
                end
            end
        end
        if type(mg.Hotbar) == "table" then
            for slotKey, itemKey in pairs(mg.Hotbar) do
                if type(itemKey) == "string" and itemKey ~= "" and hotbarSlots[itemKey] == nil then
                    hotbarSlots[itemKey] = slotKey
                end
            end
        end
    end
    return lockedCounts, hotbarSlots, equippedKey
end

-- Build exact list of Index units to return right now:
-- Priority 1: EVERY unit in S.receivedLedger (100% returned, zero left behind; auto-clears hotbar if needed).
-- Priority 2: Unlocked, tradeable native bag units matching TradeIndexZones & TradeIndexRarities (skips equipped crew/aces).
local function collectEligibleIndexUnits(mg)
    if config.AutoTradeBackIndex ~= true or type(mg.Characters) ~= "table" then
        return {}
    end
    local rarFilters = type(config.TradeIndexRarities) == "table" and config.TradeIndexRarities or {}
    local hasRar = #rarFilters > 0
    local zoneFilters = type(config.TradeIndexZones) == "table" and config.TradeIndexZones or {}
    local hasZone = #zoneFilters > 0
    local qtyMode = math.max(0, math.floor(tonumber(config.TradeIndexQuantity) or 0))
    local lockedCounts, hotbarSlots, equippedKey = getCrewAndHotbarLocks(mg)

    local list = {}
    for rawKey, rawCnt in pairs(mg.Characters) do
        local qty = math.floor(tonumber(rawCnt) or 0)
        if type(rawKey) == "string" and qty > 0 then
            local ledgerQty = tonumber(S.receivedLedger[rawKey]) or 0
            if ledgerQty > 0 then
                -- Priority 1: ALWAYS return every received unit immediately (zero units left behind!)
                local sendQty = math.min(qty, (qtyMode <= 0) and qty or math.max(ledgerQty, qtyMode))
                if sendQty > 0 then
                    table.insert(list, {
                        key = rawKey,
                        qty = sendQty,
                        priority = 1,
                        fromLedger = true,
                        hotbarSlot = hotbarSlots[rawKey],
                    })
                end
            elseif not S.untradeableKeys[rawKey] then
                local cname = S.parseCharStack(rawKey)
                local rar, cZone = S.getCharMeta(cname)
                local rarOk = (not hasRar) or listContainsCI(rarFilters, rar)
                local zoneOk = (not hasZone) or (cZone ~= nil and listContainsCI(zoneFilters, cZone))
                if rarOk and zoneOk then
                    local locked = (lockedCounts[rawKey] or 0)
                    if hotbarSlots[rawKey] ~= nil or equippedKey == rawKey then
                        locked = locked + 1
                    end
                    local availOwn = math.max(0, qty - locked)
                    local sendQty = (qtyMode <= 0) and availOwn or math.min(availOwn, qtyMode)
                    if sendQty > 0 then
                        table.insert(list, {
                            key = rawKey,
                            qty = sendQty,
                            priority = 2,
                            fromLedger = false,
                            hotbarSlot = nil,
                        })
                    end
                end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.priority ~= b.priority then return a.priority < b.priority end
        return a.key < b.key
    end)
    return list
end

local function collectEligibleItems(mg)
    if config.AutoTradeItems ~= true then
        return {}
    end
    local itemsList = type(config.TradeItemsToSend) == "table" and config.TradeItemsToSend or {}
    if #itemsList == 0 then
        return {}
    end
    local reqAmt = math.max(0, math.floor(tonumber(config.TradeItemAmount) or 0))
    local out = {}
    for _, itemName in ipairs(itemsList) do
        if type(itemName) == "string" and itemName ~= "" then
            local have = (type(mg.Items) == "table" and tonumber(mg.Items[itemName]))
                or (type(mg.Potions) == "table" and tonumber(mg.Potions[itemName]))
                or (itemName == "Gems" and tonumber(mg.Gems))
                or (itemName == "Enchanted Dice" and tonumber(mg.EnchantDice))
                or (itemName == "Summon Scroll" and tonumber(mg.SummonScrolls))
                or 0
            local avail = math.floor(have)
            local desired = 0
            if reqAmt <= 0 then
                desired = avail
            else
                local alreadySent = tonumber(S.sentItemsLedger[itemName]) or 0
                local remainingGoal = math.max(0, reqAmt - alreadySent)
                desired = math.min(avail, remainingGoal)
            end
            if desired > 0 then
                table.insert(out, { name = itemName, qty = desired })
            end
        end
    end
    return out
end

-- Phase 2: Smart Exact-Completion Index Rewards Sweep (Z1..Z16 + Limited/Exclusive/Scaled, R1..R4, skips empty/unreached tiers in 0ms)
local function runIndexClaimSweep(mg)
    if config.AutoClaimIndexRewards ~= true then
        return false
    end
    local discMap = (type(mg.Found) == "table" and next(mg.Found) ~= nil and mg.Found)
        or (type(mg.CharacterIndex) == "table" and next(mg.CharacterIndex) ~= nil and mg.CharacterIndex)
        or (type(mg.Index) == "table" and next(mg.Index) ~= nil and mg.Index)
        or nil
    if type(discMap) ~= "table" then
        return false
    end

    local totalFound = 0
    local foundByCat = {}
    for rawChar, val in pairs(discMap) do
        if val == true or (tonumber(val) or 0) > 0 then
            totalFound = totalFound + 1
            local cname = S.parseCharStack(tostring(rawChar))
            local rar, cZone = S.getCharMeta(cname)
            if SPECIAL_INDEX_CATS[rar] then
                foundByCat[rar] = (foundByCat[rar] or 0) + 1
            elseif type(cZone) == "string" and cZone ~= "" then
                foundByCat[cZone] = (foundByCat[cZone] or 0) + 1
            else
                -- Unknown newly-added character: credit all zones safely so new game patch units never skip claims
                foundByCat._unknown = (foundByCat._unknown or 0) + 1
            end
        end
    end

    if S.lastIndexFoundCount ~= nil and totalFound > S.lastIndexFoundCount then
        for ck in pairs(S.cooldowns) do
            if type(ck) == "string" and ck:sub(1, 5) == "idxr:" then
                S.cooldowns[ck] = nil
            end
        end
    end
    S.lastIndexFoundCount = totalFound

    local claimedMap = type(mg.IndexRewards) == "table" and mg.IndexRewards
        or (type(mg.IndexClaimed) == "table" and mg.IndexClaimed)
        or {}

    local categories = {}
    for i = 1, 16 do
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

    local extraUnknown = foundByCat._unknown or 0
    local sentAny = false
    local sentCount = 0
    for _, cat in ipairs(categories) do
        if sentCount >= 12 or S.currentTradeSession ~= nil or #S.pendingTradeRequests > 0 then
            break
        end
        local catKey = cat.key
        local foundInCat = (foundByCat[catKey] or 0) + extraUnknown
        local poolInCat = CATEGORY_POOL_COUNTS[catKey] or 0
        if foundInCat > 0 then
            local catClaimed = type(claimedMap[catKey]) == "table" and claimedMap[catKey] or nil
            for _, tKey in ipairs(cat.tiers) do
                if sentCount >= 12 or S.currentTradeSession ~= nil or #S.pendingTradeRequests > 0 then
                    break
                end
                local reqRatio = tonumber(tKey) or 1
                local estRatio = (poolInCat > 0) and (foundInCat / poolInCat) or 1
                -- Skip tiers far below completion in 0ms, while keeping generous 0.18 safety margin so 0 unlocked tiers are ever missed
                if (estRatio + 0.18) >= reqRatio then
                    local tierTbl = catClaimed and (catClaimed[tKey] or catClaimed[tonumber(tKey)]) or nil
                    if tierTbl ~= true then
                        local rLimit = cat.maxR or 2
                        for rIdx = 1, rLimit do
                            if sentCount >= 12 or S.currentTradeSession ~= nil or #S.pendingTradeRequests > 0 then
                                break
                            end
                            local rKey = "R" .. tostring(rIdx)
                            local already = type(tierTbl) == "table"
                                and (tierTbl[rKey] == true or tierTbl[rIdx] == true or tierTbl[tostring(rIdx)] == true)
                            local sig = catKey .. ":" .. tKey .. ":" .. tostring(rIdx)
                            local cdKey = "idxr:" .. sig
                            if not already and not S.indexSkipPermanent[sig] and not S.isCooling(cdKey) then
                                S.setCooldown(cdKey, 180)
                                S.sendGameEvent("MineIndexClaim", catKey, tKey, rIdx)
                                sentAny = true
                                sentCount = sentCount + 1
                                api.wait(0.60)
                            end
                        end
                    end
                end
            end
        end
    end
    return sentAny
end

local function handleActiveTradeSession(mg, indexUnits, itemEntries, canTradeItems)
    local s = S.currentTradeSession
    if type(s) ~= "table" or not s.SessionId then
        return
    end
    if S.currentTradeUpdatedAt and (api.now() - S.currentTradeUpdatedAt) > 65 then
        pcall(S.sendGameEvent, "MineTradeCancel", s.SessionId)
        S.currentTradeSession = nil
        S.currentTradeUpdatedAt = nil
        S.activeOutgoingTradeTargetId = nil
        return
    end

    local MAX_TRADE_SLOTS = 8
    local stage = tostring(s.Stage or "negotiate")
    local giveMap = type(s.Give) == "table" and s.Give or {}
    local stagedCount = countMapKeys(giveMap)
    local stagedNew = false

    if stage == "negotiate" and not s.MeReady and not S.isCooling("trade_offer") then
        local editId = tonumber(s.LastEditId) or 0
        -- Priority 1: Stage Index Units FIRST (supports Simultaneous 2-Way Ping-Pong Swap up to full 8 slots!)
        if #indexUnits > 0 and stagedCount < MAX_TRADE_SLOTS then
            local toStage = {}
            for _, u in ipairs(indexUnits) do
                if not giveMap[u.key] then
                    table.insert(toStage, u)
                    if (stagedCount + #toStage) >= MAX_TRADE_SLOTS then
                        break
                    end
                end
            end
            if #toStage > 0 then
                S.setCooldown("trade_offer", 1.1)
                for _, u in ipairs(toStage) do
                    if not S.currentTradeSession or S.currentTradeSession.SessionId ~= s.SessionId then
                        break
                    end
                    if u.fromLedger and u.hotbarSlot ~= nil then
                        pcall(S.sendGameEvent, "MineAssignHotbar", u.hotbarSlot, "")
                        api.wait(0.20)
                    end
                    editId = editId + 1
                    S.sendGameEvent("MineTradeSetItem", u.key, u.qty, s.SessionId, editId)
                    stagedNew = true
                    api.wait(0.26)
                end
                -- Settle wait so server syncs all staged slots before Ready & detect any untradeable native stack
                api.wait(0.48)
                local latestSess = S.currentTradeSession
                if type(latestSess) == "table" and latestSess.SessionId == s.SessionId and tostring(latestSess.Stage or "negotiate") == "negotiate" then
                    local latestGive = type(latestSess.Give) == "table" and latestSess.Give or {}
                    for _, u in ipairs(toStage) do
                        if not u.fromLedger and (tonumber(latestGive[u.key]) or 0) <= 0 then
                            local fc = (S.stageFailCounts[u.key] or 0) + 1
                            S.stageFailCounts[u.key] = fc
                            if fc >= 2 then
                                S.untradeableKeys[u.key] = true
                            end
                        end
                    end
                end
            end
        -- Priority 3: Stage Items ONLY when Phase 1 & Phase 2 are complete (up to full 8 slots)
        elseif canTradeItems and #itemEntries > 0 and stagedCount < MAX_TRADE_SLOTS then
            local toStage = {}
            for _, it in ipairs(itemEntries) do
                if not giveMap[it.name] then
                    table.insert(toStage, it)
                    if (stagedCount + #toStage) >= MAX_TRADE_SLOTS then
                        break
                    end
                end
            end
            if #toStage > 0 then
                S.setCooldown("trade_offer", 1.1)
                for _, it in ipairs(toStage) do
                    if not S.currentTradeSession or S.currentTradeSession.SessionId ~= s.SessionId then
                        break
                    end
                    editId = editId + 1
                    S.sendGameEvent("MineTradeSetItem", it.name, it.qty, s.SessionId, editId)
                    stagedNew = true
                    api.wait(0.26)
                end
                api.wait(0.45)
            end
        end
    end

    if stagedNew then
        return
    end

    -- Partner offer-staging guard: wait 1.05s after partner finishes staging (or partner Ready) before Ready/Confirm
    local partnerSettled = (s.ThemReady == true) or ((api.now() - (S.partnerOfferChangedAt or 0)) >= 1.05)
    if config.AutoAcceptTrade == true or #indexUnits > 0 or (canTradeItems and #itemEntries > 0) then
        if stage == "negotiate" and not s.MeReady and partnerSettled and not S.isCooling("trade_ready") then
            S.setCooldown("trade_ready", 1.35)
            S.sendGameEvent("MineTradeReady", true, s.SessionId, s.Revision)
        elseif stage == "confirm" and not s.MeConfirmed and not S.isCooling("trade_confirm") then
            S.setCooldown("trade_confirm", 1.35)
            S.sendGameEvent("MineTradeConfirm", s.SessionId, s.Revision)
        end
    end
end

local doneCandidateSince = 0
local lastConfirmRetryAt = 0
local busyWithoutSessionSince = 0
local lastTargetHintAt = -math.huge
local BUSY_STUCK_SEC = 45

-- Runs even when the rest of the step cannot: an unanswered request keeps this account busy for the whole server
local function answerPendingRequest(nowT)
    for i = #S.pendingTradeRequests, 1, -1 do
        if nowT - (S.pendingTradeRequests[i].ReceivedAt or 0) > 25 then
            table.remove(S.pendingTradeRequests, i)
        end
    end
    if config.AutoAcceptTrade ~= true or S.currentTradeSession or #S.pendingTradeRequests == 0 then
        return false
    end
    local req = table.remove(S.pendingTradeRequests, 1)
    S.resolveTarget()
    local accept = S.isTargetSender(req.SenderName, req.SenderUserId)
    if accept then
        doneCandidateSince = 0
        S.everMetTarget = true
        S.targetUid = S.targetUid or req.SenderUserId
        S.targetSeenAt = nowT
        S.lastTradeActivityAt = nowT
    else
        warn(string.format("[QBX-TRADE] Declined trade from %s (%s): not the configured Target Username",
            tostring(req.SenderName), tostring(req.SenderUserId)))
    end
    S.sendGameEvent("MineTradeRespond", accept, req.RequestId)
    return true
end

-- The server says we are in a trade but no session ever reached us: only a fresh join clears that state
local function recoverStuckBusy(nowT)
    local ok, busy = pcall(api.get_attribute, S.lp, "MineTradeBusy")
    if not ok or busy ~= true or S.currentTradeSession or #S.pendingTradeRequests > 0 then
        busyWithoutSessionSince = 0
        return false
    end
    if busyWithoutSessionSince == 0 then
        busyWithoutSessionSince = nowT
    end
    if nowT - busyWithoutSessionSince < BUSY_STUCK_SEC then
        return false
    end
    busyWithoutSessionSince = 0
    S.phase = "Rejoining (Trade Stuck)"
    S.rejoinServer()
    return true
end

function F.formatLiveStatus(mg)
    local p = tostring(S.phase or "Waiting Target")
    local targetStr = S.trim(tostring(config.TargetUsername or ""))
    if targetStr == "" then targetStr = "Any" end

    if p:sub(1, 6) == "Queued" then
        return p .. " — Waiting PS"
    elseif p == "Joining PS" then
        return "Joining Private Server..."
    elseif p == "Trade Locked" then
        return string.format("Trade Locked (Z%d/16)", S.getZoneNum(mg))
    elseif p == "Syncing Trade" then
        return "Syncing Trade State..."
    elseif p == "Syncing Data" then
        return "Syncing Player Data..."
    elseif p == "Waiting Target" then
        return "Waiting Target (@" .. targetStr .. ")"
    elseif p == "Waiting Main Index" then
        local w = S.waitingMainIndexSince > 0 and math.min(45, math.max(0, math.floor(api.now() - S.waitingMainIndexSince))) or 0
        return string.format("Waiting Main Index (%ds/45s)", w)
    elseif p == "Index Ping-Pong" or p == "Index Trade Back" then
        local rem = countLedgerUnits(S.receivedLedger)
        return string.format("Index Ping-Pong (Ret %d · Rem %d)", S.unitsReturnedCount, rem)
    elseif p == "Waiting Next Batch" then
        return string.format("Index Settle (Ret %d)", S.unitsReturnedCount)
    elseif p == "Claiming Index" then
        return string.format("Claiming Index Rewards (+%d)", S.indexClaimedCount)
    elseif p == "Trading Items" then
        local gems = tonumber(mg.Gems) or 0
        local dice = tonumber(mg.EnchantDice) or 0
        local scrolls = tonumber(mg.SummonScrolls) or 0
        local parts = {}
        if gems > 0 then table.insert(parts, S.formatCompact(gems) .. " Gems") end
        if dice > 0 then table.insert(parts, tostring(dice) .. " Dice") end
        if scrolls > 0 then table.insert(parts, tostring(scrolls) .. " Scr") end
        if #parts > 0 then
            return "Sending " .. table.concat(parts, " · ")
        end
        return "Sending Items..."
    elseif p == "Verifying Done" then
        local vd = doneCandidateSince > 0 and math.min(5, math.max(0, math.floor(api.now() - doneCandidateSince))) or 0
        return string.format("Verifying Done (%ds/5s)", vd)
    elseif p == "Completed" then
        return config.AutoLeaveWhenDone == true and "Done — Moving to Finished Pool" or "All Trades Complete (Standby)"
    end
    return p .. " (@" .. targetStr .. ")"
end

function F.step()
    if S.licenseRevoked or S.tradeComplete then
        return
    end
    if not (S.handshakeDone and S.dataReady) then
        S.phase = "Syncing Data"
        return
    end
    if answerPendingRequest(api.now()) or recoverStuckBusy(api.now()) then
        return
    end

    local mg = S.getMineGame()
    local nowT = api.now()

    -- Verify trade readiness attribute (MineTradeOpen) so locked accounts report clearly & delayed load recovers
    local okOpen, attrOpen = pcall(api.get_attribute, S.lp, "MineTradeOpen")
    if okOpen and attrOpen == false and not S.currentTradeSession then
        if S.getZoneNum(mg) < 16 and mg.TradeUnlocked ~= true then
            S.phase = "Trade Locked"
            return
        elseif (nowT - lastConfirmRetryAt) >= 12 then
            lastConfirmRetryAt = nowT
            local cl = S.remotes and S.remotes:child("ConfirmLoad")
            if cl then pcall(api.fire_server, cl) end
            local pcl = S.remotes and S.remotes:child("PlayerClientLoaded")
            if pcl then pcall(api.fire_server, pcl) end
            S.phase = "Syncing Trade"
            return
        end
    end

    local targetUid, otherNames = S.resolveTarget()
    local targetLower = string.lower(S.trim(tostring(config.TargetUsername or "")))
    if targetUid then
        S.everMetTarget = true
    end

    local indexUnits = collectEligibleIndexUnits(mg)
    local itemEntries = collectEligibleItems(mg)
    local ledgerRemaining = countMapKeys(S.receivedLedger)
    local indexQuietFor = nowT - (S.lastIndexActivityAt or 0)
    local needWaitForMainIndex = (config.AutoTradeBackIndex == true)
        and (S.receivedAnyIndexCount <= 0)
        and (#indexUnits == 0)
    local indexDone = (not needWaitForMainIndex)
        and (ledgerRemaining == 0)
        and (#indexUnits == 0)
        and (indexQuietFor >= 12)

    -- If currently inside a trade session, handle it immediately (including Simultaneous 2-Way Swap!)
    if type(S.currentTradeSession) == "table" and S.currentTradeSession.SessionId then
        doneCandidateSince = 0
        S.targetSeenAt = nowT
        if #indexUnits > 0 then
            S.phase = "Index Ping-Pong"
        elseif indexDone and S.indexRewardsSweepDone and #itemEntries > 0 then
            S.phase = "Trading Items"
        else
            S.phase = "Accepting Trade"
        end
        handleActiveTradeSession(mg, indexUnits, itemEntries, indexDone and S.indexRewardsSweepDone == true)
        return
    end

    -- Wait for TargetUsername to be in server before starting Phase 1 / Phase 2 / Phase 3 / Phase 4
    if targetLower ~= "" and not targetUid then
        doneCandidateSince = 0
        S.waitingMainIndexSince = 0
        S.phase = "Waiting Target"
        if nowT - lastTargetHintAt >= 60 then
            lastTargetHintAt = nowT
            warn(string.format("[QBX-TRADE] Target @%s is not in this server. Players here: %s",
                targetLower, #otherNames > 0 and table.concat(otherNames, ", ") or "none"))
        end
        return
    end

    -- PHASE 1: INDEX TRADE BACK (Simultaneous 2-Way Swap Courtesy Window + Proactive Closing Return)
    if #indexUnits > 0 then
        doneCandidateSince = 0
        S.waitingMainIndexSince = 0
        S.indexRewardsSweepDone = false
        S.phase = "Index Ping-Pong"
        -- Give Main Acc a 2.2s courtesy window right after receiving a batch so Main Acc can open Batch N+1
        -- and swap both batches simultaneously in 1 session; once >=2.2s passes, Bot initiates closing return!
        if (nowT - (S.justReceivedIndexAt or 0)) < 2.2 then
            return
        end
        if targetUid and not S.isCooling("trade_req") then
            S.setCooldown("trade_req", 4.5)
            S.activeOutgoingTradeTargetId = targetUid
            S.sendGameEvent("MineTradeRequest", targetUid)
        end
        return
    end

    -- Anti-Premature Finish & Anti-Deadlock Guard (45s initial window for Main Acc to start Index Ping-Pong)
    if needWaitForMainIndex then
        doneCandidateSince = 0
        if S.waitingMainIndexSince == 0 then
            S.waitingMainIndexSince = nowT
        end
        local waitedSec = nowT - S.waitingMainIndexSince
        if waitedSec < 45 then
            S.phase = "Waiting Main Index"
            return
        end
        S.receivedAnyIndexCount = 1
        S.waitingMainIndexSince = 0
        S.lastIndexActivityAt = nowT - 15
        indexDone = true
    else
        S.waitingMainIndexSince = 0
    end

    -- Safe 12s settle window after last Index trade before Phase 2 Index Reward Claim
    if not indexDone then
        doneCandidateSince = 0
        S.phase = "Waiting Next Batch"
        return
    end

    -- PHASE 2: CLAIM ALL UNLOCKED INDEX REWARDS BEFORE TRADING ITEMS
    if config.AutoClaimIndexRewards == true and not S.indexRewardsSweepDone then
        doneCandidateSince = 0
        S.phase = "Claiming Index"
        local claimedMore = runIndexClaimSweep(mg)
        if not claimedMore then
            S.indexRewardsSweepDone = true
        end
        return
    end
    if config.AutoClaimIndexRewards ~= true then
        S.indexRewardsSweepDone = true
    end

    -- PHASE 3: TRADE ITEMS (0 = ALL)
    if #itemEntries > 0 then
        doneCandidateSince = 0
        S.phase = "Trading Items"
        if targetUid and not S.isCooling("trade_req") then
            S.setCooldown("trade_req", 4.5)
            S.activeOutgoingTradeTargetId = targetUid
            S.sendGameEvent("MineTradeRequest", targetUid)
        end
        return
    end

    -- PHASE 4: COMPLETED -> Double-verify 5s with 0 units, 0 ledger, 0 claims, 0 items -> Auto Leave & OFF
    if not S.everMetTarget or ledgerRemaining > 0 then
        doneCandidateSince = 0
        S.phase = "Waiting Target"
        return
    end
    if doneCandidateSince == 0 then
        doneCandidateSince = nowT
        S.phase = "Verifying Done"
        return
    end
    if (nowT - doneCandidateSince) < 5 then
        S.phase = "Verifying Done"
        return
    end

    S.phase = "Completed"
    S.tradeComplete = true
    api.remember("qbx_trade_finished_sess", tostring(api.session()))
    if targetLower ~= "" then
        pcall(api.remember, "qbx_idx_seen_" .. targetLower, "0")
    end
    pcall(S.releasePsQueue)
    S.setStat("Phase", "Completed")
    S.setStat("TradeComplete", 1)
    if config.AutoLeaveWhenDone == true then
        S.setStatus("Done — Moving to Finished Pool")
        if type(api.finish) == "function" then
            pcall(api.finish, "All trades complete")
        end
    else
        S.setStatus("All Trades Complete (Standby)")
    end
end

return F
