-- QUANTUMBLOXHUB — Complete Index SDK: what the main account and the bots do each step

local S = require("./state")
local Q = require("./queue")
local T = require("./trade")
local DATA = S.DATA

local F = {}

local SPECIAL = { Limited = true, Exclusive = true, Scaled = true }
local JOIN_WAIT = { 60, 120, 300 }
local ALL_UNITS = config.UnitAmount == "All"
local BOT_MOVES = config.JoinMode ~= "Received joins Sender"
local RUN = math.max(1, math.floor(tonumber(config.RunNumber) or 1))

local function subsetOfSet(map, set)
    for k in pairs(map) do
        if not set[k] then
            return false
        end
    end
    return true
end

local function setOf(list)
    local out = {}
    for _, v in ipairs(type(list) == "table" and list or {}) do
        out[tostring(v)] = true
    end
    return out
end
local ZONES, TIERS = setOf(config.IndexZones), setOf(config.IndexTiers)

-- Units the settings ask for, lowest zone first
local WANTED = {}
for name, u in pairs(DATA.UNITS) do
    local inZone = SPECIAL[u.r] == true or next(ZONES) == nil
    for _, c in ipairs(u.c) do
        inZone = inZone or ZONES[c] == true
    end
    if inZone and (next(TIERS) == nil or TIERS[u.r]) then
        table.insert(WANTED, name)
    end
end
table.sort(WANTED, function(a, b)
    local x, y = DATA.UNITS[a].o, DATA.UNITS[b].o
    if x ~= y then
        return x < y
    end
    return a < b
end)

