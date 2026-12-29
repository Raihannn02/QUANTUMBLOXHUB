-- QUANTUMBLOXHUB — My Anime Mine Kaitun planner: decides what every bit of Cash is spent on.
--
-- Income is modelled from the game's own rules: hits needed per rock, rocks on the plot, respawn time, ore value.
-- With income I and R still to pay before the next zone opens, a purchase of cost c that raises income by g saves
-- time only when c < R * g / (1 + g). Every option gets the index c * (1 + g) / g: the lowest index is bought
-- first, and an optional purchase (level, slot, pickaxe, mutation) is skipped once its index is above R.
-- A MinePower gate counts as one option: its own price plus the cheapest way to reach the power it asks for.

local S = require("./state")
local TREES = require("./skill_trees")
local DATA = S.DATA
local ECON = DATA.ECON

local P = {}

P.powerBlocked = false
P.incomeRate = nil

local MAX_AHEAD = 12
local KAITUN = DATA.KAITUN
local ROLL_SECONDS = 0.35

-- ---------------------------------------------------------------- zones

-- Zones that opened after this script was written: prices are extrapolated and corrected by the server's answers.
local learned = {}
-- The game lowers a zone's prices when the next zone opens, so the known prices become upper bounds.
local stale = {}

local function extrapolate(list, n)
    list[n] = list[n - 1] * (list[n - 1] / list[n - 2])
end

local function addZone(n)
    local zk = "Z" .. tostring(n)
    local prev, prev2 = "Z" .. tostring(n - 1), "Z" .. tostring(n - 2)
    DATA.ZONE_KEYS[n] = zk
    DATA.ZONE_COSTS[zk] = DATA.ZONE_COSTS[prev] * (DATA.ZONE_COSTS[prev] / DATA.ZONE_COSTS[prev2])
    for _, key in ipairs({ "dmg", "lv", "spd", "mine", "mut", "hp", "tapCost", "tapDmg" }) do
        extrapolate(ECON[key], n)
    end
    for _, key in ipairs({ "grow", "knee", "late", "over", "cap", "mutDensity", "hpStep" }) do
        ECON[key][n] = ECON[key][n - 1]
    end
    learned[zk] = true
    stale[prev] = true
    S.log("New zone found in the game: " .. zk)
end

function P.detectZones(mg)
    local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
    for _ = 1, MAX_AHEAD do
        local n = #DATA.ZONE_KEYS + 1
        local open = unlocked["Z" .. tostring(n)] == true or S.getZoneNum(mg) >= n or S.isZoneActive(n)
        if not open then
            return
        end
        addZone(n)
    end
end

function P.highestZone(mg)
    local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
    local best = 1
    for i, zk in ipairs(DATA.ZONE_KEYS) do
        if unlocked[zk] == true or unlocked[i] == true then
            best = i
        end
    end
    return best
end

local function zoneSkills(mg, zk)
    local skills = type(mg.Skills) == "table" and mg.Skills[zk]
    return type(skills) == "table" and skills or {}
end

local function famLevel(skills, fam)
    return math.floor(tonumber(skills[fam]) or 0)
end

function P.isLearned(zk)
    return learned[zk] == true
end

-- Research still required in a zone: cost, finished levels, all levels.
function P.researchLeft(mg, zk)
    local zone = TREES.zone(zk)
    if not zone then
        return 0, 0, 0
    end
    local skills = zoneSkills(mg, zk)
    local left, done, total = 0, 0, 0
    for fam, need in pairs(zone.need) do
        -- The Colossus moves on to the newest zone, so it stops counting in the zone before it.
        if not (stale[zk] and fam == "BigNode") then
            local have = math.min(famLevel(skills, fam), need)
            done = done + have
            total = total + need
            local costs = zone.costs[fam] or {}
            for i = have + 1, need do
                left = left + (costs[i] or 0)
            end
        end
    end
    if stale[zk] then
        left = left * 0.4
    end
    return left, done, total
end

function P.isResearchDone(mg, zk)
    if learned[zk] then
        -- Unknown tree: only the server can tell, so the next unlock is simply tried.
        return true
    end
    local _, done, total = P.researchLeft(mg, zk)
    return done >= total
end

-- ---------------------------------------------------------------- crew

local MUTATION_RANK = {}
for i, m in ipairs(DATA.MUTATIONS) do
    MUTATION_RANK[m.name] = i
end

local function levelMult(lv)
    local mult = 1 + 0.25 * (math.min(lv, 150) - 1)
    if lv > 150 then
        mult = mult + 0.5 * (lv - 150)
    end
    return mult
end

local function pickMult(name)
    for _, p in ipairs(DATA.PICKAXES) do
        if p.name == name then
            return p.mult
        end
    end
    return 1
end

-- Highest mutation a miner is rolled to: Bronze on M1-M9, more only when a MinePower gate needs it.
local function mutationLimit(m, lifted)
    if lifted then
        return MUTATION_RANK.unreal
    end
    local slot = tonumber(m.key:match("%d+")) or 99
    return slot <= KAITUN.MUTATION_SLOTS and MUTATION_RANK[KAITUN.MUTATION_TARGET] or 0
end

