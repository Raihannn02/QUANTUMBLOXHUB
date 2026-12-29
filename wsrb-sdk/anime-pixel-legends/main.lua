-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: Anime Pixel Legends
-- Full-parity modular SDK runner (~1.0-1.2 tabs, 0 game LocalScripts, W Service Track Stats only).

local S = require("./state")
local F = require("./features")
local DATA = S.DATA

-- Bind remotes FIRST so initial Data replication is never missed.
S.bindRemotes()

-- 2. Presence ping for the dashboard bot counter (max 1x per 20m across rejoins, the script never waits for it)
api.spawn(function()
    local username = S.lp and S.lp:name() or "Player"
    local seed = 0
    for i = 1, #username do
        seed = seed + string.byte(username, i) * i
    end
    api.wait(5 + (seed % 120))
    local now = math.floor(api.time())
    if now - (tonumber(api.recall("qbx_ping_ts")) or 0) < 1200 then
        return
    end
    api.remember("qbx_ping_ts", tostring(now))
    pcall(api.http, {
        url = "https://quantumbloxhub.my.id/api/sdk/ping",
        method = "POST",
        headers = { ["Content-Type"] = "application/json", ["x-qbh-client"] = "wsrb-sdk" },
        body = api.json_encode({ username = username, gameId = "anime-pixel-legends" }),
    })
end)

S.setStat("HealthStatus", "Healthy")

local function hasAnyActiveApl()
    if S.getProgressMode() ~= "Custom (Manual)" then
        return true
    end
    return config.FinishTutorial
        or config.AutoClaimCodes
        or config.AutoStory
        or config.AutoBattle
        or config.AutoFreeSummon
        or config.AutoSummonWithGems
        or config.AutoClaimRewards
        or config.AutoEquipSmartTeam
        or config.AutoGuildCheckIn
        or config.AutoSendTrade
        or config.AutoBuyTargetAuction
end

local lastInvSig = nil
local cachedFighters, cachedSoulKing, cachedSecretFighters, cachedUnopenedSecret = 0, 0, 0, 0

local function normalizeKey(raw)
    return string.lower((tostring(raw or ""):gsub("[%s%-_]+", "")))
end

local function isSoulKingId(fid)
    local low = string.lower(tostring(fid or ""))
    local norm = normalizeKey(fid)
    if DATA.SOUL_KING_IDS[low] or DATA.SOUL_KING_IDS[norm] then
        return true
    end
    return norm:find("soulking", 1, true) ~= nil
end

local function isSecretFighterId(fid)
    if isSoulKingId(fid) then
        return false
    end
    local low = string.lower(tostring(fid or ""))
    local norm = normalizeKey(fid)
    if DATA.SECRET_FIGHTER_IDS[low] or DATA.SECRET_FIGHTER_IDS[norm] then
        return true
    end
    return norm:find("secret", 1, true) ~= nil
end

local function sumStackTable(tbl)
    if type(tbl) ~= "table" then
        return tonumber(tbl) or 0
    end
    local total = 0
    for _, v in pairs(tbl) do
        if type(v) == "number" then
            if v > 0 then total = total + math.floor(v) end
        elseif type(v) == "table" then
            local c = tonumber(v.count or v.qty or v.amount or v.n or 1) or 0
            if c > 0 then total = total + math.floor(c) end
        elseif v == true then
            total = total + 1
        end
    end
    return total
end

local function countUnopenedSecretItems(d)
    local total = 0
    total = total + sumStackTable(d.packs)
    total = total + sumStackTable(d.secretItems)
    total = total + sumStackTable(d.secretPacks)
    total = total + sumStackTable(d.secretBags)
    total = total + sumStackTable(d.unopenedSecrets)
    if type(d.bundles) == "table" then
        for k, v in pairs(d.bundles) do
            local nk = normalizeKey(k)
            if nk:find("secret", 1, true) or DATA.SECRET_FIGHTER_IDS[nk] or DATA.SOUL_KING_IDS[nk] then
                if type(v) == "number" and v > 0 then
                    total = total + math.floor(v)
                elseif type(v) == "table" then
                    local c = tonumber(v.count or v.qty or v.amount or 1) or 0
                    if c > 0 then total = total + math.floor(c) end
                end
            end
        end
    end
    return total
