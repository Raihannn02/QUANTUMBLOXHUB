-- QUANTUMBLOXHUB — My Anime Mine Trade SDK Runtime State & Wire Sync

local DATA = require("./data")

local M = {}

local rs = api.service("ReplicatedStorage")
local workspace = api.service("Workspace")
local playersSvc = api.service("Players")
local lp = api.local_player()

M.rs = rs
M.workspace = workspace
M.playersSvc = playersSvc
M.lp = lp
M.DATA = DATA

M.d2 = {
    Money = 0,
    MineGame = {
        CurrentZone = 1,
        UnlockedZones = { Z1 = true },
        Characters = {},
        Items = {},
        Potions = {},
        Found = {},
        IndexRewards = {},
    },
}

M.dataReady = false
M.serverLoaded = false
M.handshakeDone = false
M.licenseRevoked = false

M.currentTradeSession = nil
M.currentTradeUpdatedAt = nil
M.partnerOfferSig = ""
M.partnerOfferChangedAt = 0
M.pendingTradeRequests = {}
M.activeOutgoingTradeTargetId = nil

-- Anti-Unit-Left-Behind Ledger: tracks every character stack received from TargetUsername
M.receivedLedger = {}
M.sentItemsLedger = {}
M.indexSkipPermanent = {}
M.stageFailCounts = {}
M.untradeableKeys = {}
M.cooldowns = {}

M.unitsReturnedCount = 0
M.itemsSentCount = 0
M.gemsSentTotal = 0
M.diceSentTotal = 0
M.scrollsSentTotal = 0
M.indexClaimedCount = 0
M.receivedAnyIndexCount = 0
M.justReceivedIndexAt = 0
M.waitingMainIndexSince = 0
M.psQueueGranted = false
M.psQueuePosition = 0
M.psQueueKey = ""
M.releasePsQueue = function() end
M.everMetTarget = false
M.lastTradeActivityAt = api.now()
M.lastIndexActivityAt = api.now()
M.rejoinServer = function() end
M.phase = "Waiting Target"
M.tradeComplete = false

function M.initTargetMemory()
    local targetLower = string.lower(M.trim(tostring(config.TargetUsername or "")))
    if targetLower == "" then
        return
    end
    local seenTs = tonumber(api.recall("qbx_idx_seen_" .. targetLower)) or 0
    if seenTs > 0 and (api.time() - seenTs) <= 7200 then
        M.receivedAnyIndexCount = math.max(1, M.receivedAnyIndexCount)
    end
end

local statCache = {}
local lastStatus = ""
local lastInfo = ""
local evNextSlotAt = 0

function M.trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.setStat(name, val)
    if statCache[name] == val then
        return
    end
    statCache[name] = val
    pcall(api.set_stat, name, val)
end

function M.setStatus(text)
    local clean = tostring(text or ""):sub(1, 80)
    if clean == "" or clean == lastStatus then
        return
    end
    lastStatus = clean
    pcall(api.set_status, clean)
end

function M.setInfo(text)
    local clean = tostring(text or ""):sub(1, 100)
    if clean == lastInfo then
        return
    end
    lastInfo = clean
    pcall(api.set_info, clean)
end

function M.isCooling(key)
    return (M.cooldowns[key] or 0) > api.now()
end

function M.setCooldown(key, sec)
    M.cooldowns[key] = api.now() + (tonumber(sec) or 5)
end

-- Target identity is the UserId: trade requests carry the sender's display name, which can differ from the username
M.targetUid = nil
M.targetSeenAt = -math.huge
M.targetListed = false

local function targetLower()
    return string.lower(M.trim(tostring(config.TargetUsername or "")))
end

local function ownUserId()
    local ok, uid = pcall(api.get, lp, "UserId")
    return ok and tonumber(uid) or nil
end

