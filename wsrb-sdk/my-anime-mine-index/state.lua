-- QUANTUMBLOXHUB — My Anime Mine Complete Index SDK: account data, events and small helpers

local DATA = require("./data")

local M = {}

local rs = api.service("ReplicatedStorage")
local workspace = api.service("Workspace")
local playersSvc = api.service("Players")
local lp = api.local_player()

M.rs = rs
M.workspace = workspace
M.lp = lp
M.DATA = DATA

M.d2 = { MineGame = { UnlockedZones = {}, Characters = {}, Potions = {}, Found = {}, IndexRewards = {} } }

M.dataReady = false
M.serverLoaded = false
M.handshakeDone = false
M.finished = false

-- The open trade window and how the last ones closed
M.session = nil
M.sessionAt = 0
M.sessionOpenedAt = 0
M.partnerSig = ""
M.partnerChangedAt = 0
M.closed = {}
M.requests = {}

M.claimWait = false
M.claimGap = 0.35
M.editGap = 0.26
M.claimRefused = {}
M.indexClaimed = 0

M.phase = "Starting"
M.cooldowns = {}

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

local logged = {}
-- One line in the account's log; the same line is not repeated within a minute
function M.log(text)
    local now = api.now()
    if logged[text] and now - logged[text] < 60 then
        return
    end
    logged[text] = now
    print("[Index] " .. text)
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

local myUid = nil
function M.userId()
    if not myUid then
        local ok, uid = pcall(api.get, lp, "UserId")
        myUid = ok and tonumber(uid) or nil
    end
    return myUid
end

-- True while that user plays in this server
function M.isHere(userId)
    local ok, list = pcall(function()
        return playersSvc:children()
    end)
    for _, p in ipairs(ok and type(list) == "table" and list or {}) do
        local okUid, uid = pcall(function() return p:get("UserId") end)
        if okUid and tonumber(uid) == userId then
            return true
        end
    end
    return false
end

function M.attr(name)
    local ok, value = pcall(api.get_attribute, lp, name)
    return ok and value or nil
end

function M.count(tbl)
    local n = 0
    for _ in pairs(type(tbl) == "table" and tbl or {}) do
        n = n + 1
    end
    return n
end

function M.sum(tbl)
    local n = 0
    for _, v in pairs(type(tbl) == "table" and tbl or {}) do
        n = n + (tonumber(v) or 0)
    end
    return n
end

function M.sameMap(a, b)
    for k, v in pairs(a or {}) do
        if math.floor(tonumber((b or {})[k]) or 0) ~= v then
            return false
        end
    end
    for k, v in pairs(b or {}) do
        if (tonumber(v) or 0) > 0 and (a or {})[k] == nil then
            return false
        end
    end
    return true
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

-- "Name|level|variant|speed|mining|serial" or just "Name"
function M.parseUnit(key)
    local parts = {}
    for seg in (tostring(key) .. "|"):gmatch("([^|]*)|") do
        table.insert(parts, seg)
    end
    local serial = parts[6] ~= nil and parts[6] ~= "" and parts[6] or nil
    return parts[1], math.max(1, tonumber(parts[2]) or 1), serial, #parts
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

-- The window can name these by the account's data field instead of the item
local ITEM_NAME = { EnchantDice = "Enchanted Dice", SummonScrolls = "Summon Scroll", Tokens = "Credits" }
local function offerNames(tbl)
    if type(tbl) ~= "table" then
        return tbl
    end
    local out = {}
    for k, v in pairs(tbl) do
        out[ITEM_NAME[k] or k] = v
    end
    return out
end

local function offerSig(tbl)
    local parts = {}
    for k, v in pairs(type(tbl) == "table" and tbl or {}) do
        table.insert(parts, tostring(k) .. "=" .. tostring(v))
    end
    table.sort(parts)
    return table.concat(parts, ";")
end

-- "ok", "aborted" or nil when the game's words do not say
local function readClose(reason)
    local low = string.lower(tostring(reason or ""))
    for _, word in ipairs({ "cancel", "declin", "abort", "fail", "timeout", "timed out", "left", "disconnect", "expired" }) do
        if low:find(word, 1, true) then
            return "aborted"
        end
    end
    for _, word in ipairs({ "complete", "success", "done" }) do
        if low:find(word, 1, true) then
            return "ok"
        end
    end
    return nil
