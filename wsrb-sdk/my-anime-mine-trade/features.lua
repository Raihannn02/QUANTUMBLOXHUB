-- QUANTUMBLOXHUB — My Anime Mine Dedicated Trade SDK Engine
-- Strict 4-Phase Priority:
--   Phase 1: INDEX_TRADE_BACK (Accept + Immediate Ping-Pong Return Per Session, Zero Leftover Units)
--   Phase 2: CLAIM_INDEX_REWARDS (Claim All Unlocked Z1-Z16 + Limited/Exclusive/Scaled Index Rewards)
--   Phase 3: TRADE_ITEMS (Send Selected Items, Default Gems/Dice/Scrolls, 0 = ALL)
--   Phase 4: COMPLETED (Auto Leave & OFF via api.finish)

local S = require("./state")
local DATA = S.DATA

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

local function resolveTargetPlayer()
    local targetName = string.lower(S.trim(tostring(config.TargetUsername or "")))
    if targetName == "" or not S.playersSvc then
        return nil, nil
    end
    for _, p in ipairs(S.playersSvc:children()) do
        if p ~= S.lp and string.lower(p:name()) == targetName then
            local okUid, uid = pcall(function()
                return p:get("UserId")
            end)
            if okUid and tonumber(uid) then
                return tonumber(uid), p:name()
            end
        end
    end
    return nil, nil
end

local function countMapKeys(tbl)
    if type(tbl) ~= "table" then return 0 end
    local c = 0
    for _ in pairs(tbl) do c = c + 1 end
    return c
end

-- Build exact list of Index units to return right now:
-- Always includes any unit in S.receivedLedger (zero left behind!) + any bag unit matching TradeIndexZones & TradeIndexRarities.
local function collectEligibleIndexUnits(mg)
    if config.AutoTradeBackIndex ~= true or type(mg.Characters) ~= "table" then
        return {}
    end
    local rarFilters = type(config.TradeIndexRarities) == "table" and config.TradeIndexRarities or {}
    local hasRar = #rarFilters > 0
    local zoneFilters = type(config.TradeIndexZones) == "table" and config.TradeIndexZones or {}
    local hasZone = #zoneFilters > 0
    local qtyMode = math.max(0, math.floor(tonumber(config.TradeIndexQuantity) or 0))

    local list = {}
    for rawKey, rawCnt in pairs(mg.Characters) do
        local qty = math.floor(tonumber(rawCnt) or 0)
        if type(rawKey) == "string" and qty > 0 then
            local ledgerQty = tonumber(S.receivedLedger[rawKey]) or 0
            local cname = S.parseCharStack(rawKey)
            local rar, cZone = S.getCharMeta(cname)
            local rarOk = (not hasRar) or listContainsCI(rarFilters, rar)
            local zoneOk = (not hasZone) or (cZone ~= nil and listContainsCI(zoneFilters, cZone))
            if ledgerQty > 0 then
                -- Priority: return every received unit immediately (zero units left behind!)
                local sendQty = math.min(qty, (qtyMode <= 0) and qty or math.max(ledgerQty, qtyMode))
                if sendQty > 0 then
                    table.insert(list, { key = rawKey, qty = sendQty, priority = 1 })
                end
            elseif rarOk and zoneOk then
                local sendQty = (qtyMode <= 0) and qty or math.min(qty, qtyMode)
                if sendQty > 0 then
                    table.insert(list, { key = rawKey, qty = sendQty, priority = 2 })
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