-- Returns the target UserId while the target is in this server, plus the names of the other players
function M.resolveTarget()
    local want = targetLower()
    local others = {}
    if want == "" then
        return nil, others
    end
    local myUid = ownUserId()
    local okList, list = pcall(function()
        return playersSvc:children()
    end)
    local listedUid = nil
    for _, p in ipairs(okList and type(list) == "table" and list or {}) do
        -- A player can leave mid-loop, so every read is guarded on its own
        local okName, name = pcall(function() return p:name() end)
        local okUid, uid = pcall(function() return p:get("UserId") end)
        name = okName and tostring(name) or ""
        uid = okUid and tonumber(uid) or nil
        if p ~= lp and (uid == nil or uid ~= myUid) then
            if string.lower(name) == want or (uid ~= nil and uid == M.targetUid) then
                M.targetUid = uid or M.targetUid
                listedUid = M.targetUid
            elseif name ~= "" then
                table.insert(others, name)
            end
        end
    end
    if listedUid then
        M.targetListed = true
        M.targetSeenAt = api.now()
        return listedUid, others
    end
    -- The player list never showed the target, but the target has been trading with us recently
    if not M.targetListed and M.targetUid and (api.now() - M.targetSeenAt) < 600 then
        return M.targetUid, others
    end
    return nil, others
end

function M.isTargetSender(name, uid)
    if targetLower() == "" then
        return true
    end
    -- Display names are not unique: a known UserId always wins over the name
    if M.targetUid and uid then
        return uid == M.targetUid
    end
    return uid == nil and string.lower(tostring(name or "")) == targetLower()
end

function M.pruneCooldowns()
    local now = api.now()
    for k, expAt in pairs(M.cooldowns) do
        if type(expAt) ~= "number" or expAt <= now then
            M.cooldowns[k] = nil
        end
    end
end

function M.formatCompact(num)
    local n = math.floor(tonumber(num) or 0)
    if n >= 1e9 then
        return (string.format("%.2fB", n / 1e9):gsub("%.00B$", "B"))
    elseif n >= 1e6 then
        return (string.format("%.2fM", n / 1e6):gsub("%.00M$", "M"))
    elseif n >= 1e4 then
        return (string.format("%.1fK", n / 1e3):gsub("%.0K$", "K"))
    elseif n >= 1e3 then
        return (string.format("%.2fK", n / 1e3):gsub("0K$", "K"):gsub("%.K$", "K"))
    end
    return tostring(n)
end

function M.getMineGame()
    if type(M.d2) ~= "table" then
        M.d2 = {}
    end
    if type(M.d2.MineGame) ~= "table" then
        M.d2.MineGame = {}
    end
    return M.d2.MineGame
end

function M.getZoneNum(mg)
    local g = mg or M.getMineGame()
    local cur = g.CurrentZone
    if type(cur) == "number" then
        return math.max(1, math.floor(cur))
    end
    local parsed = tonumber(tostring(cur or ""):match("(%d+)"))
    return parsed and math.max(1, math.floor(parsed)) or 1
end

function M.parseCharStack(key)
    if type(key) ~= "string" then
        return "", 1, nil, 1, 1
    end
    local parts = {}
    for seg in (key .. "|"):gmatch("([^|]*)|") do
        table.insert(parts, seg)
    end
    local name = parts[1] or key
    local lv = tonumber(parts[2]) or 1
    local var = (parts[3] ~= nil and parts[3] ~= "" and parts[3] ~= "Normal") and parts[3] or nil
    local spd = tonumber(parts[4]) or 1
    local mspd = tonumber(parts[5]) or 1
    return name, lv, var, spd, mspd
end

function M.getCharMeta(name)
    local meta = DATA.CHARS and DATA.CHARS[name]
    if type(meta) == "table" then
        local z = meta.z
        if not z and tonumber(meta.t) and tonumber(meta.t) > 1 then
            local zNum = math.max(1, math.min(16, math.floor((tonumber(meta.t) - 1) / 8) + 1))
            z = "Z" .. tostring(zNum)
        end
        return meta.r or "Common", z
    end
    return "Common", nil
end

local function deepMerge(dst, src)
    if type(dst) ~= "table" or type(src) ~= "table" then
        return src
    end
    for k, v in pairs(src) do
        if type(v) == "table" and type(dst[k]) == "table" then
            deepMerge(dst[k], v)
        else
            dst[k] = v
        end
    end
    return dst
end

local function resolveFromRoot(pathArr)
    if type(pathArr) ~= "table" then
        return nil, true
    end
    local cur = M.d2
    local startIdx = 1
    if pathArr[1] == "Players" then
        local okUid, myUid = pcall(api.get, lp, "UserId")
        if okUid and myUid ~= nil and pathArr[2] ~= nil and tostring(pathArr[2]) ~= tostring(myUid) then
            return nil, true
        end
        startIdx = 3
        if pathArr[3] == "Data" then
            startIdx = 4
        end
    elseif pathArr[1] == "Data" then
        startIdx = 2
    else
        return nil, true
    end
    for i = startIdx, #pathArr do
        local k = pathArr[i]
        if type(cur[k]) ~= "table" then
            cur[k] = {}
        end
        cur = cur[k]
    end
    return cur, false
