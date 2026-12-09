-- QUANTUMBLOXHUB — My Anime Mine W Service SDK Runtime State & Helpers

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

M.d2 = {
    Money = 0,
    MineGame = {
        MinerSlots = 5,
        CurrentZone = "Z1",
        UnlockedZones = { Z1 = true },
        Holders = {},
        Pickaxes = {},
        Characters = {},
        Items = {},
        Chest = {},
        Found = {},
        Skills = {},
        RecentTrades = {},
    },
}

M.controls = {}
M.remoteRev = 0
M.actionsCount = 0
M.sellTravelActive = false
M.currentTradeSession = nil
M.pendingTradeRequest = nil
M.eventStateCache = {}
M.cooldowns = {}
M.nonces = {}
M.sessionClaimedEvents = {}
M.sessionRedeemedCodes = {}

local evNextSlotAt = 0
local CRITICAL_EVENTS = {
    MineSellItems = true,
    MineTeleport = true,
    MineRespondGift = true,
    RespondGift = true,
}

function M.trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.bumpActions()
    M.actionsCount = M.actionsCount + 1
    api.set_stat("Actions", M.actionsCount)
end

function M.formatNumber(n)
    local v = tonumber(n) or 0
    if v >= 1e15 then
        return string.format("%.2e", v)
    elseif v >= 1e12 then
        return string.format("%.2fT", v / 1e12)
    elseif v >= 1e9 then
        return string.format("%.2fB", v / 1e9)
    elseif v >= 1e6 then
        return string.format("%.2fM", v / 1e6)
    elseif v >= 1e3 then
        return string.format("%.1fK", v / 1e3)
    end
    return tostring(math.floor(v))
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

function M.getMoney()
    local d = M.d2
    local m = d and tonumber(d.Money)
    if m then
        return m
    end
    local mg = M.getMineGame()
    return tonumber(mg.Money or mg.Cash) or 0
end

function M.computeSpendableMoney(money)
    local m = tonumber(money) or M.getMoney()
    if m <= 0 or m ~= m then
        return 0
    end
    local pct = math.clamp(math.floor(tonumber(M.controls.keepMoneyReservePct) or 0), 0, 90)
    if pct <= 0 then
        return m
    end
    return math.max(0, m * (1 - pct / 100))
end

function M.isControlEnabled(remoteKey, fallbackSettingVal)
    if config.FollowWebRemote and M.remoteRev > 0 and type(M.controls) == "table" and M.controls[remoteKey] ~= nil then
        return M.controls[remoteKey] == true
    end
    return fallbackSettingVal == true
end

function M.getControlVal(remoteKey, defaultVal)
    if type(M.controls) == "table" and M.controls[remoteKey] ~= nil then
        return M.controls[remoteKey]
    end
    return defaultVal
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

    local function onSyncPayload(...)
        local a1, a2, a3, a4 = ...
        if type(a1) == "table" and (a1.MineGame ~= nil or a1.Money ~= nil or a1.Mailbox ~= nil or a1.Codes ~= nil) then
            deepMerge(M.d2, a1)
            return
        end
        if type(a1) == "table" and type(a2) == "table" then
            setNestedPath(M.d2, a1, a2)
            return
        end
        if (type(a1) == "string" or type(a1) == "table") and a3 ~= nil then
            -- ClientStateSync(kind, path, wireVal) pattern
            if type(a2) == "table" or type(a2) == "string" then
                setNestedPath(M.d2, a2, a3)
            elseif type(a1) == "string" and a2 ~= nil then
                M.d2[a1] = a2
            end
            return
        end
        if type(a4) == "table" then
            deepMerge(M.d2, a4)
        elseif type(a2) == "table" and a1 == "Full" then
            deepMerge(M.d2, a2)
        end
    end

    local sync1 = remotes:child("ClientStateSync")
    local sync2 = remotes:child("ClientStateSyncV2")
    if sync1 then
        sync1:on(function(...)
            pcall(onSyncPayload, ...)
        end)
    end
    if sync2 then
        sync2:on(function(...)
            pcall(onSyncPayload, ...)
        end)
    end

    M.gsEvent:on(function(evName, ...)
        if evName == "MineEventsState" then
            local payload = ...
            if type(payload) == "table" and type(payload.Events) == "table" then
                for _, ev in ipairs(payload.Events) do
                    if type(ev) == "table" and type(ev.Id) == "string" then
                        M.eventStateCache[ev.Id] = ev
                    end
                end
            end
        elseif evName == "MineTradeSync" then
            local sess = ...
            if type(sess) == "table" and sess.SessionId then
                M.currentTradeSession = sess
            elseif sess == nil or sess == false then
                M.currentTradeSession = nil
            end
        elseif evName == "MineTradeShowRequest" then
            local req = ...
            if type(req) == "table" and req.RequestId then
                M.pendingTradeRequest = req
            end
        elseif evName == "MineShowGiftRequest" and M.isControlEnabled("autoDeclineGiftRequests", false) then
            pcall(M.sendGameEvent, "MineRespondGift", false)
        elseif evName == "ShowGiftRequest" and M.isControlEnabled("autoDeclineGiftRequests", false) then
            pcall(M.sendGameEvent, "RespondGift", false)
        end
    end)

    return remotes
end

function M.sendGameEvent(eventName, ...)
    if not M.gsEvent then
        return false, "GamestateEvent unavailable"
    end
    local evStr = tostring(eventName or "")
    local isCrit = CRITICAL_EVENTS[evStr] or evStr:sub(1, 9) == "MineTrade"
    if not isCrit then
        if M.sellTravelActive then
            local deadline = api.now() + 2.5
            while M.sellTravelActive and api.now() < deadline do
                api.wait(0.15)
            end
        end
        local now = api.now()
        local slotAt = math.max(now, evNextSlotAt)
        evNextSlotAt = slotAt + 0.15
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

function M.getMyPlotNodes()
    local mw = workspace and workspace:child("MineWorld")
    local plots = mw and mw:child("Plots")
    if not plots then
        return {}
    end
    local okUid, myUid = pcall(api.get, lp, "UserId")
    if not okUid or not myUid then
        return {}
    end
    for _, plot in plots:children() do
        local okOwner, ownerId = pcall(api.get_attribute, plot, "OwnerUserId")
        if okOwner and ownerId == myUid then
            local nf = plot:child("Nodes")
            if nf then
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

M.DATA = DATA

return M
