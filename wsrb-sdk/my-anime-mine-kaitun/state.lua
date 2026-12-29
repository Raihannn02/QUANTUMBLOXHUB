-- QUANTUMBLOXHUB — My Anime Mine KAITUN Cloud SDK Runtime State & Helpers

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
    Mailbox = {},
    MineGame = {
        MinerSlots = 5,
        CurrentZone = 1,
        UnlockedZones = { Z1 = true },
        Holders = {},
        Pickaxes = {},
        Characters = {},
        Ores = {},
        CrateJunk = {},
        Items = {},
        Chest = {},
        Found = {},
        Skills = {},
        RecentTrades = {},
        Enchants = {},
        EnchantItems = {},
        Gear = {},
        GearItems = {},
        Aces = {},
        Trial = {},
        Events = {},
        Staffs = {},
        Hotbar = {},
        Colossus = {},
        DailySpin = {},
        DailyQuests = {},
        Mailbox = {},
        Codes = {},
        Plot = {},
        Stats = {},
        Upgrades = {},
    },
}

M.dataReady = false
M.serverLoaded = false
M.handshakeDone = false
M.invDirty = true
M.statsDirty = true
M.actionsCount = 0
M.oresSoldCount = 0
M.eventsClaimedCount = 0
M.healthStatus = "Starting"
M.sellTravelActive = false
M.travelSettledAt = 0
M.sessionStartedAt = api.now()
M.licenseRevoked = false
M.indexSkipPermanent = {}
M.eventStateCache = {}
M.cooldowns = {}
M.nonces = {}
M.sessionClaimedEvents = {}
M.sessionRedeemedCodes = {}

local statCache = {}
local lastStatus = ""
local lastInfo = ""
local lastActionsFlush = 0
local evNextSlotAt = 0

local CRITICAL_EVENTS = {
    MineSellItems = true,
    MineTeleport = true,
}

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

-- Activity log: one readable line per thing the bot does. The same line is not repeated within half a minute.
local lastLines = {}

function M.log(text)
    local line = tostring(text or ""):sub(1, 220)
    local now = api.now()
    if line == "" or (lastLines[line] and now - lastLines[line] < 30) then
        return
    end
    for old, at in pairs(lastLines) do
        if now - at >= 30 then
            lastLines[old] = nil
        end
    end
    lastLines[line] = now
    print("[Kaitun] " .. line)
end

M.tapCount = 0
-- "plot" or "hub": where the last trip went; nil until the first one after a join.
M.location = nil
-- What the bot is working towards, shown behind the zone progress in the status column.
M.activity = ""

function M.setInfo(text)
    local clean = tostring(text or ""):sub(1, 100)
    if clean == lastInfo then
        return
    end
    lastInfo = clean
    pcall(api.set_info, clean)
end

function M.bumpActions()
    M.actionsCount = M.actionsCount + 1
    local now = api.now()
    if (now - lastActionsFlush) >= 1.5 then
        lastActionsFlush = now
        M.setStat("Actions", M.actionsCount)
    end
end

function M.flushActions()
    M.setStat("Actions", M.actionsCount)
end

local GAME_SUFFIXES = {
    "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc",
    "Ud", "Dd", "Td", "Qad", "Qid", "Sxd", "Spd", "Ocd", "Nod", "Vg",
    "Uvg", "Tvg", "Qavg", "Qivg", "Sxvg", "Spvg", "Ocvg", "Novg", "Tg",
    "Utg", "Dtg", "Ttg", "Qatg", "Qitg", "Sxtg", "Sptg", "Octg", "Notg", "Qag",
    "Uqag", "Dqag", "Tqag", "Qaqag", "Qiqag", "Sxqag", "Spqag", "Ocqag", "Noqag", "Qig",
    "Uqig", "Dqig", "Tqig", "Qaqig", "Qiqig", "Sxqig", "Spqig", "Ocqig", "Noqig", "Sxg",
    "Usxg", "Dsxg", "Tsxg", "Qasxg", "Qisxg", "Sxsxg", "Spsxg", "Ocsxg", "Nosxg", "Spg",
    "Uspg", "Dspg", "Tspg", "Qaspg", "Qispg", "Sxspg", "Spspg", "Ocspg", "Nospg", "Ocg",
    "Uocg", "Docg", "Tocg", "Qaocg", "Qiocg", "Sxocg", "Spocg", "Ococg", "Noocg", "Nog",
    "Unog", "Dnog", "Tnog", "Qanog", "Qinog", "Sxnog", "Spnog", "Ocnog", "Nonog", "C",
    "Uc", "Dc", "Tc", "Qac", "Qic", "Sxc", "Spc", "Occ", "Noc",
}