end

local function updateTrackInventory(d)
    if not S.invDirty then
        return cachedFighters, cachedSoulKing, cachedSecretFighters, cachedUnopenedSecret
    end
    S.invDirty = false

    local fighters = 0
    local soulKingTotal = 0
    local secretFightersTotal = 0
    local unopenedSecretTotal = countUnopenedSecretItems(d)
    local wsrbInv = {}
    local sigParts = {}

    local function pushItem(entry, sig)
        if #wsrbInv < 200 then
            table.insert(wsrbInv, entry)
            table.insert(sigParts, sig)
        end
    end

    if (tonumber(d.ore) or 0) > 0 then
        local oreAmt = math.floor(tonumber(d.ore) or 0)
        pushItem({
            id = "Ore",
            name = "Ore",
            rarity = "Material",
            kind = "Currency",
            rank = 3,
            count = oreAmt,
            value = oreAmt,
        }, "ore:" .. tostring(oreAmt))
    end
    if (tonumber(d.crestTokens) or 0) > 0 then
        local ct = math.floor(tonumber(d.crestTokens) or 0)
        pushItem({
            id = "CrestTokens",
            name = "Crest Tokens",
            rarity = "Epic",
            kind = "Token",
            rank = 4,
            count = ct,
            value = ct,
        }, "ct:" .. tostring(ct))
    end
    if (tonumber(d.petEggs) or 0) > 0 or (tonumber(d.beastEggs) or 0) > 0 then
        local eggs = math.floor((tonumber(d.petEggs) or 0) + (tonumber(d.beastEggs) or 0))
        pushItem({
            id = "Eggs",
            name = "Pet & Beast Eggs",
            rarity = "Rare",
            kind = "Egg",
            rank = 3,
            count = eggs,
            value = eggs,
        }, "eggs:" .. tostring(eggs))
    end

    if type(d.scrolls) == "table" then
        for sKey, sAmt in pairs(d.scrolls) do
            local n = math.floor(tonumber(sAmt) or 0)
            if n > 0 then
                pushItem({
                    id = "scroll_" .. tostring(sKey),
                    name = "XP Scroll " .. tostring(sKey),
                    rarity = "Material",
                    kind = "Scroll",
                    rank = 2,
                    count = n,
                    value = n,
                }, "sc:" .. tostring(sKey) .. ":" .. tostring(n))
            end
        end
    end

    local sortedFighters = {}
    if type(d.owned) == "table" then
        for fid, grade in pairs(d.owned) do
            fighters = fighters + 1
            local dupes = type(d.dupes) == "table" and (tonumber(d.dupes[fid]) or 0) or 0
            local evo = type(d.evo) == "table" and d.evo[fid] == true
            local gNum = tonumber(grade) or 1
            local isSK = isSoulKingId(fid)
            local isSec = isSecretFighterId(fid)
            if isSK then
                soulKingTotal = soulKingTotal + 1
            elseif isSec then
                secretFightersTotal = secretFightersTotal + 1
            end
            table.insert(sortedFighters, {
                fid = tostring(fid),
                grade = gNum,
                dupes = dupes,
                evo = evo,
                isSK = isSK,
                isSec = isSec,
                score = (isSK and 50000 or 0) + (isSec and 25000 or 0) + (evo and 1000 or 0) + gNum * 100 + dupes * 5,
            })
        end
    end
    table.sort(sortedFighters, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.fid < b.fid
    end)
    for _, f in ipairs(sortedFighters) do
        pushItem({
            id = f.fid,
            name = f.fid,
            rarity = f.evo and "Awakened" or ("Grade " .. tostring(f.grade)),
            kind = "Fighter",
            rank = f.evo and 6 or f.grade,
            count = 1 + math.max(0, f.dupes),
            value = f.score,
        }, "f:" .. f.fid .. ":" .. tostring(f.grade) .. ":" .. tostring(f.dupes) .. ":" .. (f.evo and "1" or "0"))
    end

    local sortedGear = {}
    if type(d.gear) == "table" then
        for gid, g in pairs(d.gear) do
            if type(g) == "table" then
                local rNum = tonumber(g.r) or 1
                local lv = tonumber(g.l) or 0
                table.insert(sortedGear, {
                    gid = tostring(gid),
                    t = tostring(g.t or "Gear"),
                    rNum = rNum,
                    lv = lv,
                    score = rNum * 1000 + lv * 40,
                })
            end
        end
    end
    table.sort(sortedGear, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.gid < b.gid
    end)
    for _, g in ipairs(sortedGear) do
        local rName = DATA.RARITY_NAMES[g.rNum] or "Common"
        pushItem({
            id = g.gid,
            name = g.t,
            rarity = rName,
            kind = "Gear",
            rank = g.rNum,
            count = 1,
            value = g.lv,
        }, "g:" .. g.gid .. ":" .. tostring(g.rNum) .. ":" .. tostring(g.lv))
    end

    cachedFighters = fighters
    cachedSoulKing = soulKingTotal
    cachedSecretFighters = secretFightersTotal
    cachedUnopenedSecret = unopenedSecretTotal
    local sig = table.concat(sigParts, ";")
    if sig ~= lastInvSig and #wsrbInv > 0 then
        lastInvSig = sig
        pcall(api.set_inventory, wsrbInv)
    end
    return fighters, soulKingTotal, secretFightersTotal, unopenedSecretTotal