local function listText(names, max)
    local out = {}
    for i = 1, math.min(#names, max) do
        out[i] = names[i]
    end
    return table.concat(out, ", ") .. (#names > max and string.format(" and %d more", #names - max) or "")
end

local function status(text)
    S.phase = text
end

-- Trading is open once the newest zone is unlocked. The attribute can lag behind after a join.
local openSince = nil
local function tradeOpen()
    if S.attr("MineTradeOpen") == true then
        openSince = nil
        return true
    end
    local unlocked = S.getMineGame().UnlockedZones
    local v = type(unlocked) == "table" and unlocked[DATA.TRADE_ZONE] or nil
    if v ~= nil and v ~= false and S.attr("MineTradeOpen") == nil then
        return true
    end
    if v == nil or v == false then
        return false, "Trading is locked: reach " .. DATA.TRADE_ZONE .. " first"
    end
    openSince = openSince or api.now()
    if not S.isCooling("trade_sync") then
        S.setCooldown("trade_sync", 12)
        for _, name in ipairs({ "ConfirmLoad", "PlayerClientLoaded" }) do
            local remote = S.remotes and S.remotes:child(name)
            if remote then
                pcall(api.fire_server, remote)
            end
        end
    end
    return false, "Waiting for the game to open trading"
end

local CAPTCHA = "Roblox asks for a captcha to join, join by hand or use a private server"
local function isCaptcha(text)
    local low = string.lower(tostring(text or ""))
    return low:find("captcha", 1, true) ~= nil or low:find("challenge", 1, true) ~= nil
end

-- Follows the partner to its server. box.tries / box.nextAt are saved by the caller because the script
-- starts again after every move. Returns a reason when it gives up.
local function follow(uid, box, save)
    local now = api.time()
    local err = api.teleport_error and api.teleport_error() or nil
    if err and isCaptcha(err) then
        return CAPTCHA
    end
    box.tries = tonumber(box.tries) or 0
    if now < (tonumber(box.nextAt) or 0) then
        status(string.format("Join refused, trying again in %d s", math.ceil(box.nextAt - now)))
        if box.tries == 1 and now < box.nextAt - JOIN_WAIT[1] + 5 then
            status("Joining the partner's server")
        end
        return nil
    end
    if box.tries >= 3 then
        return "could not join the server: " .. tostring(err or "no answer")
    end
    if T.busy() then
        return nil
    end
    box.tries = box.tries + 1
    box.nextAt = math.floor(now) + JOIN_WAIT[box.tries]
    if not save() then
        return nil
    end
    status("Joining the partner's server")
    S.log("Joining the partner's server")
    local ok, why = pcall(api.follow, uid)
    if not ok then
        S.log("Join failed: " .. tostring(why))
    end
    return nil
end

---------------------------------------------------------------------------------------------------
-- Main account (Received)
---------------------------------------------------------------------------------------------------

local m = nil     -- main.json
local L = nil     -- loans/<uid>.json of the bot being served
local fails = 0
local STARTED = api.now()
local skipLogged = {}
local sender, senderAt = nil, -math.huge
F.lent, F.returned, F.itemsMoved = 0, 0, 0

local function saveMain()
    m.loans = L and L.loans or {}
    m.job = tostring(api.job_id())
    return Q.writeMain(m)
end

local function saveLoan()
    return Q.writeLoan(m.turn.uid, L)
end

local function loadLoan(uid)
    L = Q.readLoan(uid) or {}
    L.loans = type(L.loans) == "table" and L.loans or {}
    if L.run ~= RUN or type(L.given) ~= "table" then
        L.given = {}
        L.run = RUN
    end
end

local function loadMain()
    m = Q.readMain() or {}
    if m.run ~= RUN then
        m.skips = {}
        m.run = RUN
    end
    m.uid = S.userId()
    m.name = S.lp:name()
    m.owes = type(m.owes) == "table" and m.owes or {}
    m.skips = type(m.skips) == "table" and m.skips or {}
    -- Numbers only ever grow, also when the file was deleted: bots remember the last one they saw
    m.turns = tonumber(m.turns) or math.floor(api.time())
    m.no = tonumber(m.no) or math.floor(api.time())
    if type(m.turn) == "table" and m.turn.uid then
        loadLoan(m.turn.uid)
        if m.next and not L.pending then
            m.no, m.next = m.next.no, nil
            m.lastNo, m.lastOk = m.no, false
            m.plan = nil
        end
        if m.plan and not L.pending then
            -- The window of a plan that was not saved is gone after a restart
            m.plan = nil
            m.lastNo = m.no
            m.lastOk = type(L.res) == "table" and L.res.no == m.no and L.res.ok == true
        end
    else
        m.turn, m.plan, m.next = nil, nil, nil
    end
end

local function endTurn(why)
    local uid = m.turn.uid
    local key = tostring(uid)
    if next(L.loans) ~= nil then
        m.owes[key] = true
        local names = {}
        for k, n in pairs(L.loans) do
            table.insert(names, S.parseUnit(k) .. (n > 1 and " x" .. n or ""))
        end
        table.sort(names)
        S.log(string.format("%s still owes %d units: %s", m.turn.name, S.sum(L.loans), listText(names, 12)))
    else
        m.owes[key] = nil
    end
    if why then
        local n = (tonumber((m.skips[key] or {}).n) or 0) + 1
        m.skips[key] = { n = n, till = math.floor(api.time()) + math.min(900, 120 * n) }
        S.log(string.format("Skipped %s: %s", m.turn.name, why))
    end
    if m.next then
        m.no = m.next.no
    end
    m.turn, m.plan, m.next, L = nil, nil, nil, nil
    sender, senderAt = nil, -math.huge
    fails = 0
    saveMain()
end

-- Units the main account can give, by name. Miners at work are not in the bag; aces, the hotbar and
-- the unit in hand are left alone, and so are numbered copies.
local function bag()
    local mg = S.getMineGame()
    local keep = {}
    local function lock(k, n)
        if type(k) == "string" and k ~= "" then
            keep[k] = (keep[k] or 0) + n
        end
    end
    for _, v in pairs(type(mg.Aces) == "table" and mg.Aces or {}) do lock(v, 1) end
    for _, v in pairs(type(mg.Hotbar) == "table" and mg.Hotbar or {}) do lock(v, 1) end
    for _, v in pairs(type(mg.Holders) == "table" and mg.Holders or {}) do
        if type(v) == "table" then lock(v.Key or v.CharKey or v.Unit, 1) end
    end
    lock(mg.Equipped, 1)
    for k, v in pairs(type(mg.Untradeable) == "table" and mg.Untradeable or {}) do
        lock(k, v == true and math.huge or math.max(0, tonumber(v) or 0))
    end
    local out = {}
    for k, n in pairs(type(mg.Characters) == "table" and mg.Characters or {}) do
        local name, level, serial, parts = S.parseUnit(k)
        local free = math.floor(tonumber(n) or 0) - (keep[k] or 0)
        if free > 0 and not serial and DATA.UNITS[name] and not T.isRefused(k) then
            out[name] = out[name] or {}
            table.insert(out[name], { key = k, n = math.min(free, T.MAX_COUNT), cost = level * 10 + parts })
        end
    end
    for _, list in pairs(out) do
        table.sort(list, function(a, b)
            if a.cost ~= b.cost then
                return a.cost < b.cost
            end
            return a.key < b.key
        end)
    end
    return out
end

-- Units to lend in the next trade, and how many wanted units the main account does not own
local function pickLend(b, back)
    local give, slots, now = {}, 0, api.time()
    local missing = type(b.missing) == "table" and b.missing or {}
    if #missing == 0 then
        return give, 0
    end
    local units, out, lacking = bag(), {}, {}
    for k in pairs(L.loans) do
        out[S.parseUnit(k)] = true
    end
    for _, name in ipairs(missing) do
        if not units[name] and not out[name] then
            table.insert(lacking, name)
        elseif units[name] and (ALL_UNITS or not out[name]) then
            for i, u in ipairs(units[name]) do
                local id = ALL_UNITS and u.key or name
                local given = L.given[id] or {}
                local limit = config.OnlyMissing == false and 1 or 3
                if slots < T.MAX_SLOTS and (ALL_UNITS or i == 1) and back[u.key] == nil and L.loans[u.key] == nil
                    and (tonumber(given.n) or 0) < limit and now - (tonumber(given.at) or 0) > 20 then
                    give[u.key] = ALL_UNITS and u.n or 1
                    slots = slots + 1
                end
            end
        end
    end
    if #lacking > 0 and skipLogged[m.turn.id] ~= #lacking then
        if skipLogged[m.turn.id] == nil then
            S.log(string.format("%d units are not free in the main account's bag (not owned, at work in the mine or locked): %s", #lacking, listText(lacking, 8)))
        end
        skipLogged[m.turn.id] = #lacking
    end
    return give, slots
end

local function applyTrade(p)
    local now = math.floor(api.time())
    local lent, got, items = 0, 0, {}
    for k, n in pairs(p.give) do
        L.loans[k] = (tonumber(L.loans[k]) or 0) + n
        local id = ALL_UNITS and k or S.parseUnit(k)
        local given = L.given[id] or {}
        L.given[id] = { n = (tonumber(given.n) or 0) + 1, at = now }
        lent = lent + n
    end
    for k, n in pairs(p.get) do
        if L.loans[k] then
            local left = L.loans[k] - n
            L.loans[k] = left > 0 and left or nil
            got = got + n
            local id = ALL_UNITS and k or S.parseUnit(k)
            if L.given[id] then
                L.given[id].at = now
            end
        else
            table.insert(items, S.formatCompact(n) .. " " .. k)
            F.itemsMoved = F.itemsMoved + n
        end
    end
    F.lent, F.returned = F.lent + lent, F.returned + got
    m.turn.lent = (tonumber(m.turn.lent) or 0) + lent
    if lent + got > 0 then
        S.log(string.format("%s: lent %d units, got %d back, %d out (%d lent in total)", m.turn.name, lent, got, S.sum(L.loans), m.turn.lent))
    end
    if #items > 0 then
        S.log(string.format("Received from %s: %s", m.turn.name, table.concat(items, ", ")))
    end
end

local function closePlan(ok)
    m.lastNo, m.lastOk = m.no, ok
    m.plan, m.turn.opened = nil, nil
    m.turn.tradeAt = math.floor(api.time())
    local nextPlan = m.next
    m.next = nil
    if nextPlan then
        -- Its number is used up either way: the bot may have read it already
        m.no = nextPlan.no
        if ok and nextPlan.turn == m.turn.id and nextPlan.after == m.lastNo then
            m.plan = nextPlan
            S.setCooldown("plan_life", 75)
            S.cooldowns.trade_request = nil
        end
    end
    if ok then
        fails = 0
    else
        fails = fails + 1
        S.setCooldown("next_plan", math.min(60, 2 * fails))
    end
    saveMain()
end

local function newPlan(give, get)
    m.no = m.no + 1
    m.plan = { no = m.no, turn = m.turn.id, give = give, get = get }
    S.setCooldown("plan_life", 75)
    S.cooldowns.trade_request = nil
    saveMain()
end

local function planBack(loans, may)
    local back, slots = {}, 0
    for k, n in pairs(loans) do
        if slots < T.MAX_SLOTS and may(k) then
            back[k] = n
            slots = slots + 1
        end
    end
    return back, slots
end

-- While the game saves a trade, write down the one after it: the units just lent go back, new ones come.
-- The bot uses it only when this trade went through and its Index has every unit in it.
local function planNext(b)
    local p, t = L.pending, m.turn
    if m.next or t.noNext or t.phase ~= "units" or t.kind == "collect" or not m.plan or p.no ~= m.no or type(b) ~= "table" then
        return
    end
    local before, after = L.loans, {}
    for k, n in pairs(before) do
        after[k] = n
    end
    for k, n in pairs(p.give) do
        after[k] = (tonumber(after[k]) or 0) + n
    end
    for k, n in pairs(p.get) do
        local left = (tonumber(after[k]) or 0) - n
        after[k] = left > 0 and left or nil
    end
    local stuck = setOf(b.stuck)
    local back, slots = planBack(after, function(k) return not stuck[k] end)
    if slots == 0 then
        return
    end
    L.loans = after
    local ok, give = pcall(pickLend, b, back)
    L.loans = before
    m.next = { no = m.no + 1, after = m.no, turn = t.id, give = ok and give or {}, get = back }
    saveMain()
end

local function setPhase(phase)
    if phase == "claim" then
        S.log(string.format("%s has returned all units (%d lent), it claims its Index rewards now", m.turn.name, tonumber(m.turn.lent) or 0))
    end
    m.turn.phase = phase
    m.turn.phaseAt = math.floor(api.time())
    saveMain()
end

local function planUnits(b)
    local reg, stuck = setOf(b.reg), setOf(b.stuck)
    local back, slots = planBack(L.loans, function(k)
        return (reg[k] or m.turn.kind == "collect") and not stuck[k]
    end)
    local give, lendCount = {}, 0
    if m.turn.kind ~= "collect" then
        give, lendCount = pickLend(b, back)
    end
    local out = S.count(L.loans)
    -- Give the units just lent a moment to register, so the next trade returns them and lends new ones at once
    if slots == 0 and lendCount > 0 and out > 0 and (api.time() - (m.turn.tradeAt or 0) < 12 or out >= 48) then
        lendCount = 0
    end
    if slots > 0 or lendCount > 0 then
        return newPlan(lendCount > 0 and give or {}, back)
    end
    if out > 0 then
        status(string.format("Waiting for %d units to register", out))
        -- The bot says it does not have a unit it should hold
        local gone = setOf(b.absent)
        if next(gone) ~= nil and api.time() - (m.turn.tradeAt or 0) > 180 then
            L.lost = type(L.lost) == "table" and L.lost or {}
            for k in pairs(gone) do
                if L.loans[k] then
                    S.log(string.format("%s no longer has %s: check it by hand", m.turn.name, k))
                    L.lost[k], L.loans[k] = L.loans[k], nil
                end
            end
            saveLoan()
            saveMain()
        end
        return
    end
    setPhase(m.turn.kind == "collect" and "close" or "claim")
end

local function mainTurn(b)
    local t = m.turn
    local now = api.time()
    -- 1. A saved trade always gets settled first
    if L.pending then
        local says = nil
        if b and type(b.res) == "table" and b.res.no == L.pending.no then
            says = b.res.ok
        end
        local ok = T.settle(L.pending, says)
        if ok == nil then
            status("Finishing the trade")
            return planNext(b)
        end
        if ok then
            applyTrade(L.pending)
        end
        L.res = { no = L.pending.no, ok = ok }
        L.pending = nil
        saveLoan()
        return closePlan(ok)
    end

    local alive = Q.isAlive(b)
    local here = alive and S.isHere(t.uid)
    if not alive and not S.session then
        local wait = next(L.loans) ~= nil and math.max(1, tonumber(config.WaitForMissingBot) or 10) * 60 or 0
        t.offAt = t.offAt or math.floor(now)
        if now - t.offAt >= wait then
            -- Right after a start or a move the bot is still loading too: it is served as soon as it is back
            return endTurn(api.now() - STARTED > 180 and "offline" or nil)
        end
        status(string.format("%s is offline and holds %d units", t.name, S.sum(L.loans)))
        return saveMain()
    end
    t.offAt = nil

    if not here and not S.session then
        if b.fail == t.id then
            return endTurn(tostring(b.why or "could not join"))
        end
        t.apartAt = t.apartAt or math.floor(now)
        if BOT_MOVES then
            status("Waiting for " .. t.name .. " to join")
        else
            t.join = type(t.join) == "table" and t.join or {}
            local why = follow(t.uid, t.join, saveMain)
            if why == CAPTCHA then
                m.captchaAt = math.floor(now)
            end
            if why then
                return endTurn(why)
            end
        end
        if m.turn and now - t.apartAt > 720 then
            return endTurn("did not meet within 12 minutes")
        end
        return saveMain()
    end
    if t.apartAt then
        t.apartAt, t.join = nil, nil
        saveMain()
    end
    if b.fail == t.id then
        return endTurn(tostring(b.why or "gave up"))
    end

    -- 2. The trade both sides agreed on
    if m.plan then
        status("Trading with " .. t.name)
        if S.session then
            t.opened = true
            T.drive({ no = m.plan.no, partner = t.uid, give = m.plan.give, get = m.plan.get, any = t.phase == "items" }, function(pending)
                L.pending = pending
                if saveLoan() then
                    return true
                end
                L.pending = nil
                return false
            end)
        elseif t.opened or not S.isCooling("plan_life") then
            t.opened = nil
            closePlan(false)
        elseif m.plan.after and b.last == m.plan.after and now - (t.tradeAt or now) > 5
            and next(m.plan.get) ~= nil and not subsetOfSet(m.plan.get, setOf(b.reg)) then
            -- The Index of the bot needs longer: plan with what it has registered instead
            t.noNext = true
            m.plan = nil
            return saveMain()
        else
            -- The bot keeps the request open until it has read the plan, which saves one round of files
            T.request(t.uid)
        end
        return
    end
    if S.session then
        return T.cancel("no trade is planned")
    end
    t.opened = nil
    if fails >= (next(L.loans) ~= nil and 20 or 8) then
        return endTurn("trades keep failing")
    end
    if S.isCooling("next_plan") then
        return
    end
    if b.turnId ~= t.id or (tonumber(b.last) or 0) < (tonumber(m.lastNo) or 0) then
        status("Waiting for " .. t.name)
        if now - (t.tradeAt or t.since) > 300 then
            return endTurn("does not answer")
        end
        return
    end

    -- 3. What comes next
    if t.phase == "units" then
        if b.indexFor ~= t.id then
            return status("Waiting for " .. t.name)
        end
        planUnits(b)
        return
    end
    if t.phase == "claim" then
        status(t.name .. " claims its Index rewards")
        if b.claim == t.id or now - (t.phaseAt or now) > 900 then
            setPhase("items")
        end
    end
    if t.phase == "items" then
        status("Collecting items from " .. t.name)
        if b.itemsReady == t.id then
            if type(b.items) == "table" and next(b.items) ~= nil then
                newPlan({}, b.items)
            else
                setPhase("close")
            end
        elseif now - (t.phaseAt or now) > 300 then
            return endTurn("did not offer its items")
        end
    elseif t.phase == "close" then
        if t.kind == "collect" or b.state == "done" or now - (t.phaseAt or now) > 60 then
            S.log(t.name .. (t.kind == "collect" and " returned everything" or " done"))
            endTurn(nil)
        end
    end
end

function F.mainStep()
    if not m then
        loadMain()
    end
    T.answer(nil)
    if m.turn then
        if api.now() - senderAt >= 0.45 then
            senderAt = api.now()
            sender = Q.readSender(m.turn.uid)
        end
        local b = sender
        mainTurn(b)
        if m.turn then
            Q.writeMain(m)
        end
        return
    end
    if S.session then
        return T.cancel("no bot is being served")
    end
    local open, why = tradeOpen()
    if not open then
        status(why)
        m.state = "locked"
        return saveMain()
    end
    m.state = "open"
    -- No more joins for an hour after Roblox asked for a captcha
    if not BOT_MOVES and api.time() - (tonumber(m.captchaAt) or 0) < 3600 then
        status(CAPTCHA)
        return saveMain()
    end
    if S.isCooling("pick") then
        return
    end
    S.setCooldown("pick", 2)
    local senders = Q.listSenders()
    local b, waiting, done = Q.pick(senders, m, RUN)
    m.waiting, m.done = waiting, done
    if not b then
        status(string.format("Waiting for bots (%d done)", done))
        return saveMain()
    end
    local key = tostring(b.uid)
    m.turns = m.turns + 1
    m.turn = {
        uid = b.uid,
        name = tostring(b.name),
        id = m.turns,
        kind = m.owes[key] and "collect" or "full",
        phase = "units",
        since = math.floor(api.time()),
    }
    m.plan = nil
    loadLoan(b.uid)
    if L.pending == nil and m.turn.kind == "collect" and next(L.loans) == nil then
        m.turn.kind = "full"
    end
    S.log(string.format("Queue: %d waiting, %d done. Now serving %s", math.max(0, waiting - 1), done, m.turn.name))
    saveMain()
end

---------------------------------------------------------------------------------------------------
-- Bot (Sender)
---------------------------------------------------------------------------------------------------

local me = nil
local mainFile = nil
local heldSince, registered, absentSince = {}, {}, {}
local holdFor = 0
local claimTries = {}
local claimQuietAt = nil
local itemsAt = nil
local claimedAt = -math.huge

local function saveMe()
    return Q.writeSender(S.userId(), me)
end

local function loadMe()
    me = Q.readSender(S.userId()) or {}
    if me.run ~= RUN then
        me = { run = RUN, q = math.floor(api.time()), pending = me.pending, last = me.last, res = me.res }
    end
    me.name = S.lp:name()
    me.q = tonumber(me.q) or math.floor(api.time())
    me.state = me.state == "done" and "done" or "loading"
    me.planNo = nil
end

-- Seconds the game still holds back the Index credit of a unit. The rule lives in the game's MineIndexHold
-- module; its table is found by name so a unit is never returned while the account's data marks it as held.
local function heldBack(name)
    for field, tbl in pairs(S.getMineGame()) do
        local low = string.lower(tostring(field))
        if type(tbl) == "table" and low:find("hold", 1, true) and (low:find("index", 1, true) or low:find("found", 1, true)) then
            local v = tbl[name]
            if v ~= nil and v ~= false and v ~= 0 then
                return true
            end
        end
    end
    return false
end

local function isFound(name)
    local found = S.getMineGame().Found
    local v = type(found) == "table" and found[name] or nil
    return v ~= nil and v ~= false and v ~= 0
end

local function updateIndex(loans)
    local now = api.now()
    local out, reg, absent, held = {}, {}, {}, {}
    for k, n in pairs(loans) do
        local name = S.parseUnit(k)
        out[name] = true
        if T.have(k) < (tonumber(n) or 1) then
            absentSince[k] = absentSince[k] or now
            if now - absentSince[k] > 30 then
                table.insert(absent, k)
            end
        else
            absentSince[k] = nil
            held[name] = true
            heldSince[name] = heldSince[name] or now
            local age = now - heldSince[name]
            if (isFound(name) and not heldBack(name) and age >= holdFor) or age > 900 then
                table.insert(reg, k)
                registered[name] = true
            end
        end
    end
    for name in pairs(heldSince) do
        if not held[name] then
            heldSince[name] = nil
        end
    end
    local missing = {}
    for _, name in ipairs(WANTED) do
        if config.OnlyMissing == false or not isFound(name) then
            table.insert(missing, name)
        end
        -- Returned too early: the Index forgot it, so keep the next ones longer
        if registered[name] and not out[name] and not isFound(name) then
            registered[name] = nil
            holdFor = math.min(600, math.max(30, holdFor * 2))
            S.log(string.format("The Index did not keep %s, holding units for %d s from now on", name, holdFor))
        end
    end
    table.sort(reg)
    table.sort(absent)
    me.missing, me.reg, me.absent = missing, reg, absent
    me.indexFor = me.turnId
end

-- Sends one open reward claim. Returns true while some are still open.
local function claimStep()
    local mg = S.getMineGame()
    local have = {}
    for name, u in pairs(DATA.UNITS) do
        if isFound(name) then
            for _, c in ipairs(u.c) do
                have[c] = (have[c] or 0) + 1
            end
        end
    end
    local open, sent = false, 0
    for _, cat in ipairs(DATA.CATEGORIES) do
        local claimed = type(mg.IndexRewards) == "table" and mg.IndexRewards[cat.key] or nil
        for _, tier in ipairs(cat.tiers) do
            local got = type(claimed) == "table" and claimed[tier.key] or nil
            if (have[cat.key] or 0) >= tier.need and got ~= true then
                for i = 1, tier.n do
                    local sig = cat.key .. ":" .. tier.key .. ":" .. i
                    if not (type(got) == "table" and got["R" .. i] == true)
                        and (S.claimRefused[sig] or 0) < 3 and (claimTries[sig] or 0) < 5 then
                        open = true
                        if sent < 5 and not S.claimWait and not S.isCooling("claim:" .. sig) then
                            if sent > 0 then
                                api.wait(S.claimGap)
                            end
                            sent = sent + 1
                            S.setCooldown("claim:" .. sig, 6)
                            claimTries[sig] = (claimTries[sig] or 0) + 1
                            S.sendGameEvent("MineIndexClaim", cat.key, tier.key, i)
                        end
                    end
                end
            end
        end
    end
    -- The game asked to wait: that is not a refusal
    if S.claimWait then
        S.claimWait = false
        for sig, n in pairs(claimTries) do
            if S.isCooling("claim:" .. sig) then
                claimTries[sig] = math.max(0, n - 1)
            end
        end
    end
    return open
end

local function itemOffer()
    local list = type(config.ItemsToSend) == "table" and config.ItemsToSend or {}
    local amount = math.max(0, math.floor(tonumber(config.ItemAmount) or 0))
    if type(me.goal) ~= "table" then
        -- "All" means what the bot has now, so ore income during the trades does not keep it here
        me.goal, me.sent = {}, {}
        for _, name in ipairs(list) do
            local have = T.have(name)
            me.goal[name] = amount > 0 and math.min(have, amount) or have
        end
    end
    if me.goalOld then
        me.goalOld = nil
        for _, name in ipairs(amount == 0 and list or {}) do
            me.goal[name] = (tonumber(me.sent[name]) or 0) + T.have(name)
        end
    end
    local out, slots = {}, 0
    for _, name in ipairs(list) do
        local left = math.min(T.have(name), (tonumber(me.goal[name]) or 0) - (tonumber(me.sent[name]) or 0))
        left = math.min(left, T.SCALAR[name] and T.MAX_SCALAR or T.MAX_COUNT)
        if left > 0 and slots < T.MAX_SLOTS and not T.isRefused(name) and out[name] == nil then
            out[name] = left
            slots = slots + 1
        end
    end
    return out
end

local function offerItems(turnId)
    me.items = itemOffer()
    if next(me.items) == nil and claimStep() then
        -- Units found meanwhile opened one more reward: claim it and send what it gives too
        claimedAt = api.now()
        me.goalOld = true
        return
    end
    if next(me.items) == nil then
        local kept = {}
        for name, n in pairs(me.goal) do
            if T.isRefused(name) and n > (tonumber(me.sent[name]) or 0) then
                table.insert(kept, name)
            end
        end
        table.sort(kept)
        if #kept > 0 then
            S.log("The game does not let these items be traded, they stay here: " .. listText(kept, 8))
            if next(me.sent) == nil and (tonumber(me.itemFails) or 0) < 2 then
                me.itemFails = (tonumber(me.itemFails) or 0) + 1
                me.fail, me.why = turnId, "the game accepted none of its items"
                return
            end
        end
    end
    me.itemsReady = turnId
end

local function itemText(items)
    local out = {}
    for k, n in pairs(items) do
        table.insert(out, S.formatCompact(n) .. " " .. k)
    end
    table.sort(out)
    return table.concat(out, ", ")
end

local function subsetOf(a, b)
    for k, n in pairs(a or {}) do
        if (tonumber((b or {})[k]) or 0) < n then
            return false
        end
    end
    return true
end

-- Units out with this bot. After a trade the bot knows the new list before the main account has written it.
local function myLoans(main)
    local r = me.res
    if type(r) == "table" and r.ok and type(r.loans) == "table" and r.turn == main.turn.id and r.no > (tonumber(main.lastNo) or 0) then
        return r.loans
    end
    return type(main.loans) == "table" and main.loans or {}
end

local function loansAfter(main, p)
    local out = {}
    for k, n in pairs(myLoans(main)) do
        out[k] = n
    end
    for k, n in pairs(p.get) do
        out[k] = (tonumber(out[k]) or 0) + n
    end
    for k, n in pairs(p.give) do
        local left = (tonumber(out[k]) or 0) - n
        out[k] = left > 0 and left or nil
    end
    return out
end

local function botTurn(main)
    local t = main.turn
    if me.turnId ~= t.id then
        me.turnId, me.fail, me.why, me.join, me.claim, me.itemsReady, me.items = t.id, nil, nil, nil, nil, nil, nil
        T.refused = {}
        me.state = "serving"
        claimTries, claimQuietAt, itemsAt = {}, nil, nil
        S.claimRefused = {}
        S.log("My turn: units first, then the Index rewards, then the items")
    end
    local here = S.isHere(main.uid)
    if not here and not S.session then
        me.planNo = nil
        if BOT_MOVES then
            me.join = type(me.join) == "table" and me.join or {}
            if not me.fail then
                local why = follow(main.uid, me.join, saveMe)
                if why == CAPTCHA then
                    me.captchaAt = math.floor(api.time())
                end
                if why then
                    me.fail, me.why = t.id, why
                    S.log("Gave up this turn: " .. why)
                end
            else
                status("Waiting: " .. tostring(me.why))
            end
        else
            status("Waiting for the main account to join")
        end
        return
    end
    me.join = nil
    local loans = myLoans(main)
    updateIndex(loans)
    if (tonumber(main.lastNo) or 0) > (tonumber(me.last) or 0) then
        -- That trade did not happen here, so offer afresh
        me.last = main.lastNo
        me.itemsReady = nil
    end

    local plan = main.plan
    local ahead = main.next
    if type(ahead) == "table" and ahead.after == me.last and type(me.res) == "table" and me.res.no == ahead.after and me.res.ok then
        plan = ahead
    end
    if type(plan) == "table" and plan.turn == t.id and (tonumber(plan.no) or 0) > (tonumber(me.last) or 0) then
        local mine = t.phase == "items" and me.items or loans
        if not subsetOf(plan.get, mine) then
            status("Waiting for the main account")
            return
        end
        if plan.after and not S.session and not subsetOfSet(plan.get, setOf(me.reg)) then
            me.planNo = nil
            status("Waiting for the Index to register the units")
            return
        end
        me.planNo = plan.no
        status(next(plan.give) ~= nil and "Receiving units" or (t.phase == "items" and "Sending items" or "Returning units"))
        if S.session then
            T.drive({ no = plan.no, partner = main.uid, give = plan.get, get = plan.give, drop = t.phase == "items" }, function(pending)
                pending.items = t.phase == "items" or nil
                me.pending = pending
                if saveMe() then
                    return true
                end
                me.pending = nil
                return false
            end)
        end
        return
    end
    if S.session then
        -- The main account may be one step ahead of the file this bot has read
        if api.now() - S.sessionOpenedAt > 20 then
            T.cancel("no trade is planned")
        end
        return
    end

    local stuck = {}
    for k in pairs(loans) do
        if T.isRefused(k) then
            table.insert(stuck, k)
        end
    end
    if #stuck > 0 and not S.isCooling("unstick") then
        S.setCooldown("unstick", 60)
        S.log("The game does not let these units go back yet: " .. listText(stuck, 6))
        for _, k in ipairs(stuck) do
            T.refused[k] = nil
        end
    end
    me.stuck = stuck

    if t.phase == "units" then
        status(string.format("Index: %d units missing", #(me.missing or {})))
    elseif t.phase == "claim" then
        status("Claiming Index rewards")
        if me.claim ~= t.id then
            if claimStep() then
                claimQuietAt = nil
            else
                claimQuietAt = claimQuietAt or api.now()
                if api.now() - claimQuietAt >= 2 then
                    me.claim = t.id
                    -- Everything is claimed: the items go in the same message
                    offerItems(t.id)
                    S.log(string.format("Claimed %d Index rewards", S.indexClaimed))
                end
            end
        end
    elseif t.phase == "items" then
        status("Sending items")
        itemsAt = itemsAt or api.now()
        if me.itemsReady ~= t.id and api.now() - claimedAt >= 2 and (me.claim == t.id or api.now() - itemsAt >= 3) then
            offerItems(t.id)
        end
    elseif t.phase == "close" then
        status("Finishing")
        if t.kind ~= "collect" then
            me.state = "done"
            me.goal, me.sent = nil, nil
        end
    end
end

local function afterDone(main)
    status("Done")
    if not (main and main.turn and main.turn.uid == S.userId()) and not T.busy() then
        if config.FinishWhenDone == true then
            S.finished = true
            saveMe()
            pcall(api.finish, "Index complete")
            return
        end
        -- Make room in the main account's server for the next bot
        if BOT_MOVES and main and S.isHere(main.uid) and api.recall("qbx_index_left") ~= tostring(RUN) then
            api.remember("qbx_index_left", tostring(RUN))
            S.log("Leaving the main account's server")
            pcall(api.teleport_public, api.place_id())
        end
    end
end

function F.botStep()
    if not me then
        loadMe()
    end
    local serving = mainFile and mainFile.turn and mainFile.turn.uid == S.userId()
    -- A trade request says that the main account has just written something
    if not S.isCooling("read_main") or (mainFile and T.asked(mainFile.uid) and not S.isCooling("read_asked")) then
        S.setCooldown("read_asked", 0.3)
        S.setCooldown("read_main", serving and 0.45 or 2)
        mainFile = Q.readMain() or mainFile
        serving = mainFile and mainFile.turn and mainFile.turn.uid == S.userId()
    end
    local main = mainFile
    T.answer(serving and me.planNo ~= nil and not me.pending and main.uid or nil, main and main.uid or nil)

    if me.pending then
        local says = nil
        if main and main.lastNo == me.pending.no then
            says = main.lastOk
        end
        local ok = T.settle(me.pending, says)
        if ok == nil then
            status("Finishing the trade")
            return saveMe()
        end
        if ok and me.pending.items and type(me.sent) == "table" then
            for k, n in pairs(me.pending.give) do
                me.sent[k] = (tonumber(me.sent[k]) or 0) + n
                F.itemsMoved = F.itemsMoved + n
            end
            S.log("Sent to the main account: " .. itemText(me.pending.give))
        elseif ok then
            F.lent, F.returned = F.lent + S.sum(me.pending.get), F.returned + S.sum(me.pending.give)
        end
        me.res = { no = me.pending.no, ok = ok }
        if ok and serving and not me.pending.items then
            me.res.loans, me.res.turn = loansAfter(main, me.pending), main.turn.id
        end
        me.last = math.max(tonumber(me.last) or 0, me.pending.no)
        me.pending, me.planNo, me.itemsReady = nil, nil, nil
        return saveMe()
    end

    if not Q.isAlive(main) then
        status(main and "Waiting: the main account is offline" or "Waiting for the main account")
        if S.session then
            T.cancel("the main account is not answering")
        end
        return saveMe()
    end
    if serving then
        botTurn(main)
        return saveMe()
    end
    if S.session then
        T.cancel("not my turn")
    end
    me.planNo = nil
    if me.state == "done" then
        saveMe()
        return afterDone(main)
    end
    local open, why = tradeOpen()
    if BOT_MOVES and api.time() - (tonumber(me.captchaAt) or 0) < 3600 and not (main.uid and S.isHere(main.uid)) then
        me.state = "locked"
        status(CAPTCHA)
        return saveMe()
    end
    if not open then
        me.state = openSince ~= nil and api.now() - openSince <= 60 and "loading" or "locked"
        status(why)
    else
        me.state = "waiting"
        status(string.format("Waiting for my turn (%d in the queue)", tonumber(main.waiting) or 1))
    end
    return saveMe()
end

---------------------------------------------------------------------------------------------------

F.role = string.lower(S.lp:name()) == string.lower((S.trim(tostring(config.MainUsername or "")):gsub("^@", ""))) and "Main" or "Bot"

function F.step()
    if F.role == "Main" then
        return F.mainStep()
    end
    return F.botStep()
end

-- Seconds until the next step: quick while a bot is being served, slow while waiting
function F.pace()
    if S.session or S.attr("MineTradeSettling") == true then
        return 0.2
    end
    if m and m.turn or mainFile and mainFile.turn and mainFile.turn.uid == S.userId() then
        return 0.3
    end
    return 0.8
end

function F.numbers()
    local out = 0
    if F.role == "Main" then
        out = L and S.sum(L.loans) or 0
    elseif mainFile and mainFile.turn and mainFile.turn.uid == S.userId() then
        out = S.sum(mainFile.loans)
    end
    local partner = "-"
    if F.role == "Main" and m and m.turn then
        partner = m.turn.name
    elseif F.role == "Bot" and mainFile then
        partner = tostring(mainFile.name)
    end
    return { partner = partner, out = out, lent = F.lent, returned = F.returned, items = F.itemsMoved,
        missing = me and #(me.missing or {}) or 0, waiting = m and m.waiting or 0, done = m and m.done or 0 }
end

return F