function M.formatNumber(n)
    local v = tonumber(n) or 0
    if v ~= v or v == math.huge or v == -math.huge then
        return "0"
    end
    if v < 0 then
        return "-" .. M.formatNumber(-v)
    end
    if v < 1000 then
        return tostring(math.floor(v))
    end
    local idx = 1
    while v >= 1000 and idx < #GAME_SUFFIXES do
        v = v / 1000
        idx = idx + 1
    end
    if v >= 1000 and idx >= #GAME_SUFFIXES then
        return string.format("%.2e", tonumber(n) or 0)
    end
    local s = string.format("%.2f", v)
    if tonumber(s) and tonumber(s) >= 1000 and idx < #GAME_SUFFIXES then
        v = v / 1000
        idx = idx + 1
        s = string.format("%.2f", v)
    end
    s = s:gsub("(%..-)0+$", "%1"):gsub("%.$", "")
    return s .. GAME_SUFFIXES[idx]
end

function M.isCooling(key)
    return (M.cooldowns[key] or 0) > api.now()
end

function M.setCooldown(key, sec)
    M.cooldowns[key] = api.now() + (tonumber(sec) or 5)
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

function M.getZoneKey(mg)
    return "Z" .. tostring(M.getZoneNum(mg))
end

function M.getMoney()
    local d = M.d2
    local m = d and tonumber(d.Money)
    if m then
        return m
    end
    local mg = M.getMineGame()
    return tonumber(mg.Money or mg.Cash) or 0
end

-- Part of the cash that optional miner levels may use; the rest is kept for zones, research and pickaxes.
function M.computeSpendableMoney(money)
    local m = tonumber(money) or M.getMoney()
    if m <= 0 or m ~= m then
        return 0
    end
    return m * (1 - DATA.KAITUN.RESERVE_PCT / 100)
end

function M.isControlEnabled(_remoteKey, fallbackSettingVal)
    return fallbackSettingVal == true
end

function M.getControlVal(_remoteKey, fallbackSettingVal)
    return fallbackSettingVal
end

local IGNORED_SYNC_KEYS = {
    Leaderboards = true,
    GlobalLeaderboards = true,
    TradeHistory = true,
    RecentTrades = true,
    PurchaseHistory = true,
    ShopHistory = true,
    ClaimHistory = true,
    DailyHistory = true,
    Notifications = true,
    Logs = true,
    VisualEffects = true,
    Analytics = true,
    ChatHistory = true,
}

local function deepMerge(dst, src)
    if type(dst) ~= "table" or type(src) ~= "table" then
        return src
    end
    for k, v in pairs(src) do
        if not IGNORED_SYNC_KEYS[k] then
            if type(v) == "table" and type(dst[k]) == "table" then
                deepMerge(dst[k], v)
            else
                dst[k] = v
            end
        end
    end
    return dst
end

local function resolveFromRoot(pathArr)
    if type(pathArr) ~= "table" then
        return nil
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