local function readCrew(mg)
    local crew, total = {}, 0
    if type(mg.Holders) ~= "table" then
        return crew, 0
    end
    for key, hv in pairs(mg.Holders) do
        if type(key) == "string" and key:sub(1, 1) == "M" and type(hv) == "table"
            and type(hv.CharName) == "string" and hv.CharName ~= ""
        then
            local base, tier, rarity = S.getCharBase(hv.CharName)
            local variant = string.lower(tostring(hv.CharVariant or hv.Variant or "normal"))
            local rank = MUTATION_RANK[variant]
            local miner = {
                key = key,
                name = hv.CharName,
                tier = tier,
                zone = math.clamp(math.ceil(tier / 8), 1, #DATA.ZONE_KEYS),
                fixed = rarity == "Scaled" or rarity == "Special",
                rank = rank or 1,
                knownRank = rank ~= nil,
                lv = math.max(1, tonumber(hv.CharLevel or hv.Level) or 1),
                spd = math.max(1, tonumber(hv.CharSpeedLevel) or 1),
                mine = math.max(1, tonumber(hv.CharMineSpeedLevel) or 1),
                pick = pickMult(hv.Pickaxe),
            }
            miner.power = base * levelMult(miner.lv) * DATA.MUTATIONS[miner.rank].mult * miner.pick
            total = total + miner.power
            table.insert(crew, miner)
        end
    end
    table.sort(crew, function(a, b) return a.power > b.power end)
    for _, m in ipairs(crew) do
        m.share = total > 0 and m.power / total or 0
    end
    return crew, total
end

function P.levelCost(miner, stat, lv)
    local z = miner.zone
    local off = (miner.tier - 1) % 8
    if stat == "Speed" then
        return ECON.spd[z] * 3 ^ off * 1.3 ^ (lv - 1)
    elseif stat == "MineSpeed" then
        return ECON.mine[z] * 3 ^ off * 1.35 ^ (lv - 1)
    end
    if lv == 1 and z == 1 then
        return 100
    end
    local step = math.min(lv, 99) - 1
    local cost = ECON.lv[z] * 2 ^ off
    if ECON.knee[z] > 0 then
        cost = cost * ECON.grow[z] ^ math.min(step, ECON.knee[z] - 1) * ECON.late[z] ^ math.max(0, step - ECON.knee[z] + 1)
    else
        cost = cost * ECON.grow[z] ^ step
    end
    if lv > 99 then
        cost = cost * ECON.over[z] ^ (math.min(lv, 149) - 99)
    end
    return cost
end

function P.rollCost(mg, miner)
    local z = miner.zone
    local cost = ECON.mut[z] * 2.2 ^ ((miner.tier - 1) % 8)
    local density = famLevel(zoneSkills(mg, "Z" .. tostring(z)), "NodeLevel")
    for i = 1, math.min(density, #ECON.mutDensity[z]) do
        cost = cost * ECON.mutDensity[z][i]
    end
    return cost
end

-- ---------------------------------------------------------------- income model

-- From Z11 on a family has many small pips that add up to the same full effect.
local FULL_EFFECT = {
    Luck = 24, OreYield = 24, NodeHealth = 15, Prospect = 12, Unearth = 10, Assay = 16, Force = 24, Windfall = 16,
    Refine = 20, Crit = 10, Tempo = 10, Lode = 6, Regrowth = 10, Awaken = 10,
}
local ROCKS = { { hp = 1, loot = 1, weight = 45 }, { hp = 5, loot = 6, weight = 40 }, { hp = 20, loot = 26, weight = 15 } }

local function effectScale(zk)
    local scale = {}
    local zone = TREES.zone(zk) or TREES.zone("Z17")
    if (tonumber(zk:match("%d+")) or 1) >= 11 then
        for fam, full in pairs(FULL_EFFECT) do
            scale[fam] = full / math.max(1, zone.need[fam] or full)
        end
    end
    return scale
end

-- Zone side of the model for the given family levels (powerScale covers enchants, gear and boosts).
local function zoneModel(w)
    local lv, scale = w.lv, w.scale
    local function eff(fam)
        return (lv[fam] or 0) * (scale[fam] or 1)
    end
    local hp, value = w.hp, 1
    for i = 1, lv.NodeLevel or 0 do
        local step = w.hpStep[i] or 2.6
        hp = hp * step
        value = value * step * 1.5
    end
    hp = hp * (1 - 0.05 * eff("NodeHealth"))
    local harder = 1 + 0.2 * eff("Prospect")
    local shares, sum, loot = {}, 0, 0
    for i, rock in ipairs(ROCKS) do
        shares[i] = rock.weight * (i > 1 and harder or 1)
        sum = sum + shares[i]
        loot = loot + shares[i] * rock.loot
    end
    for i = 1, #shares do
        shares[i] = shares[i] / sum
    end
    return {
        rockHp = hp,
        hp = hp / (w.powerScale * (1 + 0.1 * eff("Force")) * (1 + 0.12 * eff("Crit")) * (1 + 0.015 * eff("Awaken"))),
        shares = shares,
        swing = 1.2 / (1 + 0.04 * eff("Tempo")),
        supply = (3 + (lv.NodeCount or 0)) / (math.max(1.05, 3.5 - 0.25 * eff("Regrowth")) + 1),
        value = value * (loot / sum) * (5 + eff("OreYield")) * (1 + 0.1 * eff("Refine")) * (1 + 0.06 * eff("Windfall"))
            * (1 + 0.02 * eff("Assay")) * (1 + 0.004 * eff("Luck")) * (1 + 0.03 * eff("Lode")) * (1 + 0.01 * eff("Unearth"))
            * (1 + ((lv.BigNode or 0) > 0 and 0.2 or 0) + 0.08 * (lv.BigNode or 0)),
    }
end

-- Rocks a miner breaks per second: hits per rock, swing time, settling and walking.
local function minerRate(z, power, mine, spd)
    local hits = 0
    for i, rock in ipairs(ROCKS) do
        local x = z.hp * rock.hp / power
        hits = hits + z.shares[i] * math.sqrt(1 + x * x)
    end
    return 1 / (hits * z.swing / (1 + 0.1 * (mine - 1)) + 0.6 + 12 / (15 + spd))
end

-- Rocks per second from the bot's own taps (it taps the weakest rock; about 6 of 40 seconds go to the sell trip).
local function tapRate(z, level)
    if level < 1 then
        return 0
    end
    local n = math.min(#ECON.tapDmg, math.floor((level - 1) / 3) + 1)
    local damage = ECON.tapDmg[n] * 2.4 ^ ((level - 1) % 3)
    local hits = 0
    for i, rock in ipairs(ROCKS) do
        hits = hits + z.shares[i] * math.max(1, z.rockHp * rock.hp / damage)
    end
    return 0.85 / (hits * KAITUN.TAP_EVERY)
end

local function crewRate(z, crew, tapLevel)
    local rate = tapRate(z, tapLevel)
    for _, m in ipairs(crew) do
        m.rate = minerRate(z, m.power, m.mine, m.spd)
        rate = rate + m.rate
    end
    return rate
end

local function incomeOf(z, rate)
    return (rate ^ -3 + z.supply ^ -3) ^ (-1 / 3) * z.value
end

local function readPower()
    local ok, raw = pcall(api.get_attribute, S.lp, "MinePower")
    return ok and tonumber(raw) or 0
end

local function readWorld(mg, zk, total)
    local lv = {}
    for fam, n in pairs(zoneSkills(mg, zk)) do
        lv[fam] = tonumber(n) or 0
    end
    local n = tonumber(zk:match("%d+")) or 1
    local power = readPower()
    return {
        zk = zk, lv = lv, scale = effectScale(zk), hp = ECON.hp[n], hpStep = ECON.hpStep[n], power = power > 0 and power or total,
        powerScale = (power > 0 and total > 0) and math.clamp(power / total, 0.5, 50) or 1,
    }
end

-- ---------------------------------------------------------------- options

local MIN_GAIN = 0.004

local function indexOf(cost, gain)
    gain = math.max(gain, 1e-9)
    return cost * (1 + gain) / gain
end

local function damageLimit(miner, lifted)
    local cap = ECON.cap[miner.zone]
    local user = math.floor(tonumber(config.MaxDamageLevel) or 70)
    if user <= 0 or lifted then
        return cap
    end
    return math.min(cap, user)
end

-- Income gain when one miner changes.
local function gainOf(w, miner, power, mine, spd)
    local rate = w.rate - miner.rate + minerRate(w.zone, power, mine, spd)
    return incomeOf(w.zone, rate) / w.income - 1
end

local function researchOptions(mg, w, crew, options)
    local zk = w.zk
    local zone = TREES.zone(zk)
    if not zone then
        return
    end
    local scale = stale[zk] and 0.4 or 1
    local gains = {}
    for _, node in ipairs(zone.nodes) do
        local lv = math.floor(w.lv[node.fam] or 0)
        local costs = zone.costs[node.fam] or {}
        if lv >= node.off and lv < node.off + node.pips and costs[lv + 1] then
            local open = true
            for _, pi in ipairs(node.par) do
                local parent = zone.nodes[pi]
                if (w.lv[parent.fam] or 0) < parent.off + parent.pips then
                    open = false
                    break
                end
            end
            local coolKey = "res:" .. zk .. ":" .. node.id
            if open and not S.isCooling(coolKey) then
                if not gains[node.fam] then
                    w.lv[node.fam] = lv + 1
                    local z = zoneModel(w)
                    local rate = tapRate(z, w.tapLevel)
                    for _, m in ipairs(crew) do
                        rate = rate + minerRate(z, m.power, m.mine, m.spd)
                    end
                    gains[node.fam] = math.max(MIN_GAIN, incomeOf(z, rate) / w.income - 1)
                    w.lv[node.fam] = lv
                end
                local reqs = (node.fam == "NodeLevel" and TREES.NL_REQ[zk]) or (node.fam == "BigNode" and TREES.BN_REQ[zk]) or nil
                local req = reqs and reqs[lv + 1]
                table.insert(options, {
                    kind = "research", cost = costs[lv + 1] * scale, gain = gains[node.fam],
                    index = indexOf(costs[lv + 1] * scale, gains[node.fam]),
                    required = lv < (zone.need[node.fam] or 0) and not (stale[zk] and node.fam == "BigNode"),
                    needPower = req and w.power < req and req or nil,
                    zk = zk, node = node, lv = lv, costs = costs, scale = scale, coolKey = coolKey,
                })
            end
        end
    end
end

local function levelOption(w, crew, m, stat, lv, limit)
    local coolKey = "upg:" .. m.key .. ":" .. stat
    if m.fixed or lv >= limit or S.isCooling(coolKey) then
        return nil
    end
    local cost = P.levelCost(m, stat, lv)
    local gain
    if stat == "Damage" then
        gain = gainOf(w, m, m.power * levelMult(lv + 1) / levelMult(lv), m.mine, m.spd)
    elseif stat == "Speed" then
        gain = gainOf(w, m, m.power, m.mine, lv + 1)
    else
        gain = gainOf(w, m, m.power, lv + 1, m.spd)
    end
    return { kind = "level", cost = cost, gain = gain, index = indexOf(cost, gain), miner = m, stat = stat, lv = lv, limit = limit, coolKey = coolKey }
end

local function levelOptions(w, crew, options)
    for _, m in ipairs(crew) do
        table.insert(options, levelOption(w, crew, m, "Damage", m.lv, damageLimit(m, false)))
        table.insert(options, levelOption(w, crew, m, "MineSpeed", m.mine, DATA.MINE_MAX))
        table.insert(options, levelOption(w, crew, m, "Speed", m.spd, DATA.SPEED_MAX))
    end
end

-- A roll replaces the old mutation, so a miner is rolled towards one goal: the one that pays back best.
local function mutationOptions(mg, w, crew, seconds, options)
    for _, m in ipairs(crew) do
        if not m.fixed and m.knownRank and not S.isCooling("mut:" .. m.key) then
            local price = P.rollCost(mg, m)
            local best = nil
            for rank = m.rank + 1, mutationLimit(m, false) do
                local goal = DATA.MUTATIONS[rank]
                local rolls = 1 / goal.share
                if rolls * ROLL_SECONDS <= seconds * 0.25 then
                    local mult = goal.mult / DATA.MUTATIONS[m.rank].mult
                    local cost = rolls * price
                    local gain = gainOf(w, m, m.power * mult, m.mine, m.spd)
                    local index = indexOf(cost, gain)
                    if not best or index < best.index then
                        best = { kind = "mutation", cost = price, total = cost, gain = gain, index = index, miner = m, goal = rank, mult = mult, coolKey = "mut:" .. m.key }
                    end
                end
            end
            table.insert(options, best)
        end
    end
end

-- Shop stock left for this account; nil when the stock is not known.
local function stockLeft(name)
    local shop = S.stocks and S.stocks.Pickaxes
    local entry = type(shop) == "table" and type(shop.CurrentStock) == "table" and shop.CurrentStock[name]
    if type(entry) ~= "table" then
        return nil
    end
    local override = type(S.d2.MineAdminStockOverrides) == "table" and S.d2.MineAdminStockOverrides[name]
    if type(override) == "table" and override.Window == shop.BeginningTimestamp then
        return math.max(0, tonumber(override.Remaining) or 0)
    end
    local bought = 0
    local mine = type(S.d2.StockPurchases) == "table" and S.d2.StockPurchases.Pickaxes
    if type(mine) == "table" and mine.Timestamp == shop.BeginningTimestamp and type(mine.Purchases) == "table" then
        bought = tonumber(mine.Purchases[name]) or 0
    end
    return math.max(0, (tonumber(entry.Stock) or 0) - bought)
end

local function pickaxeOptions(mg, w, crew, options)
    local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
    local owned = type(mg.Pickaxes) == "table" and mg.Pickaxes or {}
    for i = #DATA.PICKAXES, 1, -1 do
        local p = DATA.PICKAXES[i]
        if p.zone == "Z1" or unlocked[p.zone] == true then
            local asGood = 0
            for _, other in ipairs(DATA.PICKAXES) do
                if other.mult >= p.mult then
                    asGood = asGood + (tonumber(owned[other.name]) or 0)
                end
            end
            if asGood >= #crew then
                return
            end
            local full = (tonumber(owned[p.name]) or 0) >= KAITUN.PICKAXE_MAX
            local left = full and 0 or stockLeft(p.name)
            local coolKey = "buy:" .. p.name
            if (left == nil or left > 0) and not S.isCooling(coolKey) then
                -- The new pickaxe goes to the strongest miner that holds a weaker one.
                for _, m in ipairs(crew) do
                    if m.pick < p.mult then
                        local cost = p.cost * (stale[p.zone] and 0.01 or 1)
                        local gain = gainOf(w, m, m.power * p.mult / m.pick, m.mine, m.spd)
                        table.insert(options, {
                            kind = "pickaxe", cost = cost, gain = gain, index = indexOf(cost, math.max(gain, 0.01)),
                            miner = m, mult = p.mult / m.pick, pick = p, coolKey = coolKey,
                        })
                        break
                    end
                end
            end
        end
    end
end

local function slotOptions(mg, w, crew, options)
    local slots = tonumber(mg.MinerSlots) or 5
    local price = ECON.slot[slots + 1]
    local weakest = crew[#crew]
    if weakest and price and not S.isCooling("buy_slot") then
        local gain = incomeOf(w.zone, w.rate + weakest.rate) / w.income - 1
        table.insert(options, { kind = "slot", cost = price, gain = gain, index = indexOf(price, math.max(gain, 0.05)), coolKey = "buy_slot" })
    end
    -- Tap power: worth it while the bot's own taps still matter, and always when it is pocket money.
    local n = math.floor((w.tapLevel - 1) / 3) + 1
    if n <= P.highestZone(mg) and ECON.tapCost[n] and not S.isCooling("buy_tap") then
        local cost = ECON.tapCost[n] * 4 ^ ((w.tapLevel - 1) % 3)
        local gain = incomeOf(w.zone, w.rate - tapRate(w.zone, w.tapLevel) + tapRate(w.zone, w.tapLevel + 1)) / w.income - 1
        if cost <= S.getMoney() * 0.002 then
            gain = math.max(gain, 0.01)
        end
        table.insert(options, { kind = "tap", cost = cost, gain = gain, index = indexOf(cost, gain), lv = w.tapLevel, coolKey = "buy_tap" })
    end
    if mg.PlotExpanded ~= true and P.highestZone(mg) >= 11 and not S.isCooling("expand_plot") then
        table.insert(options, { kind = "plot", cost = ECON.plot, gain = 0.1, index = indexOf(ECON.plot, 0.1), coolKey = "expand_plot" })
    end
end

-- Cheapest way to the MinePower a research gate asks for: returns its cost and its first purchase.
-- Stage 1 keeps the damage level limit and the mutation target, 2 rolls past the target, 3 passes the level limit too.
local function planPower(mg, w, crew, options, need, stage)
    local power, spent, first = w.power, 0, nil
    if power <= 0 then
        return nil
    end
    local sim = {}
    for _, m in ipairs(crew) do
        sim[m.key] = {
            power = m.power * w.powerScale, lv = m.lv, rank = m.rank, limit = damageLimit(m, stage >= 3), top = mutationLimit(m, stage >= 2),
            canLevel = not m.fixed and not S.isCooling("upg:" .. m.key .. ":Damage"),
            roll = not m.fixed and m.knownRank and mg.TutorialDone == true and not S.isCooling("mut:" .. m.key) and P.rollCost(mg, m) or nil,
        }
    end
    local used = {}
    for _ = 1, 600 do
        if power >= need then
            return spent, first
        end
        local best, ratio = nil, math.huge
        local function try(o, cost, gain)
            if gain > 0 and cost / gain < ratio then
                best, ratio = o, cost / gain
                o.planCost, o.planGain = cost, gain
            end
        end
        for _, o in ipairs(options) do
            if o.kind == "pickaxe" and not used[o] then
                try(o, o.cost, sim[o.miner.key].power * (o.mult - 1))
            end
        end
        for _, m in ipairs(crew) do
            local s = sim[m.key]
            if s.canLevel and s.lv < s.limit then
                local cost = P.levelCost(m, "Damage", s.lv)
                local gain = s.power * (levelMult(s.lv + 1) / levelMult(s.lv) - 1)
                if cost / gain < ratio then
                    try({ kind = "level", cost = cost, miner = m, stat = "Damage", lv = s.lv, limit = s.limit, coolKey = "upg:" .. m.key .. ":Damage" }, cost, gain)
                end
            end
            if s.roll then
                for rank = stage >= 2 and math.max(s.rank + 1, MUTATION_RANK.diamond) or s.rank + 1, s.top do
                    local goal = DATA.MUTATIONS[rank]
                    -- Rolling also takes time, worth the income of those seconds.
                    local cost = (s.roll + ROLL_SECONDS * (P.incomeRate or 0)) / goal.share
                    local gain = s.power * (goal.mult / DATA.MUTATIONS[s.rank].mult - 1)
                    if cost / gain < ratio then
                        try({ kind = "mutation", cost = s.roll, total = cost, miner = m, goal = rank, coolKey = "mut:" .. m.key }, cost, gain)
                    end
                end
            end
        end
        if not best then
            return nil
        end
        local s = sim[best.miner.key]
        if best.kind == "level" then
            s.lv = s.lv + 1
        elseif best.kind == "mutation" then
            s.rank = best.goal
        else
            used[best] = true
        end
        s.power = s.power + best.planGain
        first = first or best
        power = power + best.planGain
        spent = spent + best.planCost
    end
    return nil
end

local function resolveGates(mg, w, crew, options)
    P.powerBlocked = false
    local waiting, free = false, false
    for i = #options, 1, -1 do
        local o = options[i]
        if o.needPower then
            local cost, first
            for stage = 1, 3 do
                cost, first = planPower(mg, w, crew, options, o.needPower, stage)
                if first then
                    break
                end
            end
            if first then
                o.first = first
                o.gate = cost
                o.index = indexOf(o.cost + cost, o.gain)
            else
                table.remove(options, i)
            end
            waiting = waiting or o.required
        elseif o.kind == "research" and o.required then
            free = true
        end
    end
    P.powerBlocked = waiting and not free
end

-- ---------------------------------------------------------------- buying

-- Purchases are collected and written to the log as one line every few seconds.
local journal = {}
local journalOrder = {}
local journalAt = 0

local function note(key, from, to, text)
    local e = journal[key]
    if not e then
        e = { from = from }
        journal[key] = e
        table.insert(journalOrder, key)
    end
    e.to = to
    e.count = (e.count or 0) + 1
    e.text = text
end

local function flushJournal()
    if #journalOrder == 0 or api.now() - journalAt < 12 then
        return
    end
    journalAt = api.now()
    local parts = {}
    for i, key in ipairs(journalOrder) do
        if i > 6 then
            table.insert(parts, "+" .. tostring(#journalOrder - 6) .. " more")
            break
        end
        local e = journal[key]
        table.insert(parts, e.text(e))
    end
    journal, journalOrder = {}, {}
    S.log("Upgraded: " .. table.concat(parts, ", "))
end

local FAMILY_NAME = {}
for name, fam in pairs(TREES.FAMILY) do
    FAMILY_NAME[fam] = name
end

local function levelText(name)
    return function(e)
        return string.format("%s %d->%d", name, e.from, e.to)
    end
end

local STAT_NAME = { Damage = "damage", Speed = "speed", MineSpeed = "mining" }

local function title(name)
    return (name:gsub("^%l", string.upper))
end

local function optionName(o)
    if o.kind == "research" then
        return string.format("%s research %s %d", o.zk, FAMILY_NAME[o.node.fam] or o.node.fam, o.lv + 1)
    elseif o.kind == "level" then
        return string.format("%s %s level %d", o.miner.key, STAT_NAME[o.stat], o.lv + 1)
    elseif o.kind == "pickaxe" then
        return o.pick.name
    elseif o.kind == "mutation" then
        return string.format("%s mutation %s", o.miner.key, title(DATA.MUTATIONS[o.goal].name))
    elseif o.kind == "slot" then
        return "a new miner slot"
    elseif o.kind == "tap" then
        return string.format("tap level %d", o.lv + 1)
    end
    return "the plot expansion"
end

-- Tells the log and the status column what the cash is being saved for.
local goalAt = -math.huge
local goalName = ""
local function noteGoal(name, cost)
    local now = api.now()
    S.activity = "Saving for " .. name
    if name == goalName and now - goalAt < 120 or now - goalAt < 20 then
        return
    end
    local cash = S.getMoney()
    if cash >= cost then
        return
    end
    goalName, goalAt = name, now
    local eta = ""
    if P.incomeRate and P.incomeRate > 0 and cost > cash then
        local minutes = (cost - cash) / P.incomeRate / 60
        eta = minutes < 1 and ", under 1 min" or minutes < 600 and string.format(", about %d min", math.ceil(minutes)) or ""
    end
    S.log(string.format("Saving for %s: $%s / $%s%s", name, S.formatNumber(cash), S.formatNumber(cost), eta))
end

local function waitFor(check, seconds)
    local deadline = api.now() + seconds
    while api.now() < deadline do
        if check() then
            return true
        end
        api.wait(0.05)
    end
    return check()
end

-- Buys several levels of one thing in a row (the game's own button does 8 a second), then checks once.
local function buyResearch(o)
    local spent, count = 0, 0
    local last = o.node.off + o.node.pips
    local cash = S.getMoney()
    for lv = o.lv, math.min(last, o.lv + 8) - 1 do
        local cost = (o.costs[lv + 1] or math.huge) * o.scale
        if count > 0 and (spent + cost > cash or (cost > o.cost * 2 and cost > cash * 0.02)) then
            break
        end
        local reqs = (o.node.fam == "NodeLevel" or o.node.fam == "BigNode")
        S.sendGameEvent("MineBuySkill", o.zk, o.node.fam, o.node.id)
        spent = spent + cost
        count = count + 1
        if reqs then
            break
        end
    end
    local function level()
        return famLevel(zoneSkills(S.getMineGame(), o.zk), o.node.fam)
    end
    local ok = waitFor(function() return level() >= o.lv + count end, 1.2) or level() > o.lv
    if ok then
        local name = FAMILY_NAME[o.node.fam] or o.node.fam
        note("res:" .. o.zk .. o.node.fam, o.lv, level(), levelText(o.zk .. " research " .. name))
    else
        S.setCooldown(o.coolKey, 15)
    end
    return ok
end

local LEVEL_FIELD = { Damage = "CharLevel", Speed = "CharSpeedLevel", MineSpeed = "CharMineSpeedLevel" }

local function buyLevels(o, budgetIndex)
    local cash = S.getMoney()
    local spent, count = 0, 0
    -- Prices of a zone newer than this script are estimates: one level at a time there.
    local batch = learned["Z" .. tostring(o.miner.zone)] and 1 or 8
    for lv = o.lv, math.min(o.limit, o.lv + batch) - 1 do
        local cost = P.levelCost(o.miner, o.stat, lv)
        if count > 0 and (spent + cost > cash or (o.index and o.index * cost / o.cost > budgetIndex)) then
            break
        end
        S.sendGameEvent("MineUpgradeCharacter", o.miner.key, o.stat, true)
        spent = spent + cost
        count = count + 1
    end
    local function level()
        local holders = S.getMineGame().Holders
        local hv = type(holders) == "table" and holders[o.miner.key]
        return type(hv) == "table" and tonumber(hv[LEVEL_FIELD[o.stat]]) or 0
    end
    local ok = waitFor(function() return level() >= o.lv + count end, 1.2) or level() > o.lv
    if ok then
        note(o.coolKey, o.lv, level(), levelText(o.miner.key .. " " .. STAT_NAME[o.stat]))
    else
        S.setCooldown(o.coolKey, 45)
    end
    return ok
end

local function buyPickaxe(o)
    local function have()
        local owned = S.getMineGame().Pickaxes
        return type(owned) == "table" and tonumber(owned[o.pick.name]) or 0
    end
    local before = have()
    S.sendGameEvent("MineBuyPickaxe", o.pick.idx)
    local ok = waitFor(function() return have() > before end, 1.2)
    S.setCooldown(o.coolKey, ok and 0 or 45)
    if ok then
        note(o.coolKey, before, have(), function(e)
            return string.format("%dx %s", e.count, o.pick.name)
        end)
        S.cooldowns["equip_pickaxes"] = nil
    end
    return ok
end

local function buyOnce(o, event, changed)
    S.sendGameEvent(event)
    local ok = waitFor(changed, 1.2)
    S.setCooldown(o.coolKey, ok and 2 or 120)
    if ok then
        S.log(string.format("Bought %s for $%s", optionName(o), S.formatNumber(o.cost)))
        S.cooldowns["equip_best"] = nil
    end
    return ok
end

-- Rolls until the goal is reached, a few at a time so cheaper options get their turn.
local function rollMutation(o)
    local m = o.miner
    local name = DATA.MUTATIONS[m.rank].name
    for _ = 1, 8 do
        local cash = S.getMoney()
        if cash < o.cost then
            break
        end
        S.sendGameEvent("MineRollMutation", m.key)
        local now = name
        local ok = waitFor(function()
            local holders = S.getMineGame().Holders
            local hv = type(holders) == "table" and holders[m.key]
            now = type(hv) == "table" and string.lower(tostring(hv.CharVariant or "normal")) or ""
            return S.getMoney() <= cash - o.cost * 0.2 or now ~= name
        end, 0.8)
        if not ok then
            S.setCooldown(o.coolKey, 30)
            return false
        end
        note(o.coolKey, name, now, function(e)
            return string.format("%s mutation %s->%s (%d roll%s)", m.key, title(e.from), title(e.to), e.count, e.count == 1 and "" or "s")
        end)
        name = now
        if (MUTATION_RANK[now] or 99) >= o.goal then
            break
        end
    end
    return true
end

local function buy(o, budgetIndex)
    if o.kind == "mutation" then
        return rollMutation(o)
    end
    if o.kind == "research" then
        return buyResearch(o)
    elseif o.kind == "level" then
        return buyLevels(o, budgetIndex)
    elseif o.kind == "pickaxe" then
        return buyPickaxe(o)
    elseif o.kind == "slot" then
        local before = tonumber(S.getMineGame().MinerSlots) or 5
        return buyOnce(o, "MineBuyMinerSlot", function() return (tonumber(S.getMineGame().MinerSlots) or 5) > before end)
    end
    if o.kind == "tap" then
        S.sendGameEvent("MineUpgradeTap")
        local function level()
            return tonumber(S.getMineGame().TapLevel) or 1
        end
        local ok = waitFor(function() return level() > o.lv end, 1.2)
        if ok then
            note("tap", o.lv, level(), levelText("tap power"))
        else
            S.setCooldown(o.coolKey, 120)
        end
        return ok
    end
    return buyOnce(o, "MineExpandPlot", function() return S.getMineGame().PlotExpanded == true end)
end

-- Cash still missing before the next zone opens; math.huge once the newest zone is finished.
function P.remainingCost(mg)
    local top = P.highestZone(mg)
    local zk = DATA.ZONE_KEYS[top]
    local left = P.researchLeft(mg, zk)
    local nextKey = DATA.ZONE_KEYS[top + 1]
    if nextKey then
        left = left + DATA.ZONE_COSTS[nextKey]
    elseif left <= 0 then
        return math.huge
    end
    return math.max(0, left - S.getMoney())
end

function P.secondsLeft(mg)
    local left = P.remainingCost(mg)
    if left == math.huge then
        return math.huge
    end
    if not P.incomeRate or P.incomeRate <= 0 then
        return 1800
    end
    return left / P.incomeRate
end

local lastIncomeAt = nil
function P.noteIncome(amount)
    local now = api.now()
    if amount > 0 and lastIncomeAt and now > lastIncomeAt then
        local rate = amount / math.max(1, now - lastIncomeAt)
        P.incomeRate = P.incomeRate and (P.incomeRate * 0.7 + rate * 0.3) or rate
    end
    lastIncomeAt = now
end

local function spendPass()
    local deadline = api.now() + 10
    local failures = 0
    while api.now() < deadline and failures < 4 and not S.licenseRevoked do
        local mg = S.getMineGame()
        local crew, total = readCrew(mg)
        if #crew == 0 then
            return
        end
        local w = readWorld(mg, DATA.ZONE_KEYS[P.highestZone(mg)], total)
        w.zone = zoneModel(w)
        w.tapLevel = math.max(1, math.floor(tonumber(mg.TapLevel) or 1))
        w.rate = crewRate(w.zone, crew, w.tapLevel)
        w.income = incomeOf(w.zone, w.rate)
        local options = {}
        researchOptions(mg, w, crew, options)
        levelOptions(w, crew, options)
        pickaxeOptions(mg, w, crew, options)
        slotOptions(mg, w, crew, options)
        if mg.TutorialDone == true then
            mutationOptions(mg, w, crew, P.powerBlocked and 14400 or P.secondsLeft(mg), options)
        end
        resolveGates(mg, w, crew, options)

        local cash = S.getMoney()
        local remaining = P.remainingCost(mg)
        local function allowed(o)
            if o.required then
                return true
            end
            if o.kind == "level" and o.cost > S.computeSpendableMoney(cash) then
                return false
            end
            if remaining == math.huge then
                return o.gain ~= nil and o.gain > 0.001 and o.cost <= cash * 0.2
            end
            return o.index <= remaining
        end
        local best = nil
        for _, o in ipairs(options) do
            if allowed(o) and (not best or o.index < best.index) then
                best = o
            end
        end
        if not best then
            local nextKey = DATA.ZONE_KEYS[P.highestZone(mg) + 1]
            if nextKey and P.isResearchDone(mg, DATA.ZONE_KEYS[P.highestZone(mg)]) then
                noteGoal("Zone " .. nextKey:sub(2), DATA.ZONE_COSTS[nextKey])
            elseif not nextKey then
                S.activity = "Newest zone, farming cash"
            end
            return
        end
        local limit = remaining
        if best.first then
            limit = math.huge
        end
        local pick = best.first or best
        if pick.cost > cash then
            -- Saving for the best option: only small change may be spent meanwhile.
            local goal = pick.cost
            noteGoal(optionName(pick), goal)
            pick = nil
            for _, o in ipairs(options) do
                if not o.first and o.cost <= cash and (o.total or o.cost) <= goal * 0.25 and allowed(o) and (not pick or o.index < pick.index) then
                    pick = o
                end
            end
        end
        if not pick then
            return
        end
        if not buy(pick, limit) then
            failures = failures + 1
        end
    end
end

function P.spend()
    spendPass()
    flushJournal()
end

-- ---------------------------------------------------------------- zones: unlocking and learning

local unlockTries = {}

function P.unlockZones()
    for _ = 1, 4 do
        local mg = S.getMineGame()
        P.detectZones(mg)
        local top = P.highestZone(mg)
        local nextKey = DATA.ZONE_KEYS[top + 1]
        local coolKey = "zone_buy:" .. tostring(nextKey)
        if not nextKey or S.isCooling(coolKey) or not P.isResearchDone(mg, DATA.ZONE_KEYS[top]) then
            break
        end
        -- The price of a new zone is only an estimate, so there the server decides.
        if not learned[nextKey] and S.getMoney() < DATA.ZONE_COSTS[nextKey] then
            break
        end
        unlockTries[nextKey] = (unlockTries[nextKey] or 0) + 1
        S.setCooldown(coolKey, math.min(120, (learned[nextKey] and 30 or 12) * unlockTries[nextKey]))
        S.sendGameEvent("MineSelectZone", nextKey)
        local opened = waitFor(function()
            local unlocked = S.getMineGame().UnlockedZones
            return type(unlocked) == "table" and unlocked[nextKey] == true
        end, 1.5)
        if not opened then
            break
        end
        S.log("Unlocked Zone " .. nextKey:sub(2) .. "!")
        for _, key in ipairs({ "buy_slot", "expand_plot", "equip_pickaxes", "equip_best" }) do
            S.cooldowns[key] = nil
        end
    end
    local mg = S.getMineGame()
    local top = P.highestZone(mg)
    if top > S.getZoneNum(mg) and not S.isCooling("zone_go") then
        S.setCooldown("zone_go", 8)
        S.sendGameEvent("MineSelectZone", DATA.ZONE_KEYS[top])
    end
end

-- A zone without a known tree: node ids are always <Name><number>, so each family is climbed by asking the server.
local LEARN_ORDER = {
    "Deposits", "Density", "Yield", "Force", "Refine", "Overdrive", "Windfall", "Fracture", "Unearth", "Motherlode",
    "Awakening", "Tempo", "Assay", "Regrowth", "Luck", "Prospect",
}
local climb = {}

function P.learnZone()
    local mg = S.getMineGame()
    local top = P.highestZone(mg)
    local zk = DATA.ZONE_KEYS[top]
    if not learned[zk] then
        return
    end
    local steps = climb[zk]
    if not steps then
        steps = {}
        local saved = api.recall("qbx_climb_" .. zk)
        local ok, data = pcall(api.json_decode, type(saved) == "string" and saved ~= "" and saved or "{}")
        for name, n in pairs(ok and type(data) == "table" and data or {}) do
            steps[name] = tonumber(n)
        end
        climb[zk] = steps
    end
    local deadline = api.now() + 8
    local changed = false
    for _, name in ipairs(LEARN_ORDER) do
        local fam = TREES.FAMILY[name]
        local coolKey = "learn:" .. zk .. ":" .. name
        while api.now() < deadline and not S.isCooling(coolKey) do
            local lv = famLevel(zoneSkills(S.getMineGame(), zk), fam)
            local n = steps[name] or 1
            local bought = false
            for try = n, n + 1 do
                S.sendGameEvent("MineBuySkill", zk, fam, name .. tostring(try))
                if waitFor(function() return famLevel(zoneSkills(S.getMineGame(), zk), fam) > lv end, 0.6) then
                    bought = true
                    if steps[name] ~= try then
                        steps[name] = try
                        changed = true
                    end
                    break
                end
            end
            if not bought then
                S.setCooldown(coolKey, 60)
            end
        end
    end
    if changed then
        pcall(api.remember, "qbx_climb_" .. zk, api.json_encode(steps))
    end

    -- New pickaxes are inserted after the last known ones, three per zone (the third is never in the shop).
    if not S.isCooling("learn_pick") then
        S.setCooldown("learn_pick", 60)
        local first = 37 + 3 * (top - 17)
        local lastKnown = DATA.PICKAXES[#DATA.PICKAXES]
        for i = 1, 0, -1 do
            local before = {}
            for name in pairs(S.getMineGame().Pickaxes or {}) do
                before[name] = true
            end
            local known = false
            for _, p in ipairs(DATA.PICKAXES) do
                known = known or p.idx == first + i
            end
            if not known then
                local cash = S.getMoney()
                S.sendGameEvent("MineBuyPickaxe", first + i)
                api.wait(0.8)
                for name in pairs(S.getMineGame().Pickaxes or {}) do
                    if not before[name] then
                        table.insert(DATA.PICKAXES, {
                            idx = first + i, name = name, zone = zk,
                            cost = math.max(lastKnown.cost, cash - S.getMoney()), mult = lastKnown.mult * (i == 1 and 6 or 4),
                        })
                    end
                end
            end
        end
        table.sort(DATA.PICKAXES, function(a, b) return a.mult < b.mult end)
        S.cooldowns["equip_pickaxes"] = nil
    end
end

P.readCrew = readCrew

return P
