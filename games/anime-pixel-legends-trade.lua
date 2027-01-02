--[[
    QUANTUMBLOXHUB - Anime Pixel Legends: Checker & Trade (v1.7.0)
    Windows & Mobile Executor

    Checker   Counts Secret and Divine fighters in the Bag, gear (scythes first) and pets.
    Send      Sends the amounts you choose to one player.
    Receive   Accepts and readies trades from the players you choose. Never gives items.
    Exchange  Sells the amounts you choose for Gems, priced from the live market.
    Snipe     Buys what you choose at the lowest price the market gives: passes, items, fighters, gear, pets, skins.
    Summon    Standard x50, Limited x10 or both in turn, and never below the Gems you keep.
    Elem Rush Fights the chosen Elemental Rush bosses with the best line-up, until it is turned off.
    Orders    Only with the QuantumBlox Delivery app on the same PC: delivers its orders one by one.

    How a trade is kept from being sent twice:
      - One trade at a time. The partner is checked by UserId, never by display name.
      - Ready is pressed only while the server's own view of the offer equals the batch.
      - The batch is written to disk before Ready. The amount left goes down only when the trade is
        confirmed (server "done" event, or trade counter plus inventory), in the same save.
      - After a lost connection or a re-run the saved batch is compared with the inventory first.
        If the result is not certain, sending stops and asks. It never guesses and never retries.
      - Orders: the PC app must allow every batch before Ready, and each result is saved together
        with the batch and reported until the app has it. Amounts per order are also counted here.

    How the Exchange, Snipe and Summon pages stay safe:
      - They never work while a trade is open or unconfirmed, and a trade waits until they are done,
        because a trade is confirmed by comparing the inventory.
      - Every offer is written to disk before it is placed. Without an answer from the server the
        offer list decides, and selling stops when that is not certain either.
      - Snipe counts a purchase only by the server's own fill counter of the offer. Turning it off
        takes every waiting buy offer back.
      - Snipe and Summon always leave at least 1M Gems (Logic.KEEP).

    How the Elemental Rush line-up stays safe:
      - Its gear, pet and Bag copies are written to disk before anything else (cfg.rushKeep).
        readInventory leaves them out, so Exchange, Send and Orders can only use spare copies.
      - Gear and the pet also get the game's own lock. Only locks set here are taken off again.
      - Bag fighters are used only as shown in the start question, never more on a later plan.
      - Gear past +5 uses up other copies. That is off at first, and only spare plain copies are taken.
      - Smart Improve shows all Gems and copies first and starts only after a yes. It never spends more
        than what was shown.
      - The own team is never changed: the line-up sits in a team slot that is not in use.

    Thread rule: requiring game modules lowers the thread identity, so the GUI is only touched
    from RenderStepped and from clicks. Everything else stores plain Lua values.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local MODULE_VERSION = "v1.7.0"
local TARGET_PLACE_ID = 127888232241302
local TARGET_GAME_ID = 10774764208
local MAX_THINGS = 8 -- server limit: "Up to 8 things per trade"

local M = {}

-- =============================================================================
-- Decisions about prices and summons: plain numbers in, plain values out
-- =============================================================================
local Logic = {}
M.logic = Logic
Logic.LIMITED, Logic.STANDARD = 10, 50

local function amount(value)
    return type(value) == "number" and value == value and value >= 1 and value < math.huge and math.floor(value) or nil
end
-- book: Ask = cheapest seller, Bid = highest buyer, Recent = last sales, Guide = the game's own guide,
-- all for the same grade and level or better. know = what earlier sales taught (see Logic.learn).
-- fee = the listing fee of one copy, more = more copies wait for a slot. Returns price and "instant" or
-- "listed", or nil and the reason not to sell now.
function Logic.price(book, speed, know, fee, more)
    local ask, bid = amount(book.Ask), amount(book.Bid)
    local usual = amount(book.Recent) or amount(book.Guide)
    if not usual then
        return nil, "No recent sales to compare with"
    end
    if speed == "instant" then
        if not bid then return nil, "No buyer is waiting" end
        if bid < usual * 0.7 then return nil, "The best buyer pays far below recent sales" end
        return bid, "instant"
    end
    -- Asking more than the cheapest seller is a bet that costs the fee again when it is lost
    local quick = know ~= nil and know.quick == true and not (fee and fee > usual * 0.01)
    local price = math.floor(usual * (1 + (know and know.over or Logic.START)))
    if ask then
        -- First in line costs only a few Gems. An item that sells within minutes does not have to
        -- follow one seller below the usual price: that copy is gone soon
        local under = ask - math.max(1, math.floor(ask * 0.0005))
        if under < usual * 0.7 and (bid or 0) < usual * 0.7 then
            return nil, "The market is far below recent sales"
        end
        if under < price then
            local own = math.floor(usual * (1 + math.max(0, know and know.over or 0) * 0.25))
            price = quick and math.min(price, math.max(under, own)) or under
        end
    end
    price = math.max(1, price, bid or 1)
    if price < usual * 0.7 then
        return nil, "The market is far below recent sales"
    end
    -- A copy that does not sell pays its fee again. So with a large fee a buyer may be a little further away
    local near = quick and 0.99 or 0.97
    if fee and fee > price * 0.01 then
        near = near - math.min(0.04, fee / price)
    elseif more and know and not quick then
        -- Small fee, but this item is known to sell slowly and others wait: a slot is worth more than the last 3%
        near = near - 0.03
    end
    if bid and bid >= price * near then
        return bid, "instant"
    end
    return price, "listed"
end
-- What one sale or one wait teaches. over = how far above the usual price the next copy starts,
-- quick = copies sell within minutes. waited = seconds on the market, sold = false when nobody bought
Logic.START, Logic.LEAST, Logic.MOST = 0.05, -0.05, 0.15
Logic.PATIENCE = 600
function Logic.learn(know, waited, sold)
    local over, step = know and know.over or Logic.START, 0
    if not sold then
        step = -0.02
    elseif waited <= 45 then
        step = 0.02
    elseif waited <= 240 then
        step = 0.01
    elseif waited > 900 then
        step = -0.01
    end
    return { over = math.clamp(math.floor((over + step) * 1000 + 0.5) / 1000, Logic.LEAST, Logic.MOST), quick = sold and waited <= 300 }
end
-- One collected sale: what the buyers paid and what the game kept of it. gems = what arrived.
-- A copy can go for a little more than asked, then the price is worked out from the Gems
function Logic.split(price, count, gems, taxBps)
    local rate = (tonumber(taxBps) or 1000) / 10000
    local gross = price * count
    if math.abs(gross - gross * rate - gems) > count + 1 then gross = math.floor(gems / (1 - rate) + 0.5) end
    gross = math.max(gross, gems)
    return gross, gross - gems
end
-- Gems left after the sale tax and the listing fee
function Logic.net(price, count, taxBps, fee)
    if type(fee) ~= "table" or type(fee.Amount) ~= "number" or type(taxBps) ~= "number" then return nil end
    local total = price * count
    return total - math.floor(total * taxBps / 10000) - fee.Amount * (fee.PerUnit and count or 1)
end
-- Copies worth many times the normal price: S and X gear, A and S pets, every shiny pet
function Logic.top(kind, grade, shiny)
    if kind == "egg" then return false end
    return shiny == true or (tonumber(grade) or 0) >= (kind == "gear" and 4 or 3)
end
-- fee = the listing fee of one copy. It is paid again at every move. So a small fee moves after about ten
-- minutes, and a fee that is a larger part of the price, as for fighters, a little later and less often
function Logic.patience(price, fee)
    return math.clamp(Logic.PATIENCE * fee / (price * 0.01), Logic.PATIENCE, 900)
end
-- A move must bring the price down by clearly more than it costs, else the fee is wasted. With a large fee
-- at least by the fee itself: a copy that never sells costs more, because it blocks a slot for days
function Logic.drop(price, fee)
    return math.max(price * 0.01, math.min(fee * 3, math.max(price * 0.03, fee)))
end
-- What an unsold copy teaches: one step down from the price that did not sell
function Logic.lower(know, price, usual, fee)
    local over = know and know.over or Logic.START
    if not usual then return Logic.learn({ over = over }, 0, false) end
    local step = math.max(0.02, Logic.drop(price, fee) / usual + 0.001)
    return { over = math.max(Logic.LEAST, math.floor((math.min(over, price / usual - 1) - step) * 1000) / 1000), quick = false }
end
-- With nobody cheaper there is no hurry, unless more copies wait for this slot
function Logic.relist(offer, price, now, fee, ask, more)
    local wait = Logic.patience(offer.price, fee) * (not more and (not ask or ask >= offer.price) and 3 or 1)
    return offer.moves < 8 and fee * (offer.moves + 1) <= offer.price * 0.08 and fee <= offer.price * 0.05 and now - offer.at >= wait
        and price <= offer.price - Logic.drop(offer.price, fee)
end
-- costs: { standard =, limited = }, limited is nil when no banner is live. turn counts the summons
function Logic.summon(mode, gems, keep, costs, turn)
    local pick = mode
    if mode == "mix" then
        pick = costs.limited and turn % 2 == 0 and "limited" or "standard"
    end
    local cost = amount(costs[pick])
    return cost and type(gems) == "number" and gems - cost >= keep and pick or nil
end
-- Small items with many sellers, where buyers and sellers ask nearly the same: that price is real.
-- The guide price of the game can be days old there
function Logic.deep(book)
    local ask, bid = amount(book.Ask), amount(book.Bid)
    return book.bulk == true and ask ~= nil and bid ~= nil and ask <= bid * 1.05 and (amount(book.ForSale) or 0) >= 100
end
-- What an item usually costs. The lower of two sources, so a few fake sales cannot raise it
function Logic.usual(book)
    local recent, guide = amount(book.Recent), amount(book.Guide)
    if recent and Logic.deep(book) then return math.min(math.floor(recent * 1.1), amount(book.Ask)) end
    return recent and guide and math.min(recent, guide) or recent or guide
end
-- Smart Snipe. A buy offer goes on the Exchange at once. It starts low and gives more only while nobody
-- sells: 1% of the usual price every three minutes until it is first in line, and never more than a little over usual. A seller this far under usual is taken at once
Logic.DEAL, Logic.LOW, Logic.HIGH = 0.93, 0.95, 1.02
Logic.KEEP = 1000000 -- Gems that buying and summoning always leave
function Logic.ceiling(waited)
    return math.min(Logic.HIGH, Logic.LOW + math.floor(math.max(0, waited or 0) / 180) * 0.01)
end
-- The most that is paid right now
function Logic.limit(book, waited)
    local usual = Logic.usual(book)
    return usual and math.max(1, math.floor(usual * Logic.ceiling(waited)))
end
-- Just above the best buyer, as far as the limit of this moment allows. With weak buyers a fair part of
-- the usual price, or nobody would ever sell
local function offerPrice(bid, usual, waited)
    local first = bid and bid + math.max(1, math.floor(bid * 0.001)) or 1
    return math.max(1, math.floor(math.min(usual * Logic.ceiling(waited), math.max(first, usual * (Logic.ceiling(waited) - 0.05)))))
end
-- Price to offer and "take" (the cheapest seller, now) or "bid" (wait for a seller), or nil and the reason.
-- Placing and taking back a buy offer is free, so waiting in line costs nothing
function Logic.snipe(book, waited)
    local ask, usual = amount(book.Ask), Logic.usual(book)
    if not usual then return nil, "No recent sales yet. Waiting for a price to compare with" end
    local price = offerPrice(amount(book.Bid), usual, waited)
    -- A seller is taken when the price is far under usual, or when waiting would cost the same or more
    if ask and (ask <= usual * Logic.DEAL or price >= ask or Logic.deep(book) and ask <= usual * Logic.HIGH) then return ask, "take" end
    return price, "bid"
end
-- True when a waiting buy offer { price, how, at } must be taken back and placed again
function Logic.rebid(offer, book, waited, now)
    local age = now - offer.at
    if offer.how == "take" then return age >= 30 end
    local ask, bid, usual, limit = amount(book.Ask), amount(book.Bid), Logic.usual(book), Logic.limit(book, waited)
    if not limit then return false end
    if offer.price > math.min(limit * 1.01, usual * Logic.HIGH) then return true end
    if ask and ask > offer.price and ask <= usual * Logic.DEAL then return true end
    if bid and bid <= offer.price then bid = nil end -- that is this offer itself
    local price = offerPrice(bid, usual, waited)
    return age >= 45 and (bid ~= nil and price > bid or price >= offer.price * 1.008)
end
-- "250k", "1.5M" and "100,000" as a number
function Logic.number(text)
    local digits, unit = tostring(text):lower():gsub("[,%s]", ""):match("^(%d+%.?%d*)([kmb]?)$")
    local value = tonumber(digits)
    value = value and value * (({ k = 1e3, m = 1e6, b = 1e9 })[unit] or 1)
    return value and value <= 1e12 and math.floor(value + 0.5) or nil
end
function Logic.short(value)
    value = tonumber(value) or 0
    for _, step in ipairs({ { 1e9, "B" }, { 1e6, "M" }, { 1e3, "K" } }) do
        if value >= step[1] * 0.9995 or value >= step[1] then
            return (string.format("%.2f", value / step[1]):gsub("%.?0+$", "")) .. step[2]
        end
    end
    return tostring(math.floor(value))
end

-- What the owner must look at: rows for the Orders page, and a short line for the small bar.
-- reply is the PC app's answer, on tells whether Auto Delivery runs here. Older apps send no held list.
function Logic.attention(reply, on)
    local rows = {}
    if type(reply) ~= "table" or not reply.sender then return rows, nil end
    local waiting = tonumber(reply.waiting) or 0
    if waiting > 0 and not on and reply.mode == "on" then
        table.insert(rows, {
            key = "off", title = waiting == 1 and "1 order is waiting" or waiting .. " orders are waiting",
            text = "Auto Delivery is off here. Turn it on to send them.",
        })
    end
    local held = type(reply.held) == "table" and reply.held or {}
    for _, order in ipairs(held) do
        local name = tostring(order.username or "")
        table.insert(rows, {
            key = tostring(order.id) .. tostring(order.reason), text = tostring(order.reason),
            title = (name ~= "" and "@" .. name or "No username") .. "  ·  " .. tostring(order.title or ""),
        })
    end
    local count = math.max(tonumber(reply.heldCount) or 0, #held)
    if count > #held then
        table.insert(rows, { key = "more", title = count - #held .. " more orders on hold", text = "See all of them in the QuantumBlox Delivery page." })
    end
    local short = count > 0 and (count == 1 and "1 order needs you" or count .. " orders need you") or rows[1] and rows[1].title .. ", delivery is off" or nil
    return rows, short
end

-- =============================================================================
-- Elemental Rush: how strong a fighter and a team are. Plain numbers in, plain numbers out
-- =============================================================================
Logic.FRONT = { tank = 1, fighter = 2, ranged = 3, support = 4, healer = 5 }

-- stats: Meta.FighterStats, kit: Equip.UnitPv. Returns { hit, life, ... }
function Logic.fighter(stats, kit, class)
    kit = kit or {}
    local hit = stats.atk * (1 + stats.crit * (stats.critMult - 1)) / math.max(0.2, stats.interval)
    -- Specials: their damage, and how fast the energy for them comes back
    hit = hit * (1 + ((stats.sp or 1) - 1) * 0.4 + ((stats.gain or 25) / 25 - 1) * 0.3)
    local more = (kit.vsBoss or 0) + (kit.ramp and (kit.ramp.max or 0) * 0.7 or 0) + (kit.lowHp and (kit.lowHp.atk or 0) * 0.3 or 0)
    for _, entry in ipairs(kit.vsStatuses or { kit.vsStatus }) do more = more + (entry.bonus or 0) * 0.5 end
    hit = hit * (1 + more) * (class == "healer" and 0.5 or 1) -- healers spend their turns on healing
    -- The abilities of the gear: all of them strike at once after 25 seconds, often for half of the boss
    local burst, rescue = 0, 0
    for _, ability in ipairs(kit.abilities or {}) do
        -- Once per fight nobody of the team can fall for some seconds
        for _, effect in ipairs(ability.once and ability.once.team or {}) do
            if effect[1] == "undying" then rescue = math.max(rescue, tonumber(effect[3]) or 3) end
        end
        local times = type(ability.hit) == "table" and tonumber(ability.hit[1]) or 0
        burst = burst + stats.atk * (1 + stats.crit * (stats.critMult - 1)) * (stats.sp or 1) * (1 + more) * times * 3
    end
    -- Measured in real fights: damage reduction and dodge help a little less than the numbers say
    local life = stats.hp / math.max(0.1, (1 - (stats.dr or 0)) * (1 - (stats.dodge or 0) * 0.8)) ^ 0.8
    life = life * (1 + (stats.ls or 0) * 3)
    if kit.undying then life = life * (1 + (kit.undying.heal or 0.3) * 0.8) end
    local start, after = kit.start or {}, kit.onSp or {}
    life = life * (1 + (tonumber(start.shield) or 0))
    return {
        hit = hit, life = life, burst = burst, rescue = rescue, class = class, aura = kit.aura and (kit.aura.atk or 0) or 0, taunt = kit.taunt == true,
        shield = (tonumber(start.teamShield) or 0) * 0.8 + (tonumber(after.teamShield) or 0) * 2, -- a special comes back several times
        revive = kit.revive ~= nil, cleanse = kit.cleanse == true or after.cleanse == true,
    }
end

-- What each effect on the boss is worth: the part of its damage that is stopped, and the extra damage it takes.
-- true = the strength of the effect itself
Logic.EFFECTS = {
    stun = { 1, 0, cc = true }, freeze = { 1, 0, cc = true }, timestop = { 1, true, cc = true },
    slow = { true, 0 }, weaken = { true, 0 }, blind = { true, 0 }, seal = { 0.35, 0 }, despair = { 0.5, 0 },
    flat = { true, true }, armorbreak = { 0, true }, moonless = { 0, true },
}
-- Effects that a fighter puts on a boss: { [effect] = { share of the time, strength } }.
-- form: its attack and special, defs: Status.Defs, immune: what does nothing to this boss
function Logic.control(stats, kit, form, defs, immune)
    local effects = {}
    local pace = math.max(0.2, stats.interval or 1.5)
    local cycle = 100 / math.max(5, stats.gain or 25) * pace + 2
    local function add(name, share, strength, lasts)
        local def, worth = defs[name], Logic.EFFECTS[name]
        if not def or not worth or immune and immune[name] then return end
        -- Bosses shake off a stop after half the time and cannot be stopped again for a moment
        if worth.cc then
            local stop = lasts * 0.5
            share = math.min(share * 0.5, stop / (stop + 2.5))
        end
        local entry = effects[name] or { 0, 0 }
        effects[name] = { 1 - (1 - entry[1]) * (1 - math.clamp(share, 0, 0.95)), math.max(entry[2], tonumber(strength) or def.v or 0) }
    end
    local function hit(st, chance)
        if type(st) == "table" and st.k then
            local lasts = tonumber(st.dur) or defs[st.k] and defs[st.k].dur or 0
            add(st.k, (st.chance or chance or 1) * lasts / pace, st.v, lasts)
        end
    end
    form, kit = form or {}, kit or {}
    hit(form.attack and form.attack.st)
    for _, proc in ipairs(kit.procs or {}) do
        hit({ k = proc.st, chance = proc.chance, dur = proc.dur, v = proc.v })
    end
    for _, part in ipairs(form.special and form.special.steps or {}) do
        if type(part.st) == "string" then
            local lasts = tonumber(part.sd) or defs[part.st] and defs[part.st].dur or 0
            add(part.st, lasts / cycle, part.sv, lasts)
        end
    end
    for _, part in ipairs(form.special and form.special.steps or {}) do
        if tonumber(part.freeze) then add("freeze", part.freeze / cycle, nil, part.freeze) end
    end
    for _, ability in ipairs(kit.abilities or {}) do
        local st = type(ability.hit) == "table" and ability.hit.st
        if type(st) == "table" then add(st[1], (tonumber(st[3]) or 2) / math.max(5, ability.cd or 25), st[2], tonumber(st[3]) or 2) end
    end
    for _, foe in ipairs(kit.start and kit.start.foes or {}) do
        local lasts = tonumber(foe[3]) or 5
        add(foe[1], lasts / 40, foe[2], lasts)
    end
    return effects
end
-- All effects of a team together: how much longer it lives, and how much more it deals
function Logic.press(list)
    local all, calm, open = {}, 1, 1
    for _, unit in ipairs(list) do
        for name, entry in pairs(unit.control or {}) do
            local old = all[name] or { 0, 0 }
            all[name] = { 1 - (1 - old[1]) * (1 - entry[1]), math.max(old[2], entry[2]) }
        end
    end
    for name, entry in pairs(all) do
        local worth = Logic.EFFECTS[name]
        calm = calm * (1 - entry[1] * math.min(1, worth[1] == true and entry[2] or worth[1]))
        open = open * (1 + entry[1] * (worth[2] == true and entry[2] or worth[2]))
    end
    return 1 / math.max(0.3, calm), open
end

-- How much longer the fighters of a team live together, and how much more they deal.
-- Healers, shields and a tank in front keep everybody alive longer
function Logic.bond(list)
    local aura, healers, extra, taunt, revive, cleanse = 0, 0, 1, false, false, false
    for _, unit in ipairs(list) do
        aura, extra = aura + unit.aura, extra + unit.shield
        if unit.class == "healer" then healers = healers + 1 end
        taunt, revive, cleanse = taunt or unit.taunt, revive or unit.revive, cleanse or unit.cleanse
    end
    extra = extra + (healers > 0 and 0.15 or 0) + (healers > 1 and 0.04 or 0) + (taunt and 0.06 or 0) + (revive and 0.06 or 0) + (cleanse and 0.04 or 0)
    local longer, more = Logic.press(list)
    -- In real fights this adds up to less than the numbers say
    return (longer * extra) ^ 0.75, more * (1 + aura * 0.5)
end
-- The fighter that stands in front takes the single hits too
function Logic.front(list)
    local first = nil
    for _, unit in ipairs(list) do
        local rank, best = Logic.FRONT[unit.class] or 3, first and Logic.FRONT[first.class] or 3
        if not first or rank < best or rank == best and unit.life > first.life then first = unit end
    end
    return first
end
-- What a team does to a boss { hp, guard, skill, drain }: part of its HP, and how much of its gear strike comes through.
-- Everybody is hit by the big attacks, so each fighter has to reach the strike itself: a tank cannot do it for the others.
-- skill and drain are learned from the fights, the values here are where they start. The right element hits for 1.5
Logic.DRAIN, Logic.STRIKE, Logic.LEAD = 2400, 25, 1.8
function Logic.forecast(list, foe)
    local longer, more = Logic.bond(list)
    local front, done, strike, came = Logic.front(list), 0, 0, 0
    local stands, rescue = {}, 0
    for index, unit in ipairs(list) do
        stands[index] = math.min(100, unit.life * longer / (foe.drain or Logic.DRAIN) / (foe.frail and foe.frail[unit.key] or unit == front and Logic.LEAD or 1))
        -- The rescue comes together with the strike, so the fighter that brings it has to stand until then
        if (unit.rescue or 0) > 0 then rescue = math.max(rescue, unit.rescue / (1 + math.exp((Logic.STRIKE + 1 - stands[index]) / 2))) end
    end
    for index, unit in ipairs(list) do
        local lasts = stands[index]
        local burst = (unit.burst or 0) * more
        local reach = 1 / (1 + math.exp((Logic.STRIKE + 2 - lasts) / 2.5))
        lasts = lasts + rescue * reach
        done = done + unit.hit * more * 1.5 * (1 - (foe.guard or 0)) * (foe.skill or 1) * math.min(lasts, 70)
            + burst * (reach + 1 / (1 + math.exp((Logic.STRIKE * 2 + 2 - lasts) / 2.5)))
        strike, came = strike + burst, came + burst * reach
    end
    return done / math.max(1, foe.hp), strike > 0 and came / strike or 0
end
function Logic.team(list, foe)
    return (Logic.forecast(list, foe))
end

-- What a fight teaches. rows: { key, hit, life, burst, dealt, time, fell, front } of each fighter, hit without what was learned before
-- learn: { fighter = { [key] = real / expected damage }, hit = { [boss] }, drain = { [boss] = damage per second on each fighter } }
function Logic.study(learn, boss, rows, guard, time)
    local function blend(old, new, low, high)
        new = math.clamp(new, low, high)
        return old and old * 0.6 + new * 0.4 or new
    end
    local dealt, expected, drain, fallen = 0, 0, 0, 0
    learn.frail = learn.frail or {}
    for _, row in ipairs(rows) do
        local plain = row.hit * 1.5 * (1 - (guard or 0)) * row.time
        local own = math.max(0, row.dealt - (row.burst or 0) * math.floor(row.time / Logic.STRIKE))
        dealt, expected = dealt + own, expected + plain
        if plain > 0 and row.time >= 8 and row.time < Logic.STRIKE then
            learn.fighter[row.key] = blend(learn.fighter[row.key], own / plain, 0.3, 4)
        end
        if row.fell then
            drain, fallen = drain + row.life / math.max(4, row.time) / (learn.frail[row.key] or row.front and Logic.LEAD or 1), fallen + 1
        end
    end
    -- Who draws more or less of the damage than the others: healers stand longer, fighters that get reflected fall sooner
    for _, row in ipairs(rows) do
        if row.fell and fallen >= 3 then
            local share = row.life / math.max(4, row.time) / (drain / fallen)
            learn.frail[row.key] = blend(learn.frail[row.key], share, 0.5, 2.5)
        end
    end
    if expected <= 0 or time < 8 then return end
    learn.hit[boss] = blend(learn.hit[boss], dealt / expected, 0.3, 4)
    if fallen > 0 then learn.drain[boss] = blend(learn.drain[boss], drain / fallen, 600, 9000) end
end
-- How much more or less than the others a fighter really deals against its boss
function Logic.skill(learn, boss, key)
    local own, all = learn.fighter[key], learn.hit[boss]
    return own and all and math.clamp(own / all, 0.4, 2.5) or 1
end

-- Value of one fighter alone: damage until its gear strikes, the strike, and endurance
function Logic.solo(unit)
    return (unit.hit * 20 + (unit.burst or 0)) * unit.life
end

-- Who comes first for a place, for gear and for upgrades: Divine (2), Secret (1), then strength
function Logic.ahead(a, b)
    local left, right = a.tier or 0, b.tier or 0
    if left ~= right then return left > right end
    left, right = Logic.solo(a), Logic.solo(b)
    if left ~= right then return left > right end
    return a.key < b.key
end
-- Best four of a list of units { key, hit, life, tier, ... }, the front fighters first.
-- Divine and Secret fighters always have a place. The others are chosen to fit around them
-- teamed: gives the same fighters back with the bonuses they give each other (auras, Team-Ups)
-- judge: what the fights say about a team, a factor for its value
function Logic.best(units, size, foe, teamed, judge)
    table.sort(units, function(a, b)
        local left, right = Logic.solo(a) * (a.class == "tank" and 1e-2 or 1), Logic.solo(b) * (b.class == "tank" and 1e-2 or 1)
        if left ~= right then return left > right end
        return a.key < b.key
    end)
    -- The strongest by damage and endurance, and the best of every helping class
    local pool, seen, class = {}, {}, {}
    local order = table.clone(units)
    table.sort(order, function(a, b)
        local left, right = Logic.solo(a), Logic.solo(b)
        if left ~= right then return left > right end
        return a.key < b.key
    end)
    for index, unit in ipairs(order) do
        class[unit.class] = (class[unit.class] or 0) + 1
        if index <= 9 or class[unit.class] <= 2 or unit.helps or unit.paired then
            if not seen[unit.key] then
                seen[unit.key] = true
                table.insert(pool, unit)
            end
        end
    end
    local best, score, pick = {}, -1, {}
    local stars = {}
    for _, unit in ipairs(units) do if (unit.tier or 0) > 0 then table.insert(stars, unit) end end
    table.sort(stars, Logic.ahead)
    for index, unit in ipairs(stars) do
        if index > size then break end
        pick[index] = unit
        seen[unit.key] = "star"
    end
    local first = #pick
    for index = #pool, 1, -1 do if seen[pool[index].key] == "star" then table.remove(pool, index) end end
    local function walk(from, count)
        if count == math.min(size, first + #pool) then
            local value = Logic.team(teamed and teamed(pick) or pick, foe) * (judge and judge(pick) or 1)
            if value > score then best, score = table.clone(pick), value end
            return
        end
        for index = from, #pool do
            pick[count + 1] = pool[index]
            walk(index + 1, count + 1)
            pick[count + 1] = nil
        end
    end
    walk(1, first)
    table.sort(best, function(a, b)
        local left, right = Logic.FRONT[a.class] or 3, Logic.FRONT[b.class] or 3
        if left ~= right then return left < right end
        return a.life > b.life
    end)
    return best, score
end

-- Experience with whole teams. known: { ["a,b,c,d"] = { n = fights, won = wins, left = average boss HP left } }
function Logic.teamKey(keys)
    local list = table.clone(keys)
    table.sort(list)
    return table.concat(list, ",")
end
-- gear: { [fighter] = { piece type, piece type } } worn in that fight. The gear of the best result is kept
function Logic.record(known, keys, won, left, gear)
    local id = Logic.teamKey(keys)
    local old = known[id] or { n = 0, won = 0, left = 1 }
    old.left = old.n == 0 and left or old.left * 0.6 + left * 0.4
    -- The losses before the first win were the search for the right gear, they say nothing about the team now
    if won and old.won == 0 then old.n, old.left = 0, 0 end
    old.n, old.won = old.n + 1, old.won + (won and 1 or 0)
    if gear and left <= (old.best or 1) then old.best, old.gear = left, gear end
    known[id] = old
    return old
end
-- Losing is free, so one win in five fights is still a team worth keeping
function Logic.proven(entry) return entry ~= nil and entry.won > 0 and entry.won / entry.n >= 0.2 end
-- How a team divides its gear next: the gear of its best fight, or nil and how hard the boss is taken to hit.
-- The first fight follows the calculation, the next ones try more attack and more endurance
function Logic.outfit(entry)
    if not entry then return nil, 1 end
    if (entry.won > 0 or entry.n == 0) and entry.gear then return entry.gear, 1 end
    if entry.gear and (entry.best or 1) < 0.3 then return entry.gear, 1 end -- that close, only luck is missing
    local turn = entry.n % 4
    if turn == 3 and entry.gear then return entry.gear, 1 end
    return nil, turn == 1 and 0.65 or turn == 2 and 1.5 or 1
end
-- How many different teams have lost, up to the point where looking further is worth little
Logic.SEARCH = 14
function Logic.searched(known)
    local count = 0
    for _, entry in pairs(known) do if not Logic.proven(entry) then count = count + 1 end end
    return count
end
-- Turns the calculated value of a team into the order in which teams are tried: a team that wins comes
-- first, then new teams, far from those that failed badly. After the search the best of all is used
function Logic.trust(known, keys, count)
    local own = known[Logic.teamKey(keys)]
    if Logic.proven(own) then return 1e6 * (1 + own.won / own.n) end
    if count >= Logic.SEARCH then return own and 1e3 * math.max(0.01, 1 - own.left) ^ 6 or 1e-3 end
    -- Luck moves a result a lot: a team that came close gets a few more tries, a weak one makes room
    if own and (own.best or 1) < 0.1 and own.left < 0.3 and own.n < 60 then return 3 - own.left end -- a win is only a matter of time
    if own then return own.left < 0.4 and own.n < 12 and 1.5 - own.left or (1 - own.left) * 0.5 ^ own.n end
    local trust = 1
    for id, entry in pairs(known) do
        local shared = 0
        for _, key in ipairs(keys) do if string.find("," .. id .. ",", "," .. key .. ",", 1, true) then shared = shared + 1 end end
        if shared >= #keys - 1 then trust = trust * (0.6 + 0.8 * (1 - entry.left)) end
    end
    return trust
end

-- The scroll to use for the experience that is still missing, without wasting a big one: id, count
function Logic.scroll(need, have)
    local function held(id) return tonumber(have[id]) or 0 end
    if need <= 0 then return nil end
    if need >= 60000 and held("l") >= 110 then return "l", 10 end
    if need >= 15000 and held("m") >= 10 then return "m", 10 end
    if need >= 3000 and held("s") >= 10 then return "s", 10 end
    if held("s") > 0 then return "s", 1 end
    if held("m") > 0 then return "m", 1 end
    if held("l") > 0 then return "l", 1 end
end

function M.init(ctx)
    ctx = ctx or {}
    local STATE = ctx.STATE
    local UI = ctx.UI

    local function stripBom(s)
        if type(s) == "string" and s:sub(1, 3) == "\239\187\191" then
            return s:sub(4)
        end
        return s
    end

    local function httpGetWithRetry(url, maxAttempts, baseDelay)
        maxAttempts = tonumber(maxAttempts) or 5
        baseDelay = tonumber(baseDelay) or 0.8
        local reqFn = request or http_request or (syn and syn.request) or (fluxus and fluxus.request)
        local lastErr = "HTTP error"
        local function isBad(body)
            if type(body) ~= "string" then return true end
            local trimmed = body:match("^%s*(.-)%s*$") or ""
            local head = trimmed:sub(1, 256):lower()
            return (#trimmed == 0)
                or head:find("^<!doctype") ~= nil
                or head:find("^<html") ~= nil
                or head:find("502 bad gateway", 1, true) ~= nil
                or head:find("503 service", 1, true) ~= nil
                or head:find("504 gateway", 1, true) ~= nil
        end
        for attempt = 1, maxAttempts do
            local sep = url:find("?", 1, true) and "&" or "?"
            local reqUrl = url .. sep .. "t=" .. tostring(os.time())
            local useReq = (attempt % 2 == 0) and type(reqFn) == "function"
            local ok, body = pcall(function()
                if useReq then
                    local r = reqFn({
                        Url = reqUrl,
                        Method = "GET",
                        Headers = { ["Connection"] = "close", ["Accept"] = "text/plain, */*" },
                    })
                    local sc = type(r) == "table" and (tonumber(r.StatusCode) or tonumber(r.status_code) or 200) or 0
                    if sc >= 200 and sc < 300 then return r.Body or r.body or "" end
                    error("HTTP " .. tostring(sc))
                end
                return game:HttpGet(reqUrl)
            end)
            if ok and not isBad(body) then
                return stripBom(body):match("^%s*(.-)%s*$")
            end
            if (not ok or isBad(body)) and not useReq and type(reqFn) == "function" then
                local ok2, r2 = pcall(reqFn, {
                    Url = reqUrl,
                    Method = "GET",
                    Headers = { ["Connection"] = "close", ["Accept"] = "text/plain, */*" },
                })
                local sc2 = (ok2 and type(r2) == "table") and (tonumber(r2.StatusCode) or tonumber(r2.status_code) or 200) or 0
                local b2 = (ok2 and type(r2) == "table") and (r2.Body or r2.body or "") or ""
                if sc2 >= 200 and sc2 < 300 and not isBad(b2) then
                    return stripBom(b2):match("^%s*(.-)%s*$")
                end
            end
            lastErr = ok and "Received empty or HTML error response" or tostring(body)
            if attempt < maxAttempts then
                task.wait(math.min(6, baseDelay * (2 ^ (attempt - 1))) + (math.random(5, 35) / 100))
            end
        end
        error(lastErr)
    end

    local function safeLoad(src)
        local fn = loadstring or (type(getgenv) == "function" and getgenv().loadstring) or load
        return assert(fn(stripBom(src)))()
    end

    if not STATE then
        local initLifecycle = safeLoad(httpGetWithRetry(BASE_URL .. "/core/lifecycle.lua", 5, 0.8))
        STATE = initLifecycle(_G.STATE)
    end
    if not UI then
        UI = safeLoad(httpGetWithRetry(BASE_URL .. "/core/ui.lua", 5, 0.8))
    end
    local HUD = ctx.HUD
    if not HUD then
        local okHud, loaded = pcall(function()
            return safeLoad(httpGetWithRetry(BASE_URL .. "/core/hud.lua", 5, 0.8))
        end)
        HUD = okHud and loaded or nil
    end
    if type(HUD) ~= "table" or type(HUD.window) ~= "function" then
        warn("[QBX] core/hud.lua could not be loaded")
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = "APL Trade", Text = "The window could not be loaded. Run the script again.", Duration = 8,
            })
        end)
        return
    end
    if game.PlaceId ~= TARGET_PLACE_ID and game.GameId ~= TARGET_GAME_ID then
        local okWrong, WrongLoader = pcall(function()
            return safeLoad(httpGetWithRetry(BASE_URL .. "/core/wrong_loader.lua", 5, 0.8))
        end)
        if okWrong and type(WrongLoader) == "table" then
            WrongLoader.show(STATE, UI, {
                expectedGameId = "anime-pixel-legends",
                expectedName = "Anime Pixel Legends - Checker & Trade",
                expectedPlaceId = tostring(TARGET_PLACE_ID),
                currentName = "Unrecognized Map",
                currentPlaceId = game.PlaceId,
                currentGameId = game.GameId,
            })
        else
            warn("[QBX] Wrong game. Expected Anime Pixel Legends.")
        end
        return
    end

    -- =========================================================================
    -- Saved settings and the unfinished batch, one file per account
    -- =========================================================================
    local FILE = "QBX_APL_Trade_" .. tostring(LocalPlayer.UserId) .. ".json"
    local cfg = {
        target = "",          -- username that receives items
        plan = {},            -- [item id] = amount still to send
        from = {},            -- usernames whose requests are accepted
        autoAccept = false,
        autoReady = true,
        declineOthers = false,
        antiAfk = true,
        ownedOnly = true,
        outbox = {},          -- results the PC app has not received yet: { batchId, result }
        done = {},            -- [order key] = amount sent, a second count next to the PC app's
        sell = {},            -- Exchange: [item id] = amount still to put up
        sellMode = "smart",   -- "smart" or "instant"
        follow = true,        -- lower the price step by step while nobody buys
        learnRule = 0,        -- lessons of an older rule are forgotten
        learn = {},           -- [item key # grade] = { over, quick, at }: what earlier sales taught
        keepTop = true,       -- never sell S and X gear, A and S pets, shiny pets
        offers = {},          -- [offer id] = what this script placed
        batch = {},           -- sales summary: { at, done, items = { [item id] = { sold, gross, tax, fee } } }
        moves = {},           -- [item id] = how often its price was lowered since the last sale
        placing = nil,        -- offer that was sent and is not seen yet
        summonMode = "standard", -- "standard", "limited" or "mix"
        keepGems = 1000000,   -- summons never go below this, at least Logic.KEEP
        snipe = {},           -- Snipe: [item id] = { want, grade }
        snipeKeep = 1000000,  -- buying never goes below this, at least Logic.KEEP
        bids = {},            -- [offer id] = buy offer this script placed
        bidding = nil,        -- buy offer that was sent and is not seen yet
        rushBosses = { er_puck = true }, -- Elemental Rush: [boss id] = true
        rushUpgrade = true,   -- levels, awakening and gear before the first fight. Always on since v1.7.0
        rushLearn = {},       -- what the fights taught, see Logic.study
        rushBreak = false,    -- gear past +5, uses up spare copies
        rushForge = true,     -- line-up gear to grade A with ore
        rushFood = true,      -- keeps a meal active
        rushCrests = true,    -- roll Crests for the line-up
        rushBag = "join",     -- fighters from the Bag: "off", "join" (one copy) or "max" (also grades)
        rushKeys = true,      -- use Elemental Keys after the free wins
        rushGems = 1000000,   -- upgrades never go below this, at least Logic.KEEP
        rushGoal = 0.9,       -- Smart Improve: the win rate it aims for
        rushMost = 25000000,  -- Smart Improve: most Gems for all purchases together
        rushBuy = true,       -- Smart Improve: may buy gear on the Exchange
        rushKeep = {},        -- units of the line-up: { gear = { [id] = true }, pet = { [id] = true }, egg = { [key] = copies } }
        rushLocks = {},       -- locks that were set here: { gear = { [id] = true }, pet = { [id] = true } }
        rushSlot = {},        -- borrowed team slot: { n, team, er = { [boss id] = slot before } }
        rushAuto = false,     -- the game's Auto was turned on here
        pending = nil,        -- batch that was readied and is not confirmed yet
    }
    local anyone = false      -- accept from everyone; never saved
    local canSave = type(writefile) == "function" and type(readfile) == "function"
    local ui = { dirty = true, lists = true, notes = {} }

    local function notify(title, text, seconds)
        table.insert(ui.notes, { title, text, seconds or 5 })
    end
    local function save()
        if not canSave then
            return false
        end
        local ok = pcall(function() writefile(FILE, HttpService:JSONEncode(cfg)) end)
        return ok
    end
    if canSave then
        pcall(function()
            if type(isfile) == "function" and not isfile(FILE) then
                return
            end
            local data = HttpService:JSONDecode(readfile(FILE))
            for key, value in pairs(data) do
                if (key == "pending" or key == "placing" or key == "bidding") and type(value) == "table" then
                    cfg[key] = value
                elseif cfg[key] ~= nil and type(cfg[key]) == type(value) then
                    cfg[key] = value
                end
            end
        end)
    end
    cfg.keepGems, cfg.snipeKeep = math.max(Logic.KEEP, cfg.keepGems), math.max(Logic.KEEP, cfg.snipeKeep)
    cfg.rushGems = math.max(Logic.KEEP, cfg.rushGems)
    cfg.rushUpgrade, cfg.rushCrests, cfg.rushForge, cfg.rushFood = true, true, true, true -- the line-up takes care of itself
    if cfg.learnRule ~= 2 then cfg.learnRule, cfg.learn = 2, {} end -- rule 1 also learned from waiting buyers
    for _, target in pairs(cfg.snipe) do target.max = nil end -- older versions had an own maximum

    -- =========================================================================
    -- Game data (official modules, read only)
    -- =========================================================================
    local Game = { ready = false, catalog = {}, goods = {}, shop = {}, byId = {}, names = {}, inv = nil }
    local GROUPS = {
        { id = "egg", title = "Bag Fighters", short = "Fighters", icon = "users" },
        { id = "gear", title = "Heroes Gear", short = "Gear", icon = "swords" },
        { id = "pet", title = "Pets", short = "Pets", icon = "leaf" },
    }

    local function safe(fn, ...)
        local ok, value = pcall(fn, ...)
        return ok, value
    end
    local function nice(name)
        return (string.lower(tostring(name)):gsub("(%a)([%w']*)", function(a, b) return string.upper(a) .. b end))
    end
    -- Shown name of any item id, also for items outside the Secret and Divine list
    local function nameOf(id)
        return Game.byId[id] and Game.byId[id].name or Game.names[id] or nice((id:gsub("^%a+:", "")))
    end
    local function addItem(kind, key, name, rarity, scythe)
        local item = { id = kind .. ":" .. key, kind = kind, key = key, name = name, rarity = rarity, scythe = scythe }
        Game.byId[item.id] = item
        table.insert(Game.catalog, item)
        return item
    end
    -- Icon of an item as plain values: image id, plus the face area for fighters.
    -- The game's own art tables are used, so new items get their icon without an update here.
    local function readIcons(client, shared)
        local assets = require(client:WaitForChild("Assets", 60))
        local faces = require(shared:WaitForChild("Faces", 60))
        function Game.picture(item, art, person)
            local ok, image = pcall(assets.Id, art)
            if ok and type(image) == "string" and image ~= "" then
                item.icon = image
                local face = person and faces[art]
                local fine, sprite = pcall(assets.Sprite, art)
                if type(face) == "table" and fine and type(sprite) == "table" and sprite.iw and sprite.ih then
                    -- { x, y, size } in image pixels, kept inside the image
                    local x, y = math.max(0, face[1]), math.max(0, face[2])
                    local size = math.min(face[3], sprite.iw - x, sprite.ih - y)
                    if size > 0 then item.face = { x, y, size } end
                end
            end
            return item
        end
        for _, item in ipairs(Game.catalog) do
            Game.picture(item, item.kind == "egg" and item.char or item.key, item.kind == "egg")
        end
        -- Passes and keys use the game's small icons, which are cut out of one large picture
        local kit = require(client:WaitForChild("UIKit", 10))
        for _, item in ipairs(Game.goods) do
            if item.art then
                Game.picture(item, item.art)
            elseif item.mark then
                local probe = Instance.new("ImageLabel")
                if pcall(kit.setIcon, probe, item.mark) and probe.Image ~= "" then
                    local at, size = probe.ImageRectOffset, probe.ImageRectSize
                    item.icon, item.cut = probe.Image, size.X > 0 and { at.X, at.Y, size.X, size.Y } or nil
                end
                probe:Destroy()
            end
            item.mark = nil
        end
    end
    function Game.picture(item) return item end
    local function loadGame()
        local shared = ReplicatedStorage:WaitForChild("Shared", 60)
        local client = ReplicatedStorage:WaitForChild("Client", 60)
        Game.PlayerData = require(client:WaitForChild("PlayerData", 60))
        Game.Pets = require(shared:WaitForChild("Pets", 60))
        Game.Meta = require(shared:WaitForChild("Meta", 60))
        Game.Equip = require(shared:WaitForChild("Equip", 60))
        Game.Defs = require(shared:WaitForChild("Defs", 60))
        Game.Blocked = require(shared:WaitForChild("TradeItems", 60))
        -- Only for the Exchange and Summon pages: trading works without them
        safe(function()
            Game.Exchange = require(shared:WaitForChild("ExchangeItems", 10))
            Game.Auction = require(shared:WaitForChild("Auction", 10))
            Game.Banner = require(client:WaitForChild("Screens", 10):WaitForChild("BannerUI", 10))
        end)
        safe(function()
            Game.Elements = require(shared:WaitForChild("Elements", 10))
            Game.Balance = require(shared:WaitForChild("Balance", 10))
            Game.Status = require(shared:WaitForChild("Status", 10))
            Game.Tavern = require(shared:WaitForChild("Tavern", 10))
            Game.Passives = require(shared:WaitForChild("Passives", 10))
            Game.Ramen = require(shared:WaitForChild("Ramen", 10))
            Game.Crests = require(shared:WaitForChild("Crests", 10))
            Game.Elem = require(shared:WaitForChild("ElemRush", 10))
        end)
        while STATE.alive() and not Game.PlayerData.IsLoaded() do
            task.wait(0.25)
        end
        for _, stack in ipairs(Game.Pets.Stacks) do
            Game.names["egg:" .. stack.key] = nice(stack.name)
            if stack.char then
                local rarity = Game.Defs.RarityOf(stack.char)
                local name = rarity and rarity.name
                if name == "Secret" or name == "Divine" then
                    addItem("egg", stack.key, nice(stack.name), name).char = stack.char
                end
            end
        end
        for key, def in pairs(Game.Equip.Defs) do
            Game.names["gear:" .. key] = tostring(def.name)
            if def.r == Game.Equip.SECRET or def.r == Game.Equip.DIVINE then
                local text = string.lower(key .. " " .. tostring(def.name))
                addItem("gear", key, tostring(def.name), def.r == Game.Equip.DIVINE and "Divine" or "Secret", text:find("scythe", 1, true) ~= nil)
            end
        end
        for key, def in pairs(Game.Pets.Defs) do
            Game.names["pet:" .. key] = tostring(def.name)
            if def.rarity == Game.Pets.SECRET or def.rarity == Game.Pets.DIVINE then
                addItem("pet", key, tostring(def.name), def.rarity == Game.Pets.DIVINE and "Divine" or "Secret")
            end
        end
        table.sort(Game.catalog, function(a, b)
            if a.rarity ~= b.rarity then return a.rarity == "Divine" end
            if (a.scythe or false) ~= (b.scythe or false) then return a.scythe == true end
            return a.name < b.name
        end)
        for _, item in ipairs(Game.catalog) do
            if item.kind == "egg" and Game.Exchange then
                local ok, key = safe(Game.Exchange.KeyOfStack, item.key)
                item.market = ok and key or nil
            end
            -- Exchange name for buying the plain item. One unknown name makes the server refuse a whole price list
            local key = item.kind == "egg" and item.market or item.kind ~= "egg" and item.id
            local ok, info = safe(function() return key and Game.Exchange.Parse(key) end)
            item.buy = ok and info and key or nil
        end
        -- All other things that the Exchange takes. They can only be bought here, so they stay out of the catalog
        safe(function()
            local KINDS = { voucher = "pass", stack = "item", pskin = "charm", fskin = "skin" }
            local RARE = { egg = "Rare", beast = "Mythic", winter_egg = "Mythic", mtoken = "Mythic" }
            local ORDER = { Secret = 1, Mythic = 2, Legendary = 3, Epic = 4, Rare = 5 }
            for _, info in ipairs(Game.Exchange.All()) do
                local kind, stack = KINDS[info.Type], info.StackKey and Game.Pets.Stack[info.StackKey]
                if kind and stack then
                    local skin = kind == "charm" and Game.Pets.Skins[info.Id]
                    local rarity = skin and Game.Pets.Rarities[skin.r]
                    local item = {
                        id = info.Key, buy = info.Key, kind = kind, key = info.StackKey, group = info.Group, pass = stack.pass, art = stack.img, mark = stack.icon,
                        name = nice((tostring(info.Name):gsub(" VOUCHER$", ""):gsub(" CHARM$", ""):gsub(" SKIN$", ""))):gsub("^Vip$", "VIP"),
                        rarity = rarity and nice(rarity.name) or kind == "pass" and "Mythic" or kind == "skin" and "Skin" or RARE[info.Id] or "Legendary",
                    }
                    Game.byId[item.id] = item
                    table.insert(Game.goods, item)
                end
            end
            table.sort(Game.goods, function(a, b)
                local one, two = ORDER[a.rarity] or 9, ORDER[b.rarity] or 9
                if one ~= two then return one < two end
                return a.name < b.name
            end)
        end)
        for _, list in ipairs({ Game.catalog, Game.goods }) do
            for _, item in ipairs(list) do table.insert(Game.shop, item) end
        end
        -- Icons are decoration: without them the script still works
        local ok, err = pcall(readIcons, client, shared)
        if not ok then
            warn("[QBX] icons: " .. tostring(err))
        end
    end
    -- Server-confirmed data. Get() may contain local predictions, so it is only the fallback.
    local function rawData()
        local ok, data = pcall(function() return Game.PlayerData.Handle().Data end)
        if ok and type(data) == "table" and data.gear then
            return data
        end
        return Game.PlayerData.Get()
    end
    -- Grade and Exchange name of one copy. They only change with the copy itself, so they are kept
    local marks = {}
    local function markOf(data, kind, id, copy, rank)
        local name = id .. ":" .. rank
        if not marks[name] and Game.Exchange then
            local mark = { grade = 99, shiny = copy.sh ~= nil }
            safe(function()
                local thing = Game.Auction.Item(kind == "pet" and { k = "pet", t = copy.k, s = copy.s, st = copy.st, sh = copy.sh } or copy)
                local grade = Game.Exchange.GradeOf(thing)
                mark.market = grade and Game.Exchange.KeyOfThing(thing) or nil
                mark.grade = grade or 99
            end)
            marks[name] = mark
        end
        local mark = marks[name] or { grade = 0, shiny = false }
        return { id = id, rank = rank, grade = mark.grade, shiny = mark.shiny, market = mark.market, locked = copy.lk and true or false }
    end
    -- Units of the Elemental Rush line-up: they never leave this account
    local function reserved(kind, id)
        local list = cfg.rushKeep[kind]
        return type(list) == "table" and list[id] or nil
    end
    -- Plain snapshot: total, tradeable amount and tradeable unit ids for each item
    local function readInventory()
        local data = rawData()
        local inv = { items = {}, gear = {}, pets = {}, trades = tonumber(data.trades) or 0 }
        local offOk, enabled = safe(function() return Game.Blocked.Enabled:Get() end)
        local open = not offOk or enabled ~= false
        for _, item in ipairs(Game.catalog) do
            inv.items[item.id] = { total = 0, free = 0, units = {} }
            if item.kind == "egg" then
                local slot = inv.items[item.id]
                slot.total = tonumber(Game.Pets.Eggs(data, item.key)) or 0
                local ok, blocked = safe(Game.Blocked.IsStackBlocked, item.key)
                slot.free = open and ok and not blocked and math.max(0, slot.total - (tonumber(reserved("egg", item.key)) or 0)) or 0
            end
        end
        for id, piece in pairs(data.gear or {}) do
            inv.gear[id] = true
            local item = Game.byId["gear:" .. tostring(piece.t)]
            if item then
                local slot = inv.items[item.id]
                slot.total = slot.total + 1
                -- Any failed check counts as "not tradeable"
                local okT, tradeable = safe(Game.Meta.GearTradeable, piece)
                local okW, wearer = safe(Game.Meta.Wearer, data, id)
                local okB, blocked = safe(Game.Blocked.IsGearBlocked, piece)
                local smith = type(data.smithPending) == "table" and data.smithPending.id == id
                if open and okT and tradeable and okW and not wearer and okB and not blocked and not smith and not piece.lk and not reserved("gear", id) then
                    table.insert(slot.units, markOf(data, "gear", id, piece, tonumber(piece.l) or 0))
                end
            end
        end
        for id, pet in pairs(data.petBag or {}) do
            inv.pets[id] = true
            local item = Game.byId["pet:" .. tostring(pet.k)]
            if item then
                local slot = inv.items[item.id]
                slot.total = slot.total + 1
                local okD, def = safe(Game.Pets.Def, pet.k)
                local okB, blocked = safe(Game.Blocked.IsPetBlocked, pet)
                if open and okD and def and not def.bound and okB and not blocked and id ~= data.petId and not pet.lk and not reserved("pet", id) then
                    table.insert(slot.units, markOf(data, "pet", id, pet, tonumber(pet.st) or 0))
                end
            end
        end
        for _, item in ipairs(Game.catalog) do
            local slot = inv.items[item.id]
            if item.kind ~= "egg" then
                -- The plainest copy first: a shiny or high grade copy can be worth fifty times more
                table.sort(slot.units, function(a, b)
                    if a.shiny ~= b.shiny then return b.shiny end
                    if a.grade ~= b.grade then return a.grade < b.grade end
                    if a.rank ~= b.rank then return a.rank < b.rank end
                    return a.id < b.id
                end)
                slot.free = #slot.units
            end
        end
        return inv
    end
    local function refresh()
        local ok, inv = pcall(readInventory)
        if ok then
            Game.inv = inv
            ui.dirty = true
            return inv
        end
        warn("[QBX] inventory: " .. tostring(inv))
        return nil
    end

    -- =========================================================================
    -- Trade connection
    -- =========================================================================
    local stats = { trades = 0, sent = 0, got = 0, log = {} }
    local session = nil       -- the open trade (or the last one, until it is settled)
    local requests = {}       -- [userId] = expiry
    local ask = nil           -- our last request { id, at, declined }
    local sending, sendToken = false, 0
    local settling = false    -- a send job is still finishing or confirming its trade
    local sendStatus, sendTone = "Off", "muted"
    local receiveStatus = "Off"
    local remotes = { call = nil, event = nil }

    local function setSend(text, tone)
        sendStatus, sendTone = text, tone or "good"
        ui.dirty = true
    end
    -- One line of the Activity page. kind: "sent", "got", "cancelled", "declined" or "failed"
    local function log(kind, userId, name, text, counts)
        local player = Players:GetPlayerByUserId(tonumber(userId) or 0)
        table.insert(stats.log, 1, {
            kind = kind, userId = tonumber(userId) or 0, name = player and player.Name or tostring(name),
            display = player and player.DisplayName or tostring(name), text = text, counts = counts, time = os.date("%H:%M"),
        })
        stats.log[13] = nil
        ui.log = true
        ui.dirty = true
    end
    local function itemsText(total)
        return total .. (total == 1 and " item" or " items")
    end
    -- Returns ok, message. ok is nil when the server gave no answer, so the outcome is unknown.
    local function call(...)
        local args, reply, finished = table.pack(...), nil, false
        task.spawn(function()
            local ok, result = pcall(function()
                return remotes.call:InvokeServer(table.unpack(args, 1, args.n))
            end)
            reply = ok and result or nil
            finished = true
        end)
        local limit = os.clock() + 10
        while not finished and os.clock() < limit do
            task.wait()
        end
        if type(reply) ~= "table" then
            return nil, "No answer from the server"
        end
        return reply.ok == true, tostring(reply.msg or "Refused by the server")
    end
    local function live()
        return session ~= nil and session.ended == nil
    end

    -- Offer as text, so two offers can be compared exactly
    local function offerKey(offer)
        local parts = {}
        for _, entry in ipairs(offer.eggs or {}) do table.insert(parts, "egg:" .. tostring(entry.k) .. "=" .. tostring(entry.n)) end
        for _, entry in ipairs(offer.gear or {}) do table.insert(parts, "gear#" .. tostring(entry.id)) end
        for _, entry in ipairs(offer.pets or {}) do table.insert(parts, "pet#" .. tostring(entry.id)) end
        for _, entry in ipairs(offer.chars or {}) do table.insert(parts, "char#" .. HttpService:JSONEncode(entry)) end
        table.sort(parts)
        return table.concat(parts, "|")
    end
    local function batchKey(batch)
        local parts = {}
        for _, entry in ipairs(batch) do
            table.insert(parts, entry.kind == "egg" and ("egg:" .. entry.key .. "=" .. entry.n) or (entry.kind .. "#" .. entry.unit))
        end
        table.sort(parts)
        return table.concat(parts, "|")
    end
    local function describe(counts)
        local parts = {}
        for id, n in pairs(counts) do
            table.insert(parts, n .. "x " .. nameOf(id))
        end
        table.sort(parts)
        return #parts > 0 and table.concat(parts, ", ") or "nothing"
    end
    local function countOffer(offer)
        local counts, total = {}, 0
        local function add(id, n)
            counts[id] = (counts[id] or 0) + n
            total = total + n
        end
        for _, entry in ipairs(offer.eggs or {}) do add("egg:" .. tostring(entry.k), tonumber(entry.n) or 1) end
        for _, entry in ipairs(offer.gear or {}) do add("gear:" .. tostring(entry.t), 1) end
        for _, entry in ipairs(offer.pets or {}) do add("pet:" .. tostring(entry.k), 1) end
        for _ in ipairs(offer.chars or {}) do add("char:fighter", 1) end
        return counts, total
    end

    local function onTradeEvent(kind, data)
        local now = os.clock()
        ui.dirty = true
        if kind == "request" and type(data) == "table" and data.fromId then
            requests[data.fromId] = now + (tonumber(data.time) or 30) - 1
        elseif (kind == "open" or kind == "update") and type(data) == "table" and data.you and data.them then
            if kind == "open" or not live() then
                local mine = ask and ask.id == data.partnerId and now - ask.at < 45
                -- data.partner is the display name; anyone can copy it, so show the username
                local player = Players:GetPlayerByUserId(tonumber(data.partnerId) or 0)
                session = {
                    partnerId = data.partnerId, partner = player and player.Name or tostring(data.partner), openedAt = now, changedAt = now,
                    role = kind == "open" and mine and "send" or "receive",
                }
                ask = nil
            end
            local print = offerKey(data.you) .. "/" .. offerKey(data.them)
            if print ~= session.print then
                session.print = print
                session.changedAt = now
            end
            session.view = data
        elseif kind == "declined" then
            if ask then ask.declined = true end
        elseif session and kind == "done" then
            session.ended = "done"
        elseif session and (kind == "closed" or kind == "failed") then
            session.message = type(data) == "table" and data.msg and tostring(data.msg) or session.message
            session.ended = session.ended or kind
        end
    end

    -- =========================================================================
    -- Send: batch, confirmation and the job itself
    -- =========================================================================
    local spent = {} -- unit ids that were delivered; never offered again
    local Orders = { on = false, job = nil, tries = {}, app = "Looking for the PC app", tone = "muted", mode = nil, waiting = 0, sent = 0, count = 0, view = "", rows = {}, known = {}, short = nil, rowView = "" }
    local Work = { busy = false }
    local Market = { on = false, token = 0, status = "Off", tone = "muted", prices = {}, held = {}, used = {}, claimed = {}, checked = {}, log = {}, asked = -60, earned = 0, sold = 0, paid = 0, worth = 0, open = {}, watched = -600, view = "" }
    local Gacha = { on = false, token = 0, status = "Off", tone = "muted", costs = {}, gems = 0, pulls = 0, spent = 0, best = 0, turn = 1, fails = 0, log = {} }
    local Snipe = { on = false, token = 0, status = "Off", tone = "muted", books = {}, notes = {}, held = {}, claimed = {}, dropped = {}, missing = {}, usual = {}, last = {}, passes = {}, since = {}, stuck = {}, log = {}, bought = 0, spent = 0, turn = 0 }
    local Rush = { on = false, token = 0, status = "Off", tone = "muted", won_ = 0, lost_ = 0, spent = 0, rolls = 0, turn = 0, fails = 0, steps = {}, streak = {}, rest = {}, fell = {}, allowed = {}, log = {}, planned = -60, guards = {} }
    -- What the current trade is filled from: the order being delivered, or the Send page
    local function activePlan()
        return Orders.job and { [Orders.job.item] = Orders.job.amount } or cfg.plan
    end
    local function planLeft()
        local total = 0
        for _, n in pairs(cfg.plan) do total = total + n end
        return total
    end
    local function buildBatch(inv)
        local batch = {}
        for _, item in ipairs(Game.catalog) do
            local want = activePlan()[item.id] or 0
            local slot = inv.items[item.id]
            if want > 0 and slot and #batch < MAX_THINGS then
                if item.kind == "egg" then
                    local n = math.min(want, slot.free)
                    if n > 0 then
                        table.insert(batch, { item = item.id, kind = "egg", key = item.key, n = n, before = slot.total })
                    end
                else
                    for _, unit in ipairs(slot.units) do
                        if want < 1 or #batch >= MAX_THINGS then break end
                        if not spent[unit.id] then
                            table.insert(batch, { item = item.id, kind = item.kind, unit = unit.id, n = 1 })
                            want = want - 1
                        end
                    end
                end
            end
        end
        return batch
    end
    -- "sent", "not" or "unsure", judged only by the trade counter and the inventory
    local function verdict(pending)
        local inv = refresh()
        if not inv then
            return "unsure"
        end
        local gone, kept, mixed = 0, 0, 0
        for _, entry in ipairs(pending.items) do
            if entry.kind == "egg" then
                local slot = inv.items[entry.item]
                local now = slot and slot.total or 0
                if now <= entry.before - entry.n then
                    gone = gone + 1
                elseif now >= entry.before then
                    kept = kept + 1
                else
                    mixed = mixed + 1
                end
            elseif (entry.kind == "gear" and inv.gear or inv.pets)[entry.unit] then
                kept = kept + 1
            else
                gone = gone + 1
            end
        end
        local traded = inv.trades > pending.trades
        if traded and gone == #pending.items then
            return "sent"
        elseif not traded and kept == #pending.items then
            return "not"
        end
        return "unsure"
    end
    local function countBatch(items)
        local counts, total = {}, 0
        for _, entry in ipairs(items) do
            counts[entry.item] = (counts[entry.item] or 0) + entry.n
            total = total + entry.n
        end
        return counts, total
    end
    -- The amount left and the unfinished batch change in one save, so a batch is counted once
    local function credit()
        local pending = cfg.pending
        if not pending then
            return
        end
        local counts, total = countBatch(pending.items)
        if pending.batchId then
            cfg.done[pending.key] = (cfg.done[pending.key] or 0) + total
            table.insert(cfg.outbox, { pending.batchId, "sent" })
            Orders.sent = Orders.sent + total
            Orders.count = Orders.count + 1
        else
            for id, n in pairs(counts) do
                local left = (cfg.plan[id] or 0) - n
                cfg.plan[id] = left > 0 and left or nil
            end
        end
        for _, entry in ipairs(pending.items) do
            if entry.unit then spent[entry.unit] = true end
        end
        cfg.pending = nil
        save()
        stats.sent = stats.sent + total
        stats.trades = stats.trades + 1
        ui.lists = true
        log("sent", pending.userId, pending.name, "Sent " .. itemsText(total) .. ", trade completed" .. (pending.orderId and "  ·  Order " .. pending.orderId or ""), counts)
    end
    local function forgetPending()
        if cfg.pending and cfg.pending.batchId then
            table.insert(cfg.outbox, { cfg.pending.batchId, "not" })
        end
        cfg.pending = nil
        save()
        ui.dirty = true
    end
    -- "Not sent" needs an answer from the server. After a lost connection the inventory here stands
    -- still and looks like nothing was sent, while the trade may have finished on the server.
    -- An answered cancel also means that no trade is open any more.
    local function provenNot()
        if live() or cfg.pending.done or call("cancel") == nil then return false end
        task.wait(0.5)
        return cfg.pending ~= nil and verdict(cfg.pending) == "not"
    end
    -- Settles a batch left by a lost connection, a crash or a re-run
    local function settleOld()
        if not cfg.pending then
            return true
        end
        -- "not" must hold for 5 seconds, because a finished trade can reach the inventory late
        local started, result = os.clock(), nil
        repeat
            result = verdict(cfg.pending)
            if result == "sent" or os.clock() - started > 5 then break end
            setSend("Checking the last trade")
            task.wait(0.5)
        until not STATE.alive() or not cfg.pending
        if not STATE.alive() or not cfg.pending then
            return cfg.pending == nil
        end
        if result == "not" and not provenNot() then result = "unsure" end
        if not cfg.pending then return true end
        setSend("Off", "muted")
        if result == "sent" then
            credit()
        elseif result == "not" then
            log("cancelled", cfg.pending.userId, cfg.pending.name, "The last trade did not happen, nothing was sent")
            forgetPending()
        end
        return result ~= "unsure"
    end

    local function active(token)
        return sending and sendToken == token and STATE.alive()
    end
    local function stopSending(text, tone)
        sending = false
        Orders.on = false
        sendToken = sendToken + 1
        setSend(text or "Off", tone or "muted")
    end
    local function findPlayer(name)
        name = string.lower(name)
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and string.lower(player.Name) == name then
                return player
            end
        end
        return nil
    end

    -- -------------------------------------------------------------------------
    -- PC app: requests to this PC only, with the key the app left in the workspace folder
    -- -------------------------------------------------------------------------
    pcall(function()
        local key = isfile("QBX_Delivery_Key.txt") and readfile("QBX_Delivery_Key.txt"):match("^%s*(%x+)%s*$")
        local send = request or http_request or (http and http.request)
        if key and #key == 64 and canSave and type(send) == "function" then
            Orders.key, Orders.request = key, send
        end
    end)
    -- Returns the answer as a table, or nil when the app did not answer in time
    function Orders.call(path, body, seconds)
        local finished, answer = false, nil
        body.userId = LocalPlayer.UserId
        task.spawn(function()
            pcall(function()
                local reply = Orders.request({
                    Url = "http://127.0.0.1:47820/bridge/" .. path, Method = "POST",
                    Headers = { ["Content-Type"] = "application/json", ["X-QBX-Key"] = Orders.key },
                    Body = HttpService:JSONEncode(body),
                })
                if type(reply) ~= "table" then return end
                if reply.StatusCode == 401 then Orders.refused = true end
                local decoded = reply.StatusCode == 200 and HttpService:JSONDecode(reply.Body)
                answer = type(decoded) == "table" and decoded or nil
            end)
            finished = true
        end)
        local limit = os.clock() + (seconds or 6)
        while not finished and os.clock() < limit and STATE.alive() do task.wait(0.05) end
        return answer
    end
    function Orders.report(batchId, result)
        table.insert(cfg.outbox, { batchId, result })
        save()
    end
    -- Delivers saved results in order. True when none is left
    function Orders.flush()
        if Orders.flushing then return false end
        Orders.flushing = true
        while cfg.outbox[1] and STATE.alive() do
            local entry = cfg.outbox[1]
            local reply = Orders.call("result", { batchId = entry[1], result = entry[2] })
            if not reply then break end
            if reply.ok ~= true and entry[2] == "sent" then
                -- Only possible when the app lost its log. cfg.done still stops a second delivery
                notify("Order Not Counted", "The PC app does not know a finished trade. Check its log before you continue.", 8)
            end
            table.remove(cfg.outbox, 1)
            save()
        end
        Orders.flushing = false
        return cfg.outbox[1] == nil
    end

    -- One trade from open to confirmed result: "sent", "not" or "unsure"
    local function runTrade(token, trade, userId, name)
        local job = Orders.job
        trade.handled = true
        local function open()
            return trade.ended == nil
        end
        while Work.busy and STATE.alive() do -- an offer or a summon is still being written down
            task.wait(0.1)
        end
        local function cancel(reason)
            if open() then
                trade.message = reason
                call("cancel")
            end
        end
        local wanted = nil
        if trade.view.partnerId ~= userId then
            cancel("The trade opened with a different player")
        elseif offerKey(trade.view.you) ~= "" then
            cancel("The trade already had items in it")
        else
            local inv = refresh()
            local batch = inv and buildBatch(inv) or {}
            local staged = {}
            for index, entry in ipairs(batch) do
                if not open() or not active(token) then break end
                setSend(string.format("Adding items %d of %d", index, #batch))
                local ok, message
                if entry.kind == "egg" then
                    ok, message = call("add", "egg", entry.key, entry.n)
                else
                    ok, message = call("add", entry.kind, entry.unit)
                end
                if ok == nil then
                    cancel(message)
                elseif ok then
                    table.insert(staged, entry)
                else
                    trade.refused = message
                end
                task.wait(0.12)
            end
            if #staged == 0 then
                cancel(trade.refused or "No item could be added")
            elseif open() and active(token) then
                -- The server's view must show exactly this batch before Ready
                wanted = batchKey(staged)
                local limit = os.clock() + 5
                while open() and offerKey(trade.view.you) ~= wanted and os.clock() < limit do
                    task.wait(0.1)
                end
                if open() and offerKey(trade.view.you) ~= wanted then
                    wanted = nil
                    cancel("The offer did not match the plan")
                elseif open() and job then
                    -- The PC app reads the order again and writes this batch down before it allows Ready
                    setSend("Checking the order")
                    local batchId = HttpService:GenerateGUID(false)
                    local _, total = countBatch(staged)
                    local reply = Orders.call("open", { orderId = job.orderId, batchId = batchId, amount = total, username = name, item = job.item }, 40)
                    local allowed = reply and reply.ok == true and open() and active(token) and offerKey(trade.view.you) == wanted
                    if allowed then
                        cfg.pending = { name = name, userId = userId, items = staged, trades = inv.trades, at = os.time(), orderId = job.orderId, batchId = batchId, key = job.key }
                        allowed = save()
                        if not allowed then cfg.pending = nil end
                    end
                    if not allowed then
                        trade.denied = true
                        cancel(reply and reply.reason == "closed" and "The order is no longer active" or "The PC app did not allow this trade")
                        Orders.report(batchId, "not")
                    end
                elseif open() then
                    cfg.pending = { name = name, userId = userId, items = staged, trades = inv.trades, at = os.time() }
                    if not save() and not ui.warned then
                        ui.warned = true
                        notify("Not Saved", "Your executor cannot save files. Do not rejoin while a trade is open.", 8)
                    end
                end
            end
        end
        local limit, pressed = os.clock() + 90, 0
        while open() and cfg.pending do
            if not active(token) then
                cancel("Stopped by you")
                break
            elseif trade.view.partnerId ~= userId or offerKey(trade.view.you) ~= wanted then
                cancel("The offer changed")
                break
            elseif os.clock() > limit then
                cancel("The other player did not get ready")
                break
            elseif not trade.view.youReady and os.clock() - pressed > 1.5 then
                pressed = os.clock()
                call("ready", true)
            end
            setSend(trade.view.themReady and "Both ready, finishing the trade" or "Ready, waiting for @" .. name)
            task.wait(0.1)
        end
        if open() then
            cancel("Stopped by you")
        end
        local closing = os.clock() + 6
        while open() and os.clock() < closing do
            task.wait(0.1)
        end
        trade.ended = trade.ended or "closed"
        if trade.ended == "failed" then
            call("cancel") -- leaves nothing open; harmless when the trade is already gone
        end
        if not cfg.pending then
            return "not", trade.message -- Ready was never pressed, so nothing can have moved
        end

        setSend("Confirming the trade")
        local started = os.clock()
        while STATE.alive() do
            local result = verdict(cfg.pending)
            local waited = os.clock() - started
            if result == "sent" then
                credit()
                return "sent"
            elseif trade.ended == "done" then
                -- The server said done: it counts as sent even if the inventory is late
                if waited > 12 then
                    if cfg.pending.batchId then -- orders are never counted without proof
                        cfg.pending.done = true
                        save()
                        return "unsure"
                    end
                    credit()
                    return "late"
                end
            elseif result == "not" and waited > 3 and provenNot() then
                forgetPending()
                return "not", trade.message
            elseif waited > 12 then
                return "unsure"
            end
            task.wait(0.4)
        end
        return "unsure"
    end

    local function askToTrade(token, target)
        setSend("Asking @" .. target.Name .. " to trade")
        ask = { id = target.UserId, at = os.clock() }
        local mine = ask
        local ok, message = call("ask", target.UserId)
        if ok then
            while active(token) and not live() and not mine.declined and os.clock() - mine.at < 32 do
                setSend(string.format("Waiting for @%s to accept (%ds)", target.Name, math.max(0, 32 - math.floor(os.clock() - mine.at))))
                task.wait(0.2)
            end
            if mine.declined then
                log("declined", target.UserId, target.Name, "Said no to your request")
                task.wait(5)
            end
        else
            ask = nil
            setSend(message, "warn")
            task.wait(4)
        end
    end

    -- Orders: one step at a time, so the PC app decides anew before every request and every trade
    function Orders.hold(job, reason)
        Orders.tries[job.orderId] = nil
        Orders.flush() -- the log keeps its order: first the trade, then the hold
        Orders.call("hold", { orderId = job.orderId, reason = reason })
        log("cancelled", job.userId, job.username, "Order " .. job.orderId .. " is on hold. See the PC app.")
    end
    -- Settles a batch the script could not confirm. False while only the owner can tell
    function Orders.settle()
        if not cfg.pending then return true end
        if settleOld() then return true end
        if not cfg.pending.batchId then
            setSend("Check the last trade on the Send page first", "warn")
            return false
        end
        if not cfg.pending.reported then
            table.insert(cfg.outbox, { cfg.pending.batchId, "unsure" })
            cfg.pending.reported = true
            save()
            Orders.flush()
        end
        local reply = Orders.call("job", { name = LocalPlayer.Name, players = {}, batchId = cfg.pending.batchId })
        if reply and reply.settled == "sent" then
            credit()
            return true
        elseif reply and reply.settled == "not" then
            forgetPending()
            return true
        end
        setSend("The last trade is not certain. Decide it in the PC app", "warn")
        return false
    end
    function Orders.step(token)
        if not Orders.flush() then
            setSend("Waiting for the PC app", "warn")
            return 3
        elseif live() and (cfg.pending or session.role ~= "send" or session.handled) then
            setSend("Waiting for the open trade to end", "muted")
            return 0.5
        elseif not Orders.settle() then
            return 4
        end
        local names = {}
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer then table.insert(names, player.Name) end
        end
        local reply = Orders.call("job", { name = LocalPlayer.Name, players = names })
        Orders.seen(reply)
        if not reply then
            setSend("Waiting for the PC app", "warn")
            return 3
        elseif not reply.sender then
            setSend("Choose this account as the sender in the PC app", "warn")
            return 3
        elseif reply.mode ~= "on" then
            setSend("Auto Delivery is off in the PC app", "warn")
            return 3
        end
        local job = type(reply.job) == "table" and reply.job or nil
        local target = job and findPlayer(job.username)
        if not target then
            setSend(Orders.waiting > 0 and "Waiting for buyers to join" or "No orders waiting")
            return 3
        end
        job.userId = target.UserId
        local item, inv = Game.byId[job.item], refresh()
        local slot = item and inv and inv.items[job.item]
        if not inv then
            return 2
        elseif (cfg.done[job.key] or 0) + job.amount > job.limit then
            Orders.hold(job, "count_mismatch")
            return 1
        elseif not slot or slot.free < job.amount then
            Orders.hold(job, "no_stock")
            return 1
        end
        local tries = Orders.tries[job.orderId] or { silent = 0, fails = 0 }
        Orders.tries[job.orderId] = tries
        Orders.job = job
        ui.dirty = true
        if not live() then
            if tries.silent >= 10 then
                Orders.hold(job, "no_answer")
                return 1
            end
            tries.silent = tries.silent + 1
            askToTrade(token, target)
            return 0
        end
        local trade = session
        local result, message = runTrade(token, trade, target.UserId, target.Name)
        tries.silent = 0
        if result == "sent" then
            tries.fails = 0
        elseif result == "not" and not trade.denied and active(token) then
            tries.fails = tries.fails + 1
            log("cancelled", target.UserId, target.Name, "Nothing was sent: " .. tostring(message or "the trade was cancelled") .. "  ·  Order " .. job.orderId)
            if tries.fails >= 3 then Orders.hold(job, "cancelled_3") end
        end
        return 2
    end
    function Orders.seen(reply)
        Orders.mode = reply and reply.mode or nil
        Orders.waiting = reply and tonumber(reply.waiting) or 0
        Orders.tone = reply and "good" or "warn"
        if reply then -- without an answer the last known warnings stay
            local rows, short = Logic.attention(reply, Orders.on)
            local known = {}
            for _, row in ipairs(rows) do
                known[row.key] = true
                if not Orders.known[row.key] and row.key ~= "more" then notify(row.title, row.text, 9) end
            end
            Orders.rows, Orders.short, Orders.known = rows, short, known
        end
        Orders.app = reply and (reply.practice and "Connected, practice shop" or "Connected")
            or Orders.refused and "Wrong key. Run this script again" or "Not running. Start QuantumBlox Delivery on this PC"
        ui.dirty = true
    end
    function Orders.run(token)
        setSend("Starting")
        while not Game.ready and active(token) do task.wait(0.2) end
        while active(token) do
            local pause = Orders.step(token)
            -- The job stays visible while the same order goes on; it is read again in the next step
            if pause ~= 0 then Orders.job = nil end
            local limit = os.clock() + math.max(pause, 0.1)
            while active(token) and os.clock() < limit do task.wait(0.1) end
        end
    end
    -- In the background, also while Orders is off: report results and the stock
    function Orders.background()
        while STATE.alive() do
            local inv = Game.inv
            if Game.ready and inv then
                local items = {}
                for _, item in ipairs(Game.catalog) do
                    local slot = inv.items[item.id]
                    table.insert(items, { id = item.id, name = item.name, rarity = item.rarity, free = slot.free, total = slot.total })
                end
                local reply = Orders.call("hello", { name = LocalPlayer.Name, items = items })
                if not reply or not Orders.on then Orders.seen(reply and Orders.call("job", { name = LocalPlayer.Name, players = {} })) end
                if reply then Orders.flush() end
            end
            local limit = os.clock() + 8
            while STATE.alive() and os.clock() < limit do task.wait(0.25) end
        end
    end

    local function sendJob(token)
        setSend("Starting")
        while not Game.ready and active(token) do
            task.wait(0.2)
        end
        if not active(token) then return end
        if not settleOld() then
            return stopSending("Check the last trade below first", "warn")
        end
        local fails, silent, sentNow = 0, 0, 0
        while active(token) do
            local target = findPlayer(cfg.target)
            local inv = refresh()
            local batch = inv and buildBatch(inv)
            if live() and session.role == "send" and not session.handled and target then
                local result, message = runTrade(token, session, target.UserId, target.Name)
                silent = 0
                if result == "sent" then
                    fails, sentNow = 0, sentNow + 1
                elseif result == "late" then
                    return stopSending("Trade done, but the inventory did not update. Rejoin before sending more.", "warn")
                elseif result == "unsure" then
                    notify("Check Needed", "The last trade could not be confirmed. Nothing is sent again until you decide.", 8)
                    return stopSending("Check the last trade below first", "warn")
                else
                    fails = fails + 1
                    if active(token) then
                        log("cancelled", target.UserId, target.Name, "Nothing was sent: " .. tostring(message or "the trade was cancelled"))
                    end
                    if fails >= 3 then
                        return stopSending("Stopped after 3 cancelled trades. Nothing was sent in them.", "warn")
                    end
                end
                if active(token) then task.wait(2) end
            elseif live() then
                setSend("Waiting for the open trade to end", "muted")
                task.wait(0.5)
            elseif planLeft() == 0 then
                notify("All Sent", "Everything on your list was delivered to @" .. cfg.target .. ".", 6)
                return stopSending("Done, everything was sent", "good")
            elseif batch and #batch == 0 then
                return stopSending(sentNow > 0 and "Done. The items left on the list cannot be traded now." or "The items on your list are equipped or gone", "warn")
            elseif not target then
                setSend("Waiting for @" .. cfg.target .. " to join", "warn")
                task.wait(1)
            elseif silent >= 10 then
                return stopSending("@" .. target.Name .. " did not answer 10 requests", "warn")
            elseif batch then
                silent = silent + 1
                askToTrade(token, target)
            else
                task.wait(1)
            end
        end
    end
    local function startSending(orders)
        sendToken = sendToken + 1
        sending = true
        Orders.on = orders == true
        local token = sendToken
        setSend("Starting")
        STATE.spawn(function()
            -- Only one job at a time: an earlier one first confirms its trade
            while settling and STATE.alive() do
                task.wait(0.1)
            end
            if not active(token) then return end
            settling = true
            local ok, err = pcall(orders == true and Orders.run or sendJob, token)
            Orders.job = nil
            settling = false
            if ok and not sending then
                if sendStatus == "Confirming the trade" then setSend("Off", "muted") end
                ui.dirty = true
            end
            if not ok then
                warn("[QBX] send: " .. tostring(err))
                if live() and session.role == "send" then call("cancel") end
                if sendToken == token then stopSending("Stopped by an error. Turn it on to check and continue.", "bad") end
            end
        end)
    end

    -- =========================================================================
    -- Exchange and Summon
    -- =========================================================================
    -- Both change the inventory, and a trade is confirmed by comparing the inventory.
    -- So they wait for every trade, and runTrade waits for them.
    function Work.blocked()
        return Work.busy or live() or cfg.pending ~= nil or Orders.job ~= nil
            or (sending or settling) and not Orders.on
            or ask ~= nil and os.clock() - ask.at < 35
    end
    -- Runs fn alone. False when a trade goes first
    function Work.run(seconds, fn)
        local limit = os.clock() + 5
        while Work.busy and os.clock() < limit do task.wait(0.1) end
        if Work.blocked() then return false end
        Work.busy = true
        local ok, err = pcall(fn)
        if not ok then warn("[QBX] work: " .. tostring(err)) end
        task.wait(seconds) -- the inventory follows a little later
        Work.busy = false
        refresh()
        return ok
    end
    -- Returns the answers of a remote, or nothing when the server stayed silent
    function Work.invoke(name, ...)
        local remote = ReplicatedStorage.Remotes:FindFirstChild(name)
        if not remote then return end
        local args, reply = table.pack(...), nil
        task.spawn(function()
            local answers = table.pack(pcall(remote.InvokeServer, remote, table.unpack(args, 1, args.n)))
            reply = answers[1] and answers or { n = 0, failed = true }
        end)
        local limit = os.clock() + 12
        while not reply and os.clock() < limit do task.wait() end
        if reply and not reply.failed then return table.unpack(reply, 2, reply.n) end
    end
    -- Gems that are really left. Right after spending, the old amount can still be shown
    function Work.gems()
        local gems = tonumber(rawData().gems) or 0
        return Work.left and os.clock() - Work.spentAt < 6 and math.min(gems, Work.left) or gems
    end
    function Work.spend(cost)
        Work.left, Work.spentAt = Work.gems() - cost, os.clock()
    end
    function Work.list(list, entry)
        entry.time = os.date("%H:%M")
        table.insert(list, 1, entry)
        list[9] = nil
        ui.dirty = true
    end
    function Work.pause(alive, seconds)
        local limit = os.clock() + seconds
        while alive() and os.clock() < limit do task.wait(0.1) end
    end

    -- The server loads the offers of this account only when it is asked to, as the game's own Exchange
    -- window does. Until then the list looks empty, so nothing may be decided from it.
    -- Afterwards it reports a sale only about every five minutes, unless it is asked again: every seconds
    function Work.ready(every)
        local exchange = Market.data()
        if exchange and exchange.Available then
            Work.asleep = nil
            if every and (tonumber(exchange.SlotsUsed) or 0) > 0 and os.clock() - (Work.asked or -60) > every then
                Work.asked = os.clock()
                Work.invoke("Exchange/Refresh")
            end
            return true
        elseif exchange and not exchange.Paused and os.clock() - (Work.asked or -60) > 10 then
            Work.asked = os.clock()
            Work.asleep = Work.asleep or os.clock()
            Work.invoke("Exchange/Refresh")
        end
        return false
    end
    -- Checks that selling and buying share. Returns a pause in seconds when it is not the time
    function Work.gate(owner)
        local exchange, data = Market.data()
        if not exchange or type(exchange.Offers) ~= "table" then
            owner.say("Waiting for the Exchange", "warn")
            return 3
        elseif (tonumber(data.level) or 0) < (tonumber(exchange.MinLevel) or 0) then
            owner.stop("The Exchange opens at level " .. tostring(exchange.MinLevel), "warn")
            return 0
        elseif data.tradeOk ~= true then
            owner.stop("This account cannot trade, so it cannot use the Exchange either", "warn")
            return 0
        elseif Work.busy then
            return 0.3
        elseif Work.blocked() then
            owner.say("Waiting for the trade to end", "muted")
            return 1
        elseif exchange.Paused then
            owner.say("The Exchange is paused by the game", "warn")
            return 10
        elseif not Work.ready(12) then
            local long = Work.asleep and os.clock() - Work.asleep > 30
            owner.say(long and "The Exchange is not available right now. Trying again" or "Opening the Exchange", long and "warn" or "muted")
            return 1
        end
    end

    function Market.say(text, tone)
        Market.status, Market.tone = text, tone or "good"
        ui.dirty = true
    end
    function Market.stop(text, tone)
        Market.on = false
        Market.token = Market.token + 1
        Market.say(text or "Off", tone or "muted")
    end
    function Market.data()
        local data = rawData()
        return type(data.exchange) == "table" and data.exchange or nil, data
    end
    -- Copies of an item that may be sold, lowest grade and level first
    function Market.units(item)
        local list, slot = {}, Game.inv and Game.inv.items[item.id]
        for _, unit in ipairs(slot and slot.units or {}) do
            if unit.market and not unit.locked and not (cfg.keepTop and Logic.top(item.kind, unit.grade, unit.shiny))
                and os.clock() - (Market.used[unit.id] or -60) > 15 then
                table.insert(list, unit)
            end
        end
        return list
    end
    function Market.free(item)
        if item.kind ~= "egg" then return #Market.units(item) end
        return item.market and Game.inv and Game.inv.items[item.id].free or 0
    end
    function Market.left()
        local total = 0
        for _, n in pairs(cfg.sell) do total = total + n end
        return total
    end
    -- The price service allows about one question per second
    function Market.guide(...)
        while os.clock() - Market.asked < 1.2 do task.wait(0.1) end
        Market.asked = os.clock()
        return Work.invoke("Exchange/Guide", ...)
    end
    function Market.book(key, grade, level)
        local ok, book = Market.guide(key, grade or 0, level or 0)
        return ok == true and type(book) == "table" and book or nil
    end
    -- Usual prices of everything that is owned, for the page
    function Market.preview()
        local keys, asked = {}, {}
        for _, item in ipairs(Game.catalog) do
            local unit = item.kind ~= "egg" and Market.units(item)[1]
            local key = unit and unit.market or item.market
            if key and Market.free(item) > 0 and not asked[key] and #keys < 50 then
                asked[key] = { item.id, unit and tostring(unit.grade) }
                table.insert(keys, key)
            end
        end
        if #keys == 0 then return end
        local ok, guide, more = Market.guide(keys)
        if ok ~= true or type(guide) ~= "table" then return end
        for key, info in pairs(asked) do
            local market = type(more) == "table" and type(more[key]) == "table" and more[key].Market or nil
            local quote = market and (market.ByGrade and market.ByGrade[info[2] or ""] or market.Item)
            Market.prices[info[1]] = tonumber(quote and quote.Price or guide[key])
        end
        ui.dirty = true
    end

    -- What is known about one item and grade. After half a day the market is a new one
    function Market.know(key, grade)
        local know = cfg.learn[key .. "#" .. tostring(grade or 0)]
        return know and os.time() - know.at < 43200 and know or nil
    end
    -- One lesson per price: copies that were listed before the last lesson say nothing new
    -- cheap = sold under the usual price: a falling price may recover slowly, but never above other sellers
    function Market.teach(mine, waited, sold, cheap)
        if cfg.sellMode ~= "smart" then return end
        local know = Market.know(mine.key, mine.grade)
        if know and mine.at < know.at then return end
        if cheap and not know then return end
        local new = Logic.learn(know, waited, sold)
        if cheap then new = { over = math.min(new.over, know.over + 0.01, Logic.START), quick = false } end
        new.at = os.time()
        cfg.learn[mine.key .. "#" .. tostring(mine.grade or 0)] = new
        return new.over - (know and know.over or Logic.START)
    end
    -- The server keeps the last sales, so the first price does not start from nothing
    function Market.recall()
        local ok, page = Work.invoke("Exchange/History")
        Market.past = {}
        for _, offer in ipairs(ok == true and type(page) == "table" and type(page.Offers) == "table" and page.Offers or {}) do
            local from, to, price = tonumber(offer.CreatedAtMs), tonumber(offer.ClosedAtMs), tonumber(offer.Price)
            if offer.Side == "sell" and offer.CloseReason == "filled" and from and to and price and workspace:GetServerTimeNow() - to / 1000 < 21600 then
                local past = Market.past[offer.ItemKey] or { count = 0, waited = 0, price = 0 }
                Market.past[offer.ItemKey] = past
                past.count, past.waited, past.price = past.count + 1, past.waited + math.max(0, (to - from) / 1000 - 20), past.price + price
            end
        end
    end
    -- Past sales count only when they were near the price of this grade
    function Market.first(key, usual)
        local past = Market.past and Market.past[key]
        if not past or past.count < 3 or not usual then return nil end
        local near = past.price / past.count / usual
        -- Under the usual price they went to waiting buyers, which does not make it a fast market
        return near >= 0.99 and near < 1.25 and { over = Logic.START, quick = past.waited / past.count <= 300 } or nil
    end

    -- Price for the next copy. When the cheapest offer is an own one it is no competitor:
    -- a slow item may go below it after a step down, a fast one may go above it
    function Market.quote(book, key, know, fee)
        for _, mine in pairs(cfg.offers) do
            if mine.key == key and mine.price == book.Ask and not mine.moving and cfg.sellMode == "smart" then
                local alone = table.clone(book)
                alone.Ask = nil
                local price, how = Logic.price(alone, "smart", know, fee, Market.left() >= 3)
                if how == "listed" and not (know and know.quick) then price = math.min(price, mine.price) end
                return price, how
            end
        end
        return Logic.price(book, cfg.sellMode, know, fee, Market.left() >= 3)
    end

    -- The summary of a batch: everything that is sold until the list is empty or a new one is started.
    -- A listing fee is paid when an offer is placed, the tax when a copy is sold
    function Market.batch(fresh)
        if fresh or type(cfg.batch.items) ~= "table" then
            cfg.batch = { at = os.time(), items = {} }
            for _, mine in pairs(cfg.offers) do Market.tally(mine.item, "fee", tonumber(mine.fee) or 0) end
        end
        return cfg.batch
    end
    function Market.tally(id, what, value)
        local items = Market.batch().items
        items[id] = items[id] or { sold = 0, gross = 0, tax = 0, fee = 0 }
        items[id][what] = math.max(0, items[id][what] + value)
    end
    function Market.count(mine, copies, gems)
        local exchange = Market.data()
        local gross, tax = Logic.split(mine.price, copies, gems, exchange and exchange.TaxBps)
        Market.tally(mine.item, "sold", copies)
        Market.tally(mine.item, "gross", gross)
        Market.tally(mine.item, "tax", tax)
        return tax
    end
    -- Totals, and one row per item: sold and total copies, gross, tax, fee and net
    function Market.totals(exchange)
        local all, rows, waiting = { sold = 0, total = 0, gross = 0, tax = 0, fee = 0, net = 0 }, {}, {}
        for _, offer in pairs(exchange and exchange.Offers or {}) do
            local mine = cfg.offers[offer.OfferId]
            if mine then waiting[mine.item] = (waiting[mine.item] or 0) + math.max(0, (tonumber(offer.Qty) or 1) - (mine.done or 0)) end
        end
        local items = type(cfg.batch.items) == "table" and cfg.batch.items or {}
        for index, item in ipairs(Game.catalog) do
            local own, left = items[item.id], (cfg.sell[item.id] or 0) + (waiting[item.id] or 0)
            if own or left > 0 then
                own = own or { sold = 0, gross = 0, tax = 0, fee = 0 }
                local row = { item = item, index = index, sold = own.sold, total = own.sold + left, gross = own.gross, tax = own.tax, fee = own.fee, net = own.gross - own.tax - own.fee }
                for key in pairs(all) do all[key] = all[key] + row[key] end
                table.insert(rows, row)
            end
        end
        table.sort(rows, function(a, b)
            if a.net ~= b.net then return a.net > b.net end
            return a.index < b.index
        end)
        return all, rows
    end
    -- What n copies bring after tax and listing fee, at the usual price
    function Market.expect(id, n, exchange)
        local item, price = Game.byId[id], Market.prices[id]
        if not item or not price or n < 1 then return 0 end
        local unit = item.kind ~= "egg" and Game.inv and Game.inv.items[id] and Game.inv.items[id].units[1]
        local key = unit and unit.market or item.market
        local info = key and Game.Exchange and Game.Exchange.Parse(key)
        local rate = info and exchange and exchange.Fees and exchange.Fees[info.FeeClass]
        return math.max(0, price * n * (1 - (exchange and tonumber(exchange.TaxBps) or 1000) / 10000) - (rate and rate.Amount or 0) * n)
    end

    -- Finds the offer that belongs to the saved intent. Only a new offer with the same item and price counts
    function Market.adopt()
        local plan, exchange = cfg.placing, Market.data()
        for _, offer in pairs(plan and exchange and exchange.Offers or {}) do
            if offer.Side == "sell" and offer.ItemKey == plan.key and offer.Price == plan.price and not plan.known[offer.OfferId] then
                Market.batch()
                Market.tally(plan.item, "fee", tonumber(plan.fee) or 0)
                cfg.offers[offer.OfferId] = { item = plan.item, key = plan.key, price = plan.price, grade = plan.grade, level = plan.level, fee = plan.fee, how = plan.how, usual = plan.usual, at = os.time(), moves = cfg.moves[plan.item] or 0 }
                local left = (cfg.sell[plan.item] or 0) - plan.count
                cfg.sell[plan.item] = left > 0 and left or nil
                cfg.placing = nil
                save()
                Work.list(Market.log, { item = plan.item, text = (plan.how == "instant" and "Sent to the best buyer at " or "Listed at ") .. Logic.short(plan.price) .. (plan.count > 1 and " each, " .. plan.count .. "x" or ""), tone = "muted" })
                return true
            end
        end
        return false
    end
    -- True when no placed offer is open to doubt
    function Market.settle(seconds)
        local limit = os.clock() + seconds
        while cfg.placing and STATE.alive() do
            if Market.adopt() then return true end
            if os.clock() > limit then return false end
            task.wait(0.3)
        end
        return cfg.placing == nil
    end
    function Market.place(item, unit, count, key, price, how, fee, usual)
        local exchange = Market.data()
        local known = {}
        for _, offer in pairs(exchange.Offers) do known[offer.OfferId] = true end
        cfg.placing = {
            item = item.id, key = key, price = price, count = count, how = how, fee = fee, usual = usual,
            grade = unit and unit.grade or 0, level = unit and unit.rank or 0, known = known,
        }
        if not save() then
            cfg.placing = nil
            return Market.stop("Your executor cannot save files, so selling is off", "bad")
        end
        if unit then Market.used[unit.id] = os.clock() end
        Market.say("Placing " .. item.name)
        local before = Work.gems()
        local ok, answer = Work.invoke("Exchange/Place", { Side = "sell", ItemKey = key, Qty = count, Price = price, CopyId = unit and unit.id or nil })
        if ok == false then
            cfg.placing = nil -- a clear no: nothing was placed
            save()
            Market.held[item.id] = { os.clock() + 120, tostring(answer) }
            return Market.say(item.name .. ": " .. tostring(answer), "warn")
        end
        Work.left, Work.spentAt = before - fee, os.clock()
        if not Market.settle(20) then
            Market.stop("The last offer is not certain. Check the Exchange, then turn this on again", "warn")
        end
    end
    -- Collects Gems and returned items. Items of an expired or moved offer go back on the list
    function Market.claim(manual)
        local exchange = Market.data()
        -- A copy: collecting removes offers from the game's own list
        for _, offer in pairs(table.clone(exchange and exchange.Offers or {})) do
            local id, mine = offer.OfferId, cfg.offers[offer.OfferId]
            local boxes = (tonumber(offer.ItemsBox) or 0) + (tonumber(offer.GemsBox) or 0)
            if offer.Side == "sell" and offer.Status ~= "hold" and boxes > 0 and os.clock() - (Market.claimed[id] or -60) > 8 and (mine or manual) then
                Market.claimed[id] = os.clock()
                -- Read before collecting: the game changes the offer while it is collected
                local filled, closed, from = tonumber(offer.Filled) or 0, offer.Status == "closed", tonumber(offer.ActiveAtMs)
                local expired = offer.CloseReason == "expired"
                Work.run(2, function()
                    local ok, got = Work.invoke("Exchange/Collect", id)
                    if ok ~= true or type(got) ~= "table" then return end
                    local gems, items = tonumber(got.Gems) or 0, tonumber(got.Items) or 0
                    local item = mine and mine.item or Market.itemOf(offer.ItemKey)
                    if gems > 0 and filled == 0 then
                        -- Cancelled before it was on the market: this is the listing fee, not a sale
                        if mine then Market.tally(mine.item, "fee", -gems) end
                        Work.list(Market.log, { item = item, text = "Listing fee returned", gems = gems, tone = "muted" })
                    elseif gems > 0 then
                        Market.earned = Market.earned + gems
                        local copies = math.max(1, filled - (mine and mine.done or 0))
                        if mine then mine.done = filled end
                        Market.sold = Market.sold + copies
                        local text, tax = "Sold", mine and Market.count(mine, copies, gems) or nil
                        if mine then
                            cfg.moves[mine.item] = nil
                            -- Only a sale that happened while the script was watching has a known time
                            if closed and from and Market.open[id] and os.clock() - Market.watched < 60 then
                                local waited = math.max(0, Market.open[id] - from / 1000)
                                -- A waiting buyer takes a copy at once in any market. That teaches nothing
                                local step = mine.how ~= "instant" and Market.teach(mine, waited, true, mine.price < (mine.usual or 0) * 0.99) or nil
                                text = waited < 5 and "Sold at once" or "Sold in " .. (waited < 90 and math.floor(waited) .. "s" or math.floor(waited / 60 + 0.5) .. " min")
                                text = text .. (step and step ~= 0 and string.format(", next %+d%%", math.floor(step * 100 + (step > 0 and 0.5 or -0.5))) or "")
                            end
                            if mine.usual then
                                Market.paid, Market.worth = Market.paid + mine.price * copies, Market.worth + mine.usual * copies
                            end
                        end
                        Work.list(Market.log, { item = item, text = text, count = copies, tax = tax, gems = gems, tone = "good" })
                    end
                    if items > 0 then
                        if mine and (mine.moving or expired) then
                            cfg.sell[mine.item] = (cfg.sell[mine.item] or 0) + items
                            if mine.moving then cfg.moves[mine.item] = mine.moves + 1 end
                        else
                            Work.list(Market.log, { item = item, text = "Returned to your inventory, " .. items .. "x", tone = "muted" })
                        end
                    end
                    if closed then cfg.offers[id] = nil end
                    save()
                end)
            end
        end
    end
    function Market.itemOf(key)
        for _, item in ipairs(Game.catalog) do
            if item.market == key then return item.id end
        end
        local kind, name = tostring(key):match("^(%a+):([%w_]+)")
        return tostring(kind) .. ":" .. tostring(name)
    end
    -- Moves an offer to a lower price, one step at a time, while nobody buys it
    function Market.follow(active)
        local exchange = Market.data()
        for _, offer in pairs(exchange.Offers) do
            local mine = cfg.offers[offer.OfferId]
            local quantity = tonumber(offer.Qty) or 1
            local fee = mine and tonumber(mine.fee) and mine.fee / quantity or math.huge
            if mine and not mine.moving and offer.Status == "open" and (tonumber(offer.Filled) or 0) < quantity and active()
                and os.time() - mine.at >= Logic.patience(mine.price, fee) and os.clock() - (Market.checked[offer.OfferId] or -600) > 120 then
                Market.checked[offer.OfferId] = os.clock()
                local book = Market.book(mine.key, mine.grade, mine.level)
                local know = Market.know(mine.key, mine.grade)
                -- Another copy may have taught the lower price already
                local lower = know
                if book and not (know and mine.at < know.at) then
                    lower = Logic.lower(know, mine.price, amount(book.Recent) or amount(book.Guide), fee)
                end
                local price = book and Market.quote(book, mine.key, lower, fee)
                if price and active() and Logic.relist(mine, price, os.time(), fee, amount(book.Ask), Market.left() > 0) then
                    if lower ~= know then
                        lower.at = os.time()
                        cfg.learn[mine.key .. "#" .. tostring(mine.grade or 0)] = lower
                    end
                    mine.moving = true
                    save()
                    Work.run(2, function()
                        if Work.invoke("Exchange/Cancel", offer.OfferId) == false then
                            mine.moving = nil
                            save()
                        end
                    end)
                    return -- one at a time: the others wait for the new price to show what it does
                end
            end
        end
    end
    -- The next thing to sell. Items without an offer go first, so the slots hold different items.
    -- Within that the most valuable goes first: a slot is the scarce thing
    function Market.next(exchange)
        local open = {}
        for _, offer in pairs(exchange.Offers) do
            local mine = cfg.offers[offer.OfferId]
            if mine then open[mine.item] = true end
        end
        local order = {}
        for index, item in ipairs(Game.catalog) do
            if (cfg.sell[item.id] or 0) > 0 then table.insert(order, { item, Market.prices[item.id] or 0, index }) end
        end
        table.sort(order, function(a, b)
            if a[2] ~= b[2] then return a[2] > b[2] end
            return a[3] < b[3]
        end)
        for pass = 1, 2 do
            for _, entry in ipairs(order) do
                local item = entry[1]
                local held = Market.held[item.id]
                if (cfg.sell[item.id] or 0) > 0 and (open[item.id] == true) == (pass == 2) and not (held and os.clock() < held[1]) then
                    if Market.free(item) > 0 then return item end
                    Market.held[item.id] = { os.clock() + 20, "Equipped, locked, kept or gone" }
                end
            end
        end
        return nil
    end
    function Market.sell(active, exchange, data, item)
        local unit = item.kind ~= "egg" and Market.units(item)[1] or nil
        local key = unit and unit.market or item.market
        local info = key and Game.Exchange.Parse(key)
        local function hold(reason)
            Market.held[item.id] = { os.clock() + 120, reason }
            ui.dirty = true
        end
        if not info or not Game.Exchange.IsEnabled(info, exchange.Items, data.paidOk == true) then
            return hold("The Exchange does not take this item")
        end
        Market.say("Checking the price of " .. item.name)
        local book = Market.book(key, unit and unit.grade, unit and unit.rank)
        if not book then return hold("No price from the server") end
        local usual = amount(book.Recent) or amount(book.Guide)
        local know = Market.know(key, unit and unit.grade) or Market.first(key, usual)
        -- Gear and pets are single copies. Fighters go up to the game's limit per offer, as far as there are
        -- enough of them, because a slot is the scarce thing
        local count = 1
        if not unit then
            count = math.max(1, math.min(cfg.sell[item.id], Market.free(item), tonumber(exchange.GroupLimits and exchange.GroupLimits[info.Group]) or 1))
        end
        local rate = exchange.Fees and exchange.Fees[info.FeeClass]
        local price, how = Market.quote(book, key, know, rate and rate.Amount / (rate.PerUnit and 1 or count))
        if not price then return hold(how) end
        local net = Logic.net(price, count, exchange.TaxBps, rate)
        if not net or net <= 0 then return hold("The fee is higher than the price") end
        local fee = rate.Amount * (rate.PerUnit and count or 1)
        if (tonumber(data.gems) or 0) < fee then
            return Market.say("Needs " .. Logic.short(fee) .. " Gems for the listing fee", "warn")
        end
        if active() then
            Work.run(2.5, function() Market.place(item, unit, count, key, price, how, fee, usual) end)
        end
    end
    function Market.step(active)
        local pause = Work.gate(Market)
        if pause then
            return pause
        elseif not Market.settle(5) then
            -- A saved intent without an offer: the connection was lost before the server took it
            cfg.placing = nil
            save()
        end
        -- When an offer was last seen open tells how long it took to sell
        for _, offer in pairs(Market.data().Offers) do
            if offer.Status ~= "closed" then Market.open[offer.OfferId] = workspace:GetServerTimeNow() end
            if cfg.offers[offer.OfferId] then cfg.offers[offer.OfferId].filled = tonumber(offer.Filled) or 0 end
        end
        Market.claim()
        Market.watched = os.clock()
        if not active() then return 0 end
        local exchange, data = Market.data()
        if exchange.Paused or not exchange.Available then
            Market.say("The Exchange is paused by the game", "warn")
            return 10
        end
        if cfg.follow then Market.follow(active) end
        if not active() then return 0 end
        exchange, data = Market.data()
        local free, mine = (tonumber(exchange.SlotCap) or 0) - (tonumber(exchange.SlotsUsed) or 0), 0
        local there = {}
        for _, offer in pairs(exchange.Offers) do
            there[offer.OfferId] = true
            if cfg.offers[offer.OfferId] then mine = mine + 1 end
        end
        for id, own in pairs(cfg.offers) do -- claimed in the game's own window
            if not there[id] and os.time() - own.at > 60 then
                local copies = (own.filled or 0) - (own.done or 0)
                if copies > 0 then
                    Market.sold = Market.sold + copies
                    Market.count(own, copies, own.price * copies * (1 - (tonumber(exchange.TaxBps) or 1000) / 10000))
                end
                cfg.offers[id] = nil
                save()
            end
        end
        -- Selling would fill every slot again at once, so one is left for a buyer that needs it
        if Snipe.wantsSlot() and (tonumber(exchange.SlotCap) or 0) > 1 then free = free - 1 end
        local item = free > 0 and Market.next(exchange)
        if item then
            Market.sell(active, exchange, data, item)
            return 0.5
        elseif Market.left() == 0 and mine == 0 then
            local all = Market.totals(exchange)
            Market.batch().done = true
            save()
            notify("All Sold", all.sold .. " sold. " .. Logic.short(all.net) .. " Gems received after tax and fees.", 8)
            Market.stop("Done, everything was sold", "good")
            return 0
        end
        if mine > 0 then
            Market.say(mine .. (mine == 1 and " offer" or " offers") .. " on the market, waiting for buyers")
        elseif free <= 0 then
            Market.say("All Exchange slots are in use", "warn")
        else
            Market.say("Nothing can be sold right now. See the notes under Items to Sell", "warn")
        end
        return 4
    end
    function Market.start()
        Market.token = Market.token + 1
        Market.on = true
        Market.held = {}
        Market.batch(cfg.batch.done)
        save()
        local token = Market.token
        local function active() return Market.on and Market.token == token and STATE.alive() end
        Market.say("Starting")
        STATE.spawn(function()
            while Market.running and STATE.alive() do task.wait(0.1) end
            Market.running = true
            Market.open, Market.watched = {}, -600
            pcall(Market.recall)
            if active() and next(Market.prices) == nil then pcall(Market.preview) end
            while active() do
                local ok, pause = pcall(Market.step, active)
                if not ok then
                    warn("[QBX] exchange: " .. tostring(pause))
                    Market.stop("Stopped by an error. Turn it on to try again", "bad")
                end
                Work.pause(active, ok and pause or 1)
            end
            Market.running = false
        end)
    end

    -- =========================================================================
    -- Snipe: buys chosen items for Gems
    -- =========================================================================
    -- The Exchange gives a cheap item to the highest waiting buyer before it is ever shown as an
    -- offer. So the lowest price comes from being that buyer, just above the others. How much that may
    -- cost is decided by Logic.snipe, from the usual price and how long this item is already wanted.
    function Snipe.say(text, tone)
        Snipe.status, Snipe.tone = text, tone or "good"
        ui.dirty = true
    end
    -- Waiting offers hold Gems, so turning off also takes them back
    function Snipe.stop(text, tone)
        Snipe.on = false
        Snipe.token = Snipe.token + 1
        Snipe.say(text or "Off", tone or "muted")
        if next(cfg.bids) then Snipe.clear(text, tone) end
    end
    function Snipe.note(id, text, tone)
        Snipe.notes[id] = { text, tone or "muted" }
        ui.dirty = true
    end
    function Snipe.left()
        local total = 0
        for _, target in pairs(cfg.snipe) do total = total + target.want end
        return total
    end
    -- Seconds since the search for this item began. Every bought copy starts a new search
    function Snipe.waited(id)
        return Snipe.since[id] and os.clock() - Snipe.since[id] or 0
    end
    -- True while a target could be bought but has no offer yet
    function Snipe.wantsSlot()
        if not Snipe.on or next(cfg.bids) or cfg.bidding then return false end
        for id in pairs(cfg.snipe) do
            if os.clock() - (Snipe.stuck[id] or -600) > 120 then return true end
        end
        return false
    end
    function Snipe.adopt()
        local plan, exchange = cfg.bidding, Market.data()
        for _, offer in pairs(plan and exchange and exchange.Offers or {}) do
            if offer.Side == "buy" and offer.ItemKey == plan.key and offer.Price == plan.price and not plan.known[offer.OfferId] then
                cfg.bids[offer.OfferId] = { item = plan.item, key = plan.key, price = plan.price, count = plan.count, grade = plan.grade, how = plan.how, at = os.time(), got = 0 }
                cfg.bidding = nil
                save()
                return true
            end
        end
        return false
    end
    function Snipe.settle(seconds)
        local limit = os.clock() + seconds
        while cfg.bidding and STATE.alive() do
            if Snipe.adopt() then return true end
            if os.clock() > limit then return false end
            task.wait(0.3)
        end
        return cfg.bidding == nil
    end
    function Snipe.place(item, target, count, key, price, how)
        local exchange, known = Market.data(), {}
        for _, offer in pairs(exchange.Offers) do known[offer.OfferId] = true end
        cfg.bidding = { item = item.id, key = key, price = price, count = count, grade = target.grade, how = how, known = known }
        if not save() then
            cfg.bidding = nil
            return Snipe.stop("Your executor cannot save files, so buying is off", "bad")
        end
        local order = { Side = "buy", ItemKey = key, Qty = count, Price = price }
        if item.kind == "gear" or item.kind == "pet" then order.MinGrade, order.MinLevel = target.grade, 0 end
        local before = Work.gems()
        local ok, answer = Work.invoke("Exchange/Place", order)
        if ok ~= false then Work.left, Work.spentAt = before - price * count, os.clock() end
        if ok == false then
            cfg.bidding = nil -- a clear no: nothing was placed
            save()
            Snipe.held[item.id] = os.clock() + 30
            return Snipe.note(item.id, tostring(answer), "warn")
        end
        if Snipe.settle(20) then
            Snipe.note(item.id, how == "take" and "Buying at " .. Logic.short(price) or "Buy offer placed", "good")
        else
            Snipe.stop("The last buy offer is not certain. Check the Exchange, then turn this on again", "warn")
        end
    end
    -- Bought items leave the wish list here and nowhere else, by the server's own fill counter
    function Snipe.count(mine, n)
        local target = cfg.snipe[mine.item]
        mine.got = mine.got + n
        Snipe.since[mine.item] = nil
        if target then
            target.want = target.want - n
            if target.want <= 0 then cfg.snipe[mine.item] = nil end
        end
        save()
        Snipe.bought = Snipe.bought + n
        Snipe.spent = Snipe.spent + mine.price * n
        Work.list(Snipe.log, { item = mine.item, text = n > 1 and "Bought " .. n .. "x" or "Bought", gems = mine.price * n })
        notify("Item Bought", n .. "x " .. nameOf(mine.item) .. " for " .. Logic.short(mine.price) .. " Gems" .. (n > 1 and " each." or "."), 6)
    end
    -- Counts what was bought, then collects items and Gems of our own offers
    function Snipe.sync()
        local exchange, there = Market.data(), {}
        if not exchange or type(exchange.Offers) ~= "table" or exchange.Loading then return end
        for _, offer in pairs(table.clone(exchange.Offers)) do
            local id = offer.OfferId
            local mine = cfg.bids[id]
            there[id] = true
            if mine and offer.Side == "buy" then
                local filled = tonumber(offer.Filled) or 0
                local items, gems = tonumber(offer.ItemsBox) or 0, tonumber(offer.GemsBox) or 0
                if filled > mine.got then Snipe.count(mine, filled - mine.got) end
                local closed = offer.Status == "closed"
                if closed and not mine.final then
                    mine.final = true
                    save()
                end
                if offer.Status ~= "hold" and items + gems > 0 and os.clock() - (Snipe.claimed[id] or -60) > 8 then
                    Snipe.claimed[id] = os.clock()
                    Work.run(2, function()
                        local ok, got = Work.invoke("Exchange/Collect", id)
                        if ok ~= true or type(got) ~= "table" then return end
                        -- More Gems than the unfilled part: the seller asked less than we offered
                        -- More may have been sold between the last look and this answer. Done: the offer is gone now
                        mine.taken = (mine.taken or 0) + (tonumber(got.Items) or 0)
                        if mine.taken > mine.got then Snipe.count(mine, mine.taken - mine.got) end
                        local over = closed or got.Done == true
                        local extra = (tonumber(got.Gems) or 0) - (over and (mine.count - mine.got) * mine.price or 0)
                        if extra > 0 and mine.got > 0 then
                            Snipe.spent = Snipe.spent - extra
                            Work.list(Snipe.log, { item = mine.item, text = "Cheaper than offered", gems = -extra })
                        end
                        if over then
                            cfg.bids[id] = nil
                            save()
                        end
                    end)
                elseif closed and items + gems == 0 then
                    cfg.bids[id] = nil
                    save()
                end
            end
        end
        for id, mine in pairs(table.clone(cfg.bids)) do
            if there[id] then
                Snipe.missing[id] = nil
            else
                Snipe.missing[id] = Snipe.missing[id] or os.clock()
                if os.clock() - Snipe.missing[id] > 15 then
                    cfg.bids[id] = nil
                    local target = cfg.snipe[mine.item]
                    if not mine.final and target then
                        -- Closed elsewhere. It may have been bought, and buying twice is worse than buying less
                        target.want = target.want - (mine.count - mine.got)
                        if target.want <= 0 then cfg.snipe[mine.item] = nil end
                        notify("Check Your Inventory", "The buy offer for " .. nameOf(mine.item) .. " was closed outside this script, so it was taken off the list.", 8)
                    end
                    save()
                end
            end
        end
    end
    function Snipe.cancel(id)
        if os.clock() - (Snipe.dropped[id] or -60) < 10 then return end
        Snipe.dropped[id] = os.clock()
        Work.run(1, function() Work.invoke("Exchange/Cancel", id) end)
    end
    -- Takes every waiting offer back
    function Snipe.clear(text, tone)
        if Snipe.clearing then return end
        Snipe.clearing = true
        STATE.spawn(function()
            while Snipe.running and STATE.alive() do task.wait(0.1) end
            local limit = os.clock() + 60
            while next(cfg.bids) and STATE.alive() and os.clock() < limit do
                Snipe.say("Taking your Gems back", "warn")
                local ok, err = pcall(function()
                    if not Work.ready(12) then return end
                    Snipe.sync()
                    for id, mine in pairs(table.clone(cfg.bids)) do
                        if not mine.final then Snipe.cancel(id) end
                    end
                end)
                if not ok then warn("[QBX] snipe: " .. tostring(err)) end
                task.wait(0.5)
            end
            Snipe.clearing = false
            if next(cfg.bids) then
                Snipe.say("A buy offer is still open. Use Take Gems Back", "bad")
            else
                Snipe.say(text or "Off", tone or "muted")
            end
        end)
    end
    -- Usual prices of up to 50 items at once
    function Snipe.ask(keys)
        local ok, guide, more = Market.guide(keys)
        for _, key in ipairs(ok == true and type(guide) == "table" and keys or {}) do
            local market = type(more) == "table" and type(more[key]) == "table" and more[key].Market
            local recent = tonumber(market and market.Item and market.Item.Price)
            Snipe.usual[key] = Logic.usual({ Recent = recent, Guide = tonumber(guide[key]) })
            Snipe.last[key] = recent or tonumber(guide[key]) -- what it was sold for last, only to look at
        end
        ui.dirty = true
    end
    function Snipe.look(item, target, age)
        local seen = Snipe.books[item.id]
        if seen and seen.grade == target.grade and os.clock() - seen.at < age then return seen.book end
        local book = item.buy and Market.book(item.buy, target.grade, 0)
        if book then
            -- Without sales of exactly this grade, the price of the plain item counts
            if not Logic.usual(book) then
                if not Snipe.usual[item.buy] then Snipe.ask({ item.buy }) end
                book.Guide = Snipe.usual[item.buy]
            end
            book.bulk = item.kind == "item"
            Snipe.books[item.id] = { at = os.clock(), grade = target.grade, book = book }
            ui.dirty = true
        end
        return book
    end
    -- Keeps our waiting offers right: first in line, inside the limit, and still wanted
    function Snipe.manage(active)
        for id, mine in pairs(table.clone(cfg.bids)) do
            local target, item = cfg.snipe[mine.item], Game.byId[mine.item]
            if not active() then return end
            if not mine.final then
                if not target or not item or target.grade ~= mine.grade or target.want < mine.count - mine.got then
                    Snipe.cancel(id)
                else
                    local book = Snipe.look(item, target, 10)
                    if book and mine.how == "bid" then
                        local ahead = (tonumber(book.Bid) or 0) > mine.price
                        Snipe.note(mine.item, not ahead and "First in line. The next seller sells to you"
                            or Logic.ceiling(Snipe.waited(mine.item)) < Logic.HIGH and "The top buyer offers " .. Logic.short(book.Bid) .. ". Going up step by step"
                            or "Others pay more than the usual price. Waiting for a cheaper seller", ahead and "warn" or "good")
                    end
                    Snipe.since[mine.item] = Snipe.since[mine.item] or os.clock()
                    if book and active() and Logic.rebid(mine, book, Snipe.waited(mine.item), os.time()) then
                        Snipe.note(mine.item, mine.how == "take" and "Somebody was faster. Looking again" or "The market moved. Changing the offer", "warn")
                        Snipe.cancel(id)
                    end
                end
            end
        end
    end
    function Snipe.next()
        local busy, list = {}, {}
        for _, mine in pairs(cfg.bids) do busy[mine.item] = true end
        for _, item in ipairs(Game.shop) do
            if cfg.snipe[item.id] and (not Snipe.only or Snipe.only == item.id) and not busy[item.id] and os.clock() > (Snipe.held[item.id] or 0) then table.insert(list, item) end
        end
        Snipe.turn = Snipe.turn + 1
        return list[(Snipe.turn - 1) % math.max(1, #list) + 1]
    end
    function Snipe.try(active, exchange, data, item)
        local target, key = cfg.snipe[item.id], item.buy
        local info = key and Game.Exchange.Parse(key)
        local function hold(seconds, text, tone)
            Snipe.held[item.id] = os.clock() + seconds
            if seconds >= 15 then Snipe.stuck[item.id] = os.clock() end -- cannot be bought for now
            Snipe.note(item.id, text, tone or "warn")
        end
        if not info or not Game.Exchange.IsEnabled(info, exchange.Items, data.paidOk == true) then
            return hold(120, "The Exchange does not take this item")
        end
        Snipe.passes = type(data.passOwn) == "table" and table.clone(data.passOwn) or {}
        if Snipe.owned(item) then return hold(120, "You already own this pass. Nothing is bought") end
        if (cfg.sell[item.id] or 0) > 0 then return hold(15, "Also on your Items to Sell list. Remove it there first") end
        for _, offer in pairs(exchange.Offers) do
            if offer.Side == "sell" and offer.ItemKey == key then return hold(15, "You are selling this item yourself") end
        end
        local limit = exchange.Limits and exchange.Limits[info.Group]
        local room = limit and limit.Limit - limit.Used or exchange.GroupLimits and exchange.GroupLimits[info.Group] or 1
        if room <= 0 then
            return hold(15, "The game allows " .. limit.Limit .. " every " .. tostring(exchange.LimitHours) .. " hours. Waiting")
        end
        local book = Snipe.look(item, target, 1)
        if not book then return hold(10, "No price from the server") end
        Snipe.since[item.id] = Snipe.since[item.id] or os.clock()
        local price, how = Logic.snipe(book, Snipe.waited(item.id))
        if not price then return hold(2, how, "muted") end
        local use = Work.gems() - cfg.snipeKeep
        local count = math.min(how == "take" and item.kind ~= "item" and 1 or target.want, room, math.floor(use / price))
        if count < 1 then
            return hold(15, "Needs " .. Logic.short(price) .. " Gems, " .. Logic.short(math.max(0, use)) .. " can be used")
        end
        if active() then
            Work.run(2.5, function()
                if active() and cfg.snipe[item.id] == target and Work.gems() - price * count >= cfg.snipeKeep then Snipe.place(item, target, count, key, price, how) end
            end)
        end
    end
    function Snipe.step(active)
        local pause = Work.gate(Snipe)
        if pause then return pause end
        if not Snipe.settle(5) then
            cfg.bidding = nil -- the connection was lost before the server took it
            save()
        end
        Snipe.sync()
        if not active() then return 0 end
        local exchange, data = Market.data()
        if exchange.Paused or not exchange.Available then
            Snipe.say("The Exchange is paused by the game", "warn")
            return 10
        end
        Snipe.manage(active)
        if not active() then return 0 end
        exchange, data = Market.data()
        local open = 0
        for _ in pairs(cfg.bids) do open = open + 1 end
        if Snipe.left() == 0 and open == 0 then
            if Snipe.bought == Snipe.before then -- the targets were removed by hand
                Snipe.stop("Stopped, no targets left")
                return 0
            end
            notify("All Bought", "Every item on your Snipe list was bought.", 6)
            Snipe.stop("Done, everything was bought", "good")
            return 0
        end
        local free = (tonumber(exchange.SlotCap) or 0) - (tonumber(exchange.SlotsUsed) or 0)
        local item = free > 0 and Snipe.next()
        if open > 0 then
            Snipe.say(open .. (open == 1 and " buy offer" or " buy offers") .. " on the Exchange")
        elseif free <= 0 then
            Snipe.say("No free Exchange slot for the buy offer", "warn")
        else
            Snipe.say("Placing a buy offer")
        end
        if item then Snipe.try(active, exchange, data, item) end
        return item and 0.3 or 1.5
    end
    function Snipe.start()
        Snipe.token = Snipe.token + 1
        Snipe.on = true
        Snipe.held, Snipe.notes, Snipe.since = {}, {}, {}
        Snipe.stuck = {}
        Snipe.before = Snipe.bought
        local token = Snipe.token
        local function active() return Snipe.on and Snipe.token == token and STATE.alive() end
        Snipe.say("Starting")
        STATE.spawn(function()
            while (Snipe.running or Snipe.clearing) and STATE.alive() do task.wait(0.1) end
            Snipe.running = true
            while active() do
                local ok, pause = pcall(Snipe.step, active)
                if not ok then
                    warn("[QBX] snipe: " .. tostring(pause))
                    Snipe.stop("Stopped by an error. Turn it on to try again", "bad")
                end
                Work.pause(active, ok and pause or 1)
            end
            Snipe.running = false
            -- Turned off while an offer was on its way
            if not Snipe.on and next(cfg.bids) then Snipe.clear() end
        end)
    end
    -- A pass that already works on this account
    function Snipe.owned(item) return item.pass ~= nil and Snipe.passes[item.pass] == true end
    -- Usual prices of every item that can be chosen, 50 per question
    function Snipe.preview()
        local data, exchange = rawData(), Market.data()
        Snipe.passes = type(data.passOwn) == "table" and table.clone(data.passOwn) or {}
        for _, item in ipairs(Game.goods) do
            -- Closed by the game, or not allowed in the country of this account
            local ok, open = safe(function() return Game.Exchange.IsEnabled(Game.Exchange.Parse(item.buy), exchange.Items, data.paidOk == true) end)
            item.closed = ok and open == false or nil
        end
        -- The page opens on the passes, so their prices come first
        local keys, list = {}, {}
        for _, from in ipairs({ Game.goods, Game.catalog }) do
            for _, item in ipairs(from) do if item.buy then table.insert(list, item.buy) end end
        end
        for index, key in ipairs(list) do
            table.insert(keys, key)
            if #keys == 50 or index == #list then
                Snipe.ask(keys)
                keys = {}
            end
        end
        ui.dirty = true
    end

    function Gacha.say(text, tone)
        Gacha.status, Gacha.tone = text, tone or "good"
        ui.dirty = true
    end
    function Gacha.stop(text, tone)
        Gacha.on = false
        Gacha.token = Gacha.token + 1
        Gacha.say(text or "Off", tone or "muted")
    end
    -- Costs from the game itself, and the first live limited banner
    function Gacha.look()
        local data = rawData()
        local costs, banner = {}, nil
        local okNow, now = safe(function() return Game.Banner.Now() end)
        for _, entry in pairs(Game.Defs.Banners or {}) do
            local ok, isLive = safe(Game.Defs.BannerLive, entry, okNow and now or os.time())
            if ok and isLive and not banner then banner = entry end
        end
        local ok, cost = safe(Game.Defs.SummonCost, data, Logic.STANDARD)
        costs.standard = ok and tonumber(cost) or nil
        if banner then
            ok, cost = safe(Game.Defs.SummonCost, data, Logic.LIMITED, nil, nil, banner)
            costs.limited = ok and tonumber(cost) or nil
        end
        local gems = Work.gems()
        Gacha.costs, Gacha.banner, Gacha.gems = costs, banner, gems
        return costs, banner, gems
    end
    function Gacha.count(results)
        local found = {}
        for _, pull in ipairs(type(results) == "table" and results or {}) do
            local key = type(pull) == "table" and pull.key
            local ok, rarity = safe(Game.Defs.RarityOf, key)
            local name = key and ok and rarity and rarity.name
            if name == "Secret" or name == "Divine" then found[key] = { name, (found[key] and found[key][2] or 0) + 1 } end
        end
        for key, info in pairs(found) do
            local item = nil
            for _, entry in ipairs(Game.catalog) do
                if entry.char == key then item = entry.id end
            end
            Gacha.best = Gacha.best + info[2]
            Work.list(Gacha.log, { item = item, name = nice(Game.Defs.Chars[key] and Game.Defs.Chars[key].name or key), text = info[1] .. (info[2] > 1 and ", " .. info[2] .. "x" or ""), tone = "good" })
            notify(info[1] .. " Fighter", "You summoned " .. nice(Game.Defs.Chars[key] and Game.Defs.Chars[key].name or key) .. ".", 6)
        end
    end
    function Gacha.step(active)
        if Work.busy then
            return 0.3
        elseif Work.blocked() then
            Gacha.say("Waiting for the trade to end", "muted")
            return 1
        end
        local costs, banner, gems = Gacha.look()
        if not costs.standard then
            Gacha.stop("The summon price could not be read", "bad")
            return 0
        end
        local pick = Logic.summon(cfg.summonMode, gems, cfg.keepGems, costs, Gacha.turn)
        if not pick then
            if cfg.summonMode == "limited" and not costs.limited then
                Gacha.say("No limited banner is live now", "warn")
            else
                Gacha.say("Waiting for Gems, " .. Logic.short(cfg.keepGems) .. " are kept", "warn")
            end
            return 4
        end
        local pulls, cost = pick == "limited" and Logic.LIMITED or Logic.STANDARD, costs[pick]
        local featured = nil
        if pick == "standard" then
            local ok, key = safe(function() return Game.Banner.FeaturedNow() end)
            featured = ok and key or nil
        end
        Gacha.say((pick == "limited" and "Limited x10" or "Standard x50") .. ", " .. Logic.short(math.max(0, gems - cfg.keepGems)) .. " Gems left to use")
        local wait = 1
        Work.run(0.8, function()
            if not active() or Work.gems() - cost < cfg.keepGems then return end
            Work.spend(cost)
            local reply = Work.invoke("Roll", pulls, pick == "limited" and banner.id or nil, nil, featured, "normal")
            if type(reply) == "table" and reply.ok then
                Gacha.fails = 0
                Gacha.turn = Gacha.turn + 1
                Gacha.pulls = Gacha.pulls + pulls
                Gacha.spent = Gacha.spent + cost
                Gacha.count(reply.results)
                return
            end
            Gacha.fails = Gacha.fails + 1
            local message = type(reply) == "table" and tostring(reply.msg or "The server said no") or "No answer from the server"
            wait = 5
            if Gacha.fails >= 3 then
                Gacha.stop("Stopped: " .. message, "warn")
            else
                Gacha.say(message, "warn")
            end
        end)
        return wait + (pulls == Logic.STANDARD and 1 or 0)
    end
    function Gacha.start()
        Gacha.token = Gacha.token + 1
        Gacha.on = true
        Gacha.fails = 0
        local token = Gacha.token
        local function active() return Gacha.on and Gacha.token == token and STATE.alive() end
        Gacha.say("Starting")
        STATE.spawn(function()
            while Gacha.running and STATE.alive() do task.wait(0.1) end
            Gacha.running = true
            while active() do
                local ok, pause = pcall(Gacha.step, active)
                if not ok then
                    warn("[QBX] summon: " .. tostring(pause))
                    Gacha.stop("Stopped by an error. Turn it on to try again", "bad")
                end
                Work.pause(active, ok and pause or 1)
            end
            Gacha.running = false
        end)
    end

    -- =========================================================================
    -- Elemental Rush: plan the line-up, prepare it, then fight until it is turned off
    -- =========================================================================
    Rush.STEPS = {
        { "join", "Fighters from the Bag" }, { "lock", "Units protected" }, { "level", "Fighter levels" }, { "awaken", "Awakening" },
        { "grade", "Grades" }, { "crest", "Crests" }, { "wear", "Gear equipped" }, { "gear", "Gear upgrades" }, { "forge", "Gear reforged to A" }, { "limit", "Limit breaks" }, { "pet", "Pet" }, { "food", "Meal" },
    }
    function Rush.say(text, tone)
        Rush.status, Rush.tone = text, tone or "good"
        ui.dirty = true
    end
    function Rush.stop(text, tone)
        Rush.on = false
        Rush.token = Rush.token + 1
        Rush.phase = nil
        Rush.final = { text or "Off", tone or "muted" }
        Rush.say(Rush.final[1], Rush.final[2])
    end
    function Rush.boss(id) return Game.Elem.Bosses[id] end
    function Rush.chosen()
        local list = {}
        for _, id in ipairs(Game.Elem and Game.Elem.List or {}) do
            if cfg.rushBosses[id] then table.insert(list, id) end
        end
        return list
    end
    function Rush.keyCount(data)
        local ok, count = safe(Game.Pets.Eggs, data, "ekey")
        return ok and tonumber(count) or 0
    end
    -- Free wins left today, and whether this boss can still give a win
    function Rush.wins(id, data)
        local ok, left = safe(Game.Elem.WinsLeft, data, id, data.day)
        left = ok and tonumber(left) or 0
        return left, left > 0 or cfg.rushKeys and Rush.keyCount(data) > 0
    end
    -- Waits until the data shows what the server answered
    function Rush.settle(check, seconds)
        local limit = os.clock() + (seconds or 3)
        while os.clock() < limit do
            local ok, done = pcall(check)
            if ok and done then return true end
            task.wait(0.05)
        end
        return false
    end
    -- Gives the game a frame now and then, so planning is never felt
    function Rush.breathe()
        if os.clock() - (Rush.frame or 0) > 0.006 then
            task.wait()
            Rush.frame = os.clock()
        end
    end

    -- ---------------------------------------------------------------- planning
    -- The only boss that lets this fighter in
    function Rush.foe(key)
        for _, id in ipairs(Game.Elem.List) do
            if Game.Elem.Allowed(id, key, Game.Elements) then return id end
        end
    end
    function Rush.learned()
        local learn = cfg.rushLearn
        if learn.v ~= 4 then -- measured in another way before
            table.clear(learn)
            learn.v = 4
        end
        for _, name in ipairs({ "fighter", "hit", "drain", "frail" }) do
            if type(learn[name]) ~= "table" then learn[name] = {} end
        end
        return learn
    end
    -- What every team did against this boss. A lost fight counts for a day, or until its fighters get stronger
    function Rush.teams(id)
        local learn = Rush.learned()
        if type(learn.teams) ~= "table" then learn.teams = {} end
        if type(learn.teams[id]) ~= "table" then learn.teams[id] = {} end
        for key, entry in pairs(learn.teams[id]) do
            if type(entry) ~= "table" or type(entry.n) ~= "number" or type(entry.won) ~= "number" or type(entry.left) ~= "number" or not Logic.proven(entry) and os.time() - (tonumber(entry.at) or 0) > 86400 then learn.teams[id][key] = nil end
        end
        return learn.teams[id]
    end
    function Rush.against(id)
        local learn = Rush.learned()
        return { hp = (Game.Elem.Stats(id)), guard = Rush.guard(id), skill = learn.hit[id], drain = learn.drain[id], frail = learn.frail }
    end
    -- Win rate of the last 20 fights against a boss. 1 is a win, 0 a loss, the newest at the end
    function Rush.history(id)
        local learn = Rush.learned()
        if type(learn.recent) ~= "table" then learn.recent = {} end
        if type(learn.recent[id]) ~= "string" then
            -- Fights from before this was counted
            local best = nil
            for _, entry in pairs(Rush.teams(id)) do if entry.won > 0 and (not best or entry.won > best.won) then best = entry end end
            learn.recent[id] = best and string.sub(string.rep("0", best.n - best.won) .. string.rep("1", best.won), -20) or ""
        end
        return learn.recent[id]
    end
    function Rush.score(id, won)
        Rush.learned().recent[id] = string.sub(Rush.history(id) .. (won and "1" or "0"), -20)
    end
    function Rush.rate(id)
        local text = Rush.history(id)
        local _, won = string.gsub(text, "1", "")
        return { won = won, n = #text, value = #text > 0 and won / #text or nil }
    end
    function Rush.stronger(key)
        local id = Rush.foe(key)
        for team, entry in pairs(id and Rush.teams(id) or {}) do
            -- Only teams with this fighter get a fresh start, and they keep the gear that worked best
            if not Logic.proven(entry) and table.find(string.split(team, ","), key) then
                entry.n, entry.won, entry.best = 0, 0, nil
            end
        end
        if id then Rush.streak[id], Rush.rest[id] = nil, nil end
    end
    -- bonus: what the team gives this fighter, see Rush.bonuses
    function Rush.unit(sim, key, bonus)
        local evo = Game.Defs.KitEvo(sim, key)
        local stats = Game.Meta.FighterStats(sim, key, nil, nil, bonus)
        local char, kit = Game.Defs.Chars[key], Game.Equip.UnitPv(sim, key, evo)
        local unit = Logic.fighter(stats, kit, char.class)
        unit.key, unit.power, unit.plain = key, Game.Meta.Power(stats), unit.hit
        if bonus then unit.aura = 0 end -- already in the stats
        local foe = Rush.foe(key)
        if foe then
            local trait = Rush.boss(foe).trait
            unit.hit = unit.hit * Logic.skill(Rush.learned(), foe, key)
            unit.control = Logic.control(stats, kit, evo and char.evolved or char.base, Game.Status.Defs, trait and trait.immune)
            unit.helps = Logic.press({ unit }) > 1.15
        end
        return unit
    end
    -- Auras and Team-Ups of these fighters together: { [key] = bonus stats }
    function Rush.bonuses(sim, keys)
        local list, map = {}, {}
        for _, key in ipairs(keys) do
            local evo = Game.Defs.KitEvo(sim, key)
            local kit = Game.Equip.UnitPv(sim, key, evo)
            table.insert(list, { key = key, evo = evo, aura = kit and kit.aura })
        end
        local bonuses = Game.Meta.TeamBonuses(list)
        for index, item in ipairs(list) do map[item.key] = bonuses[index] end
        return map
    end
    -- 2 Divine, 1 Secret, 0 all others
    function Rush.tier(key)
        local rarity = Game.Defs.RarityOf(key)
        return rarity and (rarity.name == "Divine" and 2 or rarity.name == "Secret" and 1) or 0
    end
    -- Rarity of the Crest a fighter has: 0 none, 3 Legendary, 4 Mythic, 5 Secret
    function Rush.crestOf(data, key)
        local def = Game.Crests and type(data.crests) == "table" and Game.Crests.Defs[data.crests[key] or ""]
        return def and def.r or 0
    end
    -- How far a fighter can be raised with what is left: level, awaken, cost
    function Rush.growth(data, key, left, owned)
        local level, cap = 1, 80
        if data.owned[key] ~= nil then level, cap = Game.Defs.LevelOf(data, key) end
        local goal = { level = level, from = level, xp = 0, gems = 0, stones = 0 }
        if not cfg.rushUpgrade then return goal end
        if data.owned[key] ~= nil and cap < 80 and not (data.evo and data.evo[key]) then
            local need = Game.Defs.AwakenReq(key)
            local okWait, wait = safe(function() return Game.Defs.AwakenWait and Game.Defs.AwakenWait(key) end)
            local medal = not need.medal or (data.medals and tonumber(data.medals[key]) or 0) >= need.medal
            local gems, stones = not need.medal and not need.stones and tonumber(need.gems) or 0, tonumber(need.stones) or 0
            if medal and okWait and not wait and gems <= left.gems and stones <= left.stones then
                goal.awaken, goal.gems, goal.stones = need.level, gems, stones
                cap = 80
            end
        end
        for now = level, cap - 1 do
            local cost = Game.Balance.XpToNext(now)
            if goal.xp + cost > left.xp then break end
            goal.xp, goal.level = goal.xp + cost, now + 1
        end
        if goal.awaken and goal.level < goal.awaken then goal.awaken, goal.gems, goal.stones = nil, 0, 0 end
        return goal
    end
    -- Fighters that are away on tavern jobs cannot fight. A finished job sets them free, collected or not
    function Rush.away(data)
        local away = {}
        for _, run in pairs(type(data.tav) == "table" and type(data.tav.run) == "table" and data.tav.run or {}) do
            for _, key in ipairs(type(run) == "table" and type(run.f) == "table" and run.f or {}) do
                away[key] = not Game.Tavern or Game.Tavern.IsAway(data, key) or nil
            end
        end
        return away
    end
    -- The whole line-up for the chosen bosses. Changes nothing in the game.
    -- Each boss lets only one element in, so the teams never share a fighter or a piece of gear
    function Rush.think(bosses)
        local data, began = rawData(), os.clock()
        local sim = table.clone(data)
        for _, name in ipairs({ "owned", "lv", "evo", "equip", "gear", "baseForm", "crests" }) do
            sim[name] = table.clone(type(data[name]) == "table" and data[name] or {})
        end
        local scrolls = type(data.scrolls) == "table" and data.scrolls or {}
        local left = { gems = math.max(0, Work.gems() - cfg.rushGems), stones = tonumber(data.awakenStones) or 0, xp = 0 }
        for id, info in pairs(Game.Balance.ScrollById) do left.xp = left.xp + (tonumber(scrolls[id]) or 0) * info.xp end
        local plan = { teams = {}, goal = {}, order = {}, power = {}, odds = {}, reach = {}, gems = 0, stones = 0, at = os.time(), now = {} }
        local crests = cfg.rushCrests and (tonumber(data.crestTokens) or 0) >= 500
        local away, startGems = Rush.away(data), left.gems

        -- Fighters are compared with the best gear on, not with what they happen to wear now:
        -- otherwise a strong new fighter without gear looks weak
        local models = {}
        for id, piece in pairs(data.gear) do
            local def = Game.Equip.Defs[piece.t]
            if def then
                local rank = (tonumber(piece.r) or 0) * 10 + (table.find(Game.Equip.Grades, Game.Equip.Grade(piece)) or 0)
                local model = models[piece.t]
                if not model or rank > model.rank or rank == model.rank and id < model.id then
                    models[piece.t] = { id = id, rank = rank, name = Game.Meta.GearName(piece) }
                end
            end
        end
        local samples = {}
        for _, model in pairs(models) do table.insert(samples, model) end
        table.sort(samples, function(a, b) return a.rank > b.rank or a.rank == b.rank and a.id < b.id end)
        for index = #samples, 9, -1 do samples[index] = nil end
        for _, model in ipairs(samples) do
            sim.gear[model.id] = table.clone(data.gear[model.id])
            if cfg.rushUpgrade then sim.gear[model.id].l = math.max(tonumber(data.gear[model.id].l) or 0, Game.Meta.GearMaxLevel) end
        end
        local function fitted(key)
            local wearing, unit, first = { "", "" }, nil, nil
            sim.equip[key] = wearing
            unit = Rush.unit(sim, key)
            for slot = 1, Game.Meta.GearSlots do
                local best = nil
                for _, model in ipairs(samples) do
                    if model.name ~= first then
                        local try = table.clone(wearing)
                        try[slot] = model.id
                        sim.equip[key] = try
                        local other = Rush.unit(sim, key)
                        if Logic.solo(other) > Logic.solo(unit) then unit, best = other, model end
                    end
                end
                if not best then break end
                wearing[slot], first = best.id, best.name
                Rush.breathe()
            end
            return unit
        end

        local ranks = {}
        for _, id in ipairs(bosses) do
            local units = {}
            local function offer(key, copies)
                if away[key] or not Game.Defs.Chars[key] or not Game.Elem.Allowed(id, key, Game.Elements) then return end
                local goal = Rush.growth(data, key, left)
                local grade = tonumber(data.owned[key])
                -- Copies in the Bag: the first one joins, every further one is +1 grade
                goal.use = not grade and 1 or 0
                if cfg.rushBag == "max" and copies > 0 then
                    goal.use = math.min(copies, (grade and 0 or 1) + Game.Balance.MaxGrade - (grade or 0))
                end
                -- While it runs, only what the start question named
                if Rush.on then goal.use = math.min(goal.use, Rush.allowed[key] or 0) end
                if not grade and goal.use < 1 then return end
                goal.grade = (grade or -1) + goal.use
                local dupes = data.dupes and tonumber(data.dupes[key]) or 0
                if grade and cfg.rushUpgrade and dupes > 0 then
                    goal.dupes = math.min(dupes, math.max(0, Game.Balance.MaxGrade - goal.grade))
                    goal.grade = goal.grade + goal.dupes
                end
                sim.owned[key], sim.lv[key] = goal.grade, goal.level
                if goal.awaken then sim.evo[key] = true end
                -- A Legendary Crest is rolled for everybody, so nobody is ahead only for having one
                if crests and Rush.crestOf(data, key) < 3 then sim.crests[key] = "crest_susanoo" end
                local unit = fitted(key)
                unit.goal, unit.wears = goal, sim.equip[key]
                -- A star that cannot be raised now would only take the place of a stronger fighter
                unit.tier = goal.level >= 40 and Rush.tier(key) or 0
                table.insert(units, unit)
                Rush.breathe()
            end
            local bag = {}
            for _, item in ipairs(Game.catalog) do
                if item.kind == "egg" and item.char then
                    bag[item.char] = (bag[item.char] or 0) + (tonumber(Game.Pets.Eggs(data, item.key)) or 0)
                end
            end
            for key in pairs(data.owned) do offer(key, bag[key] or 0) end
            if cfg.rushBag ~= "off" then
                for key, copies in pairs(bag) do
                    if copies > 0 and data.owned[key] == nil then offer(key, copies) end
                end
            end
            -- Partners of a Team-Up are compared too, even when each of them alone is not strong enough
            local here = {}
            for _, unit in ipairs(units) do here[unit.key] = unit end
            for _, duo in ipairs(Game.Passives.TeamUps) do
                local all = true
                for _, key in ipairs(duo.keys) do all = all and here[key] ~= nil end
                if all then for _, key in ipairs(duo.keys) do here[key].paired = true end end
            end
            local known, past = {}, Rush.teams(id)
            local searched = Logic.searched(past)
            local function teamed(pick)
                local keys, list = {}, {}
                for _, unit in ipairs(pick) do table.insert(keys, unit.key) end
                for key, bonus in pairs(Rush.bonuses(sim, keys)) do
                    local parts = {}
                    for name, value in pairs(bonus) do table.insert(parts, name .. value) end
                    table.sort(parts)
                    local mark = key .. table.concat(parts, " ")
                    if not known[mark] then
                        known[mark] = #parts == 0 and here[key] or Rush.unit(sim, key, bonus)
                        Rush.breathe()
                    end
                    table.insert(list, known[mark])
                end
                return list
            end
            local team = Logic.best(units, Game.Elem.TeamSize, Rush.against(id), teamed, function(pick)
                local keys = {}
                for _, unit in ipairs(pick) do table.insert(keys, unit.key) end
                return Logic.trust(past, keys, searched)
            end)
            local keys, inTeam = {}, {}
            for _, unit in ipairs(team) do
                table.insert(keys, unit.key)
                inTeam[unit.key] = true
            end
            -- Back to the truth for everybody, then raise the team in order of strength
            for _, unit in ipairs(units) do
                sim.crests[unit.key] = data.crests and data.crests[unit.key]
                sim.equip[unit.key] = data.equip and data.equip[unit.key]
                sim.owned[unit.key], sim.lv[unit.key], sim.evo[unit.key] = data.owned[unit.key], data.lv and data.lv[unit.key], data.evo and data.evo[unit.key]
            end
            local strong = table.clone(team)
            table.sort(strong, Logic.ahead)
            for _, unit in ipairs(strong) do
                table.insert(ranks, unit)
                local key, old = unit.key, unit.goal
                local goal = Rush.growth(data, key, left)
                goal.use, goal.grade, goal.dupes = old.use, old.grade, old.dupes
                left.gems, left.stones, left.xp = left.gems - goal.gems, left.stones - goal.stones, left.xp - goal.xp
                plan.stones = plan.stones + goal.stones
                plan.goal[key], goal.wears = goal, unit.wears
                sim.owned[key], sim.lv[key] = goal.grade, goal.level
                if goal.awaken then sim.evo[key] = true end
                if crests and Rush.crestOf(data, key) < 3 then sim.crests[key] = "crest_susanoo" end
            end
            plan.teams[id] = keys
        end
        -- One order for everything that follows: gear, Crests and upgrades go to Divine and Secret first
        table.sort(ranks, Logic.ahead)
        for _, unit in ipairs(ranks) do table.insert(plan.order, unit.key) end

        -- Gear. Pieces of the own active team stay there, unless that fighter is in a line-up too
        local kept, smith = {}, type(data.smithPending) == "table" and data.smithPending.id or nil
        for _, key in ipairs(type(data.team) == "table" and data.team or {}) do
            if not plan.goal[key] then
                for _, id in ipairs(data.equip and data.equip[key] or {}) do kept[id] = true end
            end
        end
        local pieces = {}
        for id, piece in pairs(data.gear) do
            if id ~= smith and not kept[id] and Game.Equip.Defs[piece.t] then
                local raised = piece
                if cfg.rushUpgrade and (tonumber(piece.l) or 0) < Game.Meta.GearMaxLevel then
                    raised = table.clone(piece)
                    raised.l = Game.Meta.GearMaxLevel
                end
                sim.gear[id] = raised
                table.insert(pieces, { id = id, name = Game.Meta.GearName(piece) })
            end
        end
        table.sort(pieces, function(a, b) return a.id < b.id end)
        -- Two bosses are never fought at the same time, so every team gets the best pieces. They change hands before a fight
        for _, key in ipairs(plan.order) do sim.equip[key] = plan.goal[key].wears or { "", "" } end
        local taken, mine, paid, turns = {}, {}, {}, {}
        for id, keys in pairs(plan.teams) do
            for _, key in ipairs(plan.order) do if table.find(keys, key) then table.insert(turns, { id, key, keys }) end end
        end
        for _, turn in ipairs(turns) do
            local boss, key, keys = turn[1], turn[2], turn[3]
            mine[boss] = mine[boss] or {}
            local taken, foe, list, place = mine[boss], Rush.against(boss), {}, 0
            local same, harder = Logic.outfit(Rush.teams(boss)[Logic.teamKey(keys)])
            same = same and same[key]
            foe.drain = (foe.drain or Logic.DRAIN) * harder
            local bonus = Rush.bonuses(sim, keys)
            for index, other in ipairs(keys) do
                list[index] = Rush.unit(sim, other, bonus[other])
                if other == key then place = index end
            end
            local function value()
                list[place] = Rush.unit(sim, key, bonus[key])
                return Logic.team(list, foe)
            end
            sim.equip[key] = { "", "" }
            local worn, wearing, first = {}, { "", "" }, nil
            for _, id in ipairs(data.equip and data.equip[key] or {}) do worn[id] = true end
            for slot = 1, Game.Meta.GearSlots do
                local best, score = nil, value()
                local kind, there = same and same[slot], false
                for _, piece in ipairs(kind and pieces or {}) do
                    there = there or not taken[piece.id] and piece.name ~= first and data.gear[piece.id].t == kind
                end
                if not there then kind = nil end
                if kind then score = -1 end
                for _, piece in ipairs(pieces) do
                    if not taken[piece.id] and piece.name ~= first and (not kind or data.gear[piece.id].t == kind) then
                        wearing[slot] = piece.id
                        sim.equip[key] = table.clone(wearing)
                        local value = value() * (worn[piece.id] and 1.01 or 1)
                        if value > score then best, score = piece, value end
                        Rush.breathe()
                    end
                end
                wearing[slot] = best and best.id or ""
                sim.equip[key] = table.clone(wearing)
                if best then
                    taken[best.id] = key
                    first = best.name
                end
            end
            plan.goal[key].gear = {}
            for _, id in ipairs(wearing) do
                if id ~= "" then
                    table.insert(plan.goal[key].gear, id)
                    -- What the upgrades cost. Without enough Gems the piece stays as it is
                    local piece, cost = data.gear[id], 0
                    for level = tonumber(piece.l) or 0, Game.Meta.GearMaxLevel - 1 do
                        cost = cost + Game.Meta.UpgradeCost({ t = piece.t, r = piece.r, s = piece.s, l = level })
                    end
                    if paid[id] then cost = 0 end
                    if cfg.rushUpgrade and cost <= left.gems then
                        left.gems, paid[id] = left.gems - cost, true
                    else
                        sim.gear[id] = piece
                    end
                end
            end
        end

        for _, ids in pairs(mine) do for id, key in pairs(ids) do taken[id] = key end end
        -- Limit breaks use up other copies of the same piece: only spare ones, the plainest first,
        -- never locked, worn or high grade, and never more than the start question named
        plan.breaks = 0
        if cfg.rushBreak and cfg.rushUpgrade and Game.inv then
            local most, used = Rush.on and (Rush.allowed.breaks or 0) or math.huge, {}
            for _, key in ipairs(plan.order) do
                plan.goal[key].limit = {}
                for _, id in ipairs(plan.goal[key].gear) do
                    local piece, copies = data.gear[id], {}
                    local item, level = Game.byId["gear:" .. piece.t], tonumber(sim.gear[id].l) or 0
                    for _, unit in ipairs(item and Game.inv.items[item.id].units or {}) do
                        if level + #copies < Game.Meta.GearBreakMax and level >= Game.Meta.GearMaxLevel and plan.breaks < most
                            and not taken[unit.id] and not used[unit.id] and not Logic.top("gear", unit.grade, unit.shiny) then
                            used[unit.id] = true
                            table.insert(copies, unit.id)
                            plan.breaks = plan.breaks + 1
                        end
                    end
                    if #copies > 0 then
                        plan.goal[key].limit[id] = copies
                        sim.gear[id] = table.clone(sim.gear[id])
                        sim.gear[id].l = level + #copies
                    end
                end
            end
        end

        -- The pet helps every team, so one pet is chosen for all of them
        local function total()
            local sum = 0
            for id, keys in pairs(plan.teams) do
                local units = {}
                local bonus = Rush.bonuses(sim, keys)
                for _, key in ipairs(keys) do table.insert(units, Rush.unit(sim, key, bonus[key])) end
                sum = sum + math.sqrt(math.max(0, Logic.team(units, Rush.against(id))))
                Rush.breathe()
            end
            return sum
        end
        if next(plan.goal) then
            local function rarity(id)
                local pet = data.petBag and data.petBag[id]
                local def = pet and Game.Pets.Def(pet.k)
                return def and tonumber(def.rarity) or 0
            end
            local best, score = data.petId, data.petId and total() * (1.01 + rarity(data.petId) * 0.02) or 0
            for id, pet in pairs(data.petBag or {}) do
                if id ~= data.petId and Game.Pets.Def(pet.k) then
                    sim.petId = id
                    local value = total() * (1 + rarity(id) * 0.02)
                    if value > score or value == score and best ~= data.petId and id < best then best, score = id, value end
                end
            end
            sim.petId, plan.pet = best, best
        end
        for id, keys in pairs(plan.teams) do
            local units = {}
            sim.team, plan.now[id] = keys, {}
            plan.power[id] = Game.Meta.TeamPower(sim)
            local bonus = Rush.bonuses(sim, keys)
            for _, key in ipairs(keys) do
                local unit = Rush.unit(sim, key, bonus[key])
                plan.now[id][key] = unit.power
                table.insert(units, unit)
            end
            plan.odds[id], plan.reach[id] = Logic.forecast(units, Rush.against(id))
        end
        plan.gems, plan.took = startGems - left.gems, os.clock() - began
        return plan
    end
    -- Everything the plan depends on, as text: a change makes a new plan
    function Rush.wish()
        local parts = { cfg.rushBag, tostring(cfg.rushUpgrade), tostring(cfg.rushGems), tostring(cfg.rushCrests), tostring(cfg.rushBreak), tostring(cfg.rushForge) }
        for _, id in ipairs(Rush.chosen()) do table.insert(parts, id) end
        return table.concat(parts, "|")
    end
    -- The line-up that is shown before the switch is turned on
    function Rush.preview(force)
        if Rush.on or Rush.running or Rush.thinking or not Game.Elem then return end
        local wish = Rush.wish()
        if not force and Rush.plan and Rush.wished == wish and os.clock() - Rush.planned < 45 then return end
        Rush.thinking = true
        local ok, plan = pcall(Rush.think, Rush.chosen())
        Rush.thinking = false
        if ok and not Rush.on then
            Rush.plan, Rush.wished, Rush.planned = plan, wish, os.clock()
            Rush.dress(plan)
        elseif not ok then
            warn("[QBX] line-up: " .. tostring(plan))
            Rush.planned = os.clock()
        end
        ui.dirty = true
    end
    -- Names and pictures of everything in a plan, as plain values for the painter
    function Rush.dress(plan)
        local data, view = rawData(), {}
        local pet, meal = plan.pet and data.petBag and data.petBag[plan.pet], nil
        pet = pet and (Game.byId["pet:" .. pet.k] or Game.picture({ name = Game.Pets.Def(pet.k).name }, pet.k))
        local eaten, left = Game.Ramen.Meal(data)
        local eating = eaten ~= nil and (tonumber(left) or 0) > 60
        for _, food in ipairs(Rush.MEALS) do
            meal = meal or (Game.Ramen.Food(data, food) > 0 or Game.Ramen.MaxCook(data, food) > 0) and nice(Game.Ramen.MealById[food].name) or nil
        end
        if eating then meal = type(eaten) == "table" and eaten.name and nice(eaten.name) or "Active meal" end
        for id, keys in pairs(plan.teams) do
            local team = { pet = pet, meal = meal, power = plan.power[id] or 0, past = Rush.teams(id)[Logic.teamKey(keys)], units = {} }
            for _, key in ipairs(keys) do
                local goal, char = plan.goal[key], Game.Defs.Chars[key]
                local rarity = Game.Defs.RarityOf(key)
                local unit = {
                    key = key, name = nice(char.name or key), level = goal.level, from = goal.from, use = goal.use, grade = goal.grade, class = char.class, tier = Rush.tier(key),
                    power = plan.now[id][key], item = Game.picture({ rarity = rarity and rarity.name }, key, true), gear = {},
                }
                local crest = Game.Crests.Defs[type(data.crests) == "table" and data.crests[key] or ""]
                unit.crest = crest and nice(crest.name) or nil
                for _, gid in ipairs(goal.gear or {}) do
                    local piece = data.gear[gid]
                    if piece then
                        local item = Game.byId["gear:" .. piece.t] or Game.picture({ name = Game.Meta.GearName(piece) }, piece.t)
                        table.insert(unit.gear, item)
                    end
                end
                table.insert(team.units, unit)
            end
            view[id] = team
        end
        plan.view = view
        -- What the preparation still has to do, in words. Nothing for a group means it is ready
        local todo, levels, wakes, joins, ups, crests, reforge, seenGear = {}, 0, 0, 0, 0, 0, 0, {}
        for _, key in ipairs(plan.order) do
            local goal = plan.goal[key]
            levels, wakes, joins = levels + math.max(0, goal.level - goal.from), wakes + (goal.awaken and 1 or 0), joins + goal.use + (goal.dupes or 0)
            if data.owned[key] == nil or Rush.crestOf(data, key) < 3 then crests = crests + 1 end
            for _, gid in ipairs(goal.gear or {}) do
                local piece = data.gear[gid]
                if piece and not seenGear[gid] then
                    seenGear[gid] = true
                    ups = ups + math.max(0, Game.Meta.GearMaxLevel - (tonumber(piece.l) or 0))
                    local grade = Game.Equip.Grade(piece)
                    if grade and not Game.Equip.GradeReached(grade, { id = "A" }) then reforge = reforge + 1 end
                end
            end
        end
        local function add(name, count, one, many) if count > 0 and not todo[name] then todo[name] = count .. " " .. (count == 1 and one or many) end end
        add("Fighters", joins, "copy from Bag", "copies from Bag")
        add("Fighters", levels, "level", "levels")
        add("Fighters", wakes, "awakening", "awakenings")
        add("Gear", ups + plan.breaks, "upgrade", "upgrades")
        add("Reforge", reforge, "piece to grade A", "pieces to grade A")
        add("Crests", crests, "to roll", "to roll")
        if plan.pet and plan.pet ~= data.petId then todo.Pet = "Will be equipped" end
        if not eating then todo.Meal = meal and "Will be eaten" or "No ingredients" end
        plan.todo = todo
    end

    -- ------------------------------------------------------------- preparation
    -- One request that changes units. Waits for trades, because those compare the inventory
    function Rush.act(active, name, ...)
        local args, reply = table.pack(...), nil
        while active() and Work.blocked() do
            Rush.say("Waiting for the trade to end", "muted")
            task.wait(0.3)
        end
        if not active() then return nil end
        Work.run(0.12, function()
            if active() then reply = Work.invoke(name, table.unpack(args, 1, args.n)) end
        end)
        if type(reply) == "table" and reply.ok then return reply end
        Rush.refused = type(reply) == "table" and tostring(reply.msg or "The server said no") or "No answer from the server"
        return nil
    end
    function Rush.mark(name, done, total, tone)
        Rush.steps[name] = { done = done, total = total, tone = tone }
        ui.dirty = true
    end
    -- Writes down which units must stay. readInventory leaves them out, so neither the Exchange,
    -- nor Send, nor Orders can use them, even after a restart
    function Rush.protect(plan)
        local keep = { gear = {}, pet = {}, egg = {} }
        for key, goal in pairs(plan.goal) do
            for _, id in ipairs(goal.gear or {}) do keep.gear[id] = true end
            if goal.use > 0 then
                for _, item in ipairs(Game.catalog) do
                    if item.kind == "egg" and item.char == key then keep.egg[item.key] = goal.use end
                end
            end
        end
        if plan.pet then keep.pet[plan.pet] = true end
        cfg.rushKeep = keep
        save()
        refresh()
    end
    -- The game's own lock on gear and pets. Only locks that were set here are ever taken off again
    function Rush.lock(active, keep)
        local data, jobs = rawData(), {}
        for _, kind in ipairs({ "gear", "pet" }) do
            local held = kind == "gear" and data.gear or data.petBag or {}
            cfg.rushLocks[kind] = cfg.rushLocks[kind] or {}
            for id in pairs(table.clone(cfg.rushLocks[kind])) do
                if not held[id] then
                    cfg.rushLocks[kind][id] = nil
                elseif not (keep[kind] or {})[id] then
                    table.insert(jobs, { kind, id, false })
                end
            end
            for id in pairs(keep[kind] or {}) do
                if held[id] and not held[id].lk then table.insert(jobs, { kind, id, true }) end
            end
        end
        local failed = 0
        for index, job in ipairs(jobs) do
            if not active() then return end
            Rush.mark("lock", index - 1, #jobs)
            if Rush.act(active, job[1] == "gear" and "Gear" or "Pet", "lock", job[2], job[3]) then
                cfg.rushLocks[job[1]][job[2]] = job[3] or nil
                save()
            else
                failed = failed + 1
            end
        end
        Rush.mark("lock", #jobs - failed, #jobs, failed > 0 and "warn")
    end
    function Rush.levels(active, plan, upto)
        local total, done = 0, 0
        for _, key in ipairs(plan.order) do total = total + math.max(0, plan.goal[key].level - plan.goal[key].from) end
        for _, key in ipairs(plan.order) do
            local goal, stuck = plan.goal[key], 0
            local name = nice(Game.Defs.Chars[key].name or key)
            while active() and stuck < 2 do
                local data = rawData()
                local level = Game.Defs.LevelOf(data, key)
                local target = math.min(goal.level, upto and goal.awaken and upto or 80)
                Rush.mark("level", done + math.max(0, level - goal.from), total)
                if data.owned[key] == nil or level >= target then break end
                local need = -(data.cxp and tonumber(data.cxp[key]) or 0)
                for now = level, target - 1 do need = need + Game.Balance.XpToNext(now) end
                local id, count = Logic.scroll(math.max(1, need), data.scrolls or {})
                if not id then break end
                Rush.say("Preparing line-up: " .. name .. " level " .. level .. " of " .. target)
                local held = tonumber(data.scrolls[id]) or 0
                if Rush.act(active, "Level", "scroll", key, id, count) then
                    stuck = 0
                    Rush.settle(function() return (tonumber(rawData().scrolls[id]) or 0) ~= held end, 2)
                else
                    stuck = stuck + 1
                    task.wait(0.5)
                end
            end
            done = done + math.max(0, Game.Defs.LevelOf(rawData(), key) - goal.from)
        end
        Rush.mark("level", done, total, done < total and not upto and "warn")
    end
    function Rush.prepare(active, plan)
        Rush.phase, Rush.steps = "prepare", {}
        Rush.say("Preparing line-up: protecting its units")
        Rush.protect(plan)

        local joins, joined = 0, 0
        for _, key in ipairs(plan.order) do joins = joins + plan.goal[key].use end
        Rush.mark("join", 0, joins)
        for _, key in ipairs(plan.order) do
            for _ = 1, plan.goal[key].use do
                if not active() then return end
                Rush.say("Preparing line-up: " .. nice(Game.Defs.Chars[key].name or key) .. " joins")
                local before = tonumber(rawData().owned[key])
                if not Rush.act(active, "Level", "secret", key) then
                    notify("Fighter Not Used", nice(Game.Defs.Chars[key].name or key) .. ": " .. tostring(Rush.refused), 6)
                    break
                end
                Rush.settle(function() return tonumber(rawData().owned[key]) ~= before end, 4)
                joined = joined + 1
                Rush.stronger(key)
                Rush.allowed[key] = math.max(0, (Rush.allowed[key] or 0) - 1)
                -- This copy is a fighter now, so one less has to stay in the Bag
                for _, item in ipairs(Game.catalog) do
                    if item.kind == "egg" and item.char == key and cfg.rushKeep.egg[item.key] then
                        local rest = cfg.rushKeep.egg[item.key] - 1
                        cfg.rushKeep.egg[item.key] = rest > 0 and rest or nil
                    end
                end
                plan.goal[key].use = plan.goal[key].use - 1
                save()
                Rush.mark("join", joined, joins)
            end
        end
        Rush.mark("join", joined, joins, joined < joins and "warn")
        refresh()

        Rush.lock(active, cfg.rushKeep)
        -- Up to the awakening first, then the rest of the way
        Rush.levels(active, plan, 60)
        local wakes, woke = 0, 0
        for _, key in ipairs(plan.order) do if plan.goal[key].awaken then wakes = wakes + 1 end end
        Rush.mark("awaken", 0, wakes)
        for _, key in ipairs(plan.order) do
            if not active() then return end
            local goal = plan.goal[key]
            if goal.awaken and Work.gems() - goal.gems >= cfg.rushGems then
                local ok, can = safe(Game.Defs.CanAwaken, rawData(), key)
                if ok and can then
                    Rush.say("Preparing line-up: awakening " .. nice(Game.Defs.Chars[key].name or key))
                    if Rush.act(active, "Evolve", key) then
                        if goal.gems > 0 then Work.spend(goal.gems) end
                        Rush.settle(function() return rawData().evo[key] == true end, 4)
                        woke = woke + 1
                        Rush.stronger(key)
                        Rush.mark("awaken", woke, wakes)
                    end
                end
            end
        end
        Rush.mark("awaken", woke, wakes, woke < wakes and "warn")
        if woke > 0 then Rush.levels(active, plan) end

        local grades, graded = 0, 0
        for _, key in ipairs(plan.order) do grades = grades + (plan.goal[key].dupes or 0) end
        for _, key in ipairs(plan.order) do
            for _ = 1, plan.goal[key].dupes or 0 do
                if not active() then return end
                local before = tonumber(rawData().owned[key])
                if not Rush.act(active, "Level", "dupe", key) then break end
                Rush.settle(function() return tonumber(rawData().owned[key]) ~= before end, 3)
                graded = graded + 1
            end
        end
        Rush.mark("grade", graded, grades, graded < grades and "warn")

        if cfg.rushCrests then Rush.crest(active, plan) else Rush.mark("crest", 0, 0) end
        -- The gear is put on right before each fight, because the teams share it
        if cfg.rushUpgrade then Rush.raise(active, plan) end
        Rush.limits(active, plan)
        Rush.forge(active, plan)
        Rush.feed(active)
        if not active() then return end
        local wanted = plan.pet and rawData().petId ~= plan.pet
        if wanted then
            Rush.say("Preparing line-up: choosing the pet")
            Rush.mark("pet", 0, 1)
            local done = Rush.act(active, "Pet", "equip", plan.pet)
            if done then Rush.settle(function() return rawData().petId == plan.pet end, 3) end
            Rush.mark("pet", done and 1 or 0, 1, not done and "warn")
        else
            Rush.mark("pet", 0, 0)
        end
        refresh()
        return active()
    end
    -- One Crest roll: "hit" (the better Crest is on), "out" (no more rolls), "rolled", or nil when refused.
    -- The game keeps the old Crest until the new one is taken, so nothing good is ever lost
    function Rush.roll(key, goal)
        local data = rawData()
        if (tonumber(data.crestTokens) or 0) < 1 or data.crestPending then return "out" end
        local reply = Work.invoke("Crest", "auto", { key, goal })
        local res = type(reply) == "table" and reply.ok and reply.res
        if type(res) ~= "table" then return nil end
        Rush.rolls = Rush.rolls + 1
        if res.hit then
            if res.pending and res.old then
                -- Fighters that hold the line want endurance, so of the Mythic Crests only Moonlight Miracle helps them
                local class = Game.Defs.Chars[key].class
                local fits = goal ~= 4 or res.crest == "crest_moon" or class == "fighter" or class == "ranged"
                Work.invoke("Crest", fits and "replace" or "keep")
                if not fits then
                    Rush.settle(function() return not rawData().crestPending end, 3)
                    return "rolled"
                end
            end
            Rush.settle(function() return Rush.crestOf(rawData(), key) >= goal end, 3)
            return "hit"
        end
        return res.out and "out" or "rolled"
    end
    -- After a loss the search for Mythic goes on during the fights, so it costs no time
    function Rush.hunt()
        if not cfg.rushCrests or not Rush.crestGoal or os.clock() < (Rush.huntAt or 0) then return end
        -- The game guarantees a Secret Crest after many rolls. Just before that the best fighter gets its turn
        local sure = Game.Crests.Pity - Game.Crests.PityOf(rawData()) <= 10
        for _, key in ipairs(Rush.plan.order) do
            local now = Rush.crestOf(rawData(), key)
            if now == 3 or sure and now < 5 then
                local result = Rush.roll(key, sure and 5 or 4)
                if result == "hit" then
                    Rush.stronger(key)
                    Rush.note(Rush.foe(key), (sure and "Secret" or "Mythic") .. " Crest for " .. nice(Game.Defs.Chars[key].name or key), "good", "Crest")
                elseif result ~= "rolled" then
                    Rush.huntAt = os.clock() + 30
                end
                return
            end
        end
    end
    -- Legendary for everybody before the first fight
    function Rush.crest(active, plan)
        local jobs, done = {}, 0
        for _, key in ipairs(plan.order) do
            local now = Rush.crestOf(rawData(), key)
            if now < 3 then table.insert(jobs, { key, 3, 1500 }) end
        end
        Rush.mark("crest", 0, #jobs)
        if rawData().crestPending then -- a choice of the player is still open
            return Rush.mark("crest", 0, #jobs, #jobs > 0 and "warn")
        end
        for _, job in ipairs(jobs) do
            local key, goal, rolls, fails = job[1], job[2], 0, 0
            local name = nice(Game.Defs.Chars[key].name or key)
            while active() and rolls < job[3] and fails < 3 do
                if rolls % 10 == 0 then Rush.say("Preparing line-up: Legendary Crest for " .. name .. ", roll " .. rolls + 1) end
                local result = Rush.roll(key, goal)
                if result == "hit" or result == "out" then break end
                if result then rolls, fails = rolls + 1, 0 else fails = fails + 1 task.wait(1) end
                task.wait(0.05)
            end
            if Rush.crestOf(rawData(), key) >= goal then done = done + 1 end
            Rush.mark("crest", done, #jobs)
            if not active() then return end
        end
        Rush.mark("crest", done, #jobs, done < #jobs and "warn")
    end
    -- Puts the planned gear on. Checks the data first, so nothing is moved twice
    function Rush.wear(active, plan, keys)
        keys = keys or plan.order
        local jobs, done = 0, 0
        local function missing(key)
            local worn, rest = {}, {}
            for _, id in ipairs(rawData().equip and rawData().equip[key] or {}) do worn[id] = true end
            for _, id in ipairs(plan.goal[key].gear or {}) do if not worn[id] then table.insert(rest, id) end end
            return rest
        end
        for _, key in ipairs(keys) do jobs = jobs + #missing(key) end
        if jobs == 0 then return Rush.mark("wear", 0, 0) end
        Rush.mark("wear", 0, jobs)
        for _, key in ipairs(keys) do
            local goal = plan.goal[key]
            local rest = missing(key)
            if #rest > 0 and rawData().owned[key] ~= nil then
                Rush.say("Preparing line-up: gear for " .. nice(Game.Defs.Chars[key].name or key))
                -- Free the slots that hold something else
                for slot = 1, Game.Meta.GearSlots do
                    local id = rawData().equip and rawData().equip[key] and rawData().equip[key][slot]
                    if id and id ~= "" and not table.find(goal.gear, id) then
                        if not Rush.act(active, "Gear", "unequip", key, slot) then break end
                        Rush.settle(function() return rawData().equip[key][slot] ~= id end, 2)
                    end
                end
                for _, id in ipairs(rest) do
                    if not active() then return end
                    local other, place = Game.Meta.Wearer(rawData(), id)
                    if other and other ~= key then
                        Rush.act(active, "Gear", "unequip", other, place)
                        Rush.settle(function() return Game.Meta.Wearer(rawData(), id) == nil end, 2)
                    end
                    local slots, free = rawData().equip and rawData().equip[key] or {}, nil
                    for slot = 1, Game.Meta.GearSlots do
                        if not free and (slots[slot] == nil or slots[slot] == "") then free = slot end
                    end
                    if free and Rush.act(active, "Gear", "equip", key, free, id) then
                        Rush.settle(function() return Game.Meta.Wearer(rawData(), id) == key end, 2)
                        done = done + 1
                        Rush.mark("wear", done, jobs)
                    end
                end
            end
        end
        Rush.mark("wear", done, jobs, done < jobs and "warn")
    end
    -- Gear to +5 with Gems. Higher levels would use up other copies, so that is never done here
    function Rush.raise(active, plan)
        local total, done, poor, seen = 0, 0, false, {}
        local function level(id) return rawData().gear[id] and tonumber(rawData().gear[id].l) or 99 end
        for _, key in ipairs(plan.order) do
            for _, id in ipairs(plan.goal[key].gear or {}) do
                total, seen[id] = total + (seen[id] and 0 or math.max(0, Game.Meta.GearMaxLevel - level(id))), true
            end
        end
        Rush.mark("gear", 0, total)
        for _, key in ipairs(plan.order) do
            for _, id in ipairs(plan.goal[key].gear or {}) do
                local fails = 0
                while active() and fails < 5 and level(id) < Game.Meta.GearMaxLevel do
                    local piece, before = rawData().gear[id], level(id)
                    local cost = Game.Meta.UpgradeCost(piece)
                    if Work.gems() - cost < cfg.rushGems then
                        poor = true
                        break
                    end
                    Rush.say("Preparing line-up: " .. Game.Meta.GearName(piece) .. " to +" .. before + 1)
                    if Rush.act(active, "Gear", "upgrade", id) then
                        Work.spend(cost)
                        Rush.spent = Rush.spent + cost
                        Rush.settle(function() return level(id) ~= before end, 2)
                        done = done + 1
                        Rush.mark("gear", done, total)
                    else
                        -- "One level at a time": the server wants a short break between levels
                        fails = fails + 1
                        task.wait(1)
                    end
                end
            end
        end
        Rush.mark("gear", done, total, (poor or done < total) and "warn")
    end
    -- Reforges the gear to grade A with ore. The game only keeps a roll that is better, so nothing gets worse
    function Rush.forge(active, plan)
        local jobs, done, listed = {}, 0, {}
        local function short(id)
            local piece = rawData().gear[id]
            local grade = piece and Game.Equip.Grade(piece)
            return grade ~= nil and not Game.Equip.GradeReached(grade, { id = "A" })
        end
        if cfg.rushForge and cfg.rushUpgrade then
            for _, key in ipairs(plan.order) do
                for _, id in ipairs(plan.goal[key].gear or {}) do
                    if short(id) and not listed[id] then listed[id] = true table.insert(jobs, { id, Rush.tier(key) > 0 and 80 or 40 }) end
                end
            end
        end
        Rush.mark("forge", 0, #jobs)
        -- An open choice at the Blacksmith belongs to the player, and the server refuses new rolls until it is made
        if #jobs > 0 and type(rawData().smithPending) == "table" then
            Rush.mark("forge", 0, #jobs, "warn")
            if not Rush.smithTold then
                Rush.smithTold = true
                notify("Reforge Is Waiting", "Choose the old or the new roll at the Blacksmith. Reforging starts at the next preparation.", 8)
            end
            return
        end
        Rush.smithTold = nil
        for _, job in ipairs(jobs) do
            local id, rolls, fails = job[1], 0, 0
            while active() and rolls < job[2] and fails < 3 and short(id) do
                local data = rawData()
                local piece = data.gear[id]
                -- A guaranteed S roll belongs to the player: stop before it is used up
                if (tonumber(data.ore) or 0) < Game.Meta.ReforgeCostOf(piece).ore or Game.Meta.PityOf(data, piece.r) >= Game.Meta.ReforgePity - 2 then break end
                if rolls % 5 == 0 then Rush.say("Preparing line-up: reforging " .. Game.Meta.GearName(piece) .. ", roll " .. rolls + 1) end
                local reply = Rush.act(active, "Gear", "autoreforge", { id, "A" })
                local extra = reply and reply.extra
                if type(extra) ~= "table" then
                    fails = fails + 1
                    task.wait(0.6)
                else
                    rolls, fails = rolls + 1, 0
                    if extra.hit then Rush.settle(function() return not short(id) end, 3) end
                    if extra.hit or extra.out then break end
                end
            end
            if not short(id) then done = done + 1 end
            Rush.mark("forge", done, #jobs)
            if not active() then return end
            if fails >= 3 then break end
        end
        Rush.mark("forge", done, #jobs, done < #jobs and "warn")
    end
    -- One meal is active for an hour. A meal that the player ate is left alone
    Rush.MEALS = { "parfait", "dragonbun", "shavedice", "sushi", "firecurry", "meatbone", "dango", "onigiri" }
    function Rush.feed(active)
        if not cfg.rushFood then return Rush.mark("food", 0, 0) end
        local _, left = Game.Ramen.Meal(rawData())
        if left > 60 then return Rush.mark("food", 1, 1) end
        if os.clock() < (Rush.feedAt or 0) then return end
        Rush.mark("food", 0, 1)
        for _, id in ipairs(Rush.MEALS) do
            local data = rawData()
            if Game.Ramen.Food(data, id) > 0 or Game.Ramen.MaxCook(data, id) > 0 then
                Rush.say("Preparing line-up: " .. nice(Game.Ramen.MealById[id].name:lower()))
                if Game.Ramen.Food(data, id) < 1 and Rush.act(active, "Ramen", "cook", id, 1) then
                    Rush.settle(function() return Game.Ramen.Food(rawData(), id) > 0 end, 3)
                end
                if Game.Ramen.Food(rawData(), id) > 0 and Rush.act(active, "Ramen", "eat", id, false) then
                    Rush.settle(function() return Game.Ramen.Meal(rawData()) ~= nil end, 3)
                    return Rush.mark("food", 1, 1)
                end
                break
            end
        end
        Rush.feedAt = os.clock() + 300
        Rush.mark("food", 0, 1, "warn")
    end
    -- Plain values for the painter: wins, keys, and every protected unit
    function Rush.look()
        local data = rawData()
        local seen, rows = { keys = Rush.keyCount(data), rates = {} }, {}
        for _, id in ipairs(Game.Elem.List) do seen[id], seen.rates[id] = Rush.wins(id, data), Rush.rate(id) end
        for id in pairs(cfg.rushKeep.pet or {}) do
            local pet = data.petBag and data.petBag[id]
            local item = pet and (Game.byId["pet:" .. pet.k] or Game.picture({ name = Game.Pets.Def(pet.k).name }, pet.k))
            if item then table.insert(rows, { item = item, title = item.name, text = id == data.petId and "Equipped pet" or "Pet", value = pet.lk and "Locked" or "Kept", valueTone = "good", order = 1 }) end
        end
        for key, count in pairs(cfg.rushKeep.egg or {}) do
            local item = Game.byId["egg:" .. key]
            if item then table.insert(rows, { item = item, title = item.name, text = count .. (count == 1 and " copy" or " copies") .. " in the Bag", value = "Kept", valueTone = "good", order = 2 }) end
        end
        for id in pairs(cfg.rushKeep.gear or {}) do
            local piece = data.gear[id]
            if piece then
                local name = Game.Meta.GearName(piece)
                local wearer = Game.Meta.Wearer(data, id)
                table.insert(rows, {
                    item = Game.byId["gear:" .. piece.t] or Game.picture({ name = name }, piece.t), title = name .. ((tonumber(piece.l) or 0) > 0 and " +" .. piece.l or ""),
                    text = wearer and "Worn by " .. nice(Game.Defs.Chars[wearer].name or wearer) or "Gear", value = piece.lk and "Locked" or "Kept", valueTone = "good", order = 3, id = id,
                })
            end
        end
        table.sort(rows, function(a, b)
            if a.order ~= b.order then return a.order < b.order end
            if a.text ~= b.text then return a.text < b.text end
            return a.title .. (a.id or "") < b.title .. (b.id or "")
        end)
        Rush.seen, Rush.guards = seen, rows
    end
    -- Past +5: each level uses up the copies that the plan picked
    function Rush.limits(active, plan)
        local total, done = plan.breaks or 0, 0
        Rush.mark("limit", 0, total)
        for _, key in ipairs(plan.order) do
            for id, copies in pairs(plan.goal[key].limit or {}) do
                for _, copy in ipairs(copies) do
                    if not active() then return end
                    local data = rawData()
                    local piece, other = data.gear[id], data.gear[copy]
                    local level = piece and tonumber(piece.l) or 0
                    -- Looked at again right before: a copy may have been sold, worn or locked meanwhile
                    if piece and other and other.t == piece.t and not other.lk and not Game.Meta.Wearer(data, copy)
                        and not cfg.rushKeep.gear[copy] and (Rush.allowed.breaks or 0) > 0 and level >= Game.Meta.GearMaxLevel and level < Game.Meta.GearBreakMax then
                        Rush.say("Preparing line-up: " .. Game.Meta.GearName(piece) .. " to +" .. level + 1)
                        local reply = nil
                        for _ = 1, 3 do
                            reply = reply or active() and Rush.act(active, "Gear", "limit", id, { copy })
                            if reply then break end
                            task.wait(1)
                        end
                        if reply then
                            Rush.allowed.breaks = Rush.allowed.breaks - 1
                            Rush.settle(function() return rawData().gear[copy] == nil end, 3)
                            done = done + 1
                            Rush.mark("limit", done, total)
                        end
                    end
                end
            end
        end
        Rush.mark("limit", done, total, done < total and "warn")
    end
    -- Takes the protection off, only what was locked here
    function Rush.release()
        if Rush.on or Rush.running or Rush.up.running then return notify("Still Running", "Turn off Auto Elemental Rush first.", 5) end
        Rush.running = true
        cfg.rushKeep = {}
        save()
        Rush.lock(function() return STATE.alive() end, {})
        Rush.steps = {}
        Rush.running = false
        refresh()
        notify("Units Released", "The line-up can be sold and sent again.", 5)
    end

    -- ------------------------------------------------------------- Smart Improve
    -- Finds what would make the line-up win more often, shows what it costs, and does it after a yes.
    -- It uses spare copies of gear you own (+5 to +10), copies of fighters in the Bag, and a few purchases
    Rush.up = { on = false, token = 0, status = "Off", tone = "muted", planned = -60, jobs = nil, plan = nil }
    do
        local Up = Rush.up
        -- How fast a stronger line-up wins more often. Fights of the same team end about 20% apart
        Up.SLOPE, Up.MIDDLE = 5, 1.05
        function Up.say(text, tone)
            Up.status, Up.tone = text, tone or "good"
            ui.dirty = true
        end
        local function curve(x) return 1 / (1 + math.exp(-x)) end
        -- Win chance now and with a line-up that is `ratio` times as strong. Real fights count most
        function Up.chance(id, odds, ratio)
            local learn, rate = Rush.learned(), Rush.rate(id)
            local sure = type(learn.sure) == "table" and tonumber(learn.sure[id])
            local guess = sure or curve(Up.SLOPE * math.log(math.max(0.05, odds) / Up.MIDDLE))
            local now = math.clamp((rate.won + 3 * guess) / (rate.n + 3), 0.02, 0.98)
            return now, math.min(0.99, curve(math.log(now / (1 - now)) + Up.SLOPE * math.log(ratio)))
        end
        function Up.priceOf(t)
            local item = Game.byId["gear:" .. t]
            return item and item.buy and Snipe.last[item.buy] or nil, item
        end
        -- Copies that may be used up: not worn by a fighter of any own team, not locked by the player, not S or X. The plainest first.
        -- What an older line-up protected is free again, unless it is in `keep`
        function Up.spares(data, t, keep)
            local list, item = {}, Game.byId["gear:" .. t]
            local smith = type(data.smithPending) == "table" and data.smithPending.id or nil
            local mine, teams = cfg.rushLocks.gear or {}, {}
            for slot, team in pairs(type(data.teams) == "table" and data.teams or {}) do
                if tonumber(slot) ~= cfg.rushSlot.n then for _, key in pairs(type(team) == "table" and team or {}) do teams[key] = true end end
            end
            for _, key in ipairs(type(data.team) == "table" and data.team or {}) do teams[key] = true end
            -- Fighters in no team may still wear gear of an older line-up. Gear changes hands before every fight anyway
            local function busy(id)
                local wearer = Game.Meta.Wearer(data, id)
                return wearer ~= nil and teams[wearer] == true
            end
            for id, piece in pairs(data.gear) do
                if piece.t == t and id ~= smith and not keep[id] and (not piece.lk or mine[id]) and not busy(id) then
                    local grade = Game.Equip.Grade(piece)
                    if not grade or grade.id ~= "S" and grade.id ~= "X" then table.insert(list, { id, tonumber(piece.l) or 0, Game.Equip.Quality(piece) }) end
                end
            end
            table.sort(list, function(a, b)
                if a[2] ~= b[2] then return a[2] < b[2] end
                if a[3] ~= b[3] then return a[3] < b[3] end
                return a[1] < b[1]
            end)
            -- What is waiting to be sold or sent stays
            local wait = item and (cfg.sell[item.id] or 0) + (cfg.plan[item.id] or 0) or 0
            for _ = 1, math.min(wait, #list) do table.remove(list) end
            for index, info in ipairs(list) do list[index] = info[1] end
            return list
        end
        -- How many of this group the game still lets this account buy now
        function Up.room(item)
            local exchange = Market.seen or {}
            local info = item.buy and Game.Exchange and Game.Exchange.Parse(item.buy)
            if not info then return 0, "" end
            local limit = exchange.Limits and exchange.Limits[info.Group]
            return limit and limit.Limit - limit.Used or exchange.GroupLimits and exchange.GroupLimits[info.Group] or 0, info.Group
        end

        function Up.think(base)
            local data = rawData()
            local sim = table.clone(data)
            for _, name in ipairs({ "owned", "lv", "evo", "equip", "gear" }) do sim[name] = table.clone(type(data[name]) == "table" and data[name] or {}) end
            sim.petId = base.pet
            local inUse = {}
            for key, goal in pairs(base.goal) do
                sim.owned[key], sim.lv[key] = goal.grade, goal.level
                if goal.awaken then sim.evo[key] = true end
                sim.equip[key] = { goal.gear[1] or "", goal.gear[2] or "" }
                for _, id in ipairs(goal.gear) do inUse[id] = true end
            end
            local five = Game.Meta.GearMaxLevel
            local function leveled(piece, level)
                local copy = table.clone(piece)
                copy.l = level
                return copy
            end

            -- Pieces that can be worn: the best four of every kind
            local kinds, order = {}, {}
            local active = {}
            for _, key in ipairs(type(data.team) == "table" and data.team or {}) do
                if not base.goal[key] then for _, id in ipairs(data.equip and data.equip[key] or {}) do active[id] = true end end
            end
            for id, piece in pairs(data.gear) do
                if Game.Equip.Defs[piece.t] and not active[id] and (tonumber(piece.r) or 0) >= 4 then
                    local kind = kinds[piece.t]
                    if not kind then
                        kind = { t = piece.t, name = Game.Meta.GearName(piece), list = {} }
                        kinds[piece.t] = kind
                        table.insert(order, kind)
                    end
                    table.insert(kind.list, { id = id, kind = kind, from = math.max(five, tonumber(piece.l) or 0), real = tonumber(piece.l) or 0, quality = Game.Equip.Quality(piece) })
                end
            end
            table.sort(order, function(a, b) return a.t < b.t end)
            local pieces = {}
            for _, kind in ipairs(order) do
                table.sort(kind.list, function(a, b)
                    if a.from ~= b.from then return a.from > b.from end
                    if inUse[a.id] ~= inUse[b.id] then return inUse[a.id] == true end
                    if a.quality ~= b.quality then return a.quality > b.quality end
                    return a.id < b.id
                end)
                kind.spare, kind.price = {}, nil
                for _, id in ipairs(Up.spares(data, kind.t, {})) do kind.spare[id] = true end
                kind.price, kind.item = Up.priceOf(kind.t)
                while #kind.list > 4 do table.remove(kind.list) end
                for _, piece in ipairs(kind.list) do
                    piece.to = piece.from
                    sim.gear[piece.id] = leveled(data.gear[piece.id], piece.from)
                    table.insert(pieces, piece)
                end
            end

            local bosses = {}
            for _, id in ipairs(Game.Elem.List) do
                if base.teams[id] and #base.teams[id] > 0 then table.insert(bosses, { id = id, keys = base.teams[id], foe = Rush.against(id) }) end
            end
            local function forecast(boss)
                local bonus, units = Rush.bonuses(sim, boss.keys), {}
                for index, key in ipairs(boss.keys) do units[index] = Rush.unit(sim, key, bonus[key]) end
                Rush.breathe()
                return (Logic.forecast(units, boss.foe))
            end
            -- The best way to share the pieces in one team. It starts from what is worn now
            local function fit(boss, start)
                local bonus, units, taken = Rush.bonuses(sim, boss.keys), {}, {}
                for index, key in ipairs(boss.keys) do
                    sim.equip[key] = table.clone(start and start[key] or sim.equip[key])
                    for _, id in ipairs(sim.equip[key]) do if id ~= "" then taken[id] = key end end
                end
                for index, key in ipairs(boss.keys) do units[index] = Rush.unit(sim, key, bonus[key]) end
                local score = Logic.forecast(units, boss.foe)
                for _ = 1, 2 do
                    local moved = false
                    for index, key in ipairs(boss.keys) do
                        for slot = 1, Game.Meta.GearSlots do
                            local old = sim.equip[key]
                            local best, unit, tried = nil, units[index], {}
                            local other = old[3 - slot]
                            local twin = other ~= "" and sim.gear[other] and sim.gear[other].t or nil
                            for _, piece in ipairs(pieces) do
                                -- Equal kinds on the same level: the first free one is the best of them
                                local mark = piece.kind.t .. piece.to
                                if not taken[piece.id] and piece.kind.t ~= twin and not tried[mark] then
                                    tried[mark] = true
                                    local try = table.clone(old)
                                    try[slot] = piece.id
                                    sim.equip[key] = try
                                    units[index] = Rush.unit(sim, key, bonus[key])
                                    local value = Logic.forecast(units, boss.foe)
                                    -- A change has to be worth it: what is worn now has proven itself
                                    if value > score * 1.01 then score, best, unit = value, try, units[index] end
                                    Rush.breathe()
                                end
                            end
                            units[index], sim.equip[key] = unit, best or old
                            if best then
                                moved = true
                                if old[slot] ~= "" then taken[old[slot]] = nil end
                                taken[best[slot]] = key
                            end
                        end
                    end
                    if not moved then break end
                end
                return forecast(boss)
            end
            local function worn()
                local count, used = {}, {}
                for _, boss in ipairs(bosses) do
                    local here = {}
                    for _, key in ipairs(boss.keys) do
                        for _, id in ipairs(sim.equip[key]) do
                            if id ~= "" and sim.gear[id] then
                                local t = sim.gear[id].t
                                used[id], here[t] = true, (here[t] or 0) + 1
                            end
                        end
                    end
                    for t, n in pairs(here) do count[t] = math.max(count[t] or 0, n) end
                end
                return used, count
            end

            local goal = cfg.rushGoal
            for _, boss in ipairs(bosses) do
                boss.now = forecast(boss)
                boss.fitted = math.max(boss.now, fit(boss))
            end
            -- New gear places alone are only calculated, so they count half
            local function measure(boss, value)
                boss.after = value
                local ratio = value / boss.fitted * math.sqrt(boss.fitted / boss.now)
                boss.before, boss.chance = Up.chance(boss.id, boss.now, math.max(1, ratio))
                return boss.chance
            end

            -- Every spare copy of the worn kinds goes into the best pieces first
            local function share(counts)
                for _, kind in ipairs(order) do
                    local want, left = math.min(#kind.list, counts[kind.t] or 0), 0
                    for _ in pairs(kind.spare) do left = left + 1 end
                    for index, piece in ipairs(kind.list) do
                        if index <= want and kind.spare[piece.id] then left = left - 1 end
                    end
                    for index, piece in ipairs(kind.list) do
                        local add = index <= want and math.clamp(Game.Meta.GearBreakMax - piece.from, 0, math.max(0, left)) or 0
                        left, piece.to = left - add, piece.from + add
                        sim.gear[piece.id].l = piece.to
                    end
                end
            end
            -- Copies of fighters in the Bag raise their grade, +8% each
            local grades = {}
            for _, boss in ipairs(bosses) do
                for _, key in ipairs(boss.keys) do
                    local own = tonumber(data.owned[key])
                    for _, item in ipairs(own and own < Game.Balance.MaxGrade and Game.catalog or {}) do
                        if item.kind == "egg" and item.char == key then
                            local free = Game.inv.items[item.id].free - (cfg.sell[item.id] or 0) - (cfg.plan[item.id] or 0)
                            local add = math.clamp(free, 0, Game.Balance.MaxGrade - base.goal[key].grade)
                            if add > 0 then
                                table.insert(grades, { key = key, item = item, from = base.goal[key].grade, add = add, price = item.buy and Snipe.last[item.buy] })
                                sim.owned[key] = base.goal[key].grade + add
                            end
                        end
                    end
                end
            end
            local _, counts = worn()
            -- Kinds with many spare copies deserve a place even when they are not worn yet
            for _, kind in ipairs(order) do
                local many = 0
                for _ in pairs(kind.spare) do many = many + 1 end
                if many > 0 then counts[kind.t] = math.max(counts[kind.t] or 0, 1) end
            end
            for _ = 1, 3 do
                share(counts)
                for _, boss in ipairs(bosses) do measure(boss, fit(boss)) end
                local _, now = worn()
                local same = true
                for t, n in pairs(now) do if n > (counts[t] or 0) then same = false end end
                if same then
                    counts = now
                    break
                end
                for t, n in pairs(now) do counts[t] = math.max(counts[t] or 0, n) end
            end
            share(counts)
            for _, boss in ipairs(bosses) do measure(boss, fit(boss)) end

            -- A few purchases. The Exchange sells only a small number of each group in some hours
            local buys, spent, bought = {}, 0, {}
            local purse = math.max(0, math.min(cfg.rushMost, Work.gems() - math.max(cfg.rushGems, cfg.snipeKeep)))
            local function missing()
                for _, boss in ipairs(bosses) do if boss.chance < goal then return true end end
            end
            for _ = 1, cfg.rushBuy and 3 or 0 do
                if not missing() then break end
                local offers = {}
                for _, item in ipairs(Game.catalog) do
                    local def = item.kind == "gear" and Game.Equip.Defs[item.key]
                    local price = def and item.buy and Snipe.last[item.buy]
                    local room, group = 0, ""
                    if price then room, group = Up.room(item) end
                    if price and room - (bought[group] or 0) > 0 then
                        local piece = { t = item.key, r = def.r, l = five, s = {} }
                        for _, stat in ipairs(def.stats) do
                            local low, high = Game.Equip.Range(item.key, stat)
                            piece.s[stat] = (low + (high - low) * 0.4) / Game.Equip.Power(item.key, stat) -- what is bought is rarely a good copy
                        end
                        -- At most 2% over the usual price, and the upgrades to +5
                        local cost = math.ceil(price * Logic.HIGH)
                        for level = 0, five - 1 do cost = cost + Game.Meta.UpgradeCost({ t = piece.t, r = piece.r, s = piece.s, l = level }) end
                        if spent + cost <= purse then
                            local id, gain = "buy:" .. item.key .. #buys, 0
                            sim.gear[id] = piece
                            for _, boss in ipairs(bosses) do
                                if boss.chance < goal then
                                    local best, bonus = boss.after, Rush.bonuses(sim, boss.keys)
                                    local units = {}
                                    for index, key in ipairs(boss.keys) do units[index] = Rush.unit(sim, key, bonus[key]) end
                                    for index, key in ipairs(boss.keys) do
                                        local old, unit = sim.equip[key], units[index]
                                        for slot = 1, Game.Meta.GearSlots do
                                            local other = old[3 - slot]
                                            if other == "" or not sim.gear[other] or sim.gear[other].t ~= item.key then
                                                local try = table.clone(old)
                                                try[slot] = id
                                                sim.equip[key] = try
                                                units[index] = Rush.unit(sim, key, bonus[key])
                                                best = math.max(best, (Logic.forecast(units, boss.foe)))
                                                Rush.breathe()
                                            end
                                        end
                                        sim.equip[key], units[index] = old, unit
                                    end
                                    local was = boss.after
                                    gain = gain + math.min(goal, measure(boss, best)) - math.min(goal, measure(boss, was))
                                end
                            end
                            sim.gear[id] = nil
                            if gain >= 0.02 then table.insert(offers, { id = id, item = item, piece = piece, cost = cost, price = price, gain = gain, group = group }) end
                        end
                    end
                end
                -- Of everything that helps nearly as much as the best one, the cheapest
                local top, pick = 0, nil
                for _, offer in ipairs(offers) do top = math.max(top, offer.gain) end
                for _, offer in ipairs(offers) do
                    if offer.gain >= top * 0.7 and (not pick or offer.cost < pick.cost) then pick = offer end
                end
                if not pick then break end
                sim.gear[pick.id] = pick.piece
                local piece = { id = pick.id, kind = { t = pick.item.key, name = pick.item.name, list = {}, spare = {} }, from = five, to = five, quality = 0.4, buy = true }
                table.insert(pieces, piece)
                table.insert(buys, pick)
                spent, bought[pick.group] = spent + pick.cost, (bought[pick.group] or 0) + 1
                for _, boss in ipairs(bosses) do measure(boss, fit(boss)) end
            end

            -- Take back everything that is not needed for the goal
            local used = worn()
            for _, piece in ipairs(pieces) do
                if not used[piece.id] and piece.to > piece.from then
                    piece.to = piece.from
                    sim.gear[piece.id].l = piece.from
                end
            end
            for index = #buys, 1, -1 do
                if not used[buys[index].id] then spent = spent - buys[index].cost table.remove(buys, index) end
            end
            -- Never more copies than there are beside the pieces that are worn
            for _, kind in ipairs(order) do
                local have, want = 0, 0
                for id in pairs(kind.spare) do if not used[id] then have = have + 1 end end
                for _, piece in ipairs(kind.list) do want = want + piece.to - piece.from end
                for index = #kind.list, 1, -1 do
                    local piece = kind.list[index]
                    local cut = math.clamp(want - have, 0, piece.to - piece.from)
                    want, piece.to = want - cut, piece.to - cut
                    sim.gear[piece.id].l = piece.to
                end
            end
            for _, boss in ipairs(bosses) do
                measure(boss, forecast(boss))
                boss.floor = math.min(goal, boss.chance - 0.004)
            end
            local function enough()
                for _, boss in ipairs(bosses) do if measure(boss, forecast(boss)) < boss.floor then return false end end
                return true
            end
            local costly = {}
            for _, piece in ipairs(pieces) do if piece.to > piece.from then table.insert(costly, piece) end end
            table.sort(costly, function(a, b)
                local left, right = a.kind.price or 0, b.kind.price or 0
                if left ~= right then return left > right end
                return a.id < b.id
            end)
            for _, piece in ipairs(costly) do
                while piece.to > piece.from do
                    sim.gear[piece.id].l = piece.to - 1
                    if not enough() then
                        sim.gear[piece.id].l = piece.to
                        break
                    end
                    piece.to = piece.to - 1
                end
            end
            for _, grade in ipairs(grades) do
                while grade.add > 0 do
                    sim.owned[grade.key] = grade.from + grade.add - 1
                    if not enough() then
                        sim.owned[grade.key] = grade.from + grade.add
                        break
                    end
                    grade.add = grade.add - 1
                end
            end
            enough()

            -- What is left is the plan: jobs in the order in which they are done
            local plan = { jobs = {}, bosses = {}, outfit = {}, gems = spent, copies = 0, worth = 0, at = os.clock(), teams = base.teams, purse = purse, keep = {} }
            used = worn()
            for id in pairs(used) do if data.gear[id] then table.insert(plan.keep, id) end end
            for _, piece in ipairs(pieces) do
                local kind = piece.kind
                if used[piece.id] and not piece.buy then
                    for level = piece.real, five - 1 do
                        local raw = data.gear[piece.id]
                        plan.gems = plan.gems + Game.Meta.UpgradeCost({ t = raw.t, r = raw.r, s = raw.s, l = level })
                    end
                    if piece.to > piece.from then
                        local count, have = piece.to - piece.from, 0
                        for id in pairs(kind.spare) do if not used[id] then have = have + 1 end end
                        plan.copies, plan.worth = plan.copies + count, plan.worth + (kind.price or 0) * count
                        table.insert(plan.jobs, {
                            kind = "break", id = piece.id, t = kind.t, name = kind.name, from = piece.from, to = piece.to, total = count, done = 0, worth = (kind.price or 0) * count,
                            have = have, item = kind.item or Game.picture({ name = kind.name }, kind.t),
                        })
                    end
                end
            end
            for _, grade in ipairs(grades) do
                if grade.add > 0 then
                    plan.copies, plan.worth = plan.copies + grade.add, plan.worth + (grade.price or 0) * grade.add
                    table.insert(plan.jobs, {
                        kind = "grade", key = grade.key, name = grade.item.name, from = grade.from, to = grade.from + grade.add, total = grade.add, done = 0, item = grade.item,
                        worth = (grade.price or 0) * grade.add, have = Game.inv.items[grade.item.id].free,
                    })
                end
            end
            for _, buy in ipairs(buys) do
                table.insert(plan.jobs, { kind = "buy", t = buy.item.key, name = buy.item.name, item = buy.item, total = 1, done = 0, cost = buy.cost, usual = buy.price })
            end
            for _, boss in ipairs(bosses) do
                plan.bosses[boss.id] = { before = boss.before, after = math.max(boss.before, boss.chance), now = boss.now, odds = boss.after }
                plan.outfit[boss.id] = {}
                for _, key in ipairs(boss.keys) do
                    plan.outfit[boss.id][key] = {}
                    for _, id in ipairs(sim.equip[key]) do
                        if id ~= "" and sim.gear[id] then table.insert(plan.outfit[boss.id][key], sim.gear[id].t) end
                    end
                end
            end
            return plan
        end
        function Up.wish()
            return table.concat({ tostring(Rush.wished), tostring(cfg.rushGoal), tostring(cfg.rushMost), tostring(cfg.rushBuy), tostring(cfg.snipeKeep) }, "|")
        end
        -- The estimate on the page. Prices are asked for at most every ten minutes
        function Up.preview()
            if Up.on or Up.running or Rush.thinking or not Rush.plan or not Rush.plan.view or not Game.Exchange then return end
            if Rush.wished ~= Rush.wish() then return end
            local wish = Up.wish()
            if Up.plan and Up.wished == wish and os.clock() - Up.planned < 90 then return end
            if os.clock() - (Up.priced or -900) > 600 then
                Up.priced = os.clock()
                pcall(Snipe.preview)
            end
            Up.thinking = true
            local ok, plan = pcall(Up.think, Rush.plan)
            Up.thinking, Up.planned = false, os.clock()
            if ok then
                if not Up.on then Up.plan, Up.wished = plan, wish end
            else
                warn("[QBX] smart improve: " .. tostring(plan))
            end
            ui.dirty = true
        end

        -- ---- doing it
        function Up.stop(text, tone)
            Up.on = false
            Up.token = Up.token + 1
            Up.final = { text or "Off", tone or "muted" }
            Up.say(Up.final[1], Up.final[2])
        end
        -- One copy into one piece. Everything is looked at again right before
        function Up.breakOne(active, job)
            local data = rawData()
            local piece = data.gear[job.id]
            local level = piece and tonumber(piece.l) or 0
            if not piece or level < Game.Meta.GearMaxLevel or level >= job.to then return false end
            local copy = Up.spares(data, job.t, Up.keeping)[1]
            if not copy then return false end
            local wearer, place = Game.Meta.Wearer(data, copy)
            if wearer then
                if not Rush.act(active, "Gear", "unequip", wearer, place) then return nil end
                Rush.settle(function() return Game.Meta.Wearer(rawData(), copy) == nil end, 3)
            end
            if not Rush.act(active, "Gear", "limit", job.id, { copy }) then return nil end
            Rush.settle(function() return rawData().gear[copy] == nil end, 3)
            return true
        end
        function Up.raise(active, id, limit)
            while active() do
                local piece = rawData().gear[id]
                local level = piece and tonumber(piece.l) or 99
                if level >= Game.Meta.GearMaxLevel then return true end
                local cost = Game.Meta.UpgradeCost(piece)
                if Up.spent + cost > limit or Work.gems() - cost < cfg.rushGems then return false end
                if Rush.act(active, "Gear", "upgrade", id) then
                    Work.spend(cost)
                    Up.spent = Up.spent + cost
                    Rush.settle(function() return tonumber((rawData().gear[id] or {}).l) ~= level end, 2)
                    Up.slow = 0
                else
                    Up.slow = (Up.slow or 0) + 1
                    if Up.slow > 5 then return false end
                    task.wait(1)
                end
            end
        end
        -- Buys one piece with the Snipe engine: never more than 2% over the usual price
        function Up.buy(active, job, limit)
            local item, before = job.item, {}
            if Up.spent + job.cost > limit or cfg.snipe[item.id] then return false end
            for id, piece in pairs(rawData().gear) do if piece.t == job.t then before[id] = true end end
            local function new() for id, piece in pairs(rawData().gear) do if piece.t == job.t and not before[id] then return id end end end
            local own, gems = not Snipe.on, Snipe.spent
            cfg.snipe[item.id] = { want = 1, grade = 0 }
            save()
            if own then
                Snipe.only = item.id -- other targets on the list are not bought
                Snipe.start()
            end
            local until_, id = os.clock() + 900, nil
            while active() and os.clock() < until_ and not id do
                local note = Snipe.notes[item.id]
                Up.say("Buying " .. job.name .. (note and ": " .. note[1] or ""))
                id = new()
                if not id and not cfg.snipe[item.id] then
                    Rush.settle(function() id = new() return id ~= nil end, 8)
                    break
                end
                if not Snipe.on then break end
                task.wait(0.5)
            end
            cfg.snipe[item.id] = nil
            save()
            if own then
                if Snipe.on then Snipe.stop("Off") end
                local wait = os.clock() + 40
                while (Snipe.running or Snipe.clearing) and os.clock() < wait and STATE.alive() do task.wait(0.2) end
                Snipe.only = nil
                id = id or new() -- sold to us at the last moment
            end
            if not id then return false end
            Up.spent = Up.spent + math.max(0, own and Snipe.spent - gems or job.usual)
            cfg.rushKeep.gear = cfg.rushKeep.gear or {}
            cfg.rushKeep.gear[id] = true
            save()
            refresh()
            Up.raise(active, id, limit)
            return true
        end
        -- The gear places of the plan become the ones that the next fights use, as far as the pieces are there
        function Up.finish(plan)
            local data, learn = rawData(), Rush.learned()
            local have = {}
            for _, piece in pairs(data.gear) do have[piece.t] = (have[piece.t] or 0) + 1 end
            for _, name in ipairs({ "sure", "undo", "recent" }) do if type(learn[name]) ~= "table" then learn[name] = {} end end
            local done, total = 0, 0
            for _, job in ipairs(plan.jobs) do done, total = done + job.done, total + job.total end
            if done == 0 then return end
            for id, info in pairs(plan.bosses) do
                local team, left, full = Rush.teams(id), table.clone(have), true
                local mark = Logic.teamKey(plan.teams[id])
                for _, kinds in pairs(plan.outfit[id]) do
                    for _, t in ipairs(kinds) do
                        left[t] = (left[t] or 0) - 1
                        if left[t] < 0 then full = false end
                    end
                end
                local entry = team[mark] or { n = 0, won = 0, left = 0.3 }
                if full then
                    if Logic.proven(entry) then
                        learn.undo[id] = { team = mark, gear = entry.gear, rate = info.before }
                    else
                        entry.n, entry.won, entry.best, entry.left = 0, 0, nil, math.min(entry.left, 0.3)
                    end
                    entry.gear, entry.at = plan.outfit[id], os.time()
                    team[mark] = entry
                end
                -- Older fights were fought by a weaker line-up. The win rate is counted again from here
                learn.sure[id] = info.before + (info.after - info.before) * (full and done / total or 0.5 * done / total)
                learn.recent[id] = ""
                Rush.streak[id], Rush.rest[id] = nil, nil
            end
            save()
        end
        function Up.run(active, plan)
            local limit = plan.gems
            Up.spent = 0
            -- The pieces of the plan must not be sold or sent while it runs
            local keep = cfg.rushKeep
            keep.gear, keep.pet, keep.egg = keep.gear or {}, keep.pet or {}, keep.egg or {}
            keep.gear, Up.keeping = {}, {}
            for _, id in ipairs(plan.keep) do keep.gear[id], Up.keeping[id] = true, true end
            save()
            refresh()
            -- Takes the script's own locks off what the new line-up does not need
            Rush.lock(active, keep)
            Rush.steps = {}
            for _, job in ipairs(plan.jobs) do
                local fails = 0
                if job.kind == "break" then Up.raise(active, job.id, limit) end
                while active() and job.done < job.total and fails < 3 do
                    local ok = false
                    if job.kind == "break" then
                        Up.say(job.name .. " to +" .. job.from + job.done + 1)
                        ok = Up.breakOne(active, job)
                    elseif job.kind == "grade" then
                        Up.say(job.name .. " to grade +" .. job.from + job.done + 1)
                        local before = tonumber(rawData().owned[job.key])
                        ok = Game.inv.items[job.item.id].free > 0 and Rush.act(active, "Level", "secret", job.key) ~= nil
                        if ok then Rush.settle(function() return tonumber(rawData().owned[job.key]) ~= before end, 4) end
                    else
                        ok = Up.buy(active, job, limit)
                        fails = 3
                    end
                    if ok then
                        job.done = job.done + 1
                        ui.dirty = true
                    else
                        fails = ok == false and 3 or fails + 1
                        if fails < 3 then task.wait(1) end
                    end
                end
                job.ended = true
            end
        end
        function Up.start(plan)
            Up.token = Up.token + 1
            Up.on, Up.jobs = true, plan.jobs
            local token, resume = Up.token, Rush.on
            local function active() return Up.on and Up.token == token and STATE.alive() end
            if resume then Rush.stop("Improving the line-up first") end
            Up.say("Starting")
            STATE.spawn(function()
                while (Rush.running or Rush.thinking or Up.running) and STATE.alive() do task.wait(0.1) end
                if not active() then return end
                Up.running = true
                local ok, err = pcall(Up.run, active, plan)
                if not ok then warn("[QBX] smart improve: " .. tostring(err)) end
                pcall(Up.finish, plan)
                local done, total = 0, 0
                for _, job in ipairs(plan.jobs) do done, total = done + job.done, total + job.total end
                Up.running = false
                local stopped = not active()
                if not stopped then
                    Up.stop(not ok and "Stopped by an error" or done == total and "Done. The line-up is stronger now" or done .. " of " .. total .. " steps done. The rest was not possible now", (not ok or done < total) and "warn" or "good")
                end
                Up.say(Up.final[1], Up.final[2])
                Rush.planned, Up.planned, Up.plan = -60, -60, nil
                Rush.ready = false
                refresh()
                if resume and STATE.alive() and not stopped then Rush.start() end
            end)
        end
    end

    -- ---------------------------------------------------------------- fighting
    function Rush.remote(name) return ReplicatedStorage.Remotes:FindFirstChild(name) end
    -- The line-up is stored in a team slot that is not in use, so the own team is never changed.
    -- An empty slot is taken first. What was in the slot is written down and put back at the end
    function Rush.slot(data)
        local active = tonumber(data.teamSlot) or 1
        local teams = type(data.teams) == "table" and data.teams or {}
        local saved = cfg.rushSlot
        if saved.n and saved.n ~= active then return saved.n end
        local pick = nil
        for slot = Game.Defs.TeamSlots, 1, -1 do
            if slot ~= active then
                pick = pick or slot
                if type(teams[slot]) ~= "table" or #teams[slot] == 0 then
                    pick = slot
                    break
                end
            end
        end
        cfg.rushSlot = { n = pick, team = type(teams[pick]) == "table" and table.clone(teams[pick]) or {}, er = {} }
        save()
        return pick
    end
    local function sameTeam(a, b)
        return type(a) == "table" and type(b) == "table" and table.concat(a, ",") == table.concat(b, ",")
    end
    -- Puts the line-up in the borrowed team slot and opens that slot. The game keeps the gear of every slot apart and
    -- puts it on when a fight starts, so gear only counts when it is changed while its slot is open
    function Rush.openSlot(keys)
        local data = rawData()
        local slot = Rush.slot(data)
        if not sameTeam(data.teams and data.teams[slot], keys) then
            Rush.remote("TeamSave"):FireServer(slot, table.clone(keys))
            if not Rush.settle(function() return sameTeam(rawData().teams[slot], keys) end, 5) then return false end
        end
        Rush.remote("TeamView"):FireServer(slot)
        Rush.viewing = true
        task.wait(0.7)
        return true
    end
    function Rush.enter(id, keys)
        local data = rawData()
        local slot = Rush.slot(data)
        if not sameTeam(data.teams and data.teams[slot], keys) then return false, "The line-up could not be saved" end
        local was = type(data.erTeams) == "table" and tonumber(data.erTeams[id]) or nil
        if was ~= slot then
            if cfg.rushSlot.er[id] == nil then
                cfg.rushSlot.er[id] = was or tonumber(data.teamSlot) or 1
                save()
            end
            local reply = Work.invoke("Elem", "slot", id, slot)
            if type(reply) ~= "table" or not reply.ok then
                return false, type(reply) == "table" and tostring(reply.msg or "The team was refused") or "No answer from the server"
            end
        end
        -- Specials by themselves: nobody is there to press them
        if data.auto ~= true then
            cfg.rushAuto = true
            save()
            Rush.remote("Setting"):FireServer("auto", true)
        end
        Rush.ended, Rush.fight, Rush.stats, Rush.fell = nil, nil, nil, {}
        local reply = Work.invoke("Elem", "start", id)
        if type(reply) == "table" and reply.ok then return true end
        return false, type(reply) == "table" and tostring(reply.msg or "The fight was refused") or "No answer from the server"
    end
    -- Leaves the fight and gives back the team slot and the setting that were borrowed
    function Rush.quit()
        if Rush.fight then
            Work.invoke("Elem", "giveup")
            task.wait(0.5)
        end
        if Rush.inside then
            Work.invoke("Elem", "leave")
            Rush.inside, Rush.fight = nil, nil
        end
        local saved = cfg.rushSlot
        if saved.n then
            for id, slot in pairs(saved.er or {}) do Work.invoke("Elem", "slot", id, slot) end
            if #(saved.team or {}) > 0 and (tonumber(rawData().teamSlot) or 1) ~= saved.n then
                -- The game drops this message when it comes too soon after another one, so make sure it arrived
                local function back()
                    local now = rawData().teams
                    return type(now) == "table" and type(now[saved.n]) == "table" and table.concat(now[saved.n], ",") == table.concat(saved.team, ",")
                end
                for _ = 1, 5 do
                    if back() then break end
                    Rush.remote("TeamSave"):FireServer(saved.n, saved.team)
                    Rush.settle(back, 1.5)
                end
            end
            cfg.rushSlot = {}
        end
        if Rush.viewing then
            -- Back to the player's own team and its gear
            Rush.remote("TeamView"):FireServer(tonumber(rawData().teamSlot) or 1)
            Rush.viewing = nil
        end
        if cfg.rushAuto then
            Rush.remote("Setting"):FireServer("auto", false)
            cfg.rushAuto = false
        end
        save()
    end
    function Rush.guard(id)
        local trait = Rush.boss(id).trait
        return trait and trait.stats and tonumber(trait.stats.dr) or 0
    end
    -- After every fight: what each fighter really dealt and how long it stood
    function Rush.study(id, info)
        local stats, fell, time = Rush.stats, Rush.fell, tonumber(info.time) or 0
        if not stats or time <= 0 then return end
        local rows, units, data, keys = {}, {}, rawData(), {}
        for _, entry in ipairs(stats.list or {}) do
            if not entry.pet and Game.Defs.Chars[entry.key] and data.owned[entry.key] ~= nil then table.insert(keys, entry.key) end
        end
        local bonus = Rush.bonuses(data, keys)
        for _, entry in ipairs(stats.list or {}) do
            if not entry.pet and Game.Defs.Chars[entry.key] and data.owned[entry.key] ~= nil then
                local unit = Rush.unit(data, entry.key, bonus[entry.key])
                table.insert(rows, {
                    key = entry.key, hit = unit.plain, life = unit.life, dealt = tonumber(entry.d) or 0,
                    time = math.clamp(fell[entry.id] or time, 1, time), fell = fell[entry.id] ~= nil,
                })
                rows[#rows].burst = unit.burst
                table.insert(units, unit)
            end
        end
        local longer, more = Logic.bond(units)
        local front = Logic.front(units)
        for index, row in ipairs(rows) do
            row.hit, row.life, row.burst, row.front = row.hit * more, row.life * longer, row.burst * more, units[index] == front
        end
        Logic.study(Rush.learned(), id, rows, Rush.guard(id), time)
        save()
    end
    function Rush.onBattle(key, info)
        if key == "state" and type(info) == "table" then
            if type(info.erush) == "table" then
                Rush.inside = true
                if info.state == "fight" then
                    Rush.fight = { id = info.erush.key, at = os.clock() - (tonumber(info.erush.elapsed) or 0) }
                end
            else
                Rush.inside, Rush.fight = nil, nil
            end
        elseif key == "bstats" and Rush.fight and type(info) == "table" then
            Rush.stats = info
        elseif key == "die" and Rush.fight and type(info) == "table" and info.id then
            Rush.fell[info.id] = Rush.stats and tonumber(Rush.stats.t) or nil
        elseif key == "erushend" then
            Rush.ended, Rush.fight = type(info) == "table" and info or {}, nil
        end
    end
    function Rush.note(id, text, tone, value)
        local boss = Rush.boss(id)
        Work.list(Rush.log, { boss = id, name = boss.name, text = text, tone = tone, value = value })
    end
    -- The types of gear every fighter of this line-up wears now
    function Rush.outfit(id)
        local data, worn = rawData(), {}
        for _, key in ipairs(Rush.plan.teams[id] or {}) do
            worn[key] = {}
            for _, piece in ipairs(data.equip and data.equip[key] or {}) do
                if data.gear[piece] then table.insert(worn[key], data.gear[piece].t) end
            end
        end
        return worn
    end
    function Rush.won(id, info)
        Rush.won_, Rush.streak[id], Rush.rest[id] = Rush.won_ + 1, nil, nil
        Rush.score(id, true)
        Logic.record(Rush.teams(id), Rush.plan.teams[id], true, 0, Rush.outfit(id)).at = os.time()
        save()
        local item = type(info.item) == "table" and info.item.t or info.item
        local name = type(item) == "string" and (Game.names["gear:" .. item] or nice(item)) or nil
        Rush.note(id, name or "Beaten", "good", "Win")
    end
    function Rush.lost(id, info)
        Rush.lost_ = Rush.lost_ + 1
        local rest = math.clamp((tonumber(info.hp) or 1) / math.max(1, tonumber(info.maxHp) or 1), 0, 1)
        Rush.score(id, false)
        local known = Rush.teams(id)
        local entry = Logic.record(known, Rush.plan.teams[id], false, rest, Rush.outfit(id))
        entry.at = os.time()
        -- Smart Improve changed the gear places, but the old ones won more often: take those back
        local learn = Rush.learned()
        local undo, rate = type(learn.undo) == "table" and learn.undo[id], Rush.rate(id)
        if undo and rate.n >= 6 then
            if rate.value < undo.rate and known[undo.team] then
                known[undo.team].gear = undo.gear
                Rush.replan = true
            end
            learn.undo[id] = nil
        end
        save()
        Rush.streak[id] = (Rush.streak[id] or 0) + 1
        Rush.note(id, "Boss had " .. math.ceil(rest * 100) .. "% HP left", "bad", "Loss")
        Rush.crestGoal = 4
        -- A loss costs nothing, so another team gets its chance at once. A team that usually wins stays
        if not Logic.proven(entry) then
            Rush.replan = true
            -- All good teams were tried. Go on with the best of them, but slower each time
            if Logic.searched(known) >= Logic.SEARCH and (entry.best or 1) >= 0.1 then Rush.rest[id] = os.clock() + math.min(600, 30 * Rush.streak[id] / 2) end
        end
    end
    -- The next boss of the mix that can be fought now: id, or nil and why not
    function Rush.next(plan)
        local data, list = rawData(), Rush.chosen()
        local open, resting = false, nil
        for offset = 1, #list do
            local id = list[(Rush.turn + offset - 1) % #list + 1]
            local _, can = Rush.wins(id, data)
            if can and plan.teams[id] and #plan.teams[id] > 0 then
                local wait = (Rush.rest[id] or 0) - os.clock()
                if wait <= 0 then
                    Rush.turn = (Rush.turn + offset) % #list
                    return id
                end
                open, resting = true, math.min(resting or math.huge, wait)
            end
        end
        return nil, open and resting or nil
    end
    function Rush.step(active)
        local bosses = Rush.chosen()
        if #bosses == 0 then
            Rush.stop("Choose at least one boss", "warn")
            return 0
        end
        if Rush.replan or not Rush.ready or Rush.readyFor ~= Rush.wish() then
            Rush.phase = "prepare"
            Rush.say("Finding the best line-up")
            local wish = Rush.wish()
            local plan = Rush.think(bosses)
            if not active() then return 0 end
            Rush.dress(plan)
            Rush.plan, Rush.wished, Rush.planned = plan, wish, os.clock()
            if not Rush.prepare(active, plan) then return 0.2 end
            Rush.ready, Rush.readyFor, Rush.replan = true, wish, nil
            -- What is really owned now, for teams that could not be completed
            for id, keys in pairs(plan.teams) do
                for index = #keys, 1, -1 do
                    if rawData().owned[keys[index]] == nil then table.remove(keys, index) end
                end
            end
        end
        local id, wait = Rush.next(Rush.plan)
        if not id then
            Rush.phase = "wait"
            if Rush.inside then Work.invoke("Elem", "leave") end
            if wait then
                Rush.say("Every line-up was tried. Next try in " .. math.ceil(wait / 60) .. " min", "warn")
                return 5
            end
            local empty = true
            for _, keys in pairs(Rush.plan.teams) do if #keys > 0 then empty = false end end
            Rush.say(empty and "No fighter of the right element" or cfg.rushKeys and "No wins and no Elemental Keys left. Waiting for the daily reset"
                or "All free wins are used. Waiting for the daily reset", "warn")
            return 10
        end
        local boss = Rush.boss(id)
        Rush.feed(active) -- the last meal may be over
        if not active() then return 0 end
        if Rush.last and Rush.last ~= id and Rush.inside then
            Work.invoke("Elem", "leave")
            task.wait(0.6)
        end
        if Rush.openSlot(Rush.plan.teams[id]) then Rush.wear(active, Rush.plan, Rush.plan.teams[id]) end
        if not active() then return 0 end
        Rush.phase = "fight"
        Rush.last = id
        Rush.say("Entering: " .. boss.name)
        local ok, why = Rush.enter(id, Rush.plan.teams[id])
        if not ok then
            Rush.fails = Rush.fails + 1
            Rush.say(boss.name .. ": " .. tostring(why), "warn")
            if Rush.fails >= 8 then
                Rush.stop("Stopped: " .. tostring(why), "bad")
                return 0
            end
            return math.min(30, 3 * Rush.fails)
        end
        local began = os.clock()
        while active() and not Rush.ended do
            local now = os.clock()
            if Rush.fight then
                local passed = math.max(0, math.floor(now - Rush.fight.at))
                Rush.say(string.format("Fighting %s, %d:%02d", boss.name, passed // 60, passed % 60))
            elseif now - began > 20 then
                break -- the fight never began, or something else took its place
            end
            if now - began > 1200 then break end
            if Rush.fight then Rush.hunt() end
            task.wait(0.25)
        end
        if not active() then return 0 end
        local result = Rush.ended
        if not result then
            Rush.fails = Rush.fails + 1
            if Rush.fails >= 8 then
                Rush.stop("Stopped: the fight did not begin", "bad")
                return 0
            end
            Rush.say("The fight was interrupted. Trying again", "warn")
            return 5
        end
        Rush.fails = 0
        pcall(Rush.study, id, result)
        if result.result == "win" then Rush.won(id, result) else Rush.lost(id, result) end
        task.wait(1.2) -- the rewards arrive a moment later
        refresh()
        return 0.8
    end
    function Rush.start()
        Rush.token = Rush.token + 1
        Rush.on, Rush.fails, Rush.ready, Rush.replan = true, 0, false, nil
        Rush.streak, Rush.rest, Rush.last, Rush.crestGoal = {}, {}, nil, nil
        local token = Rush.token
        local function active() return Rush.on and Rush.token == token and STATE.alive() end
        Rush.say("Starting")
        STATE.spawn(function()
            while (Rush.running or Rush.thinking) and STATE.alive() do task.wait(0.1) end
            if not active() then return end
            Rush.running = true
            while active() do
                local ok, pause = pcall(Rush.step, active)
                if not ok then
                    warn("[QBX] elemental rush: " .. tostring(pause))
                    Rush.stop("Stopped by an error. Turn it on to try again", "bad")
                end
                Work.pause(active, ok and pause or 1)
            end
            if STATE.alive() then pcall(Rush.quit) end
            Rush.running = false
            -- A step that was still going may have written over the last words
            if not Rush.on and Rush.final then Rush.say(Rush.final[1], Rush.final[2]) end
            ui.dirty = true
        end)
    end

    -- =========================================================================
    -- Receive: accept and ready. This side never adds an item.
    -- =========================================================================
    local function indexOf(list, name)
        name = string.lower(name)
        for index, value in ipairs(list) do
            if string.lower(value) == name then return index end
        end
        return nil
    end
    local function allowed(userId)
        local player = Players:GetPlayerByUserId(userId)
        return player ~= nil and (anyone or indexOf(cfg.from, player.Name) ~= nil), player
    end
    local function receiveStep()
        local now = os.clock()
        for userId, expires in pairs(requests) do
            local ok, player = allowed(userId)
            if now > expires then
                requests[userId] = nil
            elseif not live() and player then
                -- While sending, only a crossing request from the same player is accepted, and only by one side
                local crossing = ask and ask.id == userId and LocalPlayer.UserId < userId
                if ok and cfg.autoAccept and (not sending or crossing) then
                    requests[userId] = nil
                    if crossing then ask = nil end
                    receiveStatus = "Accepting @" .. player.Name
                    local done, message = call("yes", userId)
                    if not done then
                        log("failed", userId, player.Name, "Their request could not be accepted: " .. message)
                    end
                    task.wait(0.5)
                    return
                elseif not ok and cfg.declineOthers then
                    requests[userId] = nil
                    call("no", userId)
                    log("declined", userId, player.Name, "You declined, this player is not on your list")
                    return
                end
            end
        end
        local trade = session
        if not trade or trade.role ~= "receive" then
            receiveStatus = cfg.autoAccept and "Waiting for a request" or "Off"
            return
        end
        if trade.ended then
            if not trade.counted then
                trade.counted = true
                local counts, total = countOffer(trade.view.them)
                if trade.ended == "done" then
                    stats.got = stats.got + total
                    stats.trades = stats.trades + 1
                    log("got", trade.partnerId, trade.partner, "Received " .. itemsText(total) .. ", trade completed", counts)
                    refresh()
                else
                    log("cancelled", trade.partnerId, trade.partner, trade.message or "The trade ended without items")
                end
            end
            receiveStatus = cfg.autoAccept and "Waiting for a request" or "Off"
            return
        end
        local view, quiet = trade.view, now - trade.changedAt
        local mine, theirs = offerKey(view.you) ~= "", offerKey(view.them) ~= ""
        if not allowed(trade.partnerId) then
            receiveStatus = "This player is not on your list. The trade is left to you."
        elseif not cfg.autoReady then
            receiveStatus = "Trade open. Press Ready yourself."
        elseif mine then
            receiveStatus = "You added items, so Ready is left to you"
        elseif not theirs then
            receiveStatus = "Waiting for items from @" .. trade.partner
            if cfg.autoAccept and now - trade.openedAt > 60 then
                call("cancel")
                task.wait(1)
            end
        elseif view.youReady then
            receiveStatus = "Ready, finishing with @" .. trade.partner
        elseif quiet > 0.6 and (view.themReady or quiet > 4) and now - (trade.pressed or 0) > 1.5 then
            trade.pressed = now
            receiveStatus = "Getting ready"
            call("ready", true)
        end
    end

    -- =========================================================================
    -- HUD
    -- =========================================================================
    local Kit, Shell = HUD.window(STATE, UI, {
        guiName = "QBX_APLTrade_HUD",
        version = "APL Trade " .. MODULE_VERSION,
        barIcon = "trade",
        dense = true,
        closeText = "Sending and auto accept stop, and the window closes. Use the minus button to hide the window instead.",
    })
    Shell.profile(LocalPlayer)
    local TONES = { Divine = "accent", Secret = "bad", Mythic = "#FF7AC6", Legendary = "warn", Epic = "#B78CFF", Rare = "#6FB6FF", Skin = "#6EEBBE" }

    -- Item icon in a rounded frame with a rarity edge
    local function itemIcon(parent, item, size)
        local badge = Kit.make("Frame", { Size = UDim2.fromOffset(size, size), BackgroundColor3 = Kit.color("raised") }, parent)
        Kit.corner(badge, size < 30 and 7 or 9)
        Kit.stroke(badge, TONES[item.rarity] or "line", 0.45)
        if not item.icon then
            Kit.icon(badge, item.mark or "package", 18, "muted", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
            return badge
        end
        local inset = item.face and 2 or size < 30 and 4 or 6
        local image = Kit.make("ImageLabel", {
            BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.new(1, -inset, 1, -inset), ScaleType = Enum.ScaleType.Fit, Image = item.icon,
        }, badge)
        if item.face then
            image.ImageRectOffset = Vector2.new(item.face[1], item.face[2])
            image.ImageRectSize = Vector2.new(item.face[3], item.face[3])
            Kit.corner(image, size < 30 and 6 or 8)
        elseif item.cut then
            image.ImageRectOffset = Vector2.new(item.cut[1], item.cut[2])
            image.ImageRectSize = Vector2.new(item.cut[3], item.cut[4])
        end
        return badge
    end
    ui.itemIcon = itemIcon
    -- Base of a picture tile on the Checker, Exchange and Snipe page: edge, picture and name
    function ui.pictureTile(cell, item)
        cell.BackgroundTransparency, cell.BackgroundColor3 = 0, Kit.color("back")
        Kit.corner(cell, 12)
        local edge = Kit.stroke(cell, TONES[item.rarity] or "line", 0.75)
        itemIcon(cell, item, 44).Position = UDim2.fromOffset(10, 10)
        local name = Kit.label(cell, item.name, 14, "text", Enum.FontWeight.SemiBold, {
            Position = UDim2.fromOffset(63, 10), Size = UDim2.new(1, -71, 0, 44), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Center,
        })
        return name, edge
    end

    -- Page 1: Checker. Every Secret and Divine unit, how many are locked and about what they are worth
    local Check = { kind = "all", find = "", most = 24, rows = {}, cells = {} }
    Check.page = Shell.page("checker", "Checker", "layers")
    Check.tile = Kit.tiles(Check.page, { { "Divine", "Divine", TONES.Divine }, { "Secret", "Secret", TONES.Secret }, { "worth", "Estimated Value", "good" } })
    Check.overview = Kit.card(Check.page, "Overview", "layers")
    do
        local cells = Kit.columns(Check.overview.body, 3, 104)
        for index, group in ipairs(GROUPS) do
            local cell, lines = cells[index], {}
            cell.BackgroundTransparency, cell.BackgroundColor3 = 0, Kit.color("back")
            Kit.corner(cell, 12)
            Kit.icon(cell, group.icon, 16, "accent", { Position = UDim2.fromOffset(12, 13) })
            Kit.label(cell, group.short, 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(36, 11), Size = UDim2.new(1, -90, 0, 20) })
            local right = { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 10), Size = UDim2.fromOffset(60, 22), TextXAlignment = Enum.TextXAlignment.Right }
            lines.total = Kit.label(cell, "-", 18, "text", Enum.FontWeight.Bold, right)
            for place, name in ipairs({ "Divine", "Secret", "Locked" }) do
                local y = 21 + place * 19
                Kit.label(cell, name, 13, "muted", nil, { Position = UDim2.fromOffset(12, y), Size = UDim2.new(1, -80, 0, 17) })
                right.Position, right.Size = UDim2.new(1, -12, 0, y), UDim2.fromOffset(60, 17)
                lines[name] = Kit.label(cell, "-", 14, TONES[name] or "muted", Enum.FontWeight.SemiBold, right)
            end
            Check.cells[group.id] = lines
        end
    end
    Check.card = Kit.card(Check.page, "Inventory", "package")
    Check.search = Kit.field(Check.card.body, "", "Search your inventory", function() end)
    Check.paintKinds = Kit.chips(Check.card.body, {
        { value = "all", label = "All" }, { value = "egg", label = "Fighters" }, { value = "gear", label = "Gear" }, { value = "scythe", label = "Scythes" }, { value = "pet", label = "Pets" },
    }, function(value) return Check.kind == value end, function(value)
        Check.kind, Check.most = value, 24
        ui.dirty = true
    end)
    STATE.connect(Check.search:GetPropertyChangedSignal("Text"), function()
        Check.find, Check.most = string.lower(Check.search.Text):match("^%s*(.-)%s*$"), 24
        ui.dirty = true
    end)
    Kit.segment(Check.card.body, nil, nil, { { value = true, label = "Owned Only" }, { value = false, label = "Show All" } }, cfg.ownedOnly, function(value)
        cfg.ownedOnly, Check.most = value, 24
        save()
        ui.dirty = true
    end)
    Check.empty = Kit.label(Check.card.body, "Reading your inventory...", 14, "muted")
    Check.slot = Kit.group(Check.card.body, 8)
    Check.more = Kit.button(Check.card.body, "Show More", "down", function()
        Check.most = Check.most + 24
        ui.dirty = true
    end)
    Check.more.frame.Visible = false
    -- One tile: how many on the left, price and locked copies on the right. Returns set(slot, price)
    function Check.build(cell, item)
        local name, edge = ui.pictureTile(cell, item)
        local amount = Kit.label(cell, "x0", 18, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(11, 59), Size = UDim2.new(0.5, -11, 0, 21) })
        Kit.label(cell, item.rarity, 13, TONES[item.rarity] or "muted", nil, { Position = UDim2.fromOffset(11, 80), Size = UDim2.new(0.5, -11, 0, 17) })
        local right = { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -11, 0, 61), Size = UDim2.new(0.5, 0, 0, 18), TextXAlignment = Enum.TextXAlignment.Right }
        local value = Kit.label(cell, "", 14, "muted", Enum.FontWeight.SemiBold, right)
        right.Position = UDim2.new(1, -11, 0, 80)
        local locked = Kit.label(cell, "", 13, "warn", nil, right)
        return function(slot, price)
            local held, some = slot.total - slot.free, slot.total > 0
            Kit.set(amount, "Text", "x" .. slot.total)
            Kit.set(amount, "TextColor3", Kit.color(some and "text" or "faint"))
            Kit.set(name, "TextColor3", Kit.color(some and "text" or "muted"))
            Kit.set(edge, "Transparency", some and 0.45 or 0.85)
            Kit.set(value, "Text", price and Logic.short(price) or "")
            Kit.set(locked, "Text", held > 0 and held .. " locked" or "")
        end
    end
    function Check.paint()
        if Shell.current() ~= "checker" then return end
        local sums, worth, scythes, priced = { Divine = 0, Secret = 0 }, 0, 0, false
        local groups, list, view = {}, {}, {}
        for _, group in ipairs(GROUPS) do groups[group.id] = { total = 0, Divine = 0, Secret = 0, Locked = 0 } end
        for _, item in ipairs(Game.catalog) do
            local slot, group, price = Game.inv.items[item.id], groups[item.kind], Snipe.last[item.buy or ""]
            sums[item.rarity] = sums[item.rarity] + slot.total
            group[item.rarity], group.total = group[item.rarity] + slot.total, group.total + slot.total
            group.Locked = group.Locked + slot.total - slot.free
            if item.scythe then scythes = scythes + slot.total end
            if price and slot.total > 0 then worth, priced = worth + price * slot.total, true end
            local fits = Check.kind == "all" or Check.kind == item.kind or Check.kind == "scythe" and item.scythe == true
            -- A search and the Scythes filter also show what is not owned
            local shown = slot.total > 0 or not cfg.ownedOnly or Check.find ~= "" or Check.kind == "scythe"
            if fits and shown and (Check.find == "" or string.find(string.lower(item.name), Check.find, 1, true)) then
                table.insert(list, item)
                if #list <= Check.most then table.insert(view, item.id) end
            end
        end
        Check.tile("Divine", sums.Divine)
        Check.tile("Secret", sums.Secret)
        Check.tile("worth", priced and Logic.short(worth) or "-")
        Kit.set(Check.overview.note, "Text", scythes .. (scythes == 1 and " scythe" or " scythes"))
        for id, lines in pairs(Check.cells) do
            for name, label in pairs(lines) do Kit.set(label, "Text", tostring(groups[id][name])) end
        end
        view = table.concat(view, "|")
        if view ~= Check.view then
            Check.view = view
            if Check.holder then Check.holder:Destroy() end
            Check.holder, Check.rows = Kit.group(Check.slot, 8), {}
            local cells
            for index = 1, math.min(Check.most, #list) do
                local place = (index - 1) % 3 + 1
                if place == 1 then cells = Kit.columns(Check.holder, 3, 106, 8) end
                table.insert(Check.rows, { item = list[index], set = Check.build(cells[place], list[index]) })
            end
        end
        for _, row in ipairs(Check.rows) do row.set(Game.inv.items[row.item.id], Snipe.last[row.item.buy or ""]) end
        Kit.set(Check.slot, "Visible", #list > 0)
        Kit.set(Check.empty, "Visible", #list == 0)
        Kit.set(Check.empty, "Text", Check.find ~= "" and "Nothing found." or "You own nothing here yet.")
        Kit.set(Check.more.frame, "Visible", #list > Check.most)
        Check.more.text("Show More (" .. math.max(0, #list - Check.most) .. ")")
        Kit.set(Check.card.note, "Text", #list .. (#list == 1 and " item" or " items"))
    end

    -- Page 2: Send
    local sendPage = Shell.page("send", "Send", "send")
    local sendSwitch
    sendSwitch = Kit.feature(sendPage, "Auto Send", "send", false, function(on)
        if not on then
            return stopSending("Off")
        end
        sendSwitch:Set(false, false)
        if Orders.on then
            return notify("Orders Are On", "Turn off Auto Delivery on the Orders page first.", 5)
        elseif cfg.target == "" then
            return notify("No Player Chosen", "Choose the player who receives the items first.", 5)
        elseif planLeft() == 0 then
            return notify("Nothing to Send", "Set the amounts in the Items card first.", 5)
        end
        Shell.confirm("Send " .. planLeft() .. " items to @" .. cfg.target .. "?", "Check the username. A finished trade cannot be undone.", "Start Sending", function() startSending() end)
    end)
    local setSendTile = Kit.tiles(sendPage, { { "left", "Left to Send" }, { "sent", "Sent", "good" }, { "trades", "Trades Done" } })

    local reviewCard = Kit.card(sendPage, "Check the Last Trade", "shield")
    local reviewText = Kit.paragraph(reviewCard.body, "", 14, "warn")
    Kit.buttons(reviewCard.body, {
        { "It Was Sent", "check", function() credit() end },
        { "It Was Not Sent", "undo", function()
            if cfg.pending then
                log("cancelled", cfg.pending.userId, cfg.pending.name, "You marked this trade as not sent")
            end
            forgetPending()
        end },
    })
    reviewCard.frame.Visible = false

    local function cleanName(text)
        local name = tostring(text):gsub("^%s*@?", ""):gsub("%s+$", "")
        if not name:match("^[%w_]+$") or #name < 3 or #name > 20 then
            return nil, "Not a username: " .. name
        elseif string.lower(name) == string.lower(LocalPlayer.Name) then
            return nil, "That is this account."
        end
        local here = findPlayer(name)
        return here and here.Name or name
    end
    -- Chips of the players in this server plus chosen names that are not here
    local function playerChips(slot, card, chosen, isOn, onClick)
        if slot.holder then slot.holder:Destroy() end
        slot.holder = nil
        local options, seen = {}, {}
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer then
                seen[string.lower(player.Name)] = true
                local shown = player.DisplayName ~= player.Name and player.Name .. " (" .. player.DisplayName .. ")" or player.Name
                table.insert(options, { value = player.Name, label = shown })
            end
        end
        table.sort(options, function(a, b) return string.lower(a.value) < string.lower(b.value) end)
        for _, name in ipairs(chosen) do
            if name ~= "" and not seen[string.lower(name)] then
                table.insert(options, 1, { value = name, label = name .. " (not here)" })
            end
        end
        slot.empty.Visible = #options == 0
        if #options > 0 then
            local _, holder = Kit.chips(card.body, options, isOn, onClick)
            slot.holder = holder
        end
    end

    local targetCard = Kit.card(sendPage, "Send To", "user")
    local targetSlot = {}
    local function setTarget(name)
        if sending then
            return notify("Sending Is On", "Turn off Auto Send before you change the player.", 5)
        end
        cfg.target = name
        save()
        ui.lists = true
    end
    local targetField
    targetField = Kit.input(targetCard.body, "Username", "Type the @username, or tap a player below. One player at a time.", "", "Username", function(text)
        targetField.Text = ""
        if text:match("^%s*$") then return end
        local name, problem = cleanName(text)
        if name then setTarget(name) else notify("Not Added", problem, 5) end
    end)
    targetSlot.empty = Kit.label(targetCard.body, "No other player is here yet. You can still type the username.", 14, "muted")

    local itemsCard = Kit.card(sendPage, "Items", "package")
    Kit.paragraph(itemsCard.body, "Equipped items are never sent. Copies with the lowest grade and level go first.", 14, "muted")
    local function freeOf(id)
        local slot = Game.inv and Game.inv.items[id]
        return slot and slot.free or 0
    end
    local function setAmount(id, amount)
        if sending then
            return notify("Sending Is On", "Turn off Auto Send or Auto Delivery before you change the amounts.", 5)
        end
        amount = math.clamp(math.floor(tonumber(amount) or 0), 0, freeOf(id))
        cfg.plan[id] = amount > 0 and amount or nil
        save()
        ui.dirty = true
    end
    -- All or Clear for one category
    local function fillGroup(kind, on)
        if sending then
            return notify("Sending Is On", "Turn off Auto Send before you change the amounts.", 5)
        end
        for _, item in ipairs(Game.catalog) do
            if item.kind == kind then
                local free = on and freeOf(item.id) or 0
                cfg.plan[item.id] = free > 0 and free or nil
            end
        end
        save()
        ui.dirty = true
    end
    -- One folder per category with an amount for every item, used by the Send and the Exchange page.
    -- source: plan, free(id), set(id, amount), fill(kind, on), note(item, free), empty
    local function amountFolders(parent, source)
        local folders = {}
        for _, group in ipairs(GROUPS) do
            local folder = { rows = {} }
            folder.view = Kit.folder(parent, group.title, nil, function(body)
                folder.buttons = Kit.buttons(body, {
                    { "All " .. group.short, "check", function() source.fill(group.id, true) end },
                    { "Clear " .. group.short, "close", function() source.fill(group.id, false) end },
                })
                folder.empty = Kit.label(body, source.empty, 14, "muted")
                for _, item in ipairs(Game.catalog) do
                    if item.kind == group.id then
                        local field, row = Kit.stepper(body, item.name, item.rarity, function(step)
                            source.set(item.id, (source.plan[item.id] or 0) + step)
                        end, function(text)
                            source.set(item.id, text)
                            ui.repaint = true
                        end)
                        -- Make room for the icon: the texts are the row's first frame
                        local texts, note = row:FindFirstChildWhichIsA("Frame"), nil
                        texts.Position = UDim2.fromOffset(48, 0)
                        texts.Size = UDim2.new(1, -266, 0, 0)
                        field.Parent.Position = UDim2.new(1, -64, 0, 0)
                        itemIcon(row, item, 36)
                        -- One button per item: All, or Clear once everything is chosen
                        local fill = Kit.button(row, "All", nil, function()
                            local free = source.free(item.id)
                            source.set(item.id, (source.plan[item.id] or 0) >= free and 0 or free)
                        end)
                        Kit.set(fill.frame, "AnchorPoint", Vector2.new(1, 0))
                        Kit.set(fill.frame, "Position", UDim2.fromScale(1, 0))
                        Kit.set(fill.frame, "Size", UDim2.fromOffset(56, 34))
                        for _, child in ipairs(texts:GetChildren()) do
                            if child:IsA("TextLabel") and child.Text == item.rarity then note = child end
                        end
                        table.insert(folder.rows, { item = item, field = field, row = row, note = note, fill = fill })
                    end
                end
                ui.dirty = true
            end)
            folder.note = source.note
            folders[group.id] = folder
        end
        return folders
    end
    local sendFolders = amountFolders(itemsCard.body, {
        plan = cfg.plan, free = freeOf, set = setAmount, fill = fillGroup, empty = "Nothing here can be traded now.",
        note = function(item, free) return item.rarity .. ", " .. free .. " can be sent", "muted" end,
    })
    local function paintFolders(folders, plan, free)
        for _, group in ipairs(GROUPS) do
            local folder, names, count, shown = folders[group.id], {}, 0, 0
            for _, item in ipairs(Game.catalog) do
                local n = item.kind == group.id and plan[item.id] or 0
                if n > 0 then
                    count = count + n
                    table.insert(names, n .. "x " .. item.name)
                end
            end
            folder.view.info(count > 0 and table.concat(names, ", ") or "Nothing selected", tostring(count), count == 0 and "muted" or nil)
            for _, line in ipairs(folder.rows) do
                local most, n = free(line.item), plan[line.item.id] or 0
                local visible = most > 0 or n > 0
                Kit.set(line.row, "Visible", visible)
                if visible then shown = shown + 1 end
                if line.note then
                    local text, tone = folder.note(line.item, most)
                    Kit.set(line.note, "Text", text)
                    Kit.set(line.note, "TextColor3", Kit.color(tone))
                end
                line.fill.text(n > 0 and n >= most and "Clear" or "All")
                if not line.field:IsFocused() then Kit.set(line.field, "Text", tostring(n)) end
            end
            if folder.empty then
                Kit.set(folder.empty, "Visible", shown == 0)
                Kit.set(folder.buttons, "Visible", shown > 0)
            end
        end
    end

    -- Page 3: Receive
    local receivePage = Shell.page("receive", "Receive", "inbox")
    local acceptSwitch = Kit.feature(receivePage, "Auto Accept", "inbox", cfg.autoAccept, function(on)
        cfg.autoAccept = on
        save()
        if on and not anyone and #cfg.from == 0 then
            notify("No Player Chosen", "Choose whose requests are accepted in the card below.", 5)
        end
        ui.dirty = true
    end)
    local readyCard = Kit.card(receivePage)
    Kit.toggle(readyCard.body, "Auto Ready", "Gets ready when the other player's offer is complete. If you add items yourself, Ready is left to you", cfg.autoReady, function(on)
        cfg.autoReady = on
        save()
    end)
    Kit.toggle(readyCard.body, "Decline Other Players", "Says no to requests from players who are not chosen", cfg.declineOthers, function(on)
        cfg.declineOthers = on
        save()
    end)
    local fromCard = Kit.card(receivePage, "Accept From", "users")
    local fromSlot = {}
    local fromMode
    fromMode = Kit.segment(fromCard.body, nil, nil, { { value = "chosen", label = "Chosen Players" }, { value = "all", label = "Everyone Here" } }, "chosen", function(value)
        if value ~= "all" then
            anyone = false
            ui.dirty = true
            return
        end
        fromMode:Set("chosen", false)
        Shell.confirm("Accept everyone here?", "Requests from every player in this server are accepted. You never give items, and this switches off when the script restarts.", "Accept Everyone", function()
            anyone = true
            fromMode:Set("all", false)
            ui.dirty = true
        end)
    end)
    local function toggleFrom(name)
        local index = indexOf(cfg.from, name)
        if index then table.remove(cfg.from, index) else table.insert(cfg.from, name) end
        save()
        ui.lists = true
    end
    local fromField
    fromField = Kit.input(fromCard.body, "Usernames", "Type one or more @usernames, or tap players below. The list is saved.", "", "Username", function(text)
        fromField.Text = ""
        for word in text:gmatch("[^%s,;]+") do
            local name, problem = cleanName(word)
            if not name then
                notify("Not Added", problem, 5)
            elseif not indexOf(cfg.from, name) then
                table.insert(cfg.from, name)
            end
        end
        save()
        ui.lists = true
    end)
    fromSlot.empty = Kit.label(fromCard.body, "No other player is here yet. You can still type the username.", 14, "muted")

    -- Page 4: Exchange
    local exchangePage = Shell.page("exchange", "Exchange", "gavel")
    Market.switch = Kit.feature(exchangePage, "Auto Sell", "gavel", false, function(on)
        if not on then return Market.stop("Off") end
        Market.switch:Set(false, false)
        local listed = next(cfg.offers) ~= nil
        if not Game.Exchange then
            return notify("Exchange Not Found", "The game was updated. Selling is off until the script is updated.", 6)
        elseif Market.left() == 0 and not listed then
            return notify("Nothing to Sell", "Add items from Your Bag first.", 5)
        end
        Shell.confirm("Sell " .. Market.left() .. " items for Gems?", "Each offer costs a listing fee that is not given back, and the game keeps 10% of a sale. A sold item cannot be returned.", "Start Selling", function() Market.start() end)
    end)
    Market.tile = Kit.tiles(exchangePage, { { "gems", "Gems" }, { "slots", "Slots Used" }, { "sold", "Items Sold", "good" } })
    -- What is being sold: one short row per chosen item
    Market.itemsCard = Kit.card(exchangePage, "Items to Sell", "package")
    Market.itemsEmpty = Kit.paragraph(Market.itemsCard.body, "Nothing chosen yet. Add items from Your Bag below, then turn on Auto Sell.", 14, "muted")
    Market.itemsSlot = Kit.group(Market.itemsCard.body, 8)
    Market.worth_ = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 44), BackgroundColor3 = Kit.color("back") }, Market.itemsCard.body)
    Kit.corner(Market.worth_, 11)
    Kit.label(Market.worth_, "You Receive", 14, "muted", nil, { Position = UDim2.fromOffset(13, 0), Size = UDim2.new(0.5, -13, 1, 0) })
    Market.estimate = Kit.label(Market.worth_, "", 18, "good", Enum.FontWeight.Bold, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -13, 0, 0), Size = UDim2.new(0.5, 0, 1, 0), TextXAlignment = Enum.TextXAlignment.Right })
    Market.clearAll = Kit.button(Market.itemsCard.body, "Clear All", "close", function()
        table.clear(cfg.sell)
        Market.held = {}
        save()
        ui.dirty = true
    end)
    function Market.set(id, amount)
        amount = math.clamp(math.floor(tonumber(amount) or 0), 0, Market.free(Game.byId[id]))
        cfg.sell[id] = amount > 0 and amount or nil
        Market.held[id] = nil
        save()
        ui.dirty = true
    end
    function Market.build(parent, item)
        local box = Kit.box(parent, { BackgroundTransparency = 0, BackgroundColor3 = Kit.color("back") })
        Kit.corner(box, 12)
        Kit.stroke(box, TONES[item.rarity] or "line", 0.7)
        Kit.pad(box, 10, 9, 10, 9)
        local field, head = Kit.stepper(box, item.name, item.rarity, function(step)
            Market.set(item.id, math.max(1, (cfg.sell[item.id] or 0) + step))
        end, function(text) Market.set(item.id, math.max(1, tonumber(text) or 1)) end)
        field.Parent.BackgroundColor3 = Kit.color("panel")
        field.Parent.Size, field.Parent.Position = UDim2.fromOffset(118, 34), UDim2.new(1, -90, 0, 2)
        local texts, note = head:FindFirstChildWhichIsA("Frame"), nil
        texts.Position, texts.Size = UDim2.fromOffset(50, 0), UDim2.new(1, -266, 0, 0)
        for _, child in ipairs(texts:GetChildren()) do
            if child:IsA("TextLabel") and child.Text == item.rarity then note = child end
        end
        itemIcon(head, item, 40)
        local all = Kit.button(head, "All", nil, function() Market.set(item.id, Market.free(item)) end)
        all.frame.AnchorPoint, all.frame.Position, all.frame.Size = Vector2.new(1, 0), UDim2.new(1, -40, 0, 2), UDim2.fromOffset(44, 34)
        local remove = Kit.make("TextButton", { Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 2), Size = UDim2.fromOffset(34, 34), BackgroundColor3 = Kit.color("panel") }, head)
        Kit.corner(remove, 9)
        Kit.icon(remove, "close", 15, "bad", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
        Kit.hover(remove, "panel", "line")
        Kit.click(remove, function() Market.set(item.id, 0) end)
        return { item = item, field = field, note = note }
    end

    -- What can be sold now, as picture tiles
    Market.bagCard = Kit.card(exchangePage, "Your Bag", "store")
    Market.kind, Market.find, Market.most = "egg", "", 9
    Market.search = Kit.field(Market.bagCard.body, "", "Search everything you can sell", function() end)
    Market.paintKinds = Kit.chips(Market.bagCard.body, { { value = "egg", label = "Fighters" }, { value = "gear", label = "Gear" }, { value = "pet", label = "Pets" } },
        function(value) return Market.find == "" and Market.kind == value end, function(value)
            Market.kind, Market.find, Market.most = value, "", 9
            Market.search.Text = ""
            ui.dirty = true
        end)
    STATE.connect(Market.search:GetPropertyChangedSignal("Text"), function()
        Market.find, Market.most = string.lower(Market.search.Text):match("^%s*(.-)%s*$"), 9
        Market.paintKinds()
        ui.dirty = true
    end)
    Market.bagHint = Kit.paragraph(Market.bagCard.body, "", 14, "muted")
    Market.bagSlot = Kit.group(Market.bagCard.body, 8)
    Market.more = Kit.button(Market.bagCard.body, "Show More", "down", function()
        Market.most = Market.most + 9
        ui.dirty = true
    end)
    Market.addAll = Kit.button(Market.bagCard.body, "Add All", "check", function()
        for _, item in ipairs(Game.catalog) do
            local free = item.kind == Market.kind and Market.free(item) or 0
            if free > 0 then cfg.sell[item.id] = free end
        end
        Market.held = {}
        save()
        ui.dirty = true
    end)
    function Market.tileOf(cell, item, free, price)
        ui.pictureTile(cell, item)
        Kit.label(cell, price and Logic.short(price) or "No price", 16, price and "text" or "faint", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(11, 61), Size = UDim2.new(1, -80, 0, 20) })
        Kit.label(cell, free .. " free", 13, "muted", nil, { Position = UDim2.fromOffset(11, 80), Size = UDim2.new(1, -80, 0, 17) })
        local add = Kit.button(cell, "Add", nil, function() Market.set(item.id, 1) end)
        add.frame.AnchorPoint, add.frame.Position, add.frame.Size = Vector2.new(1, 1), UDim2.new(1, -9, 1, -9), UDim2.fromOffset(56, 32)
    end
    function Market.paintItems(exchange)
        local worth, count, chosen, parts = 0, 0, {}, {}
        for _, item in ipairs(Game.catalog) do
            local n = cfg.sell[item.id] or 0
            if n > 0 then
                worth, count = worth + Market.expect(item.id, n, exchange), count + n
                table.insert(chosen, item)
                table.insert(parts, item.id)
            end
        end
        Kit.set(Market.itemsCard.note, "Text", count > 0 and count .. " selected" or "")
        Kit.set(Market.itemsEmpty, "Visible", count == 0)
        Kit.set(Market.itemsSlot, "Visible", count > 0)
        Kit.set(Market.worth_, "Visible", worth > 0)
        Kit.set(Market.clearAll.frame, "Visible", #chosen > 1)
        Kit.set(Market.estimate, "Text", "about " .. Logic.short(worth))
        local view = table.concat(parts, "|")
        if view ~= Market.itemsView then
            Market.itemsView = view
            if Market.itemsHolder then Market.itemsHolder:Destroy() end
            Market.itemsHolder, Market.rows = Kit.group(Market.itemsSlot, 8), {}
            for _, item in ipairs(chosen) do table.insert(Market.rows, Market.build(Market.itemsHolder, item)) end
        end
        for _, row in ipairs(Market.rows) do
            local item = row.item
            local n, price, held = cfg.sell[item.id] or 0, Market.prices[item.id], Market.held[item.id]
            local waits = Market.on and held and os.clock() < held[1]
            if not row.field:IsFocused() then Kit.set(row.field, "Text", tostring(n)) end
            if row.note then
                Kit.set(row.note, "Text", waits and held[2] or Market.free(item) .. " free" .. (price and "  ·  " .. Logic.short(price) .. " each" or ""))
                Kit.set(row.note, "TextColor3", Kit.color(waits and "warn" or "muted"))
            end
        end
        -- A search looks through every category
        local list, seen = {}, { Market.kind, Market.find, Market.most }
        for _, item in ipairs(Game.catalog) do
            local match = Market.find ~= "" and string.find(string.lower(item.name), Market.find, 1, true) or Market.find == "" and item.kind == Market.kind
            local free = match and not cfg.sell[item.id] and Market.free(item) or 0
            if free > 0 then
                table.insert(list, { item, free })
                if #list <= Market.most then table.insert(seen, item.id .. free .. Logic.short(Market.prices[item.id])) end
            end
        end
        seen = table.concat(seen, "|") .. #list
        if seen == Market.bagView then return end
        Market.bagView = seen
        if Market.bagHolder then Market.bagHolder:Destroy() end
        Market.bagHolder = Kit.group(Market.bagSlot, 8)
        local cells
        for index = 1, math.min(Market.most, #list) do
            local place = (index - 1) % 3 + 1
            if place == 1 then cells = Kit.columns(Market.bagHolder, 3, 106, 8) end
            Market.tileOf(cells[place], list[index][1], list[index][2], Market.prices[list[index][1].id])
        end
        Kit.set(Market.bagSlot, "Visible", #list > 0)
        Kit.set(Market.bagHint, "Text", #list > 0 and "Equipped and locked items are not shown and never sold. The lowest grade goes first." or Market.find ~= "" and "Nothing found." or "Nothing more here can be sold now.")
        Kit.set(Market.more.frame, "Visible", #list > Market.most)
        Market.more.text("Show More (" .. math.max(0, #list - Market.most) .. ")")
        Kit.set(Market.addAll.frame, "Visible", Market.find == "" and #list > 1)
        for _, group in ipairs(GROUPS) do
            if group.id == Market.kind then Market.addAll.text("Add All " .. group.short) end
        end
        Kit.set(Market.bagCard.note, "Text", #list .. (#list == 1 and " item" or " items"))
    end

    Market.priceCard = Kit.card(exchangePage, "How It Sells", "coins")
    Kit.segment(Market.priceCard.body, nil, nil, { { value = "smart", label = "Smart Price" }, { value = "instant", label = "Sell at Once" } }, cfg.sellMode, function(value)
        cfg.sellMode = value
        save()
        Market.held = {}
        ui.dirty = true
    end)
    Market.hint = Kit.paragraph(Market.priceCard.body, "", 14, "muted")
    Market.options = Kit.folder(Market.priceCard.body, "Selling Rules", nil, function(body)
        Kit.toggle(body, "Follow the Market", "Lowers the price step by step when nobody buys for about 10 minutes. Each step costs the listing fee again", cfg.follow, function(on)
            cfg.follow = on
            save()
            ui.dirty = true
        end)
        Kit.toggle(body, "Keep the Best Copies", "Never sells S and X gear, A and S pets or shiny pets. They can be worth many times more", cfg.keepTop, function(on)
            cfg.keepTop = on
            save()
            Market.held = {}
            ui.dirty = true
        end)
    end)
    Market.offersCard = Kit.card(exchangePage, "Your Offers", "store")
    Market.offersEmpty = Kit.label(Market.offersCard.body, "No offers on the Exchange.", 14, "muted")
    Market.sum = { card = Kit.card(exchangePage, "Sales Summary", "coins"), list = { view = "" } }
    do
        local sum = Market.sum
        local hero = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 58), BackgroundTransparency = 1 }, sum.card.body)
        Kit.label(hero, "Net Received", 14, "muted", nil, { Size = UDim2.new(0.6, 0, 0, 18) })
        sum.net = Kit.label(hero, "0", 30, "good", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(0, 20), Size = UDim2.new(0.6, 0, 0, 36) })
        local right = { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0.4, 0, 0, 18), TextXAlignment = Enum.TextXAlignment.Right }
        sum.coming = Kit.label(hero, "", 14, "muted", nil, right)
        right.Position, right.Size = UDim2.new(1, 0, 0, 27), UDim2.new(0.4, 0, 0, 24)
        sum.next = Kit.label(hero, "", 18, "text", Enum.FontWeight.SemiBold, right)
        local track = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 6), BackgroundColor3 = Kit.color("back") }, sum.card.body)
        Kit.corner(track, 3)
        sum.bar = Kit.make("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Kit.color("good") }, track)
        Kit.corner(sum.bar, 3)
        sum.tile = Kit.tiles(sum.card.body, { { "gross", "Gross Sales" }, { "tax", "Tax", "warn" }, { "fee", "Listing Fees", "warn" } }, 3, "back")
        sum.empty = Kit.label(sum.card.body, "No sales in this batch yet.", 14, "muted")
        sum.rows = { body = Kit.group(sum.card.body, 8) }
        Kit.buttons(sum.card.frame, { { "Start New Batch", "reset", function()
            Shell.confirm("Start a new batch?", "The summary goes back to zero. Your items, offers and Gems are not touched.", "Start New Batch", function()
                Market.batch(true)
                save()
                ui.dirty = true
            end)
        end } })
    end
    Market.logCard = Kit.card(exchangePage, "This Session", "clock")
    Market.logEmpty = Kit.label(Market.logCard.body, "No sales yet.", 14, "muted")
    Kit.buttons(Market.offersCard.frame, { { "Claim Now", "inbox", function()
        STATE.spawn(function()
            if Work.blocked() then return notify("Please Wait", "A trade or another step is still running.", 4) end
            Work.ready(1)
            task.wait(1.5) -- the answer arrives a moment later
            if not Work.ready() then
                task.wait(1)
                if not Work.ready() then return notify("Please Wait", "The Exchange is still loading. Try again in a moment.", 4) end
            end
            Market.claim(true)
        end)
    end } })

    -- One line with an icon: title and text on the left, value and note on the right
    function Work.row(parent, info)
        local row = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 52), BackgroundColor3 = Kit.color("back") }, parent)
        Kit.corner(row, 11)
        Kit.pad(row, 10, 7, 12, 7)
        local side = info.side or 116
        ui.itemIcon(row, info.item or {}, 38)
        Kit.label(row, info.title, 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(50, 0), Size = UDim2.new(1, -54 - side, 0, 19) })
        Kit.label(row, info.text, 14, "muted", nil, { Position = UDim2.fromOffset(50, 20), Size = UDim2.new(1, -54 - side, 0, 17) })
        local right = { AnchorPoint = Vector2.new(1, 0), TextXAlignment = Enum.TextXAlignment.Right, Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(side, 19) }
        Kit.label(row, info.value or "", 15, info.valueTone or "text", Enum.FontWeight.Bold, right)
        right.Position, right.Size = UDim2.new(1, 0, 0, 20), UDim2.fromOffset(side, 17)
        Kit.label(row, info.note or "", 13, info.noteTone or "faint", nil, right)
    end
    -- Rebuilds a list only when something in it changed
    function Work.rows(owner, card, empty, rows)
        local parts = {}
        for _, info in ipairs(rows) do
            table.insert(parts, table.concat({ info.title, info.text, info.value or "", info.note or "" }, "|"))
        end
        local view = table.concat(parts, "\n")
        if owner.view == view then return end
        owner.view = view
        if owner.holder then owner.holder:Destroy() end
        owner.holder = nil
        empty.Visible = #rows == 0
        if #rows == 0 then return end
        owner.holder = Kit.group(card.body, 8)
        for _, info in ipairs(rows) do Work.row(owner.holder, info) end
    end
    local OFFER = {
        pending = { "Joining the market", "warn" }, placing = { "Placing", "muted" }, open = { "On the market", "good" }, closing = { "Closing", "warn" },
        hold = { "Held by the game", "warn" }, closed = { "Ready to claim", "accent" },
    }
    -- 1,250,000
    function Market.digits(value)
        return (string.format("%d", value):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
    end
    Market.offerList, Market.logList = { view = "" }, { view = "" }
    function Market.paint()
        local exchange = Market.seen
        Market.switch:Set(Market.on, false)
        local idle = not Market.on and Market.status == "Off"
        Market.switch.status(idle and (next(cfg.sell) and "Ready. Turn it on to start selling" or "Choose items from Your Bag to begin") or Market.status, not idle and Market.tone or nil)
        Market.tile("gems", Logic.short(Gacha.gems))
        Market.tile("slots", exchange and tostring(exchange.SlotsUsed) .. " / " .. tostring(exchange.SlotCap) or "-")
        local all, items = Market.totals(exchange)
        Market.tile("sold", all.total > 0 and all.sold .. " / " .. all.total or "-")
        local sum, coming, rows = Market.sum, 0, {}
        for _, row in ipairs(items) do
            coming = coming + Market.expect(row.item.id, row.total - row.sold, exchange)
            if row.sold > 0 or row.fee > 0 then
                table.insert(rows, {
                    item = row.item, title = row.item.name, text = row.sold .. " of " .. row.total .. " sold" .. (row.sold > 0 and ", " .. Logic.short(row.gross / row.sold) .. " each" or ""),
                    value = (row.net < 0 and "-" or "") .. Logic.short(math.abs(row.net)), valueTone = row.net < 0 and "warn" or "good",
                    note = "Tax " .. Logic.short(row.tax) .. "  ·  Fee " .. Logic.short(row.fee), noteTone = "muted", side = 176,
                })
            end
        end
        Kit.set(sum.card.note, "Text", cfg.batch.at and "Since " .. os.date(os.time() - cfg.batch.at < 72000 and "%H:%M" or "%d %b, %H:%M", cfg.batch.at) or "")
        Kit.set(sum.net, "Text", (all.net < 0 and "-" or "") .. Market.digits(math.abs(all.net)))
        Kit.set(sum.net, "TextColor3", Kit.color(all.net < 0 and "warn" or "good"))
        Kit.set(sum.coming, "Text", coming > 0 and "Still to come" or "")
        Kit.set(sum.next, "Text", coming > 0 and "about " .. Logic.short(coming) or "")
        Kit.set(sum.bar, "Size", UDim2.fromScale(all.total > 0 and all.sold / all.total or 0, 1))
        sum.tile("gross", Logic.short(all.gross))
        sum.tile("tax", (all.tax > 0 and "-" or "") .. Logic.short(all.tax))
        sum.tile("fee", (all.fee > 0 and "-" or "") .. Logic.short(all.fee))
        Work.rows(sum.list, sum.rows, sum.empty, rows)
        Kit.set(Market.hint, "Text", cfg.sellMode == "smart"
            and "For fighters, gear and pets. Sells to a waiting buyer when the offer is close, else just under the cheapest seller. Fast sales raise the next price, and an item nobody buys comes down step by step. The most valuable items go first."
            or "Sells to the highest waiting buyer. This is the fastest way, for a little less.")
        Market.options.info((cfg.follow and "Follows the market" or "Fixed price") .. "  ·  " .. (cfg.keepTop and "Best copies kept" or "Sells every grade"), "")
        if ui.page == "exchange" then Market.paintItems(exchange) end
        local offers = {}
        for _, offer in pairs(exchange and exchange.Offers or {}) do
            if offer.Side == "sell" then
                local id, state = Market.itemOf(offer.ItemKey), OFFER[offer.Status] or { "Checking", "muted" }
                local sold = tonumber(offer.Filled) or 0
                if offer.Status == "closed" and sold > 0 then state = { "Sold", "good" } end
                -- What this offer brings when all of it sells at its price
                local many, own = tonumber(offer.Qty) or 1, cfg.offers[offer.OfferId]
                local gross = offer.Price * many
                local tax, fee = math.floor(gross * (tonumber(exchange.TaxBps) or 1000) / 10000), own and tonumber(own.fee) or 0
                table.insert(offers, {
                    item = Game.byId[id], title = nameOf(id) .. (many > 1 and "  x" .. many or ""), order = tostring(offer.OfferId), valueTone = state[2],
                    text = state[1] .. (many > 1 and ", " .. sold .. " of " .. many .. " sold" or own and "" or ", by you") .. ", " .. Logic.short(offer.Price) .. (many > 1 and " each" or ""),
                    value = Logic.short(gross - tax - fee) .. " net", note = "Tax " .. Logic.short(tax) .. (own and "  ·  Fee " .. Logic.short(fee) or ""), noteTone = "muted", side = 160,
                })
            end
        end
        table.sort(offers, function(a, b) return a.order < b.order end)
        Work.rows(Market.offerList, Market.offersCard, Market.offersEmpty, offers)
        local lines = {}
        for _, entry in ipairs(Market.log) do
            table.insert(lines, {
                item = Game.byId[entry.item], title = nameOf(entry.item) .. ((entry.count or 1) > 1 and "  x" .. entry.count or ""), text = entry.text, valueTone = "good", side = 130,
                value = entry.gems and "+" .. Logic.short(entry.gems) or "", note = (entry.tax and "Tax " .. Logic.short(entry.tax) .. "  ·  " or "") .. entry.time,
            })
        end
        Work.rows(Market.logList, Market.logCard, Market.logEmpty, lines)
        if Market.logCard.note then
            Kit.set(Market.logCard.note, "Text", Market.worth > 0 and string.format("%d sold, %+.1f%% vs recent sales", Market.sold, (Market.paid / Market.worth - 1) * 100) or "")
        end
        Shell.navState("exchange", Market.on and "On" or "Off", Market.on)
    end

    -- Page 5: Snipe. Everything the Exchange takes: passes, items, fighters, gear, pets, skins and charms
    Snipe.page = Shell.page("snipe", "Snipe", "eye")
    Snipe.switch = Kit.feature(Snipe.page, "Auto Snipe", "eye", false, function(on)
        if not on then return Snipe.stop("Off") end
        Snipe.switch:Set(false, false)
        if not Game.Exchange then
            return notify("Exchange Not Found", "The game was updated. Buying is off until the script is updated.", 6)
        elseif Snipe.left() == 0 and not next(cfg.bids) then
            return notify("No Targets", "Add an item from the Market first.", 5)
        end
        Shell.confirm("Buy " .. Snipe.left() .. (Snipe.left() == 1 and " item" or " items") .. " with your Gems?", "It looks for the lowest price, pays at most 2% over the usual price, and always keeps " .. Logic.short(cfg.snipeKeep) .. " Gems. A waiting buy offer holds its Gems until it is filled or you turn this off. A bought item cannot be returned.", "Start Sniping", function() Snipe.start() end)
    end)
    Snipe.tile = Kit.tiles(Snipe.page, { { "use", "Gems to Use" }, { "bought", "Bought", "good" }, { "spent", "Gems Spent", "warn" } })
    Snipe.digits = Market.digits
    -- A typed amount to keep, never under the least. Without a number the old amount stays
    function Work.keep(text, old)
        local value = Logic.number(text)
        if not value then
            notify("Not a Number", "Type an amount like 1000000, 2.5m or 10m.", 5)
        elseif value < Logic.KEEP then
            notify("At Least 1M", "1M Gems are always kept, so it was set to 1M.", 5)
        end
        return value and math.max(Logic.KEEP, value) or old
    end

    Snipe.targets = Kit.card(Snipe.page, "Your Targets", "flag")
    Snipe.empty = Kit.paragraph(Snipe.targets.body, "Nothing chosen yet. Add items from the Market below, then turn on Auto Snipe.", 14, "muted")
    Snipe.back = Kit.buttons(Snipe.targets.body, { { "Take Gems Back", "undo", function() if not Snipe.on then Snipe.clear() end end } })
    -- A pass works once per account. Small items are bought in large numbers
    function Snipe.most(item) return item.kind == "pass" and 1 or item.kind == "item" and 999 or 99 end
    function Snipe.want(id, amount)
        local item = Game.byId[id]
        amount = math.clamp(math.floor(tonumber(amount) or 0), 0, item and Snipe.most(item) or 99)
        local target = cfg.snipe[id]
        if amount == 0 then
            cfg.snipe[id] = nil
        elseif target then
            target.want = amount
        else
            cfg.snipe[id] = { want = amount, grade = 0 }
        end
        Snipe.held[id], Snipe.notes[id] = nil, nil
        save()
        ui.dirty = true
    end
    function Snipe.build(parent, item)
        local row = { item = item }
        local box = Kit.box(parent, { BackgroundTransparency = 0, BackgroundColor3 = Kit.color("back") })
        Kit.corner(box, 12)
        Kit.stroke(box, TONES[item.rarity] or "line", 0.7)
        Kit.pad(box, 12, 11, 12, 12)
        Kit.stack(box, 10)
        -- Small items move in tens
        local size = item.kind == "item" and 10 or 1
        local field, head = Kit.stepper(box, item.name, item.rarity, function(step)
            local target = cfg.snipe[item.id]
            local now = target and target.want or 0
            Snipe.want(item.id, math.max(1, step > 0 and (now // size + 1) * size or (math.ceil(now / size) - 1) * size))
        end, function(text) Snipe.want(item.id, math.max(1, tonumber(text) or 1)) end)
        row.field = field
        field.Parent.BackgroundColor3 = Kit.color("panel")
        field.Parent.Position = UDim2.new(1, -42, 0, 2)
        field.Parent.Visible = item.kind ~= "pass"
        local texts = head:FindFirstChildWhichIsA("Frame")
        texts.Position, texts.Size = UDim2.fromOffset(50, 0), UDim2.new(1, item.kind == "pass" and -96 or -244, 0, 0)
        ui.itemIcon(head, item, 40)
        local remove = Kit.make("TextButton", { Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 2), Size = UDim2.fromOffset(34, 34), BackgroundColor3 = Kit.color("panel") }, head)
        Kit.corner(remove, 9)
        Kit.icon(remove, "close", 15, "bad", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
        Kit.hover(remove, "panel", "line")
        Kit.click(remove, function() Snipe.want(item.id, 0) end)
        local cells = Kit.columns(box, 3, 46)
        row.price = {}
        for index, info in ipairs({ { "Ask", "Cheapest" }, { "Bid", "Top Buyer" }, { "Usual", "Usual" } }) do
            local cell = cells[index]
            cell.BackgroundTransparency, cell.BackgroundColor3 = 0, Kit.color("panel")
            Kit.corner(cell, 9)
            Kit.label(cell, info[2], 13, "muted", nil, { Position = UDim2.fromOffset(10, 5), Size = UDim2.new(1, -16, 0, 16) })
            row.price[info[1]] = Kit.label(cell, "-", 16, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(10, 22), Size = UDim2.new(1, -16, 0, 19) })
        end
        if item.kind == "gear" or item.kind == "pet" then
            local grades = {}
            for index, name in ipairs(item.kind == "gear" and { "Any Grade", "C+", "B+", "A+", "S+", "X" } or { "Any Grade", "C+", "B+", "A+", "S" }) do
                table.insert(grades, { value = index - 1, label = name })
            end
            Kit.chips(box, grades, function(value)
                return cfg.snipe[item.id] ~= nil and cfg.snipe[item.id].grade == value
            end, function(value)
                if not cfg.snipe[item.id] then return end
                cfg.snipe[item.id].grade = value
                Snipe.held[item.id], Snipe.notes[item.id], Snipe.books[item.id], Snipe.since[item.id] = nil, nil, nil, nil
                save()
                ui.dirty = true
            end)
        end
        local lines = Kit.group(box, 2)
        row.most = Kit.label(lines, "", 14, "text", Enum.FontWeight.SemiBold)
        row.note = Kit.paragraph(lines, "", 14, "muted")
        return row
    end

    Snipe.addCard = Kit.card(Snipe.page, "Market", "store")
    Snipe.kind, Snipe.find, Snipe.count_ = "pass", "", 9
    Snipe.search = Kit.field(Snipe.addCard.body, "", "Search everything, for example Elemental Key", function() end)
    Snipe.paintKinds = Kit.chips(Snipe.addCard.body, {
        { value = "pass", label = "Passes" }, { value = "item", label = "Items" }, { value = "egg", label = "Fighters" }, { value = "gear", label = "Gear" },
        { value = "pet", label = "Pets" }, { value = "skin", label = "Skins" }, { value = "charm", label = "Charms" },
    }, function(value) return Snipe.find == "" and Snipe.kind == value end, function(value)
        Snipe.kind, Snipe.find, Snipe.count_ = value, "", 9
        Snipe.search.Text = ""
        ui.dirty = true
    end)
    STATE.connect(Snipe.search:GetPropertyChangedSignal("Text"), function()
        Snipe.find = string.lower(Snipe.search.Text):match("^%s*(.-)%s*$")
        Snipe.count_ = 9
        Snipe.paintKinds()
        ui.dirty = true
    end)
    Snipe.hint = Kit.paragraph(Snipe.addCard.body, "", 14, "muted")
    Snipe.gridSlot = Kit.group(Snipe.addCard.body, 8)
    Snipe.more = Kit.button(Snipe.addCard.body, "Show More", "down", function()
        Snipe.count_ = Snipe.count_ + 9
        ui.dirty = true
    end)
    Snipe.HINTS = {
        pass = "A bought pass is a voucher. Open your Bag in the game to use it.",
        item = "Keys, eggs, tokens and chests. They are bought in large numbers.",
        skin = "Skins change how a fighter looks.", charm = "Worn by a pet, a Charm gives more HP and ATK.",
    }

    Snipe.modeCard = Kit.card(Snipe.page)
    Snipe.modeFolder = Kit.folder(Snipe.modeCard.body, "How It Buys", "Smart price, never more than 2% over the usual one", function(body)
        Kit.paragraph(body, "No maximum needed. A buy offer goes on the Exchange at once, at a low price. It goes up 1% every 3 minutes until you are first in line, at most 2% over the usual price. A seller far under the usual price is bought right away, and so are small items like Elemental Keys.", 14, "muted")
        Snipe.keep = Kit.input(body, "Always Keep", "Gems that are never used here, at least 1M. You can type 2.5m or 10m.", "", "1,000,000", function(text)
            cfg.snipeKeep = Work.keep(text, cfg.snipeKeep)
            save()
            ui.dirty = true
        end)
        ui.dirty = true
    end)
    Snipe.logCard = Kit.card(Snipe.page, "This Session", "clock")
    Snipe.logEmpty = Kit.label(Snipe.logCard.body, "Nothing bought yet.", 14, "muted")
    Snipe.logList = { view = "" }
    -- One tile of the Market: picture, name, price and the button to add it
    function Snipe.tileOf(cell, item, price, owned)
        ui.pictureTile(cell, item)
        Kit.label(cell, price and Logic.short(price) or "No price", 16, price and "text" or "faint", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(11, 61), Size = UDim2.new(1, -80, 0, 20) })
        Kit.label(cell, item.rarity, 13, TONES[item.rarity] or "muted", nil, { Position = UDim2.fromOffset(11, 80), Size = UDim2.new(1, -80, 0, 17) })
        if owned then
            Kit.label(cell, "Owned", 14, "good", Enum.FontWeight.SemiBold, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 69), Size = UDim2.fromOffset(60, 18), TextXAlignment = Enum.TextXAlignment.Right })
        else
            local add = Kit.button(cell, "Add", nil, function() Snipe.want(item.id, item.kind == "item" and 10 or 1) end)
            add.frame.AnchorPoint, add.frame.Position, add.frame.Size = Vector2.new(1, 1), UDim2.new(1, -9, 1, -9), UDim2.fromOffset(56, 32)
        end
    end
    -- A search looks through every category
    function Snipe.paintChoices()
        local list, view = {}, { Snipe.kind, Snipe.find, Snipe.count_ }
        for _, item in ipairs(Game.shop) do
            local match = Snipe.find ~= "" and string.find(string.lower(item.name), Snipe.find, 1, true) or Snipe.find == "" and item.kind == Snipe.kind
            if match and item.buy and not item.closed and not cfg.snipe[item.id] then
                table.insert(list, item)
                if #list <= Snipe.count_ then table.insert(view, item.id .. Logic.short(Snipe.last[item.buy]) .. tostring(Snipe.owned(item))) end
            end
        end
        view = table.concat(view, "|") .. #list
        if view == Snipe.view then return end
        Snipe.view = view
        if Snipe.holder then Snipe.holder:Destroy() end
        Snipe.holder = Kit.group(Snipe.gridSlot, 8)
        local cells
        for index = 1, math.min(Snipe.count_, #list) do
            local place = (index - 1) % 3 + 1
            if place == 1 then cells = Kit.columns(Snipe.holder, 3, 106, 8) end
            Snipe.tileOf(cells[place], list[index], Snipe.last[list[index].buy], Snipe.owned(list[index]))
        end
        local hint = #list == 0 and "Nothing found." or Snipe.find == "" and Snipe.HINTS[Snipe.kind] or ""
        Kit.set(Snipe.hint, "Text", hint)
        Kit.set(Snipe.hint, "Visible", hint ~= "")
        Kit.set(Snipe.more.frame, "Visible", #list > Snipe.count_)
        Snipe.more.text("Show More (" .. math.max(0, #list - Snipe.count_) .. ")")
        Kit.set(Snipe.addCard.note, "Text", #list .. (#list == 1 and " item" or " items"))
    end
    function Snipe.paint()
        Snipe.switch:Set(Snipe.on, false)
        local idle = not Snipe.on and Snipe.status == "Off"
        Snipe.switch.status(idle and (next(cfg.snipe) and "Ready. Turn it on to start buying" or "Choose items from the Market to begin") or Snipe.status, not idle and Snipe.tone or nil)
        Snipe.tile("use", Logic.short(math.max(0, Gacha.gems - cfg.snipeKeep)))
        Snipe.tile("bought", Snipe.bought)
        Snipe.tile("spent", Logic.short(Snipe.spent))
        Shell.navState("snipe", Snipe.on and "On" or "Off", Snipe.on)
        if ui.page ~= "snipe" then return end
        if Snipe.keep and not Snipe.keep:IsFocused() then Kit.set(Snipe.keep, "Text", Snipe.digits(cfg.snipeKeep)) end
        local ids, count = {}, 0
        for _, item in ipairs(Game.shop) do
            if cfg.snipe[item.id] then
                table.insert(ids, item)
                count = count + cfg.snipe[item.id].want
            end
        end
        local parts = {}
        for _, item in ipairs(ids) do table.insert(parts, item.id) end
        local view = table.concat(parts, "|")
        if view ~= Snipe.targetView then
            Snipe.targetView = view
            if Snipe.rowsHolder then Snipe.rowsHolder:Destroy() end
            Snipe.rowsHolder, Snipe.rows = Kit.group(Snipe.targets.body, 10), {}
            for _, item in ipairs(ids) do table.insert(Snipe.rows, Snipe.build(Snipe.rowsHolder, item)) end
        end
        Kit.set(Snipe.rowsHolder, "Visible", #ids > 0)
        Snipe.modeFolder.info("Keeps " .. Logic.short(cfg.snipeKeep) .. " Gems", "")
        Kit.set(Snipe.empty, "Visible", #ids == 0)
        Kit.set(Snipe.back, "Visible", not Snipe.on and next(cfg.bids) ~= nil)
        Kit.set(Snipe.targets.note, "Text", count > 0 and count .. " to buy" or "")
        for _, row in ipairs(Snipe.rows or {}) do
            local target, seen, note = cfg.snipe[row.item.id], Snipe.books[row.item.id], Snipe.notes[row.item.id]
            local book = seen and seen.book or {}
            local usual = Logic.usual(book)
            for name, label in pairs(row.price) do
                local value = name == "Usual" and usual or name ~= "Usual" and tonumber(book[name])
                Kit.set(label, "Text", value and Logic.short(value) or "-")
            end
            if not row.field:IsFocused() then Kit.set(row.field, "Text", tostring(target.want)) end
            local most = Logic.limit(book, Snipe.on and Snipe.waited(row.item.id) or 0)
            -- What the server really holds for this item, not what is planned
            local live
            for _, offer in pairs(Market.seen and Market.seen.Offers or {}) do
                local mine = cfg.bids[offer.OfferId]
                if mine and mine.item == row.item.id then live = offer end
            end
            local each = Logic.deep(book) and usual or most
            Kit.set(row.most, "Text", live and "Buy offer: " .. Logic.short(live.Price) .. (target.want > 1 and " each" or "") .. (live.Status == "open" and "  ·  on the market" or live.Status == "closed" and "  ·  closed" or "  ·  starting")
                or Snipe.on and "No buy offer yet" or each and (Logic.deep(book) and "Buys at " or "Starts at ") .. Logic.short(each) .. (target.want > 1 and " each, about " .. Logic.short(each * target.want) .. " in total" or " or less") or "Looking up the price")
            Kit.set(row.most, "TextColor3", Kit.color(live and live.Status == "open" and "good" or "text"))
            local full = Snipe.on and not live and Market.seen and Market.seen.SlotsUsed >= Market.seen.SlotCap
            local limit = row.item.group and Market.seen and Market.seen.GroupLimits and tonumber(Market.seen.GroupLimits[row.item.group])
            Kit.set(row.note, "Text", full and "All Exchange slots are in use. Cancel one offer, or wait until one is sold"
                or Snipe.on and note and note[1] or Snipe.on and "Waiting for its turn" or Snipe.owned(row.item) and "You already own this pass"
                or limit and target.want > limit and "The game allows " .. limit .. " every " .. tostring(Market.seen.LimitHours or 12) .. " hours, so this takes longer" or "Ready")
            Kit.set(row.note, "TextColor3", Kit.color((full or Snipe.owned(row.item)) and "warn" or Snipe.on and note and note[2] or "muted"))
        end
        Snipe.paintChoices()
        local lines = {}
        for _, entry in ipairs(Snipe.log) do
            local back = entry.gems < 0
            table.insert(lines, { item = Game.byId[entry.item], title = nameOf(entry.item), text = entry.text, value = (back and "+" or "-") .. Logic.short(math.abs(entry.gems)), valueTone = back and "good" or "warn", note = entry.time })
        end
        Work.rows(Snipe.logList, Snipe.logCard, Snipe.logEmpty, lines)
    end

    -- Page 6: Summon
    local summonPage = Shell.page("summon", "Summon", "sparkles")
    Gacha.switch = Kit.feature(summonPage, "Auto Summon", "sparkles", false, function(on)
        if not on then return Gacha.stop("Off") end
        Gacha.switch:Set(false, false)
        if not Game.Banner or not Gacha.costs.standard then
            return notify("Summon Not Ready", "The summon prices are not loaded yet. Try again in a moment.", 5)
        end
        Shell.confirm("Summon with your Gems?", "Summons go on until " .. Logic.short(cfg.keepGems) .. " Gems are left, and again when you earn more. Spent Gems cannot be returned.", "Start Summoning", function() Gacha.start() end)
    end)
    Gacha.tile = Kit.tiles(summonPage, { { "use", "Gems to Use" }, { "pulls", "Summons" }, { "spent", "Gems Spent", "warn" } })
    local bannerCard = Kit.card(summonPage, "Banner", "layers")
    Kit.segment(bannerCard.body, nil, nil, { { value = "standard", label = "Standard x50" }, { value = "limited", label = "Limited x10" }, { value = "mix", label = "Mix Both" } }, cfg.summonMode, function(value)
        cfg.summonMode = value
        Gacha.turn = 1
        save()
        ui.dirty = true
    end)
    Gacha.hint = Kit.paragraph(bannerCard.body, "", 14, "muted")
    Gacha.lines = { standard = Kit.line(bannerCard.body, "Standard x50"), limited = Kit.line(bannerCard.body, "Limited x10"), name = Kit.line(bannerCard.body, "Limited banner") }
    local keepCard = Kit.card(summonPage, "Keep Gems", "shield")
    local KEEP = { 1e6, 2.5e6, 5e6, 1e7, 2.5e7, 5e7 }
    local function setKeep(value)
        cfg.keepGems = value
        save()
        ui.repaint = true
        ui.dirty = true
        if Gacha.paintKeep then Gacha.paintKeep() end
    end
    Gacha.field = Kit.input(keepCard.body, "Always Keep", "Summons never go below this amount, at least 1M. You can type 2.5m or 10m.", "", "1,000,000", function(text)
        setKeep(Work.keep(text, cfg.keepGems))
    end)
    local quick = {}
    for _, value in ipairs(KEEP) do table.insert(quick, { value = value, label = Logic.short(value) }) end
    Gacha.paintKeep = Kit.chips(keepCard.body, quick, function(value) return value == cfg.keepGems end, setKeep)
    local pullCard = Kit.card(summonPage, "Secret and Divine Pulls", "gift")
    local pullEmpty = Kit.label(pullCard.body, "None yet in this session.", 14, "muted")
    Gacha.list = { view = "" }
    function Gacha.paint()
        local costs = Gacha.costs
        Gacha.switch:Set(Gacha.on, false)
        Gacha.switch.status(Gacha.status, Gacha.tone)
        Gacha.tile("use", Logic.short(math.max(0, Gacha.gems - cfg.keepGems)))
        Gacha.tile("pulls", Gacha.pulls)
        Gacha.tile("spent", Logic.short(Gacha.spent))
        Kit.set(Gacha.hint, "Text", cfg.summonMode == "mix" and "One Standard x50, then one Limited x10, and so on. Without a live limited banner only Standard is used."
            or cfg.summonMode == "limited" and "Only the limited banner. It waits while no limited banner is live." or "Only the standard banner, 50 at a time.")
        Gacha.lines.standard(costs.standard and Logic.short(costs.standard) .. " Gems" or "-")
        Gacha.lines.limited(costs.limited and Logic.short(costs.limited) .. " Gems" or "Not live", costs.limited and "text" or "muted")
        Gacha.lines.name(Gacha.banner and nice(Gacha.banner.name or Gacha.banner.id) or "None now", Gacha.banner and "accent" or "muted")
        if not Gacha.field:IsFocused() then
            Kit.set(Gacha.field, "Text", (tostring(math.floor(cfg.keepGems)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")))
        end
        local lines = {}
        for _, entry in ipairs(Gacha.log) do
            table.insert(lines, { item = Game.byId[entry.item], title = entry.name, text = entry.text, note = entry.time })
        end
        Work.rows(Gacha.list, pullCard, pullEmpty, lines)
        Kit.set(pullCard.note, "Text", Gacha.best > 0 and Gacha.best .. " total" or "")
        Shell.navState("summon", Gacha.on and "On" or "Off", Gacha.on)
    end

    -- Page 7: Elemental Rush. Choose bosses, look at the line-up, turn it on. Everything else is automatic
    Rush.page = Shell.page("rush", "Elem Rush", "swords")
    -- From the switch or, when the line-up was not ready yet, from the painter a moment later
    function Rush.begin()
        Rush.wanted = nil
        local uses, allowed, plan = {}, {}, Rush.plan
        for _, id in ipairs(Rush.chosen()) do
            for _, unit in ipairs(plan.view[id] and plan.view[id].units or {}) do
                if unit.use > 0 and not allowed[unit.key] then
                    table.insert(uses, unit.use .. "x " .. unit.name)
                    allowed[unit.key] = unit.use
                end
            end
        end
        if plan.breaks > 0 then allowed.breaks = plan.breaks end
        local function go()
            Rush.allowed = allowed
            Rush.start()
        end
        -- Only what can never be undone needs a question. All other costs are shown on the page
        if #uses == 0 and plan.breaks == 0 then return go() end
        local text = ""
        if #uses > 0 then text = "From your Bag it uses " .. table.concat(uses, ", ") .. ". A used copy joins your fighters and can never be sold or traded again." end
        if plan.breaks > 0 then text = text .. (text ~= "" and " " or "") .. "Limit breaks use up " .. plan.breaks .. " spare copies of gear, they are gone for good." end
        Shell.confirm("Use these units?", text, "Start Fighting", go)
    end
    Rush.switch = Kit.feature(Rush.page, "Auto Elemental Rush", "swords", false, function(on)
        if not on then
            Rush.wanted = nil
            return Rush.stop("Off")
        end
        Rush.switch:Set(false, false)
        if not Game.Elem then
            return notify("Not Ready", "Elemental Rush is not loaded yet. Try again in a moment.", 5)
        elseif #Rush.chosen() == 0 then
            return notify("No Boss Chosen", "Choose one or more bosses first.", 5)
        end
        Rush.wanted = not Rush.wanted or nil
        ui.dirty = true
    end)
    Rush.tile = Kit.tiles(Rush.page, { { "rate", "Win Rate", "good" }, { "wins", "Wins This Session" }, { "keys", "Elemental Keys", "accent" } })

    Rush.bossCard = Kit.card(Rush.page, "Choose Bosses", "flag")
    Rush.bossRows = {}
    function Rush.changed()
        save()
        Rush.planned = -60
        ui.dirty = true
    end
    local function rateTone(rate)
        return not rate and "muted" or rate >= 0.6 and "good" or rate >= 0.25 and "warn" or "bad"
    end
    local function percent(rate) return math.floor(rate * 100 + 0.5) .. "%" end
    -- A few fights say little, so they are shown as they are: "2 of 3"
    local function score(rate)
        return not rate.value and "New" or rate.n < 5 and rate.won .. " of " .. rate.n or percent(rate.value)
    end
    local center = Enum.TextXAlignment.Center
    function Rush.buildBosses()
        local cells = Kit.columns(Rush.bossCard.body, #Game.Elem.List, 142, 8)
        for index, id in ipairs(Game.Elem.List) do
            local boss, item = Rush.boss(id), Rush.pictures[id] or {}
            local cell = Kit.make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Kit.color("back") }, cells[index])
            Kit.corner(cell, 12)
            local edge = Kit.stroke(cell, "line")
            local face = itemIcon(cell, item, 52)
            face.AnchorPoint, face.Position = Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, 12)
            local function text(value, size, tone, y, weight)
                return Kit.label(cell, value, size, tone, weight, { Position = UDim2.fromOffset(4, y), Size = UDim2.new(1, -8, 0, size + 4), TextXAlignment = center })
            end
            text(boss.name, 14, "text", 71, Enum.FontWeight.SemiBold)
            local rate = text("", 17, "muted", 91, Enum.FontWeight.Bold)
            local wins = text("", 13, "muted", 115)
            local box = Kit.make("Frame", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -7, 0, 7), Size = UDim2.fromOffset(20, 20), BackgroundColor3 = Kit.color("accent") }, cell)
            Kit.corner(box, 10)
            Kit.icon(box, "check", 13, "ink", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
            Kit.click(cell, function()
                cfg.rushBosses[id] = not cfg.rushBosses[id] or nil
                if cfg.rushBosses[id] then Rush.focus = id end
                Rush.changed()
            end)
            Rush.bossRows[id] = { cell = cell, edge = edge, wins = wins, rate = rate, box = box }
        end
        Rush.all = Kit.button(Rush.bossCard.body, "Choose All", nil, function()
            local full = #Rush.chosen() == #Game.Elem.List
            for _, id in ipairs(Game.Elem.List) do cfg.rushBosses[id] = not full or nil end
            Rush.changed()
        end)
    end

    Rush.teamCard = Kit.card(Rush.page, "Line-up Preview", "users")
    Rush.teamEmpty = Kit.label(Rush.teamCard.body, "Choose a boss to see its line-up.", 14, "muted")
    Rush.tabHolder = Kit.group(Rush.teamCard.body, 8)
    Rush.teamSlot = Kit.group(Rush.teamCard.body, 12)

    -- Smart Improve: what would make the line-up win more, and everything it costs, before anything is used
    do
        local Up = Rush.up
        Up.card = Kit.card(Rush.page, "Smart Improve", "sparkles")
        Kit.paragraph(Up.card.body, "Makes the chosen line-ups stronger: limit breaks with your spare gear, grades from your Bag, and only the purchases that help most. Nothing is used before you confirm.", 14, "muted")
        Up.goals = Kit.segment(Up.card.body, nil, nil, { { value = 0.8, label = "80% Goal" }, { value = 0.9, label = "90% Goal" }, { value = 0.98, label = "Highest" } }, cfg.rushGoal, function(value)
            cfg.rushGoal = value
            if not Up.running then Up.status = "Off" end
            save()
            ui.dirty = true
        end)
        Up.bossSlot = Kit.group(Up.card.body, 8)
        Up.tile = Kit.tiles(Up.card.body, { { "gems", "Gems to Spend", "warn" }, { "copies", "Copies Used" }, { "total", "Total Value Used", "accent" } }, 3, "back")
        Up.listBox = { body = Kit.group(Up.card.body, 8) }
        Up.empty = Kit.paragraph(Up.listBox.body, "", 14, "muted")
        Up.list = { view = "" }
        Up.hint = Kit.paragraph(Up.card.body, "", 14, "muted")
        Up.button = Kit.button(Up.card.body, "Improve Line-up", "sparkles", function()
            if Up.on then return Up.stop("Stopped. What is done stays", "warn") end
            local plan = Up.plan
            if Up.running or Up.thinking or not plan or #plan.jobs == 0 or Up.wished ~= Up.wish() then return end
            local text = {}
            if plan.gems > 0 then table.insert(text, "Spends up to " .. Logic.short(plan.gems) .. " Gems.") end
            if plan.copies > 0 then table.insert(text, "Uses up " .. plan.copies .. " of your copies, worth about " .. Logic.short(plan.worth) .. " Gems. They are gone for good.") end
            table.insert(text, "The win rate is an estimate, not a promise." .. (Rush.on and " The fights pause until it is done." or ""))
            Shell.confirm("Improve the line-up?", table.concat(text, " "), "Improve", function()
                if Up.on or Up.running or os.clock() - plan.at > 300 or Up.wished ~= Up.wish() then return notify("Estimate Changed", "Look at the new estimate, then confirm again.", 5) end
                Up.start(plan)
            end)
        end, "primary")
        Up.folder = Kit.folder(Up.card.body, "Improve Limits", nil, function(body)
            Kit.toggle(body, "Buy Missing Gear", "Looks for one to three pieces on the Exchange, at most 2% over the usual price. The game sells only a few every some hours", cfg.rushBuy, function(on)
                cfg.rushBuy = on
                save()
                ui.dirty = true
            end)
            Up.field = Kit.input(body, "Most Gems to Spend", "For all purchases together. You can type 2.5m or 10m.", "", "25,000,000", function(text)
                local value = Logic.number(text)
                if not value then notify("Not a Number", "Type an amount like 1000000, 2.5m or 10m.", 5) end
                cfg.rushMost = value and math.max(0, math.floor(value)) or cfg.rushMost
                save()
                ui.dirty = true
            end)
            ui.dirty = true
        end)
        -- One boss: picture, name, and the win rate now and after
        function Up.drawBoss(parent, id, info)
            local row = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 58), BackgroundColor3 = Kit.color("back") }, parent)
            Kit.corner(row, 12)
            itemIcon(row, Rush.pictures[id] or {}, 38).Position = UDim2.fromOffset(10, 10)
            Kit.label(row, Rush.boss(id).name, 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(60, 9), Size = UDim2.new(0.5, -60, 0, 20) })
            local right = { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -13, 0, 8), Size = UDim2.fromOffset(54, 22), TextXAlignment = Enum.TextXAlignment.Right }
            Kit.label(row, percent(info.after), 18, rateTone(info.after), Enum.FontWeight.Bold, right)
            right.Position, right.Size = UDim2.new(1, -72, 0, 10), UDim2.fromOffset(120, 19)
            Kit.label(row, percent(info.before) .. " now, then", 14, "muted", nil, right)
            local track = Kit.make("Frame", { Position = UDim2.fromOffset(60, 38), Size = UDim2.new(1, -73, 0, 6), BackgroundColor3 = Kit.color("line") }, row)
            Kit.corner(track, 3)
            for _, part in ipairs({ { info.after, 0.45 }, { info.before, 0 } }) do
                local fill = Kit.make("Frame", { Size = UDim2.fromScale(part[1], 1), BackgroundColor3 = Kit.color(rateTone(info.after)), BackgroundTransparency = part[2] }, track)
                Kit.corner(fill, 3)
            end
        end
        function Up.paint(chosen)
            local plan, busy = Up.plan, Up.on or Up.running
            local fresh = busy or plan and Up.wished == Up.wish()
            if not busy and not fresh then plan = nil end
            local parts = {}
            for _, id in ipairs(plan and chosen or {}) do
                local info = plan.bosses[id]
                if info then table.insert(parts, id .. percent(info.before) .. percent(info.after)) end
            end
            local view = table.concat(parts, "|")
            if view ~= Up.bossView then
                Up.bossView = view
                if Up.bossHolder then Up.bossHolder:Destroy() end
                Up.bossHolder = nil
                if view ~= "" then
                    Up.bossHolder = Kit.group(Up.bossSlot, 8)
                    for _, id in ipairs(chosen) do if plan.bosses[id] then Up.drawBoss(Up.bossHolder, id, plan.bosses[id]) end end
                end
            end
            Kit.set(Up.bossSlot, "Visible", view ~= "")
            Up.tile("gems", plan and (plan.gems > 0 and "up to " .. Logic.short(plan.gems) or "0") or "-")
            Up.tile("copies", plan and plan.copies or "-")
            Up.tile("total", plan and Logic.short(plan.gems + plan.worth) or "-")
            local rows = {}
            for _, job in ipairs(busy and Up.jobs or plan and plan.jobs or {}) do
                local cost = job.kind == "buy" and "up to " .. Logic.short(job.cost) or job.worth > 0 and "worth " .. Logic.short(job.worth) or "No price"
                local live = busy and (job.done >= job.total and "Done" or job.ended and "Not possible" or job.total > 1 and job.done .. " of " .. job.total or "Waiting") or nil
                table.insert(rows, {
                    item = job.item, title = job.name,
                    text = job.kind == "buy" and "Bought on the Exchange" or (job.kind == "break" and "Limit break +" or "Grade +") .. job.from .. " to +" .. job.to,
                    value = live or (job.kind == "buy" and "1 piece" or job.total .. (job.total == 1 and " copy" or " copies")),
                    valueTone = live == "Done" and "good" or live == "Not possible" and "warn" or job.kind == "buy" and "warn" or "text",
                    note = cost .. (job.kind ~= "buy" and not busy and "  ·  you have " .. job.have or ""), noteTone = "muted", side = 210,
                })
            end
            Work.rows(Up.list, Up.listBox, Up.empty, rows)
            Kit.set(Up.empty, "Text", #chosen == 0 and "Choose a boss to see what would help." or not plan and "Calculating what helps most..." or "Nothing more can be improved with these limits.")
            -- What keeps a boss under the goal, said plainly
            local short = {}
            for _, id in ipairs(plan and chosen or {}) do
                local info = plan.bosses[id]
                if info and info.after < math.min(cfg.rushGoal, 0.9) - 0.005 then table.insert(short, Rush.boss(id).name) end
            end
            local idle = Up.status == "Off"
            Kit.set(Up.hint, "Text", not idle and Up.status .. "." or #short > 0 and table.concat(short, ", ") .. " cannot reach the goal with what is available now. A loss is free, so it is fought again until it wins."
                or plan and "Estimated from your fights and the strength of the line-up." or "")
            Kit.set(Up.hint, "TextColor3", Kit.color(not idle and Up.tone or #short > 0 and "warn" or "muted"))
            Kit.set(Up.hint, "Visible", Up.hint.Text ~= "")
            Up.button.text(Up.on and "Stop" or Up.running and "Stopping" or "Improve Line-up")
            Kit.set(Up.button.frame, "Visible", busy or plan ~= nil and #plan.jobs > 0)
            Kit.set(Up.card.note, "Text", busy and "Working" or plan and "Estimate" or "")
            Up.folder.info((cfg.rushBuy and "Buys for up to " .. Logic.short(cfg.rushMost) .. " Gems" or "Buys nothing") .. "  ·  Keeps " .. Logic.short(math.max(cfg.rushGems, cfg.snipeKeep)) .. " Gems", "")
            if Up.field and not Up.field:IsFocused() then Kit.set(Up.field, "Text", Market.digits(cfg.rushMost)) end
        end
    end

    -- What is done before the first fight. The names on the left come from Rush.STEPS
    Rush.stepCard = Kit.card(Rush.page, "Preparation", "activity")
    Rush.GROUPS = {
        { "Fighters", { "join", "level", "awaken", "grade" } }, { "Gear", { "wear", "gear", "limit" } }, { "Reforge", { "forge" } },
        { "Crests", { "crest" } }, { "Pet", { "pet" } }, { "Meal", { "food" } },
    }
    Rush.stepCells = {}
    do
        local cells
        for index, group in ipairs(Rush.GROUPS) do
            local place = (index - 1) % 3 + 1
            if place == 1 then cells = Kit.columns(Rush.stepCard.body, 3, 52) end
            local cell = cells[place]
            cell.BackgroundTransparency, cell.BackgroundColor3 = 0, Kit.color("back")
            Kit.corner(cell, 11)
            local dot = Kit.make("Frame", { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 13, 0.5, 0), Size = UDim2.fromOffset(9, 9), BackgroundColor3 = Kit.color("faint") }, cell)
            Kit.corner(dot, 5)
            Kit.label(cell, group[1], 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(33, 7), Size = UDim2.new(1, -40, 0, 19) })
            Rush.stepCells[index] = { dot = dot, text = Kit.label(cell, "", 14, "muted", nil, { Position = UDim2.fromOffset(33, 27), Size = UDim2.new(1, -40, 0, 17) }) }
        end
    end
    Rush.cost = Kit.paragraph(Rush.stepCard.body, "", 14, "muted")

    Rush.logCard = Kit.card(Rush.page, "This Session", "clock")
    Rush.logEmpty = Kit.label(Rush.logCard.body, "No fights yet.", 14, "muted")
    Rush.unitList, Rush.logList = { view = "" }, { view = "" }

    -- Closed at first: nothing in here is needed to start
    Rush.moreCard = Kit.card(Rush.page)
    Rush.limitFolder = Kit.folder(Rush.moreCard.body, "Spending Limits", "What the line-up may use", function(body)
        Kit.toggle(body, "Use Elemental Keys", "After the 3 free wins a day, each win costs one key. A loss costs nothing", cfg.rushKeys, function(on)
            cfg.rushKeys = on
            Rush.changed()
        end)
        Kit.segment(body, "Fighters from the Bag", "A used copy joins your fighters for good. Raise Grade uses more copies, up to +5",
            { { value = "off", label = "Never" }, { value = "join", label = "Use 1 Copy" }, { value = "max", label = "Raise Grade" } }, cfg.rushBag, function(value)
            cfg.rushBag = value
            Rush.changed()
        end)
        Kit.toggle(body, "Limit Break Gear", "From +5 up to +10. Every level uses up one spare copy of the same gear for good. S and X copies are kept", cfg.rushBreak, function(on)
            cfg.rushBreak = on
            Rush.changed()
        end)
        Rush.field = Kit.input(body, "Always Keep", "Gems that upgrades never touch, at least 1M. You can type 2.5m or 10m.", "", "1,000,000", function(text)
            cfg.rushGems = Work.keep(text, cfg.rushGems)
            Rush.changed()
        end)
        ui.dirty = true
    end)
    Rush.unitFolder = Kit.folder(Rush.moreCard.body, "Protected Units", "Exchange, Send and Orders leave them alone", function(body)
        Rush.unitCard = { body = Kit.group(body, 8) }
        Rush.unitEmpty = Kit.label(Rush.unitCard.body, "Nothing is protected yet.", 14, "muted")
        Kit.buttons(body, { { "Release Units", "undo", function()
            if not Rush.guarded() then return notify("Nothing Protected", "No unit is protected now.", 4) end
            Shell.confirm("Release the line-up?", "Its gear, pet and Bag fighters can be sold and sent again. Locks that you set yourself stay.", "Release", function() STATE.spawn(Rush.release) end)
        end } })
        ui.dirty = true
    end)

    function Rush.guarded()
        local count = 0
        for _, kind in ipairs({ "gear", "pet", "egg" }) do
            for _, amount in pairs(type(cfg.rushKeep[kind]) == "table" and cfg.rushKeep[kind] or {}) do count = count + (kind == "egg" and amount or 1) end
        end
        return count > 0 and count or nil
    end
    -- One boss: head with the win rate, four fighters with Crest and gear, then pet and meal
    function Rush.drawTeam(parent, id, team, rate)
        local boss = Rush.boss(id)
        local head = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 44), BackgroundTransparency = 1 }, parent)
        itemIcon(head, Rush.pictures[id] or {}, 44)
        Kit.label(head, boss.name, 17, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(56, 2), Size = UDim2.new(0.6, -56, 0, 21) })
        Kit.label(head, nice(boss.weak) .. " fighters  ·  " .. Logic.short(team.power) .. " power", 14, "muted", nil, { Position = UDim2.fromOffset(56, 24), Size = UDim2.new(0.6, -56, 0, 18) })
        local right = { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0.4, 0, 0, 25), TextXAlignment = Enum.TextXAlignment.Right }
        Kit.label(head, score(rate), 21, rateTone(rate.value), Enum.FontWeight.Bold, right)
        right.Position, right.Size = UDim2.new(1, 0, 0, 25), UDim2.new(0.4, 0, 0, 17)
        Kit.label(head, not rate.value and "Not fought yet" or rate.n < 5 and "fights won" or "Won " .. rate.won .. " of the last " .. rate.n, 13, "muted", nil, right)
        local track = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 5), BackgroundColor3 = Kit.color("line") }, parent)
        Kit.corner(track, 3)
        local fill = Kit.make("Frame", { Size = UDim2.fromScale(rate.value or 0, 1), BackgroundColor3 = Kit.color(rateTone(rate.value)) }, track)
        Kit.corner(fill, 3)
        if #team.units == 0 then
            Kit.label(parent, "You have no " .. nice(boss.weak) .. " fighter for this boss.", 14, "warn")
            return
        end
        local cells = Kit.columns(parent, 4, 176, 8)
        for index, cell in ipairs(cells) do
            local unit = team.units[index]
            cell.BackgroundTransparency, cell.BackgroundColor3 = 0, Kit.color("back")
            Kit.corner(cell, 12)
            if unit then
                Kit.stroke(cell, TONES[unit.item.rarity] or "line", 0.72)
                local face = itemIcon(cell, unit.item, 52)
                face.AnchorPoint, face.Position = Vector2.new(0.5, 0), UDim2.new(0.5, 0, 0, 11)
                local function text(value, size, tone, y, weight)
                    Kit.label(cell, value, size, tone, weight, { Position = UDim2.fromOffset(6, y), Size = UDim2.new(1, -12, 0, size + 4), TextXAlignment = center })
                end
                text(unit.name, 14, "text", 69, Enum.FontWeight.SemiBold)
                text(unit.use > 0 and "From your Bag" or (unit.from < unit.level and "Lv " .. unit.from .. " to " or "Lv ") .. unit.level, 13, (unit.use > 0 or unit.from < unit.level) and "good" or "muted", 88)
                text(unit.crest or "No Crest yet", 13, unit.crest and "accent" or "faint", 106)
                for slot, item in ipairs(unit.gear) do
                    local icon = itemIcon(cell, item, 32)
                    icon.AnchorPoint = Vector2.new(0.5, 0)
                    icon.Position = UDim2.new(0.5, #unit.gear == 1 and 0 or slot == 1 and -19 or 19, 0, 132)
                end
            end
        end
        local extras = Kit.columns(parent, 2, 50, 8)
        for index, info in ipairs({ { team.pet or {}, team.pet and team.pet.name or "No pet", "Pet for every line-up" }, { { mark = "leaf" }, team.meal or "No ingredients", "Meal, renewed every hour" } }) do
            local cell = extras[index]
            cell.BackgroundTransparency, cell.BackgroundColor3 = 0, Kit.color("back")
            Kit.corner(cell, 11)
            local icon = itemIcon(cell, info[1], 34)
            icon.Position = UDim2.fromOffset(8, 8)
            Kit.label(cell, info[2], 14, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(52, 7), Size = UDim2.new(1, -58, 0, 18) })
            Kit.label(cell, info[3], 13, "muted", nil, { Position = UDim2.fromOffset(52, 26), Size = UDim2.new(1, -58, 0, 17) })
        end
    end
    -- Before the start: what the plan will do. During it: how far it is
    function Rush.paintSteps(plan)
        local live, todo = next(Rush.steps) ~= nil, plan and plan.todo or {}
        for index, group in ipairs(Rush.GROUPS) do
            local cell, done, total, warn, seen = Rush.stepCells[index], 0, 0, false, false
            for _, name in ipairs(group[2]) do
                local info = Rush.steps[name]
                if info then
                    seen, done, total = true, done + math.min(info.done, info.total), total + info.total
                    warn = warn or info.tone == "warn"
                end
            end
            local text, tone = "-", "faint"
            if live then
                text, tone = "Waiting", "faint"
                if seen then
                    text = (total == 0 or done >= total) and "Ready" or warn and done .. " of " .. total .. " possible" or done .. " of " .. total
                    tone = (total == 0 or done >= total) and "good" or warn and "warn" or "accent"
                end
            elseif plan and plan.todo then
                local job = todo[group[1]]
                text, tone = job or "Ready", job and "accent" or "good"
            end
            Kit.set(cell.text, "Text", text)
            Kit.set(cell.dot, "BackgroundColor3", Kit.color(tone))
        end
        Kit.set(Rush.stepCard.note, "Text", Rush.phase == "prepare" and "Working" or Rush.phase and "Done" or plan and plan.todo and (next(todo) and "Runs by itself" or "All ready") or "")
        local costs = {}
        if not live and plan then
            if plan.gems > 0 then table.insert(costs, "up to " .. Logic.short(plan.gems) .. " Gems") end
            if plan.stones > 0 then table.insert(costs, Logic.short(plan.stones) .. " Awakening Stones") end
            if todo.Crests then table.insert(costs, "Crest Tokens") end
            if todo.Reforge then table.insert(costs, "ore") end
        end
        local text = #costs > 0 and "Uses " .. table.concat(costs, ", ") .. ". " or ""
        Kit.set(Rush.cost, "Text", text .. (cfg.rushKeys and "Free wins go first, then one Elemental Key per win. A loss is free." or "Only the free wins are used. A loss is free."))
    end
    function Rush.paint()
        if not Game.Elem or not Rush.pictures then return end
        if not Rush.built then
            Rush.built = true
            Rush.buildBosses()
        end
        local data, chosen, plan = Rush.seen or {}, Rush.chosen(), Rush.plan
        local ready = plan and plan.view and #chosen > 0
        if Rush.wanted and #chosen == 0 then Rush.wanted = nil end
        if Rush.wanted and ready and Rush.wished == Rush.wish() and not Rush.thinking and not Rush.up.on and not Rush.up.running then Rush.begin() end
        Rush.switch:Set(Rush.on or Rush.wanted == true, false)
        if Rush.wanted then
            Rush.switch.status(Rush.up.running and "Starts when Smart Improve is done" or "Finding the best line-up, then it starts by itself", "good")
        elseif Rush.on or Rush.status ~= "Off" then
            Rush.switch.status(Rush.status, Rush.tone)
        else
            Rush.switch.status(#chosen == 0 and "Choose a boss to begin" or "Ready. Turn it on to start")
        end
        Shell.navState("rush", Rush.on and "On" or "Off", Rush.on)
        if ui.page ~= "rush" then return end
        local rates, won, fought = data.rates or {}, 0, 0
        for _, id in ipairs(chosen) do
            local rate = rates[id]
            if rate then won, fought = won + rate.won, fought + rate.n end
        end
        Rush.tile("rate", fought > 0 and score({ won = won, n = fought, value = won / fought }) or "-", rateTone(fought > 0 and won / fought or nil))
        Rush.tile("wins", Rush.won_ .. (Rush.won_ + Rush.lost_ > 0 and " / " .. Rush.won_ + Rush.lost_ or ""))
        Rush.tile("keys", data.keys or "-")
        for id, row in pairs(Rush.bossRows) do
            local on, left, rate = cfg.rushBosses[id] == true, data[id], rates[id]
            Kit.set(row.edge, "Color", Kit.color(on and "accent" or "line"))
            Kit.set(row.cell, "BackgroundColor3", Kit.color(on and "raised" or "back"))
            Kit.set(row.box, "Visible", on)
            Kit.set(row.rate, "Text", rate and score(rate) or "New")
            Kit.set(row.rate, "TextColor3", Kit.color(rateTone(rate and rate.value)))
            Kit.set(row.wins, "Text", left and (left > 0 and left .. " free wins" or cfg.rushKeys and "Uses keys" or "Done today") or "")
            Kit.set(row.wins, "TextColor3", Kit.color(left and left > 0 and "good" or "muted"))
        end
        Kit.set(Rush.bossCard.note, "Text", #chosen == 0 and "None chosen" or #chosen == 1 and "1 chosen" or #chosen .. " chosen, in turn")
        Rush.all.text(#chosen == #Game.Elem.List and "Clear All" or "Choose All")
        if Rush.field and not Rush.field:IsFocused() then Kit.set(Rush.field, "Text", Market.digits(cfg.rushGems)) end

        -- The boss that is shown: the one in the fight, else the one that was tapped last
        if Rush.on and Rush.last ~= Rush.followed then Rush.focus, Rush.followed = Rush.last, Rush.last end
        local focus = nil
        for _, id in ipairs(chosen) do if id == Rush.focus then focus = id end end
        focus = focus or chosen[1]
        local tabs = #chosen > 1 and table.concat(chosen, "|") or ""
        if tabs ~= Rush.tabView then
            Rush.tabView, Rush.tabPaint = tabs, nil
            if Rush.tabRow then Rush.tabRow:Destroy() end
            Rush.tabRow = nil
            if tabs ~= "" then
                local options = {}
                for _, id in ipairs(chosen) do table.insert(options, { value = id, label = Rush.boss(id).name }) end
                Rush.tabPaint, Rush.tabRow = Kit.chips(Rush.tabHolder, options, function(value) return value == Rush.shown end, function(value)
                    Rush.focus, Rush.shown, ui.dirty = value, value, true
                end)
            end
        end
        Rush.shown = focus
        if Rush.tabPaint then Rush.tabPaint() end
        Kit.set(Rush.tabHolder, "Visible", tabs ~= "")
        -- Rebuilt only when something in it changed
        local team, rate, parts = ready and plan.view[focus] or nil, rates[focus] or {}, {}
        if team then
            parts = { focus, tostring(team.power), tostring(rate.won), tostring(rate.n), team.pet and team.pet.name or "", team.meal or "" }
            for _, unit in ipairs(team.units) do
                table.insert(parts, unit.key .. unit.from .. unit.level .. unit.use .. tostring(unit.crest))
                for _, item in ipairs(unit.gear) do table.insert(parts, tostring(item.name)) end
            end
        end
        local view = table.concat(parts, "|")
        if view ~= Rush.teamView then
            Rush.teamView = view
            if Rush.teamHolder then Rush.teamHolder:Destroy() end
            Rush.teamHolder = nil
            if team then
                Rush.teamHolder = Kit.group(Rush.teamSlot, 10)
                Rush.drawTeam(Rush.teamHolder, focus, team, rate)
            end
        end
        Kit.set(Rush.teamEmpty, "Visible", not team)
        Kit.set(Rush.teamEmpty, "Text", #chosen == 0 and "Choose a boss to see its line-up." or "Finding the best line-up...")
        Kit.set(Rush.teamCard.note, "Text", team and (Rush.phase == "fight" and Rush.last == focus and "Fighting now" or "Chosen automatically") or "")
        Rush.up.paint(chosen)
        Rush.paintSteps(ready and plan or nil)

        local guarded = Rush.guarded()
        Rush.unitFolder.info(guarded and "Gear, pet and fighters of the line-up" or "Nothing yet", guarded and tostring(guarded) or "", not guarded and "muted" or nil)
        Rush.limitFolder.info((cfg.rushKeys and "Uses keys" or "No keys") .. "  ·  " .. (cfg.rushBag == "off" and "Bag untouched" or cfg.rushBag == "join" and "1 copy from the Bag" or "Raises grades from the Bag")
            .. (cfg.rushBreak and "  ·  Limit breaks" or "") .. "  ·  Keeps " .. Logic.short(cfg.rushGems) .. " Gems", "")
        if Rush.unitCard then Work.rows(Rush.unitList, Rush.unitCard, Rush.unitEmpty, guarded and Rush.guards or {}) end
        local lines = {}
        for _, entry in ipairs(Rush.log) do
            table.insert(lines, { item = Rush.pictures[entry.boss], title = entry.name, text = entry.text, value = entry.value, valueTone = entry.tone, note = entry.time })
        end
        Work.rows(Rush.logList, Rush.logCard, Rush.logEmpty, lines)
    end
    -- Page 8: Orders, only when the PC app left its key here
    if Orders.key then
        local page = Shell.page("orders", "Orders", "package")
        Orders.switch = Kit.feature(page, "Auto Delivery", "send", false, function(on)
            if not on then return stopSending("Off") end
            Orders.switch:Set(false, false)
            if sending then
                return notify("Auto Send Is On", "Turn off Auto Send on the Send page first.", 5)
            end
            Shell.confirm("Deliver orders from the PC app?", "Each buyer who joins gets a trade request with exactly the items of their order. A finished trade cannot be undone.", "Start Delivery", function()
                if not sending then startSending(true) end
            end)
        end)
        Orders.alert = Kit.card(page, "Needs Your Attention", "shield")
        Orders.alert.frame.Visible = false
        Orders.tile = Kit.tiles(page, { { "waiting", "Waiting" }, { "sent", "Items Sent", "good" }, { "trades", "Trades Done" } })
        Orders.card = Kit.card(page, "Current Order", "user")
        Orders.empty = Kit.label(Orders.card.body, "No buyer is being served now.", 14, "muted")
        local appCard = Kit.card(page, "PC App", "wifi")
        Orders.appText = Kit.paragraph(appCard.body, "", 14, "muted")
        Kit.paragraph(appCard.body, "Orders, messages and decisions are in the QuantumBlox Delivery page on this PC.", 14, "faint")
    end
    function Orders.paint()
        Orders.switch:Set(Orders.on, false)
        Orders.switch.status(Orders.on and sendStatus or "Off", Orders.on and sendTone or "muted")
        Orders.tile("waiting", Orders.waiting)
        Orders.tile("sent", Orders.sent)
        Orders.tile("trades", Orders.count)
        Kit.set(Orders.appText, "Text", Orders.app)
        Kit.set(Orders.appText, "TextColor3", Kit.color(Orders.tone))
        local held = #Orders.rows
        Shell.navState("orders", held > 0 and "Check" or Orders.on and "On" or "Off", Orders.on and held == 0)
        local parts = {}
        for _, entry in ipairs(Orders.rows) do table.insert(parts, entry.title .. "|" .. entry.text) end
        local rowView = table.concat(parts, "\n")
        if rowView ~= Orders.rowView then
            Orders.rowView = rowView
            if Orders.holder then Orders.holder:Destroy() end
            Orders.holder = held > 0 and Kit.group(Orders.alert.body, 10) or nil
            for _, entry in ipairs(Orders.rows) do
                local box = Kit.group(Orders.holder, 2)
                Kit.label(box, entry.title, 15, "text", Enum.FontWeight.SemiBold)
                Kit.paragraph(box, entry.text, 14, "warn")
            end
            Kit.set(Orders.alert.frame, "Visible", held > 0)
        end
        local job = Orders.job
        local view = job and job.orderId .. ":" .. job.amount or ""
        if view == Orders.view then return end
        Orders.view = view
        if Orders.row then Orders.row:Destroy() end
        Orders.row = nil
        Orders.empty.Visible = job == nil
        if not job then return end
        local item, player = Game.byId[job.item], Players:GetPlayerByUserId(job.userId)
        local row = Kit.box(Orders.card.body, { BackgroundTransparency = 0, BackgroundColor3 = Kit.color("back") })
        Orders.row = row
        Kit.corner(row, 11)
        Kit.pad(row, 12, 11)
        local face = Kit.make("ImageLabel", {
            Size = UDim2.fromOffset(42, 42), BackgroundColor3 = Kit.color("raised"), ScaleType = Enum.ScaleType.Crop,
            Image = "rbxthumb://type=AvatarHeadShot&id=" .. job.userId .. "&w=150&h=150",
        }, row)
        Kit.corner(face, 21)
        Kit.stroke(face, "accent", 0.35)
        local texts = Kit.box(row, { Position = UDim2.fromOffset(54, 0), Size = UDim2.new(1, -54, 0, 0) })
        Kit.stack(texts, 3)
        Kit.label(texts, (player and player.DisplayName or job.username) .. "  @" .. job.username, 15, "text", Enum.FontWeight.Bold)
        Kit.label(texts, "Order " .. job.orderId, 14, "muted")
        local line = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1 }, texts)
        Kit.stack(line, 8, true)
        ui.itemIcon(line, item, 28)
        Kit.label(line, job.amount .. "x " .. item.name .. (job.amount < job.total and " left of " .. job.total or ""), 15, "text", Enum.FontWeight.SemiBold, { Size = UDim2.new(1, -40, 1, 0) })
    end

    -- Page 8: Activity
    local activityPage = Shell.page("activity", "Activity", "activity")
    local setDone = Kit.tiles(activityPage, { { "sent", "Items Sent" }, { "got", "Items Received", "good" }, { "trades", "Trades Done" } })
    local logCard = Kit.card(activityPage, "This Session", "clock")
    local logEmpty = Kit.label(logCard.body, "No trades yet. Every trade is listed here with the player and the items.", 14, "muted")
    local logHolder = nil
    local ACTIONS = {
        sent = { "Sent", "send", "accent" }, got = { "Received", "inbox", "good" }, cancelled = { "Cancelled", "close", "muted" },
        declined = { "Declined", "close", "warn" }, failed = { "Failed", "close", "bad" },
    }
    local auto = { Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextTruncate = Enum.TextTruncate.None }
    local function logRow(parent, entry)
        local action = ACTIONS[entry.kind]
        local row = Kit.box(parent, { BackgroundTransparency = 0, BackgroundColor3 = Kit.color("back") })
        Kit.corner(row, 11)
        Kit.pad(row, 12, 11)
        local face = Kit.make("ImageLabel", {
            Size = UDim2.fromOffset(42, 42), BackgroundColor3 = Kit.color("raised"), ScaleType = Enum.ScaleType.Crop,
            Image = "rbxthumb://type=AvatarHeadShot&id=" .. entry.userId .. "&w=150&h=150",
        }, row)
        Kit.corner(face, 21)
        Kit.stroke(face, action[3], 0.35)

        local texts = Kit.box(row, { Position = UDim2.fromOffset(54, 0), Size = UDim2.new(1, -54, 0, 0) })
        Kit.stack(texts, 3)
        local names = Kit.make("Frame", { Size = UDim2.new(1, -108, 0, 20), BackgroundTransparency = 1, ClipsDescendants = true }, texts)
        Kit.stack(names, 6, true)
        Kit.label(names, entry.display, 15, "text", Enum.FontWeight.Bold, auto)
        Kit.label(names, "@" .. entry.name, 13, "muted", nil, auto)
        Kit.paragraph(texts, entry.text, 14, "muted", { Size = UDim2.new(1, -108, 0, 0) })

        -- Items as small chips: icon, amount and name
        local list = {}
        for id, n in pairs(entry.counts or {}) do
            table.insert(list, { item = Game.byId[id], n = n, name = nameOf(id) })
        end
        table.sort(list, function(a, b) return a.name < b.name end)
        if #list > 0 then
            local wrap = Kit.box(texts)
            Kit.pad(wrap, 0, 5, 0, 0)
            Kit.stack(wrap, 6, true, true)
            for _, part in ipairs(list) do
                local chip = Kit.make("Frame", { Size = UDim2.fromOffset(0, 32), AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = Kit.color("panel") }, wrap)
                Kit.corner(chip, 9)
                Kit.pad(chip, part.item and 4 or 9, 0, 10, 0)
                Kit.stack(chip, 7, true)
                if part.item then ui.itemIcon(chip, part.item, 24) else Kit.icon(chip, "package", 15, "muted") end
                Kit.label(chip, part.n .. "x", 14, "text", Enum.FontWeight.Bold, auto)
                Kit.label(chip, part.name, 14, "muted", nil, auto)
            end
        end

        local tag = Kit.make("Frame", {
            AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(0, 24),
            AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = Kit.color("raised"),
        }, row)
        Kit.corner(tag, 8)
        Kit.pad(tag, 8, 0, 9, 0)
        Kit.stack(tag, 5, true)
        Kit.icon(tag, action[2], 13, action[3])
        Kit.label(tag, action[1], 13, action[3], Enum.FontWeight.SemiBold, auto)
        Kit.label(row, entry.time, 13, "faint", nil, {
            AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 27), Size = UDim2.fromOffset(60, 16), TextXAlignment = Enum.TextXAlignment.Right,
        })
    end
    local function paintLog()
        if logHolder then logHolder:Destroy() end
        logHolder = nil
        logEmpty.Visible = #stats.log == 0
        if #stats.log > 0 then
            logHolder = Kit.group(logCard.body, 8)
            for _, entry in ipairs(stats.log) do logRow(logHolder, entry) end
        end
    end
    local moreCard = Kit.card(activityPage, "Settings", "settings")
    Kit.toggle(moreCard.body, "Anti AFK", "Stops the 20 minute idle disconnect while you wait", cfg.antiAfk, function(on)
        cfg.antiAfk = on
        save()
    end)
    Kit.paragraph(moreCard.body, "Right Shift hides or shows this window.", 14, "faint")
    Shell.select("checker")

    STATE.connect(Players.PlayerAdded, function() ui.lists = true end)
    STATE.connect(Players.PlayerRemoving, function() task.defer(function() ui.lists = true end) end)
    Shell.onOpen(function() ui.dirty = true end)
    local built, lastPaint = false, 0
    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() then return end
        local note = table.remove(ui.notes, 1)
        if note then Shell.toast(note[1], note[2], note[3]) end
        if Game.ready and not built then
            built = true
            ui.dirty = true
        end
        local now = os.clock()
        if now - lastPaint < 0.1 or (not ui.dirty and not ui.lists and now - lastPaint < 0.5) then return end
        lastPaint = now
        ui.dirty = false
        local left = planLeft()
        if not Shell.open then
            ui.page = nil
            local worker = Market.on and { "Exchange: " .. Market.status, Market.sold .. " sold" } or Snipe.on and { "Snipe: " .. Snipe.status, Snipe.bought .. " bought" } or Gacha.on and { "Summon: " .. Gacha.status, tostring(Gacha.pulls) }
                or Rush.up.on and { "Improve: " .. Rush.up.status, "" } or Rush.on and { "Rush: " .. Rush.status, Rush.won_ .. " wins" }
            if Orders.short and not Orders.job then
                return Shell.bar("Orders: " .. Orders.short, "warn", Orders.waiting .. " waiting")
            elseif worker and not sending then
                return Shell.bar(worker[1], "good", worker[2])
            end
            local text = sending and (Orders.on and "Orders: " or "Sending: ") .. sendStatus or cfg.autoAccept and receiveStatus or "APL Trade off"
            Shell.bar(text, (sending or cfg.autoAccept) and "good" or nil, Orders.on and Orders.waiting .. " waiting" or sending and left .. " left" or "+" .. stats.got)
            return
        end
        if ui.lists then
            ui.lists = false
            playerChips(targetSlot, targetCard, { cfg.target }, function(name) return string.lower(name) == string.lower(cfg.target) end, function(name)
                setTarget(string.lower(name) == string.lower(cfg.target) and "" or name)
            end)
            playerChips(fromSlot, fromCard, cfg.from, function(name) return indexOf(cfg.from, name) ~= nil end, toggleFrom)
        end
        if built and Game.inv then
            Check.paint()
            paintFolders(sendFolders, cfg.plan, function(item) return Game.inv.items[item.id].free end)
            ui.page = Shell.current()
            Market.paint()
            Gacha.paint()
            Snipe.paint()
            Rush.paint()
        end
        sendSwitch:Set(sending and not Orders.on, false)
        sendSwitch.status(Orders.on and "Off while Auto Delivery is on" or sendStatus, Orders.on and "muted" or sendTone)
        if Orders.key and built then Orders.paint() end
        acceptSwitch.status(cfg.autoAccept and receiveStatus or "Off", cfg.autoAccept and "good" or "muted")
        setSendTile("left", left)
        setSendTile("sent", stats.sent)
        setSendTile("trades", stats.trades)
        setDone("sent", stats.sent)
        setDone("got", stats.got)
        setDone("trades", stats.trades)
        Kit.set(targetCard.note, "Text", cfg.target ~= "" and "@" .. cfg.target or "Nobody chosen")
        Kit.set(fromCard.note, "Text", anyone and "Everyone here" or #cfg.from .. " chosen")
        local review = cfg.pending ~= nil and not sending and not settling
        Kit.set(reviewCard.frame, "Visible", review)
        if review and Game.ready then
            Kit.set(reviewText, "Text", "This trade with @" .. tostring(cfg.pending.name) .. " could not be confirmed: " .. describe((countBatch(cfg.pending.items)))
                .. ". Look in your inventory, then choose. Nothing is sent before you do.")
        end
        if ui.log then
            ui.log = false
            paintLog()
        end
        Shell.navState("checker", Game.ready and "Live" or "...", Game.ready)
        Shell.navState("send", sending and not Orders.on and tostring(left) or "Off", sending and not Orders.on)
        Shell.navState("receive", cfg.autoAccept and "On" or "Off", cfg.autoAccept)
        Shell.navState("activity", tostring(stats.trades), stats.trades > 0)
    end)

    -- =========================================================================
    -- Start
    -- =========================================================================
    STATE.connect(LocalPlayer.Idled, function()
        if cfg.antiAfk then
            pcall(function()
                local user = game:GetService("VirtualUser")
                user:CaptureController()
                user:ClickButton2(Vector2.new())
            end)
        end
    end)
    STATE.spawn(function()
        local folder = ReplicatedStorage:WaitForChild("Remotes", 60)
        remotes.call = folder and folder:WaitForChild("Trade", 60)
        remotes.event = folder and folder:WaitForChild("TradeEv", 60)
        if not remotes.call or not remotes.event then
            return notify("Trade Not Found", "The game was updated. Trading is off until the script is updated.", 8)
        end
        STATE.connect(remotes.event.OnClientEvent, onTradeEvent)
        local ok, err = pcall(loadGame)
        if not ok then
            warn("[QBX] game data: " .. tostring(err))
            return notify("Inventory Not Loaded", "The game data could not be read. Run the script again.", 8)
        end
        if not refresh() then
            return notify("Inventory Not Loaded", "The game data could not be read. Run the script again.", 8)
        end
        Game.ready = true
        settling = true
        local settled = settleOld()
        settling = false
        if not settled then
            notify("Check Needed", "The last trade could not be confirmed. Open the Send page.", 8)
        end
        STATE.spawn(function()
            while STATE.alive() do
                local fine, problem = pcall(receiveStep)
                if not fine then warn("[QBX] receive: " .. tostring(problem)) end
                task.wait(0.2)
            end
        end)
        if Orders.key then STATE.spawn(Orders.background) end
        -- Elemental Rush: what the fight reports, and the line-up that is shown before the start
        if Game.Elem and Game.Elements and Game.Balance and Game.Crests and Game.Status and Game.Ramen and Game.Passives then
            local battle = folder:WaitForChild("Battle", 10)
            if battle then STATE.connect(battle.OnClientEvent, Rush.onBattle) end
            Rush.pictures = {}
            for _, id in ipairs(Game.Elem.List) do Rush.pictures[id] = Game.picture({}, id, true) end
            STATE.spawn(function()
                -- A team slot that was still borrowed when the last run ended
                if cfg.rushSlot.n or cfg.rushAuto then pcall(Rush.quit) end
                while STATE.alive() do
                    pcall(Rush.look)
                    if ui.page == "rush" and #Rush.chosen() > 0 then
                        Rush.preview()
                        Rush.up.preview()
                    end
                    task.wait(0.5)
                end
            end)
        else
            Game.Elem = nil
        end
        -- Gems, offers and prices for the two pages
        if Game.Exchange and Game.Banner then
            STATE.spawn(function()
                local priced, usual = -600, -600 -- last look at the sell prices and at the usual prices
                while STATE.alive() do
                    pcall(Gacha.look)
                    Market.seen = Market.data()
                    ui.dirty = true
                    if ui.page == "exchange" or ui.page == "snipe" then pcall(Work.ready, 20) end
                    if ui.page == "exchange" and os.clock() - priced > 90 then
                        priced = os.clock()
                        pcall(Market.preview)
                    end
                    if (ui.page == "snipe" or ui.page == "checker") and os.clock() - usual > (ui.page == "snipe" and 180 or 600) then
                        usual = os.clock()
                        pcall(Snipe.preview)
                    end
                    if ui.page == "snipe" then
                        -- Live prices of the targets, also while Auto Snipe is off
                        for id, target in pairs(not Snipe.on and table.clone(cfg.snipe) or {}) do
                            if Game.byId[id] and ui.page == "snipe" then pcall(Snipe.look, Game.byId[id], target, 20) end
                        end
                    end
                    task.wait(1)
                end
            end)
        end
        if next(cfg.bids) then
            notify("Buy Offer Still Open", "Turn on Auto Snipe to go on, or use Take Gems Back on the Snipe page.", 8)
        end
        while STATE.alive() do
            task.wait(2)
            if not sending then refresh() end
        end
    end)
    STATE.onCleanup(function()
        sending = false
        sendToken = sendToken + 1
        Market.on, Gacha.on, Snipe.on, Rush.on, Rush.up.on = false, false, false, false, false
        if Rush.inside or cfg.rushSlot.n or cfg.rushAuto then task.spawn(function() pcall(Rush.quit) end) end
        -- An open send trade is cancelled; the saved batch is checked on the next start
        if live() and session.role == "send" and remotes.call then
            task.spawn(function() pcall(function() remotes.call:InvokeServer("cancel") end) end)
        end
    end)
end

-- Standalone Execution Guard
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