end

local function unwrapWireRefs(val, depth)
    if (depth or 0) > 6 or type(val) ~= "table" then
        return val
    end
    if type(val.ServerLocalReference) == "table" then
        local resolved = resolveFromRoot(val.ServerLocalReference)
        if type(resolved) == "table" then
            return resolved
        end
        return {}
    end
    for k, v in pairs(val) do
        if type(v) == "table" then
            val[k] = unwrapWireRefs(v, (depth or 0) + 1)
        end
    end
    return val
end

local function computeOfferSig(tbl)
    if type(tbl) ~= "table" then
        return ""
    end
    local parts = {}
    for k, v in pairs(tbl) do
        table.insert(parts, tostring(k) .. "=" .. tostring(v))
    end
    table.sort(parts)
    return table.concat(parts, ";")
end

local function recordSessionCompletion(prevSess, closeReason)
    if type(prevSess) ~= "table" then
        return
    end
    local rLow = string.lower(tostring(closeReason or ""))
    local isAborted = rLow ~= "" and (
        rLow:find("cancel", 1, true) ~= nil
        or rLow:find("declin", 1, true) ~= nil
        or rLow:find("abort", 1, true) ~= nil
        or rLow:find("fail", 1, true) ~= nil
        or rLow:find("timeout", 1, true) ~= nil
        or rLow:find("left", 1, true) ~= nil
        or rLow:find("disconnect", 1, true) ~= nil
    )
    if isAborted then
        return
    end
    local reachedFinal = prevSess.Stage == "countdown"
        or prevSess.Stage == "saving"
        or (prevSess.MeConfirmed == true and prevSess.ThemConfirmed == true)
        or (closeReason == nil and prevSess.MeConfirmed == true)
        or rLow:find("complete", 1, true) ~= nil
        or rLow:find("success", 1, true) ~= nil
        or rLow:find("done", 1, true) ~= nil
    if not reachedFinal then
        return
    end
    -- Record any character stacks received from partner into anti-leftover ledger
    local getMap = type(prevSess.Get) == "table" and prevSess.Get or (type(prevSess.Receive) == "table" and prevSess.Receive or nil)
    if type(getMap) == "table" then
        local gotAnyChar = false
        for k, qty in pairs(getMap) do
            local n = math.floor(tonumber(qty) or 0)
            if type(k) == "string" and n > 0 then
                local cname = M.parseCharStack(k)
                if (DATA.CHARS and DATA.CHARS[cname]) or k:find("|", 1, true) then
                    M.receivedLedger[k] = (M.receivedLedger[k] or 0) + n
                    M.receivedAnyIndexCount = M.receivedAnyIndexCount + n
                    M.waitingMainIndexSince = 0
                    M.lastIndexActivityAt = api.now()
                    gotAnyChar = true
                    local tLow = string.lower(M.trim(tostring(config.TargetUsername or "")))
                    if tLow ~= "" then
                        pcall(api.remember, "qbx_idx_seen_" .. tLow, tostring(math.floor(api.time())))
                    end
                end
            end
        end
        if gotAnyChar then
            M.justReceivedIndexAt = api.now()
        end
    end
    -- Record units & items we gave in this completed trade
    local giveMap = type(prevSess.Give) == "table" and prevSess.Give or nil
    if type(giveMap) == "table" then
        for k, qty in pairs(giveMap) do
            local n = math.floor(tonumber(qty) or 0)
            if type(k) == "string" and n > 0 then
                local cname = M.parseCharStack(k)
                if (DATA.CHARS and DATA.CHARS[cname]) or k:find("|", 1, true) then
                    M.unitsReturnedCount = M.unitsReturnedCount + n
                    if M.receivedLedger[k] then
                        M.receivedLedger[k] = math.max(0, M.receivedLedger[k] - n)
                        if M.receivedLedger[k] <= 0 then
                            M.receivedLedger[k] = nil
                        end
                    end
                    M.lastIndexActivityAt = api.now()
                else
                    M.itemsSentCount = M.itemsSentCount + n
                    M.sentItemsLedger[k] = (M.sentItemsLedger[k] or 0) + n
                    if k == "Gems" then
                        M.gemsSentTotal = M.gemsSentTotal + n
                    elseif k == "Enchanted Dice" then
                        M.diceSentTotal = M.diceSentTotal + n
                    elseif k == "Summon Scroll" then
                        M.scrollsSentTotal = M.scrollsSentTotal + n
                    end
                end
            end
        end
    end
