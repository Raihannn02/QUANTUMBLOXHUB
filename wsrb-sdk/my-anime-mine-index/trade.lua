-- QUANTUMBLOXHUB — Complete Index SDK: one agreed trade at a time
-- Both sides know the whole trade beforehand (job.give and job.get). Neither side presses Ready or Confirm
-- unless the window holds exactly that, and each saves what it is about to give before it confirms.
-- Item trades are one-way, so there an item the game refuses is left out instead of failing the trade:
-- the bot (job.drop) offers the rest, the main account (job.any) takes any part of the plan.

local S = require("./state")

local T = {}

T.MAX_SLOTS = 8
T.MAX_COUNT = 999
T.MAX_SCALAR = 1000000
T.SCALAR = { ["Gems"] = "Gems", ["Enchanted Dice"] = "EnchantDice", ["Summon Scroll"] = "SummonScrolls", ["Credits"] = "Tokens" }

-- Items the game did not accept in the window
T.refused = {}

local staged = { sid = nil, edit = 0, at = nil, tries = {} }
local lostSince = {}

function T.have(key)
    local mg = S.getMineGame()
    if T.SCALAR[key] then
        return math.floor(tonumber(mg[T.SCALAR[key]]) or 0)
    end
    for _, bucket in ipairs({ "Characters", "Potions", "GearItems", "Items", "MysteryBlocks", "TraitItems", "FunItems" }) do
        local n = type(mg[bucket]) == "table" and tonumber(mg[bucket][key]) or nil
        if n and n > 0 then
            return math.floor(n)
        end
    end
    return 0
end

function T.isRefused(key)
    return T.refused[key] == true
end

function T.busy()
    return S.session ~= nil or S.attr("MineTradeSettling") == true
end

function T.cancel(why)
    if S.session and not S.isCooling("trade_cancel") then
        S.setCooldown("trade_cancel", 3)
        S.log("Trade cancelled: " .. why)
        S.sendGameEvent("MineTradeCancel", S.session.SessionId)
    end
end

-- True while a request from that user waits for an answer
function T.asked(uid)
    for _, r in ipairs(S.requests) do
        if r.uid == uid and api.now() - r.at < 25 then
            return true
        end
    end
    return false
end

-- Declines every request except the one from allowUid. Returns true when that one was accepted.
-- A request from holdUid stays open: it can arrive before the file that says what to trade.
function T.answer(allowUid, holdUid)
    local now = api.now()
    local held = {}
    local accepted = false
    while #S.requests > 0 do
        local r = table.remove(S.requests)
        if now - r.at < 25 then
            if allowUid ~= nil and r.uid == allowUid then
                if not accepted and S.session == nil then
                    accepted = true
                    S.sendGameEvent("MineTradeRespond", true, r.id)
                end
            elseif holdUid ~= nil and r.uid == holdUid then
                table.insert(held, 1, r)
            else
                S.log("Declined a trade request from another player")
                S.sendGameEvent("MineTradeRespond", false, r.id)
            end
        end
    end
    for _, r in ipairs(held) do
        table.insert(S.requests, r)
    end
    return accepted
end

function T.request(uid)
    if S.session or S.isCooling("trade_request") or S.attr("MineTradeSettling") == true then
        return
    end
    S.setCooldown("trade_request", 6)
    S.sendGameEvent("MineTradeRequest", uid)
end

local function subset(part, whole)
    for k, n in pairs(part) do
        if (tonumber(n) or 0) > (tonumber(whole[k]) or 0) then
            return false
        end
    end
    return true
end

local function windowText(give)
    local out = {}
    for k, n in pairs(give) do
        table.insert(out, S.parseUnit(k) .. " x" .. tostring(n))
    end
    table.sort(out)
    return #out > 0 and table.concat(out, ", ") or "nothing"
end

-- Puts the units or items of this job in the window. The game answers every edit with its number
-- (LastEditId), so nothing is sent again or called refused before that answer.
local function stage(job, s, give)
    local now = api.now()
    if staged.at then
        local acked = (tonumber(s.LastEditId) or 0) >= staged.edit
        if now - staged.at < (acked and 0.25 or 4) then
            return
        end
    end
    local mg = S.getMineGame()
    local send = {}
    for k, n in pairs(job.give) do
        if math.floor(tonumber(give[k]) or 0) ~= n then
            staged.tries[k] = (staged.tries[k] or 0) + 1
            if staged.tries[k] > 3 then
                T.refused[k] = true
                S.log(string.format("The game does not accept %s x%s (window: %s, edit %s of %d)", S.parseUnit(k), tostring(n),
                    windowText(give), tostring(s.LastEditId), staged.edit))
                if not job.drop then
                    return T.cancel("the game does not accept " .. S.parseUnit(k))
                end
            else
                send[k] = n
            end
        end
    end
    for k in pairs(give) do
        if job.give[k] == nil then
            send[k] = 0
        end
    end
    if next(send) == nil then
        return
    end
    if staged.at then
        -- Something did not arrive: go slower for the rest of this session
        S.editGap = math.min(0.6, S.editGap + 0.1)
    end
    staged.edit = math.max(staged.edit, tonumber(s.LastEditId) or 0)
    for k, n in pairs(send) do
        if not S.session or S.session.SessionId ~= s.SessionId then
            return
        end
        if n > 0 then
            for slot, held in pairs(type(mg.Hotbar) == "table" and mg.Hotbar or {}) do
                if held == k then
                    S.sendGameEvent("MineAssignHotbar", slot, "")
                end
            end
        end
        staged.edit = staged.edit + 1
        S.sendGameEvent("MineTradeSetItem", k, n, s.SessionId, staged.edit)
    end
    staged.at = api.now()