end

local function updateTrackStats()
    local okPow, rawPow = pcall(api.get_attribute, S.lp, "Power")
    local d = S.d
    local gems = tonumber(d.gems) or 0
    local wave = tonumber(d.wave) or 0
    local ore = tonumber(d.ore) or 0
    local power = (okPow and tonumber(rawPow)) or 0
    local fighters, soulKingTotal, secretFightersTotal, unopenedSecretTotal = updateTrackInventory(d)
    local crestTokens = tonumber(d.crestTokens) or 0
    local worldLabel = "World " .. tostring(tonumber(d.world) or 1)
    local modeLabel = tostring(S.activeModeLabel or "Story")
    local powerDisplay = S.formatNumber(power)

    S.setStat("Mode", modeLabel)
    S.setStat("World", worldLabel)
    S.setStat("Wave", wave)
    S.setStat("Power", power)
    S.setStat("PowerDisplay", powerDisplay)
    S.setStat("Gems", gems)
    S.setStat("Ore", ore)
    S.setStat("Fighters", fighters)
    S.setStat("SoulKingTotal", soulKingTotal)
    S.setStat("SecretFighters", secretFightersTotal)
    S.setStat("UnopenedSecretItems", unopenedSecretTotal)
    S.setStat("Summons", S.sessionSummons)
    S.setStat("CrestTokens", crestTokens)
    S.setStat("Trades", S.sessionTrades)
    S.setStat("HealthStatus", "Healthy")
    S.flushActions()

    local active = hasAnyActiveApl()
    S.setStatus(active and modeLabel or "Standby")
    S.setInfo(string.format("Power %s | Gems %s | Wave %d", powerDisplay, S.formatNumber(gems), wave))
end

local lastStatsAt = 0
updateTrackStats()

while true do
    pcall(F.step)
    local nowTs = api.now()
    if (nowTs - lastStatsAt) >= 4.0 then
        lastStatsAt = nowTs
        pcall(updateTrackStats)
    end
    api.wait(2.0)
end
