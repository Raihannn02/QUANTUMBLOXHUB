-- QUANTUMBLOXHUB — Anime Pixel Legends W Service SDK Runtime State & Remotes

local DATA = require("./data")

local M = {}

local rs = api.service("ReplicatedStorage")
local playersSvc = api.service("Players")
local lp = api.local_player()

M.rs = rs
M.playersSvc = playersSvc
M.lp = lp
M.DATA = DATA

M.d = {
    gems = 0,
    ore = 0,
    level = 1,
    wave = 0,
    tut = 0,
    auto = false,
    speed = 1,
    owned = {},
    team = {},
    dupes = {},
    scrolls = {},
    equip = {},
    gear = {},
    petBag = {},
    crests = {},
    medals = {},
    evo = {},
    frags = {},
    foods = {},
}

M.cfg = {}
M.remoteRev = 0
M.actionsCount = 0
M.cooldowns = {}
M.nonces = {}
M.redeemedCodes = {}
M.codeReqLevel = {}
M.sessionSummons = 0
M.sessionNewFighters = 0
M.sessionTrades = 0
M.lossStreak = 0
M.restUntil = 0
M.activeBattleOwner = nil
M.activeModeLabel = "Standby"
M.lastGuildBossView = nil

local remoteCache = {}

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

function M.isCooling(key)
    return (M.cooldowns[key] or 0) > api.now()
end

function M.setCooldown(key, sec)
    M.cooldowns[key] = api.now() + (tonumber(sec) or 5)
end

function M.isAplEnabled(key, fallbackVal)
    if config.FollowWebRemote and M.remoteRev > 0 and type(M.cfg) == "table" and M.cfg[key] ~= nil then
        return M.cfg[key] == true
    end
    return fallbackVal == true
end

function M.getAplVal(key, defaultVal)
    if type(M.cfg) == "table" and M.cfg[key] ~= nil then
        return M.cfg[key]
    end
    return defaultVal
end

function M.effectiveGemReserve(extraReserve)
    local c = M.cfg
    return math.max(
        tonumber(c.globalGemReserve) or 0,
        tonumber(c.keepGemsInReserve) or 0,
        tonumber(extraReserve) or 0
    )
end

function M.getRemote(name)
    if remoteCache[name] then
        return remoteCache[name]
    end
    if M.remotes then
        local r = M.remotes:child(name)
        if r then
            remoteCache[name] = r
            return r
        end
    end
    return nil
end

function M.safeFire(name, ...)
    local rem = M.getRemote(name)
    if not rem then
        return false, "RemoteEvent missing: " .. tostring(name)
    end
    local ok, err = pcall(api.fire_server, rem, ...)
    if ok then
        M.bumpActions()
        return true, nil
    end
    return false, tostring(err)
end

function M.safeInvoke(name, ...)
    local rem = M.getRemote(name)
    if not rem then
        return false, "RemoteFunction missing: " .. tostring(name)
    end
    local ok, res = pcall(api.invoke_server, rem, ...)
    if ok then
        M.bumpActions()
        return true, res
    end
    return false, tostring(res)
end

local function mergeData(dst, src)
    if type(dst) ~= "table" or type(src) ~= "table" then
        return src
    end
    for k, v in pairs(src) do
        if type(v) == "table" and type(dst[k]) == "table" then
            mergeData(dst[k], v)
        else
            dst[k] = v
        end
    end
    return dst
end

local function isWhitelistedTrader(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    local raw = tostring(M.getAplVal("tradeWhitelistUsernames", ""))
    if raw == "" then
        return false
    end
    local lowName = string.lower(name)
    for tok in raw:gmatch("[^,%s;]+") do
        if string.lower(tok) == lowName then
            return true
        end
    end
    return false
end

function M.bindRemotes()
    local remotes = rs and rs:wait_for_child("Remotes", 60)
    if not remotes then
        error("[QBX-SDK] ReplicatedStorage.Remotes missing")
    end
    M.remotes = remotes

    local dataRem = remotes:child("Data")
    if dataRem then
        dataRem:on(function(payload)
            if type(payload) == "table" then
                mergeData(M.d, payload)
            end
        end)
    end

    local tradeEv = remotes:child("TradeEv")
    if tradeEv then
        tradeEv:on(function(evType, payload)
            if evType == "request" and type(payload) == "table" and payload.fromId then
                local fromName = tostring(payload.from or "")
                local acceptMode = string.lower(tostring(M.getAplVal("tradeAcceptFrom", "Whitelist")))
                local allowed = (acceptMode == "anyone" or acceptMode == "all") or isWhitelistedTrader(fromName)
                if M.isAplEnabled("tradeAutoAccept", false) and allowed then
                    api.spawn(function()
                        api.wait(0.35)
                        M.safeInvoke("Trade", "yes", payload.fromId)
                    end)
                elseif M.isAplEnabled("tradeAutoDeclineOutsideWhitelist", false) and not allowed then
                    api.spawn(function()
                        api.wait(0.35)
                        M.safeInvoke("Trade", "no", payload.fromId)
                    end)
                end
            elseif (evType == "open" or evType == "update") and type(payload) == "table" then
                local maxTrades = math.max(0, math.floor(tonumber(M.getAplVal("tradeTradesBeforeReset", 0)) or 0))
                local underCap = (maxTrades == 0) or (M.sessionTrades < maxTrades)
                if M.isAplEnabled("tradeAutoReady", false) and underCap and payload.youReady == false then
                    api.spawn(function()
                        api.wait(0.45)
                        M.safeInvoke("Trade", "ready", true)
                    end)
                end
            elseif evType == "done" then
                M.sessionTrades = M.sessionTrades + 1
            end
        end)
    end

    -- Trigger initial data sync from server (Clients send Resync on start)
    api.spawn(function()
        api.wait(1.0)
        local resyncRem = remotes:child("Resync")
        if resyncRem then
            pcall(api.fire_server, resyncRem)
        end
    end)

    return remotes
end

function M.countTable(t)
    if type(t) ~= "table" then
        return 0
    end
    local n = 0
    for _ in pairs(t) do
        n = n + 1
    end
    return n
end

function M.formatNumber(n)
    local v = tonumber(n) or 0
    if v >= 1e9 then
        return string.format("%.2fB", v / 1e9)
    elseif v >= 1e6 then
        return string.format("%.2fM", v / 1e6)
    elseif v >= 1e3 then
        return string.format("%.1fK", v / 1e3)
    end
    return tostring(math.floor(v))
end

return M