end

-- Moves the open window forward. save(pending) must store the trade before Confirm and return true.
function T.drive(job, save)
    local s = S.session
    local now = api.now()
    if not s then
        return
    end
    if tonumber(s.PartnerUserId) ~= nil and tonumber(s.PartnerUserId) ~= job.partner then
        return T.cancel("it is with somebody else")
    end
    local step = tostring(s.Stage or "negotiate")
    if step == "countdown" or step == "saving" then
        return
    end
    if now - S.sessionOpenedAt > 65 then
        return T.cancel("no progress for 65 seconds")
    end
    local give = type(s.Give) == "table" and s.Give or {}
    local get = type(s.Get) == "table" and s.Get or (type(s.Receive) == "table" and s.Receive or {})
    if job.drop then
        local rest = {}
        for k, n in pairs(job.give) do
            if not T.isRefused(k) then
                rest[k] = n
            end
        end
        if next(rest) == nil then
            return T.cancel("the game accepts none of these items")
        end
        job.give = rest
    end
    local ready = S.sameMap(job.give, give)
    if job.any then
        -- The bot is ready once everything it can give is in the window
        ready = ready and next(get) ~= nil and subset(get, job.get) and (step == "confirm" or s.ThemReady == true)
    else
        ready = ready and S.sameMap(job.get, get)
    end

    if step == "confirm" then
        if not ready then
            return T.cancel("the offer changed")
        end
        if not s.MeConfirmed and now >= S.sessionAt + (tonumber(s.ConfirmAfter) or 0) + 0.06 and not S.isCooling("trade_confirm") then
            local before = {}
            for k in pairs(job.give) do before[k] = T.have(k) end
            for k in pairs(get) do before[k] = T.have(k) end
            local pending = { no = job.no, sid = tostring(s.SessionId), give = job.give, get = job.any and get or job.get, before = before }
            if not save(pending) then
                return T.cancel("the trade could not be saved")
            end
            -- Saving takes time: look at the window once more
            local cur = S.session
            if cur ~= s then
                return
            end
            S.setCooldown("trade_confirm", 1.35)
            S.sendGameEvent("MineTradeConfirm", s.SessionId, s.Revision)
        end
        return
    end

    if staged.sid ~= s.SessionId then
        staged = { sid = s.SessionId, edit = 0, at = nil, tries = {} }
    end
    if s.MeReady then
        if not ready and not S.isCooling("trade_ready") then
            S.setCooldown("trade_ready", 1.35)
            S.sendGameEvent("MineTradeReady", false, s.SessionId, s.Revision)
        end
        return
    end

    if not S.sameMap(job.give, give) then
        return stage(job, s, give)
    end

    -- The window already holds the whole agreed trade, so only the game's own delay is left to wait for
    if ready and now - S.partnerChangedAt >= (tonumber(s.ReadyAfter) and 0.1 or 1.05) and now >= S.sessionAt + (tonumber(s.ReadyAfter) or 0) + 0.06
        and not S.isCooling("trade_ready") then
        S.setCooldown("trade_ready", 1.35)
        S.sendGameEvent("MineTradeReady", true, s.SessionId, s.Revision)
    end
end

-- Did the inventory change the way that trade would change it? Rocks can drop units meanwhile, so the
-- closer of "nothing happened" and "it happened" wins. Second value: true when it fits exactly.
local function applied(p)
    local asDone, asNot = 0, 0
    for k, was in pairs(p.before or {}) do
        local want = (tonumber((p.get or {})[k]) or 0) - (tonumber((p.give or {})[k]) or 0)
        local seen = T.have(k) - (tonumber(was) or 0)
        asDone = asDone + math.abs(seen - want)
        asNot = asNot + math.abs(seen)
    end
    return asDone < asNot, asDone == 0
end

-- true: the trade went through, false: it did not, nil: not known yet.
-- partnerSays is the other side's answer for the same trade, when it has one.
function T.settle(p, partnerSays)
    if S.session and tostring(S.session.SessionId) == p.sid then
        return nil
    end
    local now = api.now()
    local closed = S.closed[p.sid]
    lostSince[p.sid] = lostSince[p.sid] or now
    local age = now - (closed and closed.at or lostSince[p.sid])
    local done, exact = applied(p)
    if done and (exact or age >= 3) then
        return true
    end
    if not done and closed and closed.verdict == "aborted" and age >= 3 then
        return false
    end
    if age >= 10 and not S.isCooling("resync") then
        -- Ask for fresh data: the inventory decides, not the wording of the message
        S.setCooldown("resync", 20)
        local req = S.remotes and S.remotes:child("RequestData")
        if req then
            pcall(api.fire_server, req)
        end
    end
    if age >= 15 then
        if partnerSays ~= nil then
            return partnerSays
        end
        -- The game said it worked but the units did not move yet: allow a slow update
        if closed and closed.verdict == "ok" and age < 45 then
            return nil
        end
        return false
    end
    return nil
end

return T
