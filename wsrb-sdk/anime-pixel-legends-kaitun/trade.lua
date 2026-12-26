-- QUANTUMBLOXHUB — Anime Pixel Legends KAITUN SDK: Safe Trade to Main & PS Coordinator

local S = require("./state")
local DATA = S.DATA

local T = {}

local PS_QUEUE_URL = "https://quantumbloxhub.my.id/api/sdk/ps-queue"
local TRADE_MIN_LEVEL = 25

local sessionToken = nil
local activeQueueKey = nil
local activeReceiverName = nil
local lastQueueKeepaliveAt = 0

local function getSessionToken()
    if sessionToken then
        return sessionToken
    end
    local uname = S.lp and S.lp:name() or "bot"
    sessionToken = uname .. "_" .. tostring(math.floor(api.time()))
    return sessionToken
end

local function splitTokens(raw)
    local out = {}
    if type(raw) ~= "string" or raw == "" then
        return out
    end
    for tok in raw:gmatch("[^,\r\n;]+") do
        local clean = S.trim(tok)
        if clean ~= "" then
            table.insert(out, clean)
        end
    end
    return out
end

local function normalizePrivateServerLink(raw)
    local s = S.trim(tostring(raw or ""))
    if s == "" then
        return ""
    end
    if s:match("^share:") then
        return s
    end
    local shareCode = s:match("[?&]code=([%w%-_]+)")
    if shareCode and shareCode ~= "" then
        return "share:" .. shareCode
    end
    local psCode = s:match("privateServerLinkCode=([%w%-_]+)")
    if psCode and psCode ~= "" then
        return psCode
    end
    return s
end

function T.getReceivers()
    local names = splitTokens(tostring(config.MainAccountUsernames or ""))
    local links = splitTokens(tostring(config.PrivateServerLinks or ""))
    local list = {}
    for i, uname in ipairs(names) do
        table.insert(list, {
            username = uname,
            usernameLower = string.lower(uname),
            psLink = normalizePrivateServerLink(links[i] or ""),
        })
    end
    return list
end