local function setNestedPath(root, pathArg, val)
    if type(root) ~= "table" then
        return
    end
    local keys = {}
    if type(pathArg) == "table" then
        for i = 1, #pathArg do
            table.insert(keys, pathArg[i])
        end
    elseif type(pathArg) == "string" and pathArg ~= "" then
        for seg in pathArg:gmatch("[^%.]+") do
            table.insert(keys, seg)
        end
    end
    if #keys == 0 then
        if type(val) == "table" then
            deepMerge(root, val)
        end
        return
    end
    local cur = root
    for i = 1, #keys - 1 do
        local k = keys[i]
        if type(cur[k]) ~= "table" then
            cur[k] = {}
        end
        cur = cur[k]
    end
    local leaf = keys[#keys]
    if type(val) == "table" and type(cur[leaf]) == "table" then
        deepMerge(cur[leaf], val)
    else
        cur[leaf] = val
    end
end

function M.bindRemotes()
    local remotes = rs and rs:wait_for_child("Remotes", 60)
    if not remotes then
        error("[QBX-SDK] ReplicatedStorage.Remotes not found")
    end
    M.remotes = remotes
    M.gsEvent = remotes:wait_for_child("GamestateEvent", 60)
    if not M.gsEvent then
        error("[QBX-SDK] ReplicatedStorage.Remotes.GamestateEvent not found")
    end

    local function onSyncPayload(a1, a2, a3, a4)
        -- 1. Official GameState StateSync pattern: ({ ServerLocalReference = {"Players", uid, "Data", ...} }, key, wireVal, opts)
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
                    if type(payload.MineGame) == "table" or payload.UnlockedZones ~= nil or payload.Gems ~= nil then
                        M.dataReady = true
                    end
                    deepMerge(M.d2, payload)
                    M.invDirty = true
                    M.statsDirty = true
                end
                return
            elseif ref[1] == "Stocks" then
                local sub = tostring(ref[2] or "Pickaxes")
                M.stocks = M.stocks or {}
                M.stocks[sub] = M.stocks[sub] or {}
                local cleanVal = unwrapWireRefs(a3, 0)
                if a2 ~= nil then
                    if type(cleanVal) == "table" and type(M.stocks[sub][a2]) == "table" then
                        deepMerge(M.stocks[sub][a2], cleanVal)
                    else
                        M.stocks[sub][a2] = cleanVal
                    end
                elseif type(cleanVal) == "table" then
                    deepMerge(M.stocks[sub], cleanVal)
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
                if type(cleanVal.MineGame) == "table" or cleanVal.UnlockedZones ~= nil or cleanVal.Gems ~= nil then
                    M.dataReady = true
                end
                deepMerge(M.d2, cleanVal)
                M.invDirty = true
                M.statsDirty = true
                return
            end
            if a2 ~= nil then
                if a2 == "ServerLoaded" and cleanVal == true then
                    M.serverLoaded = true
                    M.dataReady = true
                elseif a2 == "MineGame" or a2 == "UnlockedZones" or a2 == "Gems" then
                    M.dataReady = true
                end
                if a2 == "Characters" or a2 == "MineGame" or a2 == "Found" or a2 == "Gems" or a2 == "EnchantDice" or a2 == "SummonScrolls" then
                    M.invDirty = true
                end
                if a2 == "Money" or a2 == "Gems" or a2 == "EnchantDice" or a2 == "SummonScrolls" or a2 == "CurrentZone" or a2 == "Found" or a2 == "Characters" or a2 == "MineGame" then
                    M.statsDirty = true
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

        -- 2. Direct full snapshot / partial table
        if type(a1) == "table" and (a1.MineGame ~= nil or a1.Money ~= nil or a1.Mailbox ~= nil or a1.Codes ~= nil) then
            deepMerge(M.d2, unwrapWireRefs(a1, 0))
            return
        end
        if type(a1) == "table" and type(a2) == "table" then
            setNestedPath(M.d2, a1, unwrapWireRefs(a2, 0))
            return
        end
        if (type(a1) == "string" or type(a1) == "table") and a3 ~= nil then
            if type(a2) == "table" or type(a2) == "string" then
                setNestedPath(M.d2, a2, unwrapWireRefs(a3, 0))
            elseif type(a1) == "string" and a2 ~= nil then
                M.d2[a1] = unwrapWireRefs(a2, 0)
            end
            return
        end
        if type(a4) == "table" then
            deepMerge(M.d2, unwrapWireRefs(a4, 0))
        elseif type(a2) == "table" and a1 == "Full" then
            deepMerge(M.d2, unwrapWireRefs(a2, 0))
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
        elseif evName == "MineEventsState" then
            local payload = ...
            if type(payload) == "table" and type(payload.Events) == "table" then
                local freshCache = {}
                for _, ev in ipairs(payload.Events) do
                    if type(ev) == "table" and type(ev.Id) == "string" then
                        freshCache[ev.Id] = ev
                    end
                end
                M.eventStateCache = freshCache
            end
        elseif evName == "MineSellResult" then
            local res = ...
            if type(res) == "table" and res.Ok ~= false then
                local sold = tonumber(res.SoldCount or res.Count) or 1
                M.oresSoldCount = M.oresSoldCount + sold
                M.setStat("OresSold", M.oresSoldCount)
            end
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
                elseif res.wait == true then
                    -- Server busy ("One claim at a time."): retry shortly
                    M.setCooldown("idxr:" .. sig, 5)
                elseif rsn:find("does not exist", 1, true) or rsn:find("unknown index", 1, true) then
                    M.indexSkipPermanent[sig] = true
                else
                    -- Not enough characters yet: cool down until a new character is discovered
                    M.setCooldown("idxr:" .. sig, 300)
                end
            end
        elseif evName == "MineDailySpinView" then
            local res = ...
            if type(res) == "table" then
                local mg = M.getMineGame()
                mg.DailySpin = type(mg.DailySpin) == "table" and mg.DailySpin or {}
                local srvNext = tonumber(res.nextAt or res.NextAt)
                if srvNext and srvNext > 0 then
                    mg.DailySpin.NextAt = srvNext
                elseif res.refused == true then
                    -- Parse "Come back in Xh Ym" if nextAt not provided
                    local rsn = tostring(res.reason or "")
                    local hrs = tonumber(rsn:match("(%d+)%s*h")) or 0
                    local mins = tonumber(rsn:match("(%d+)%s*m")) or 0
                    local secs = hrs * 3600 + mins * 60
                    if secs > 0 then
                        mg.DailySpin.NextAt = api.time() + secs + 10
                        M.setCooldown("daily_spin", math.min(600, math.max(60, secs)))
                    else
                        M.setCooldown("daily_spin", 300)
                    end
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
    local evStr = tostring(eventName or "")
    local isCrit = CRITICAL_EVENTS[evStr] == true
    if not isCrit then
        if M.sellTravelActive then
            local deadline = api.now() + 2.5
            while M.sellTravelActive and api.now() < deadline do
                api.wait(0.15)
            end
        end
        -- Server-safe global remote pacing (0.22s base + subtle jitter, zero burst spam)
        local now = api.now()
        local slotAt = math.max(now, evNextSlotAt)
        local jitter = ((now * 1000) % 4) * 0.01
        evNextSlotAt = slotAt + 0.22 + jitter
        local waitDur = slotAt - now
        if waitDur > 0.01 then
            api.wait(waitDur)
        end
    end
    local ok, err = pcall(api.fire_server, M.gsEvent, eventName, ...)
    if ok then
        M.bumpActions()
        return true, nil
    end
    return false, tostring(err)
end

function M.getSellStandInfo()
    local stand = workspace and workspace:child("SellStand")
    if not stand then
        return nil
    end
    local keeper = stand:child("GingerbreadKeeper")
    local hrp = keeper and keeper:child("HumanoidRootPart")
    local prompt = stand:child("SellPrompt", true)
    local anchorPos = nil
    if hrp then
        local okPos, pos = pcall(api.part_position, hrp)
        if okPos and pos then
            anchorPos = pos
        end
    end
    if not anchorPos then
        local okPiv, piv = pcall(api.get, stand, "WorldPivotData")
        if okPiv and type(piv) == "table" and piv.position then
            anchorPos = piv.position
        end
    end
    if not anchorPos then
        return nil
    end
    local range = 14
    if prompt then
        local okD, dist = pcall(api.get, prompt, "MaxActivationDistance")
        if okD and tonumber(dist) then
            range = math.max(6, tonumber(dist))
        end
    end
    local standPos = anchorPos + vector.create(-5, 0, 0)
    return {
        standPos = standPos,
        anchorPos = anchorPos,
        range = range,
        prompt = prompt,
    }
end

function M.isNearSellStand(info)
    local pos = api.position()
    if not info or not pos then
        return false
    end
    return vector.magnitude(pos - info.anchorPos) <= math.max(4, info.range - 4)
end

local cachedNodesFolder = nil
local cachedMyUid = nil

function M.getMyPlotNodes()
    if cachedNodesFolder then
        local okP, par = pcall(function()
            return cachedNodesFolder:parent()
        end)
        if okP and par ~= nil then
            return cachedNodesFolder:children()
        end
        cachedNodesFolder = nil
    end
    local mw = workspace and workspace:child("MineWorld")
    local plots = mw and mw:child("Plots")
    if not plots then
        return {}
    end
    if not cachedMyUid then
        local okUid, myUid = pcall(api.get, lp, "UserId")
        if not okUid or not myUid then
            return {}
        end
        cachedMyUid = myUid
    end
    local okPlotIdx, plotIdx = pcall(api.get_attribute, lp, "MinePlotIndex")
    if okPlotIdx and plotIdx ~= nil then
        local fastPlot = plots:child("MinePlot" .. tostring(plotIdx))
        if fastPlot then
            local okOwner, ownerId = pcall(api.get_attribute, fastPlot, "OwnerUserId")
            if okOwner and ownerId == cachedMyUid then
                local nf = fastPlot:child("Nodes")
                if nf then
                    cachedNodesFolder = nf
                    return nf:children()
                end
                return {}
            end
        end
    end
    for _, plot in ipairs(plots:children()) do
        local okOwner, ownerId = pcall(api.get_attribute, plot, "OwnerUserId")
        if okOwner and ownerId == cachedMyUid then
            local nf = plot:child("Nodes")
            if nf then
                cachedNodesFolder = nf
                return nf:children()
            end
            return {}
        end
    end
    return {}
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

function M.getCharRarity(name)
    local meta = DATA.CHARS and DATA.CHARS[name]
    if meta and meta.r then
        return meta.r
    end
    -- Unknown newly-added game character: never classify as Common so AutoSell never trashes new update units!
    return "Unknown"
end

function M.isRarePlus(rar)
    if rar == "Unknown" then
        return true
    end
    local r = DATA.RARITY_ORDER[rar] or 1
    return r >= 6 -- Mythical / Exotic / Secret / Divine / Limited / Scaled
end

-- Base damage of a character (before level, mutation and pickaxe), its tier and rarity.
function M.getCharBase(name)
    local meta = DATA.CHARS[name]
    local curZ = M.getZoneNum(M.getMineGame())
    local tier = (meta and meta.t) or (curZ * 8)
    local rarity = (meta and meta.r) or "Unknown"
    if rarity == "Scaled" or rarity == "Special" then
        -- These follow the player's best miner
        tier = math.max(tier, curZ * 8)
    end
    local zone = math.clamp(math.ceil(tier / 8), 1, #DATA.ECON.dmg)
    return DATA.ECON.dmg[zone] * 2.5 ^ ((tier - 1) % 8) * ((meta and meta.m) or 1), tier, rarity
end

-- Real damage on a log scale, so miners of every zone compare correctly.
function M.getCharScore(name, lv, var, mspd)
    local base = M.getCharBase(name)
    local mult = 1
    local wanted = string.lower(tostring(var or "normal"))
    for _, m in ipairs(DATA.MUTATIONS) do
        if m.name == wanted then
            mult = m.mult
        end
    end
    local level = 1 + 0.25 * (math.max(1, tonumber(lv) or 1) - 1)
    local speed = 1 + 0.1 * (math.max(1, tonumber(mspd) or 1) - 1)
    return math.log10(base * mult * level * speed) * 1000
end

-- The game marks every live zone on its MineConfig module (Zone17Active = true, ...).
local mineConfig = nil
function M.isZoneActive(n)
    if not mineConfig then
        local modules = rs and rs:child("Modules")
        mineConfig = modules and modules:child("MineConfig")
    end
    if not mineConfig then
        return false
    end
    local ok, active = pcall(api.get_attribute, mineConfig, "Zone" .. tostring(n) .. "Active")
    return ok and active == true
end

return M
