-- QUANTUMBLOXHUB — My Anime Mine W Service SDK Automation Engine (Full Feature Parity)

local S = require("./state")
local DATA = S.DATA

local F = {}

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

local function travelToSellStand()
    local info = S.getSellStandInfo()
    if not info then
        return false
    end
    if S.isNearSellStand(info) then
        return true
    end
    local okPlot, plotAttr = pcall(api.get_attribute, S.lp, "MinePlotIndex")
    if okPlot and plotAttr ~= nil then
        S.sendGameEvent("MineTeleport", "Hub")
        api.wait(0.8)
        info = S.getSellStandInfo() or info
    end
    for _ = 1, 2 do
        pcall(api.place, info.standPos)
        api.wait(0.65)
        if S.isNearSellStand(info) then
            return true
        end
    end
    return S.isNearSellStand(info)
end

local function runSellPass()
    if S.sellTravelActive then
        return
    end
    local mg = S.getMineGame()
    local itemsMap = type(mg.Items) == "table" and mg.Items or {}
    local charsMap = type(mg.Characters) == "table" and mg.Characters or {}

    local batch = {}
    if S.isControlEnabled("autoSellOres", config.AutoSellOres) or S.isControlEnabled("autoSellJunk", false) then
        for key, cnt in pairs(itemsMap) do
            local qty = math.floor(tonumber(cnt) or 0)
            if type(key) == "string" and qty > 0 then
                table.insert(batch, { Key = key, Count = qty })
                if #batch >= 60 then
                    break
                end
            end
        end
    end

    if #batch < 60 and S.isControlEnabled("autoSellUnits", false) then
        local protect = S.getControlVal("protectUpgradedUnits", true) == true
        for rawKey, cnt in pairs(charsMap) do
            local qty = math.floor(tonumber(cnt) or 0)
            if type(rawKey) == "string" and qty > 0 then
                local _, lv, var, spd, mspd = S.parseCharStack(rawKey)
                local upgraded = (lv > 1) or (var ~= nil) or (spd > 1) or (mspd > 1)
                if not (protect and upgraded) then
                    table.insert(batch, { Key = rawKey, Count = qty })
                    if #batch >= 60 then
                        break
                    end
                end
            end
        end
    end

    if #batch == 0 then
        return
    end

    S.sellTravelActive = true
    local okReach = travelToSellStand()
    if okReach then
        S.sendGameEvent("MineSellItems", batch)
        api.wait(0.4)
        if not S.isControlEnabled("stayAtSellStand", config.StayAtSellStand) then
            S.sendGameEvent("MineTeleport", "Plot")
        end
    end
    S.sellTravelActive = false
end

local function runPickaxeBuyPass()
    local mg = S.getMineGame()
    local sel = S.getControlVal("pickaxesToBuy", {})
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
    local maxOwned = math.max(1, math.min(30, math.floor(tonumber(S.getControlVal("maxOwnedPerPickaxe", 8)) or 8)))
    local spendable = S.computeSpendableMoney(S.getMoney())

    -- Buy highest-multiplier unlocked pickaxes first (v2.8.7 order)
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

    for _, p in ipairs(sorted) do
        if not S.isControlEnabled("autoBuyPickaxes", false) then
            break
        end
        local zoneOk = (p.zone == "Z1") or (unlocked[p.zone] == true)
        local owned = tonumber(ownedMap[p.name]) or 0
        if zoneOk and owned < maxOwned and spendable >= p.cost and not S.isCooling("buy:" .. p.name) then
            S.sendGameEvent("MineBuyPickaxe", p.idx)
            S.setCooldown("buy:" .. p.name, 6)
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
    local holders = {}
    for hk, hv in pairs(mg.Holders) do
        if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
            local cur = type(hv.Pickaxe) == "string" and hv.Pickaxe or "Wooden Pickaxe"
            worn[cur] = (worn[cur] or 0) + 1
            table.insert(holders, { key = hk, cur = cur, mult = multByName[cur] or 1 })
        end
    end
    local rem = {}
    for _, op in ipairs(ownedPool) do
        rem[op.name] = op.count
    end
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
            if not S.isCooling("epick:" .. best.name) then
                S.setCooldown("epick:" .. best.name, 10)
                S.sendGameEvent("MineEquipPickaxe", h.key, best.name)
                break
            end
        end
    end
end