local function isConfiguredReceiver(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    local low = string.lower(S.trim(name))
    for _, r in ipairs(T.getReceivers()) do
        if r.usernameLower == low then
            return true
        end
    end
    return false
end

local function findOnlineReceiverInServer()
    if not S.playersSvc then
        return nil, nil
    end
    local receivers = T.getReceivers()
    if #receivers == 0 then
        return nil, nil
    end
    local byLower = {}
    for _, r in ipairs(receivers) do
        byLower[r.usernameLower] = r
    end
    for _, p in ipairs(S.playersSvc:children()) do
        if p ~= S.lp then
            local pname = p:name()
            local match = byLower[string.lower(pname)]
            if match then
                local okUid, uid = pcall(function() return p:get("UserId") end)
                if okUid and tonumber(uid) then
                    return match, tonumber(uid)
                end
            end
        end
    end
    return nil, nil
end

local function collectBagNumber(g, keys)
    for _, k in ipairs(keys) do
        local v = tonumber(g[k])
        if v and v > 0 then
            return math.floor(v)
        end
    end
    return 0
end

-- Collect all currently eligible transferable items obeying every protection rule
function T.collectDeliverables(d)
    local g = d or S.d
    local items = {
        fighterCopies = {},
        pets = {},
        gear = {},
        beastEggs = 0,
        petEggs = 0,
        wbBags = 0,
        guildBags = 0,
        mythicTokens = 0,
        elemKeys = 0,
        vouchers = 0,
        totalCount = 0,
        highPriorityCount = 0,
    }

    if not S.hasReceiversConfigured() then
        return items
    end

    -- 1. Secret & Divine transferable fighter copies
    if S.isDeliveryCategoryEnabled("Secret and Divine copies") then
        local seenFid = {}
        if type(g.dupes) == "table" then
            for fid, cnt in pairs(g.dupes) do
                local n = math.floor(tonumber(cnt) or 0)
                if n > 0 and S.isFighterCopyReservedForTrade(fid) then
                    seenFid[tostring(fid)] = true
                    local divName = S.resolveDivineName(fid)
                    local secName = S.resolveSecretFighterName(fid)
                    table.insert(items.fighterCopies, {
                        id = tostring(fid),
                        canon = divName or secName or tostring(fid),
                        isDivine = divName ~= nil,
                        qty = n,
                        source = "dupe",
                    })
                    items.totalCount = items.totalCount + n
                    items.highPriorityCount = items.highPriorityCount + n
                end
            end
        end
        if type(g.packs) == "table" then
            for pk, cnt in pairs(g.packs) do
                local n = math.floor(tonumber(cnt) or 0)
                if n > 0 and not seenFid[tostring(pk)] and S.isFighterCopyReservedForTrade(pk) then
                    local divName = S.resolveDivineName(pk)
                    local secName = S.resolveSecretFighterName(pk)
                    table.insert(items.fighterCopies, {
                        id = tostring(pk),
                        canon = divName or secName or tostring(pk),
                        isDivine = divName ~= nil,
                        qty = n,
                        source = "pack",
                    })
                    items.totalCount = items.totalCount + n
                    items.highPriorityCount = items.highPriorityCount + n
                end
            end
        end
    end

    -- 2. Selected Pets (locked stay protected; equipped swapped/unequipped with confirmation first)
    if S.isDeliveryCategoryEnabled("Pets") and type(g.petBag) == "table" then
        for pid, p in pairs(g.petBag) do
            if S.isPetReservedForTrade(pid, p) then
                table.insert(items.pets, {
                    id = tostring(pid),
                    canon = S.resolveSecretPetName(p, pid) or tostring(pid),
                    equipped = tostring(pid) == tostring(g.petId or ""),
                })
                items.totalCount = items.totalCount + 1
                items.highPriorityCount = items.highPriorityCount + 1
            end
        end
    end

    -- 3. Reserved unequipped Gear (locked, worn, pending-reforge stay protected)
    if S.isDeliveryCategoryEnabled("Gear") and type(g.gear) == "table" then
        local worn = S.getWornGearSet(g)
        for gid, piece in pairs(g.gear) do
            if S.isGearReservedForTrade(gid, piece, g, worn) then
                local rName = DATA.RARITY_NAMES[tonumber(piece.r) or 1] or "Common"
                table.insert(items.gear, { id = tostring(gid), rarity = rName })
                items.totalCount = items.totalCount + 1
                items.highPriorityCount = items.highPriorityCount + 1
            end
        end
    end

    -- 4. Consumables & Bags
    if S.isDeliveryCategoryEnabled("Beast Eggs") then
        items.beastEggs = collectBagNumber(g, { "beastEggs" })
        items.totalCount = items.totalCount + items.beastEggs
    end
    if S.isDeliveryCategoryEnabled("Pet Eggs") then
        items.petEggs = collectBagNumber(g, { "petEggs" })
        items.totalCount = items.totalCount + items.petEggs
    end
    if S.isDeliveryCategoryEnabled("World Boss Bags") then
        items.wbBags = collectBagNumber(g, { "wbBags" })
        items.totalCount = items.totalCount + items.wbBags
    end
    if S.isDeliveryCategoryEnabled("Guild Bags") then
        items.guildBags = collectBagNumber(g, { "lootBags", "guildBags" })
        items.totalCount = items.totalCount + items.guildBags
    end
    if S.isDeliveryCategoryEnabled("Mythic Tokens") then
        items.mythicTokens = collectBagNumber(g, { "mythicTokens", "mtoken" })
        items.totalCount = items.totalCount + items.mythicTokens
    end
    if S.isDeliveryCategoryEnabled("Elemental Keys") then
        items.elemKeys = collectBagNumber(g, { "elemKeys", "ekey" })
        items.totalCount = items.totalCount + items.elemKeys
    end
    if S.isDeliveryCategoryEnabled("Vouchers") then
        items.vouchers = collectBagNumber(g, { "vouchers" })
        items.totalCount = items.totalCount + items.vouchers
    end

    return items
end

function T.shouldStartDeliveryTrip(deliv)
    if not deliv or deliv.totalCount <= 0 then
        return false, false
    end
    -- Secret/Divine fighters, selected Secret Pets, and reserved Mythic+ Gear ALWAYS bypass thresholds & receive queue priority
    if deliv.highPriorityCount > 0 then
        return true, true
    end

    local rows = config.MinItemsPerDeliveryTrip
    if type(rows) ~= "table" or #rows == 0 then
        -- Empty table = start delivery immediately
        return true, false
    end

    local byCat = {
        any = deliv.totalCount,
        beast_eggs = deliv.beastEggs,
        pet_eggs = deliv.petEggs,
        gear = #deliv.gear,
        pets = #deliv.pets,
        mythic_tokens = deliv.mythicTokens,
        elemental_keys = deliv.elemKeys,
        guild_bags = deliv.guildBags,
        world_bags = deliv.wbBags,
        vouchers = deliv.vouchers,
    }

    for _, row in ipairs(rows) do
        if type(row) == "table" then
            local cat = string.lower(S.trim(tostring(row.category or "Any")))
            local minHeld = math.max(1, math.floor(tonumber(row.minimum) or 1))
            local have = byCat[cat] or 0
            if have >= minHeld then
                return true, false
            end
        end
    end
    return false, false
end

-- Confirm exact native pet swap/unequip BEFORE a selected equipped pet can be sent
local function ensurePetUnequippedConfirmed(targetPetId)
    local d = S.d
    if tostring(d.petId or "") ~= tostring(targetPetId) then
        return true
    end
    -- Find best retained (non-reserved) pet to swap into
    local bestRetainedId, bestSc = nil, -1
    if type(d.petBag) == "table" then
        for pid, p in pairs(d.petBag) do
            if tostring(pid) ~= tostring(targetPetId) and type(p) == "table" and not S.isPetReservedForTrade(pid, p) then
                local sc = (tonumber(p.r) or 1) * 1000 + (tonumber(p.st) or 0) * 100 + (p.sh and 250 or 0)
                if sc > bestSc then
                    bestSc = sc
                    bestRetainedId = tostring(pid)
                end
            end
        end
    end
    if bestRetainedId then
        local okSw, resSw = S.safeInvoke("Pet", "equip", bestRetainedId)
        api.wait(0.4)
        if okSw and type(resSw) == "table" and resSw.ok ~= false and tostring(S.d.petId or "") == bestRetainedId then
            return true
        end
        return tostring(S.d.petId or "") ~= tostring(targetPetId)
    end
    local okUn = S.safeInvoke("Pet", "unequip")
    api.wait(0.4)
    return okUn and tostring(S.d.petId or "") ~= tostring(targetPetId)
end

local function stageTradeBatch()
    local deliv = T.collectDeliverables(S.d)
    local added = 0
    local maxAdds = 6

    -- Priority 1: Secret & Divine fighter copies
    for _, fc in ipairs(deliv.fighterCopies) do
        if added >= maxAdds then break end
        if fc.source == "pack" then
            S.safeInvoke("Trade", "add", "egg", fc.id, fc.qty)
        else
            S.safeInvoke("Trade", "add", "char", fc.id)
        end
        added = added + 1
        api.wait(0.22)
    end

    -- Priority 2: Selected Pets (only after exact native swap/unequip is confirmed!)
    for _, pet in ipairs(deliv.pets) do
        if added >= maxAdds then break end
        local safe = (not pet.equipped) or ensurePetUnequippedConfirmed(pet.id)
        if safe and tostring(S.d.petId or "") ~= pet.id then
            S.safeInvoke("Trade", "add", "pet", pet.id)
            added = added + 1
            api.wait(0.22)
        end
    end

    -- Priority 3: Reserved Mythic+ Gear
    for _, piece in ipairs(deliv.gear) do
        if added >= maxAdds then break end
        S.safeInvoke("Trade", "add", "gear", piece.id)
        added = added + 1
        api.wait(0.22)
    end

    -- Priority 4: Beast Eggs, Pet Eggs, World Boss Bags, Guild Bags & Consumables
    if added < maxAdds and deliv.beastEggs > 0 then
        S.safeInvoke("Trade", "add", "egg", "beast", deliv.beastEggs)
        added = added + 1
        api.wait(0.22)
    end
    if added < maxAdds and deliv.petEggs > 0 then
        S.safeInvoke("Trade", "add", "egg", "pet", deliv.petEggs)
        added = added + 1
        api.wait(0.22)
    end
    if added < maxAdds and deliv.wbBags > 0 then
        S.safeInvoke("Trade", "add", "egg", "wbbag", deliv.wbBags)
        added = added + 1
        api.wait(0.22)
    end
    if added < maxAdds and deliv.guildBags > 0 then
        S.safeInvoke("Trade", "add", "egg", "lootbag", deliv.guildBags)
        added = added + 1
        api.wait(0.22)
    end
    if added < maxAdds and deliv.mythicTokens > 0 then
        S.safeInvoke("Trade", "add", "egg", "mtoken", deliv.mythicTokens)
        added = added + 1
        api.wait(0.22)
    end
    if added < maxAdds and deliv.elemKeys > 0 then
        S.safeInvoke("Trade", "add", "egg", "ekey", deliv.elemKeys)
        added = added + 1
        api.wait(0.22)
    end
    if added < maxAdds and deliv.vouchers > 0 then
        S.safeInvoke("Trade", "add", "egg", "voucher", deliv.vouchers)
        added = added + 1
        api.wait(0.22)
    end

    S.tradeSession.stagedCount = added
    S.tradeSession.stagedHighPriority = deliv.highPriorityCount > 0
    return added
end

local function callQueueCoordinator(action, receiverLower, maxHolders, priority)
    local uname = S.lp and S.lp:name() or "bot"
    local qKey = "apl_kaitun:" .. tostring(receiverLower)
    local payload = {
        action = action,
        queueKey = qKey,
        account = string.lower(uname),
        session = getSessionToken(),
        maxHolders = math.max(1, math.min(20, math.floor(tonumber(maxHolders) or 1))),
        priority = priority == true,
    }
    local ok, reply = pcall(api.http, {
        url = PS_QUEUE_URL,
        method = "POST",
        headers = {
            ["Content-Type"] = "application/json",
            ["Accept"] = "application/json",
            ["x-qbh-client"] = "wsrb-sdk",
        },
        body = api.json_encode(payload),
    })
    if ok and type(reply) == "table" and tonumber(reply.status) == 200 and type(reply.body) == "string" then
        local okDec, data = pcall(api.json_decode, reply.body)
        if okDec and type(data) == "table" then
            return true, data
        end
    end
    return false, nil
end

function T.releaseQueueSlot()
    if activeQueueKey and activeReceiverName then
        pcall(callQueueCoordinator, "release", activeReceiverName, 1, false)
    end
    activeQueueKey = nil
    activeReceiverName = nil
end

local function setUncertainTransferGuard()
    local retryMin = math.max(1, math.min(120, math.floor(tonumber(config.TradeRetryMinutes) or 5)))
    local untilTs = math.floor(api.time()) + (retryMin * 60)
    api.remember("qbx_aplk_trade_retry_until", tostring(untilTs))
    S.setCooldown("trade_route_retry", retryMin * 60)
end

local function isTradeRetryGuarded()
    if S.isCooling("trade_route_retry") then
        return true
    end
    local untilTs = tonumber(api.recall("qbx_aplk_trade_retry_until")) or 0
    return untilTs > api.time()
end

-- Bind TradeEv handler into state.lua
S.registerTradeEventHandler(function(evType, payload)
    local ev = string.lower(tostring(evType or ""))
    S.tradeSession.lastEventAt = api.now()
    if ev == "request" and type(payload) == "table" and payload.fromId then
        local fromName = tostring(payload.from or "")
        if isConfiguredReceiver(fromName) then
            api.spawn(function()
                api.wait(0.35)
                S.safeInvoke("Trade", "yes", payload.fromId)
            end)
        else
            api.spawn(function()
                api.wait(0.35)
                S.safeInvoke("Trade", "no", payload.fromId)
            end)
        end
    elseif (ev == "open" or ev == "update") and type(payload) == "table" then
        local partner = tostring(payload.other or payload.with or payload.partner or "")
        if partner ~= "" and not isConfiguredReceiver(partner) then
            return
        end
        S.tradeSession.active = true
        S.tradeSession.partner = partner
        if ev == "open" then
            S.tradeSession.confirmed = false
            S.tradeSession.stagedCount = 0
            api.spawn(function()
                api.wait(0.35)
                local staged = stageTradeBatch()
                if staged > 0 then
                    api.wait(0.35)
                    S.safeInvoke("Trade", "ready", true)
                end
            end)
        elseif payload.youReady == false and S.tradeSession.stagedCount > 0 then
            api.spawn(function()
                api.wait(0.45)
                S.safeInvoke("Trade", "ready", true)
            end)
        end
    elseif ev == "done" then
        local delivered = math.max(1, tonumber(S.tradeSession.stagedCount) or 1)
        S.sessionDeliveries = S.sessionDeliveries + delivered
        api.remember("qbx_aplk_deliveries", tostring(S.sessionDeliveries))
        api.remember("qbx_aplk_trade_retry_until", "0")
        S.setStat("Deliveries", S.sessionDeliveries)
        S.tradeSession.confirmed = true
        S.tradeSession.active = false
        S.tradeSession.stagedCount = 0
        S.setCooldown("trade_ask", 4)
    elseif ev == "cancel" or ev == "close" or ev == "declined" then
        if S.tradeSession.stagedCount > 0 and not S.tradeSession.confirmed then
            -- Uncertain / cancelled transfer: do NOT blindly repeat immediately
            setUncertainTransferGuard()
        end
        S.tradeSession.active = false
        S.tradeSession.stagedCount = 0
    end
end)

function T.step()
    if S.licenseRevoked or not S.dataReady then
        return false
    end
    if not S.hasReceiversConfigured() then
        return false
    end
    -- APL requires Trade Level 25+
    if S.getLevel(S.d) < TRADE_MIN_LEVEL then
        return false
    end

    -- Recover stale active tradeSession if no event for > 45s (uncertain transfer guard)
    if S.tradeSession.active and (api.now() - (S.tradeSession.lastEventAt or 0)) > 45 then
        S.tradeSession.active = false
        setUncertainTransferGuard()
        T.releaseQueueSlot()
        return false
    end
    if S.tradeSession.active then
        S.setStatus("Trading with " .. (S.tradeSession.partner ~= "" and S.tradeSession.partner or "Main"))
        return true
    end

    local deliv = T.collectDeliverables(S.d)
    local receiverInServer, receiverUid = findOnlineReceiverInServer()

    -- If we already finished delivering all selected items while in a trade server
    if deliv.totalCount <= 0 then
        if activeReceiverName then
            T.releaseQueueSlot()
        end
        if receiverInServer and config.LeaveAfterDelivery ~= false and S.tradeSession.confirmed and not S.isCooling("leave_after_deliv") then
            S.setCooldown("leave_after_deliv", 20)
            S.tradeSession.confirmed = false
            S.setStatus("Delivery Confirmed · Returning to Farm")
            if type(api.teleport_public) == "function" then
                pcall(api.teleport_public, api.place_id())
            else
                pcall(api.rejoin)
            end
            return true
        end
        return false
    end

    local wantTrip, highPriority = T.shouldStartDeliveryTrip(deliv)
    if not wantTrip then
        return false
    end
    if isTradeRetryGuarded() then
        return false
    end

    local maxSenders = math.max(1, math.min(20, math.floor(tonumber(config.SendersPerReceiver) or 1)))

    -- Keepalive active coordinator slot every 25s
    if activeReceiverName and (api.now() - lastQueueKeepaliveAt) >= 25 then
        lastQueueKeepaliveAt = api.now()
        callQueueCoordinator("acquire", activeReceiverName, maxSenders, highPriority)
    end

    -- Case A: Receiver is already online in our current server -> acquire slot & send Trade("ask", uid)
    if receiverInServer and receiverUid then
        if not activeReceiverName then
            local okQ, qData = callQueueCoordinator("acquire", receiverInServer.usernameLower, maxSenders, highPriority)
            if okQ and type(qData) == "table" and qData.granted == true then
                activeQueueKey = "apl_kaitun:" .. receiverInServer.usernameLower
                activeReceiverName = receiverInServer.usernameLower
                lastQueueKeepaliveAt = api.now()
            else
                local pos = (type(qData) == "table" and tonumber(qData.position)) or 2
                S.setStatus("Trade Queue #" .. tostring(pos) .. " -> " .. receiverInServer.username)
                S.setCooldown("trade_ask", math.max(15, math.min(45, type(qData) == "table" and tonumber(qData.retryAfterSec) or 15)))
                return false
            end
        end
        if not S.isCooling("trade_ask") then
            S.setCooldown("trade_ask", 20)
            S.setStatus("Delivering to " .. receiverInServer.username)
            local okAsk, resAsk = S.safeInvoke("Trade", "ask", receiverUid)
            if not okAsk or (type(resAsk) == "table" and resAsk.ok == false) then
                -- Do not spam trade requests if receiver is busy or ineligible
                S.setCooldown("trade_ask", 30)
            end
        end
        return true
    end

    -- Case B: Receiver not in current server -> route via PS Link if configured & coordinator grants slot
    if not S.isCooling("trade_route_check") then
        S.setCooldown("trade_route_check", 20)
        local receivers = T.getReceivers()
        for _, rec in ipairs(receivers) do
            if rec.psLink ~= "" then
                local okQ, qData = callQueueCoordinator("acquire", rec.usernameLower, maxSenders, highPriority)
                if okQ and type(qData) == "table" and qData.granted == true then
                    activeQueueKey = "apl_kaitun:" .. rec.usernameLower
                    activeReceiverName = rec.usernameLower
                    lastQueueKeepaliveAt = api.now()
                    local retryMin = math.max(1, math.min(120, math.floor(tonumber(config.TradeRetryMinutes) or 5)))
                    S.setCooldown("trade_route_retry", retryMin * 60)
                    S.setStatus("Joining Trade Server -> " .. rec.username)
                    local okJoin = pcall(api.join_private_server, api.place_id(), rec.psLink, { stay = true })
                    if not okJoin then
                        T.releaseQueueSlot()
                    end
                    return true
                end
            end
        end
    end

    return false
end

return T