-- Phase 2: Full Index Rewards Sweep (Z1..Z16 + Limited/Exclusive/Scaled, tiers "1" & "2", R1 & R2, 0.65s spacing)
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
    for _, val in pairs(discMap) do
        if val == true or (tonumber(val) or 0) > 0 then
            totalFound = totalFound + 1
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

    local sentAny = false
    local sentCount = 0
    for _, cat in ipairs(categories) do
        if sentCount >= 6 or S.currentTradeSession ~= nil or #S.pendingTradeRequests > 0 then
            break
        end
        local catKey = cat.key
        local catClaimed = type(claimedMap[catKey]) == "table" and claimedMap[catKey] or nil
        for _, tKey in ipairs(cat.tiers) do
            if sentCount >= 6 or S.currentTradeSession ~= nil or #S.pendingTradeRequests > 0 then
                break
            end
            local tierTbl = catClaimed and (catClaimed[tKey] or catClaimed[tonumber(tKey)]) or nil
            if tierTbl ~= true then
                local rLimit = (tKey == "1") and cat.maxR or 2
                for rIdx = 1, rLimit do
                    if sentCount >= 6 or S.currentTradeSession ~= nil or #S.pendingTradeRequests > 0 then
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
                        api.wait(0.85)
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
        -- Priority 1: Stage Index Units FIRST (up to full 8 slots per trade)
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
                S.setCooldown("trade_offer", 1.2)
                for _, u in ipairs(toStage) do
                    if not S.currentTradeSession or S.currentTradeSession.SessionId ~= s.SessionId then
                        break
                    end
                    editId = editId + 1
                    S.sendGameEvent("MineTradeSetItem", u.key, u.qty, s.SessionId, editId)
                    stagedNew = true
                    api.wait(0.28)
                end
                -- Brief settle wait so server syncs all staged slots before Ready
                api.wait(0.45)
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
                S.setCooldown("trade_offer", 1.2)
                for _, it in ipairs(toStage) do
                    if not S.currentTradeSession or S.currentTradeSession.SessionId ~= s.SessionId then
                        break
                    end
                    editId = editId + 1
                    S.sendGameEvent("MineTradeSetItem", it.name, it.qty, s.SessionId, editId)
                    stagedNew = true
                    api.wait(0.28)
                end
                api.wait(0.45)
            end
        end
    end

    if stagedNew then
        return
    end

    -- Partner offer-staging guard: wait 1.0s after partner finishes staging before Ready/Confirm
    local partnerSettled = (api.now() - (S.partnerOfferChangedAt or 0)) >= 1.0
    if config.AutoAcceptTrade == true or #indexUnits > 0 or (canTradeItems and #itemEntries > 0) then
        if stage == "negotiate" and not s.MeReady and partnerSettled and not S.isCooling("trade_ready") then
            S.setCooldown("trade_ready", 1.5)
            S.sendGameEvent("MineTradeReady", true, s.SessionId, s.Revision)
        elseif stage == "confirm" and not s.MeConfirmed and not S.isCooling("trade_confirm") then
            S.setCooldown("trade_confirm", 1.5)
            S.sendGameEvent("MineTradeConfirm", s.SessionId, s.Revision)
        end
    end
end

local doneCandidateSince = 0

function F.step()
    if S.licenseRevoked or S.tradeComplete or not (S.handshakeDone and S.dataReady) then
        return
    end

    local mg = S.getMineGame()
    local targetUid, targetLabel = resolveTargetPlayer()
    local targetLower = string.lower(S.trim(tostring(config.TargetUsername or "")))
    if targetUid then
        S.everMetTarget = true
    end

    -- Prune expired pending requests (>25s)
    local nowT = api.now()
    for i = #S.pendingTradeRequests, 1, -1 do
        if nowT - (S.pendingTradeRequests[i].ReceivedAt or 0) > 25 then
            table.remove(S.pendingTradeRequests, i)
        end
    end

    -- FIFO Accept incoming trade from TargetUsername (or any if TargetUsername is empty)
    if config.AutoAcceptTrade == true and not S.currentTradeSession and #S.pendingTradeRequests > 0 then
        local req = table.remove(S.pendingTradeRequests, 1)
        local senderLower = string.lower(tostring(req.SenderName or ""))
        if targetLower == "" or senderLower == targetLower then
            doneCandidateSince = 0
            S.everMetTarget = true
            S.lastTradeActivityAt = nowT
            S.sendGameEvent("MineTradeRespond", true, req.RequestId)
            return
        end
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
        and (indexQuietFor >= 25)

    -- If currently inside a trade session, handle it immediately
    if type(S.currentTradeSession) == "table" and S.currentTradeSession.SessionId then
        doneCandidateSince = 0
        if #indexUnits > 0 then
            S.phase = "Index Trade Back"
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
        return
    end

    -- PHASE 1: INDEX TRADE BACK (Immediate Ping-Pong Per Session — never wait for all zones!)
    if #indexUnits > 0 then
        doneCandidateSince = 0
        S.waitingMainIndexSince = 0
        S.indexRewardsSweepDone = false
        S.phase = "Index Trade Back"
        if targetUid and not S.isCooling("trade_req") then
            S.setCooldown("trade_req", 5)
            S.activeOutgoingTradeTargetId = targetUid
            S.sendGameEvent("MineTradeRequest", targetUid)
        end
        return
    end

    -- Anti-Premature Finish & Anti-Deadlock Guard:
    -- Wait up to 45s in the same server for Main Acc to send Index; if Main Acc sends nothing
    -- (e.g., already sent Index before reconnect, or Main Acc only collects Items), advance safely to Phase 2 -> 3 -> 4.
    -- If Main Acc sends a trade request at any later moment, it is still accepted & returned immediately (zero leftover units).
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
        S.lastIndexActivityAt = nowT - 30
        indexDone = true
    else
        S.waitingMainIndexSince = 0
    end

    -- Wait settle window after last Index trade so Main Acc can send next Index batch without interruption
    if not indexDone then
        doneCandidateSince = 0
        S.phase = "Waiting Next Batch"
        return
    end

    -- PHASE 2: CLAIM ALL INDEX REWARDS BEFORE TRADING ITEMS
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
            S.setCooldown("trade_req", 5)
            S.activeOutgoingTradeTargetId = targetUid
            S.sendGameEvent("MineTradeRequest", targetUid)
        end
        return
    end

    -- PHASE 4: COMPLETED -> Double-verify 10s with 0 units, 0 ledger, 0 claims, 0 items -> Auto Leave & OFF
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
    if (nowT - doneCandidateSince) < 10 then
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