local function runRewardsAndTradePass()
    local mg = S.getMineGame()
    local d2 = S.d2

    if S.isControlEnabled("autoClaimRewards", config.AutoClaimRewards) or S.isControlEnabled("autoClaimIndexRewards", false) then
        if not S.isCooling("claim_index") then
            S.setCooldown("claim_index", 40)
            S.sendGameEvent("MineIndexClaim")
        end
    end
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
        S.setCooldown("claim_dq", 45)
        S.sendGameEvent("MineDailyQuestClaim")
    end
    if S.isControlEnabled("autoDailySpin", false) and not S.isCooling("daily_spin") then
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
    if S.isControlEnabled("autoEventClaim", false) and not S.isCooling("event_open") then
        S.setCooldown("event_open", 90)
        S.sendGameEvent("MineEventsOpen")
    end
    if S.isControlEnabled("autoClaimTrial", false) and not S.isCooling("trial_claim") then
        S.setCooldown("trial_claim", 45)
        S.sendGameEvent("MineTrialClaim")
    end
    if S.isControlEnabled("smartTrial", false) and not S.isCooling("trial_start") then
        local attempt = type(mg.Trial) == "table" and type(mg.Trial.Attempt) == "table" and mg.Trial.Attempt or nil
        local endsAt = attempt and tonumber(attempt.EndsAt) or 0
        if endsAt <= api.time() then
            S.sendGameEvent("MineTrialStart")
            S.setCooldown("trial_start", 60)
        else
            S.setCooldown("trial_start", math.min(60, math.max(15, endsAt - api.time())))
        end
    end
    if S.isControlEnabled("autoRedeemCodes", false) and type(d2.Codes) == "table" and not S.isCooling("codes") then
        S.setCooldown("codes", 60)
        local redeemed = type(d2.RedeemedCodes) == "table" and d2.RedeemedCodes or {}
        for k, v in pairs(d2.Codes) do
            local cname = type(v) == "string" and v or (type(v) == "table" and (v.Code or k)) or (type(k) == "string" and k or nil)
            if type(cname) == "string" and cname ~= "" and not redeemed[cname] and not S.sessionRedeemedCodes[string.lower(cname)] then
                S.sessionRedeemedCodes[string.lower(cname)] = true
                S.sendGameEvent("UseCode", cname)
                api.wait(0.4)
            end
        end
    end

    -- Auto Trade Request, Offer, Accept & Ready
    if (S.isControlEnabled("autoTradeIndex", false) or S.isControlEnabled("autoTradeItems", false)) and not S.currentTradeSession and not S.pendingTradeRequest and not S.isCooling("trade_req") then
        local targetName = string.lower(S.trim(S.getControlVal("targetPlayer", "")))
        if targetName ~= "" and S.playersSvc then
            for _, p in S.playersSvc:children() do
                if p ~= S.lp and string.lower(p:name()) == targetName then
                    local okUid, uid = pcall(api.get, p, "UserId")
                    if okUid and tonumber(uid) then
                        S.setCooldown("trade_req", 8)
                        S.sendGameEvent("MineTradeRequest", tonumber(uid))
                        break
                    end
                end
            end
        end
    end
    if S.isControlEnabled("autoAcceptTrade", false) and S.pendingTradeRequest and not S.currentTradeSession then
        local req = S.pendingTradeRequest
        local targetName = string.lower(S.trim(S.getControlVal("targetPlayer", "")))
        local senderName = string.lower(tostring(req.SenderName or ""))
        if targetName == "" or senderName == targetName then
            S.pendingTradeRequest = nil
            S.sendGameEvent("MineTradeRespond", true, req.RequestId)
        end
    end
    if type(S.currentTradeSession) == "table" and S.currentTradeSession.SessionId then
        local s = S.currentTradeSession
        if S.isControlEnabled("autoTradeItems", false) and not s.SelfReady and not S.isCooling("trade_offer") then
            local rules = S.getControlVal("tradeItemRules", {})
            if type(rules) == "table" then
                for _, r in ipairs(rules) do
                    if type(r) == "table" and r.enabled == true and type(r.name) == "string" and (tonumber(r.amount) or 0) > 0 then
                        local have = (type(mg.Items) == "table" and tonumber(mg.Items[r.name])) or (r.name == "Gems" and tonumber(mg.Gems)) or 0
                        local sendQty = math.min(math.floor(tonumber(r.amount) or 0), math.floor(have))
                        if sendQty > 0 then
                            S.setCooldown("trade_offer", 3)
                            S.sendGameEvent("MineTradeSetItem", r.name, sendQty, s.SessionId, tonumber(s.LastEditId) or 0)
                            break
                        end
                    end
                end
            end
        end
        if S.isControlEnabled("autoReady", false) then
            if not s.SelfReady and not S.isCooling("trade_ready") then
                S.setCooldown("trade_ready", 3)
                S.sendGameEvent("MineTradeReady", true, s.SessionId, s.Revision)
            elseif s.SelfReady and s.PartnerReady and not s.SelfConfirmed and not S.isCooling("trade_confirm") then
                S.setCooldown("trade_confirm", 3)
                S.sendGameEvent("MineTradeConfirm", s.SessionId, s.Revision)
            end
        end
    end