end

function M.bindRemotes()
    local remotes = rs and rs:wait_for_child("Remotes", 60)
    if not remotes then
        error("[QBX-TRADE] ReplicatedStorage.Remotes not found")
    end
    M.remotes = remotes
    M.gsEvent = remotes:wait_for_child("GamestateEvent", 60)
    if not M.gsEvent then
        error("[QBX-TRADE] ReplicatedStorage.Remotes.GamestateEvent not found")
    end

    local function onSyncPayload(a1, a2, a3)
        if type(a1) == "table" and type(a1.ServerLocalReference) == "table" then
            local ref = a1.ServerLocalReference
            if ref[1] == "Players" and #ref == 1 then
                local okUid, myUid = pcall(api.get, lp, "UserId")
                if a2 == nil or (okUid and myUid ~= nil and tostring(a2) ~= tostring(myUid)) then
                    return
                end
                local cleanVal = unwrapWireRefs(a3, 0)
                if type(cleanVal) == "table" then
                    local payload = (type(cleanVal.Data) == "table") and cleanVal.Data or cleanVal
                    if payload.ServerLoaded == true then
                        M.serverLoaded = true
                        M.dataReady = true
                    end
                    if type(payload.MineGame) == "table" or payload.Gems ~= nil then
                        M.dataReady = true
                    end
                    deepMerge(M.d2, payload)
                end
                return
            end
            local targetTbl, otherPlayer = resolveFromRoot(ref)
            if otherPlayer or type(targetTbl) ~= "table" then
                return
            end
            local cleanVal = unwrapWireRefs(a3, 0)
            if #ref == 2 and ref[1] == "Players" and a2 == "Data" and type(cleanVal) == "table" then
                if cleanVal.ServerLoaded == true then
                    M.serverLoaded = true
                    M.dataReady = true
                end
                if type(cleanVal.MineGame) == "table" or cleanVal.Gems ~= nil then
                    M.dataReady = true
                end
                deepMerge(M.d2, cleanVal)
                return
            end
            if a2 ~= nil then
                if a2 == "ServerLoaded" and cleanVal == true then
                    M.serverLoaded = true
                    M.dataReady = true
                elseif a2 == "MineGame" or a2 == "Gems" or a2 == "Characters" then
                    M.dataReady = true
                end
                if type(cleanVal) == "table" and type(targetTbl[a2]) == "table" then
                    deepMerge(targetTbl[a2], cleanVal)
                else
                    targetTbl[a2] = cleanVal
                end
            elseif type(cleanVal) == "table" then
                deepMerge(targetTbl, cleanVal)
            end
            return
        end
        if type(a1) == "table" and (a1.MineGame ~= nil or a1.Money ~= nil) then
            deepMerge(M.d2, unwrapWireRefs(a1, 0))
            M.dataReady = true
        end
    end

    local sync1 = remotes:wait_for_child("ClientStateSync", 20)
    if sync1 then
        sync1:on(function(...)
            pcall(onSyncPayload, ...)
        end)
    end
    local sync2 = remotes:child("ClientStateSyncV2")
    if sync2 then
        sync2:on(function(...)
            pcall(onSyncPayload, ...)
        end)
    end

    M.gsEvent:on(function(evName, ...)
        if evName == "PlayerDataReloaded" then
            local snap, keyList = ...
            if type(snap) == "table" then
                if type(keyList) == "table" then
                    for _, k in ipairs(keyList) do
                        if snap[k] ~= nil then
                            M.d2[k] = unwrapWireRefs(snap[k], 0)
                        end
                    end
                else
                    deepMerge(M.d2, unwrapWireRefs(snap, 0))
                end
                M.dataReady = true
            end
        elseif evName == "MineTradeSync" then
            local sess = ...
            if type(sess) == "table" and sess.SessionId then
                local getSig = computeOfferSig(sess.Get or sess.Receive)
                if getSig ~= M.partnerOfferSig then
                    M.partnerOfferSig = getSig
                    M.partnerOfferChangedAt = api.now()
                end
                M.currentTradeSession = sess
                M.currentTradeUpdatedAt = api.now()
                M.lastTradeActivityAt = api.now()
                M.activeOutgoingTradeTargetId = nil
                table.clear(M.pendingTradeRequests)
            elseif sess == nil or sess == false then
                if M.currentTradeSession then
                    recordSessionCompletion(M.currentTradeSession)
                end
                M.currentTradeSession = nil
                M.currentTradeUpdatedAt = nil
                M.partnerOfferSig = ""
                M.lastTradeActivityAt = api.now()
            end
        elseif evName == "MineTradeShowRequest" then
            local senderName, senderUid, reqId = ...
            local entry = nil
            if type(senderName) == "table" and senderName.RequestId then
                entry = {
                    SenderName = tostring(senderName.SenderName or ""),
                    SenderUserId = tonumber(senderName.SenderUserId),
                    RequestId = senderName.RequestId,
                    ReceivedAt = api.now(),
                }
            elseif reqId ~= nil then
                entry = {
                    SenderName = tostring(senderName or ""),
                    SenderUserId = tonumber(senderUid),
                    RequestId = reqId,
                    ReceivedAt = api.now(),
                }
            end
            if entry and not M.currentTradeSession then
                for i = #M.pendingTradeRequests, 1, -1 do
                    local old = M.pendingTradeRequests[i]
                    if old.RequestId == entry.RequestId or (entry.SenderUserId and old.SenderUserId == entry.SenderUserId) then
                        table.remove(M.pendingTradeRequests, i)
                    end
                end
                if #M.pendingTradeRequests >= 10 then
                    table.remove(M.pendingTradeRequests, 1)
                end
                table.insert(M.pendingTradeRequests, entry)
                M.lastTradeActivityAt = api.now()
            end
        elseif evName == "MineTradeCancelRequest" then
            local reqId = ...
            for i = #M.pendingTradeRequests, 1, -1 do
                if reqId == nil or M.pendingTradeRequests[i].RequestId == reqId then
                    table.remove(M.pendingTradeRequests, i)
                end
            end
        elseif evName == "MineTradeClosed" then
            local closeReason = ...
            if M.currentTradeSession then
                recordSessionCompletion(M.currentTradeSession, closeReason)
            end
            M.currentTradeSession = nil
            M.currentTradeUpdatedAt = nil
            M.partnerOfferSig = ""
            M.activeOutgoingTradeTargetId = nil
            M.lastTradeActivityAt = api.now()
        elseif evName == "MineIndexRewardView" then
            local res = ...
            if type(res) == "table" and res.t == "claim" and res.category and res.key and res.reward then
                local sig = tostring(res.category) .. ":" .. tostring(res.key) .. ":" .. tostring(res.reward)
                local rsn = string.lower(tostring(res.reason or ""))
                if res.ok == true or rsn:find("already claimed", 1, true) then
                    local mg = M.getMineGame()
                    mg.IndexRewards = type(mg.IndexRewards) == "table" and mg.IndexRewards or {}
                    mg.IndexRewards[res.category] = type(mg.IndexRewards[res.category]) == "table" and mg.IndexRewards[res.category] or {}
                    mg.IndexRewards[res.category][tostring(res.key)] = type(mg.IndexRewards[res.category][tostring(res.key)]) == "table" and mg.IndexRewards[res.category][tostring(res.key)] or {}
                    mg.IndexRewards[res.category][tostring(res.key)]["R" .. tostring(res.reward)] = true
                    M.indexSkipPermanent[sig] = true
                    if res.ok == true then
                        M.indexClaimedCount = M.indexClaimedCount + 1
                    end
                elseif res.wait == true then
                    M.setCooldown("idxr:" .. sig, 4)
                elseif rsn:find("does not exist", 1, true) or rsn:find("unknown index", 1, true) then
                    M.indexSkipPermanent[sig] = true
                else
                    M.setCooldown("idxr:" .. sig, 120)
                end
            end
        end
    end)

    return remotes
end

function M.sendGameEvent(eventName, ...)
    if not M.gsEvent then
        return false, "GamestateEvent unavailable"
    end
    local now = api.now()
    local slotAt = math.max(now, evNextSlotAt)
    local spacing = (tostring(eventName):sub(1, 9) == "MineTrade") and 0.18 or 0.22
    evNextSlotAt = slotAt + spacing
    local waitDur = slotAt - now
    if waitDur > 0.01 then
        api.wait(waitDur)
    end
    local ok, err = pcall(api.fire_server, M.gsEvent, eventName, ...)
    return ok, ok and nil or tostring(err)
end

return M