end

local function endSession(reason)
    local s = M.session
    if s then
        M.closed[tostring(s.SessionId)] = { verdict = readClose(reason), at = api.now() }
    end
    M.session = nil
    M.partnerSig = ""
end

function M.bindRemotes()
    local remotes = rs and rs:wait_for_child("Remotes", 60)
    if not remotes then
        error("[QBX-INDEX] ReplicatedStorage.Remotes not found")
    end
    M.remotes = remotes
    M.gsEvent = remotes:wait_for_child("GamestateEvent", 60)
    if not M.gsEvent then
        error("[QBX-INDEX] ReplicatedStorage.Remotes.GamestateEvent not found")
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
            local s = ...
            if type(s) == "table" and s.SessionId then
                if M.closed[tostring(s.SessionId)] then
                    return
                end
                s.Give, s.Get, s.Receive = offerNames(s.Give), offerNames(s.Get), offerNames(s.Receive)
                local now = api.now()
                if not M.session or M.session.SessionId ~= s.SessionId then
                    M.sessionOpenedAt = now
                    M.partnerSig = ""
                    M.partnerChangedAt = now
                    M.requests = {}
                end
                local sig = offerSig(s.Get or s.Receive)
                if sig ~= M.partnerSig then
                    M.partnerSig = sig
                    M.partnerChangedAt = now
                end
                M.session = s
                M.sessionAt = now
            elseif s == nil or s == false then
                endSession(nil)
            end
        elseif evName == "MineTradeShowRequest" then
            local a, uid, reqId = ...
            if type(a) == "table" then
                uid, reqId = a.SenderUserId, a.RequestId
            end
            if reqId ~= nil then
                if #M.requests >= 10 then
                    table.remove(M.requests, 1)
                end
                table.insert(M.requests, { uid = tonumber(uid), id = reqId, at = api.now() })
            end
        elseif evName == "MineTradeCancelRequest" then
            local reqId = ...
            for i = #M.requests, 1, -1 do
                if reqId == nil or M.requests[i].id == reqId then
                    table.remove(M.requests, i)
                end
            end
        elseif evName == "MineTradeClosed" then
            local reason, sessionId = ...
            if M.session and (sessionId == nil or sessionId == M.session.SessionId) then
                endSession(reason)
            end
        elseif evName == "MineIndexRewardView" then
            local res = ...
            if type(res) == "table" and res.t == "claim" and res.category and res.key and res.reward then
                local sig = tostring(res.category) .. ":" .. tostring(res.key) .. ":" .. tostring(res.reward)
                local reason = string.lower(tostring(res.reason or ""))
                if res.ok == true or reason:find("already claimed", 1, true) then
                    local mg = M.getMineGame()
                    mg.IndexRewards = type(mg.IndexRewards) == "table" and mg.IndexRewards or {}
                    local cat = type(mg.IndexRewards[res.category]) == "table" and mg.IndexRewards[res.category] or {}
                    mg.IndexRewards[res.category] = cat
                    local tier = cat[tostring(res.key)]
                    if tier ~= true then
                        tier = type(tier) == "table" and tier or {}
                        tier["R" .. tostring(res.reward)] = true
                        cat[tostring(res.key)] = tier
                    end
                    if res.ok == true then
                        M.indexClaimed = M.indexClaimed + 1
                    end
                elseif res.wait == true then
                    M.claimWait = true
                    M.claimGap = math.min(1.2, M.claimGap * 1.5)
                    M.setCooldown("claim:" .. sig, 5)
                else
                    M.claimRefused[sig] = (M.claimRefused[sig] or 0) + 1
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
    -- Item edits sent closer together than this can get lost
    local spacing = eventName == "MineTradeSetItem" and M.editGap or (tostring(eventName):sub(1, 9) == "MineTrade") and 0.18 or 0.22
    evNextSlotAt = slotAt + spacing
    local waitDur = slotAt - now
    if waitDur > 0.01 then
        api.wait(waitDur)
    end
    local ok, err = pcall(api.fire_server, M.gsEvent, eventName, ...)
    return ok, ok and nil or tostring(err)
end

return M