end

function F.handleOneShotNonces()
    local c = S.controls
    local function once(key, fn)
        local n = math.floor(tonumber(c[key]) or 0)
        if n > 0 and n ~= S.nonces[key] then
            S.nonces[key] = n
            api.spawn(fn)
        end
    end
    once("equipBestNowNonce", function() S.sendGameEvent("MineEquipBest") end)
    once("teleportToPlotNonce", function() S.sendGameEvent("MineTeleport", "Plot") end)
    once("teleportToHubNonce", function() S.sendGameEvent("MineTeleport", "Hub") end)
    once("travelZoneNowNonce", function()
        local tz = tostring(c.travelZone or "Z1"):match("^(Z%d+)")
        if tz then S.sendGameEvent("MineSelectZone", tz) end
    end)
    once("redeemCustomCodeNonce", function()
        local code = S.trim(c.customCodeInput)
        if code ~= "" then S.sendGameEvent("UseCode", code) end
    end)
end

function F.stepFast()
    if S.isControlEnabled("autoTapRock", config.AutoTapRocks) and not S.sellTravelActive then
        local inHub = false
        local okHub, attrHub = pcall(api.get_attribute, S.lp, "MineInTradeHub")
        if okHub and attrHub == true then
            inHub = true
        end
        if not inHub then
            local tapTarget = tostring(S.getControlVal("tapTarget", "lowest_hp"))
            local node = pickRockNode(tapTarget)
            local cd = node and (node:child("NodeClick") or node:find_first_child_which_is_a("ClickDetector")) or nil
            if not cd and S.workspace then
                cd = S.workspace:child("NodeClick", true)
            end
            if cd then
                pcall(api.click, cd)
                S.bumpActions()
            end
        end
    end
end

function F.stepSlow()
    local mg = S.getMineGame()

    if S.isControlEnabled("autoCompleteTutorial", false) and mg.TutorialDone ~= true and not S.isCooling("tutorial") then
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

    if S.isControlEnabled("autoFocusCrew", false) and not S.sellTravelActive and not S.isCooling("focus_crew") then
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

    if S.isControlEnabled("stayAtSellStand", config.StayAtSellStand) and not S.sellTravelActive and not S.isCooling("stay_sell") then
        local info = S.getSellStandInfo()
        if info and not S.isNearSellStand(info) then
            travelToSellStand()
        end
        S.setCooldown("stay_sell", 8)
    end

    local pauseSell = S.getControlVal("pauseSellDuringTrade", true) == true and S.currentTradeSession ~= nil
    if not pauseSell and (S.isControlEnabled("autoSellOres", config.AutoSellOres) or S.isControlEnabled("autoSellJunk", false) or S.isControlEnabled("autoSellUnits", false)) then
        if not S.isCooling("auto_sell") then
            local iv = math.max(5, math.min(120, tonumber(S.getControlVal("sellIntervalSec", 30)) or 30))
            S.setCooldown("auto_sell", iv)
            runSellPass()
        end
    end

    if S.isControlEnabled("autoEquipBestMiners", config.AutoEquipBestMiners) and not S.sellTravelActive and not S.isCooling("equip_best") then
        local iv = math.max(5, math.min(120, tonumber(S.getControlVal("equipBestIntervalSec", 15)) or 15))
        S.setCooldown("equip_best", iv)
        S.sendGameEvent("MineEquipBest")
    end

    if S.isControlEnabled("autoBuyPickaxes", false) and not S.isCooling("buy_pickaxes") then
        S.setCooldown("buy_pickaxes", 5)
        runPickaxeBuyPass()
    end

    if S.isControlEnabled("autoEquipBestPickaxes", config.AutoEquipBestPickaxes) and not S.isCooling("equip_pickaxes") then
        S.setCooldown("equip_pickaxes", 8)
        runEquipPickaxesPass()
    end

    if (S.isControlEnabled("upgradeDamage", false) or S.isControlEnabled("upgradeWalkSpeed", false) or S.isControlEnabled("upgradeMiningSpeed", false)) and not S.isCooling("auto_upgrade") then
        S.setCooldown("auto_upgrade", 4)
        if type(mg.Holders) == "table" then
            local stat = S.isControlEnabled("upgradeDamage", false) and "Level"
                or (S.isControlEnabled("upgradeMiningSpeed", false) and "MineSpeed" or "Speed")
            for hk, hv in pairs(mg.Holders) do
                if type(hv) == "table" and hv.CharName then
                    S.sendGameEvent("MineUpgradeCharacter", hk, stat, 1)
                    break
                end
            end
        end
    end

    if S.isControlEnabled("autoSummon", false) and not S.isCooling("auto_summon") then
        local cnt = S.isControlEnabled("rollSummonX10", false) and 10 or 1
        S.setCooldown("auto_summon", 5)
        S.sendGameEvent("MineSummon", cnt)
    end

    if S.isControlEnabled("autoRollEnchant", false) and not S.isCooling("roll_enchant") then
        local cnt = S.isControlEnabled("rollSummonX10", false) and 10 or 1
        S.setCooldown("roll_enchant", 5)
        S.sendGameEvent("MineRollEnchant", cnt, nil)
    end

    if S.isControlEnabled("autoUpgradeTapPower", false) and not S.isCooling("tap_upg") then
        S.setCooldown("tap_upg", 10)
        S.sendGameEvent("MineUpgradeTap")
    end

    if S.isControlEnabled("autoBuyMinerSlots", false) and not S.isCooling("buy_slot") then
        S.setCooldown("buy_slot", 10)
        S.sendGameEvent("MineBuyMinerSlot")
    end

    if S.isControlEnabled("autoUnlockBestZone", config.AutoUnlockBestZone) and not S.isCooling("unlock_zone") then
        S.setCooldown("unlock_zone", 10)
        local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or { Z1 = true }
        local highestIdx = 1
        local nextLocked = nil
        for i = 1, #DATA.ZONE_KEYS do
            local zk = DATA.ZONE_KEYS[i]
            if i == 1 or unlocked[zk] == true then
                highestIdx = i
            elseif not nextLocked then
                nextLocked = zk
            end
        end
        if nextLocked then
            S.sendGameEvent("MineSelectZone", nextLocked)
        end
        local curZ = tonumber(tostring(mg.CurrentZone or "1"):match("(%d+)")) or 1
        if highestIdx > curZ then
            S.sendGameEvent("MineSelectZone", "Z" .. tostring(highestIdx))
        end
    end

    if S.isControlEnabled("autoExpandPlotAnnex", false) and mg.PlotExpanded ~= true and not S.isCooling("expand_plot") then
        S.setCooldown("expand_plot", 20)
        S.sendGameEvent("MineExpandPlot")
    end

    if S.isControlEnabled("autoColossusMaxLevel", false) and not S.isCooling("colossus") then
        local ownedLv = tonumber(mg.BigNodeLevel or mg.ColossusLevel) or 0
        local runLv = tonumber(mg.BigNodeRunLevel) or 0
        if ownedLv > 0 and runLv < ownedLv then
            S.sendGameEvent("MineBigNodeToggle", ownedLv)
        end
        S.setCooldown("colossus", 10)
    end

    if S.isControlEnabled("autoRollMutation", false) and type(mg.Holders) == "table" and not S.isCooling("roll_mut") then
        local slots = S.getControlVal("minerSlotsToRoll", {})
        local wantMut = string.lower(S.trim(S.getControlVal("targetMutation", "")))
        local wantRank = DATA.MUTATION_ORDER[wantMut] or 5
        if type(slots) == "table" and #slots > 0 then
            for _, sk in ipairs(slots) do
                local hv = mg.Holders[sk]
                if type(hv) == "table" and hv.CharName then
                    local curMut = string.lower(tostring(hv.CharVariant or hv.Mutation or "normal"))
                    local curRank = DATA.MUTATION_ORDER[curMut] or 0
                    if curRank < wantRank then
                        S.sendGameEvent("MineRollMutation", sk)
                        S.setCooldown("roll_mut", 1.5)
                        break
                    end
                end
            end
        end
    end

    if S.isControlEnabled("holdPickstorm", false) and not S.isCooling("pickstorm") then
        S.setCooldown("pickstorm", 12)
        local bp = S.lp and S.lp:child("Backpack")
        if bp then
            for _, tool in bp:children() do
                if tool:is_a("Tool") and string.lower(tool:name()):find("pickstorm", 1, true) then
                    pcall(api.equip_tool, tool)
                    break
                end
            end
        end
    end

    runRewardsAndTradePass()
end

return F
