-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: Anime Pixel Legends
-- Full-parity modular SDK runner (~1.0-1.2 tabs, 0 game LocalScripts, Track Stats enabled).

local S = require("./state")
local F = require("./features")
local DATA = S.DATA

local DASHBOARD_URL = "https://quantumbloxhub-dashboard.vercel.app"
local VERIFY_URL = DASHBOARD_URL .. "/api/licenses/verify"
local TELEMETRY_URL = DASHBOARD_URL .. "/api/telemetry/push"
local GAME_ID = "anime-pixel-legends"

local function httpJson(url, payload, extraHeaders, maxAttempts)
    local headers = {
        ["Content-Type"] = "application/json",
        ["Accept"] = "application/json",
    }
    if type(extraHeaders) == "table" then
        for k, v in pairs(extraHeaders) do
            headers[k] = v
        end
    end
    local body = api.json_encode(payload)
    local attempts = math.max(1, tonumber(maxAttempts) or 3)
    for attempt = 1, attempts do
        local ok, reply = pcall(api.http, {
            url = url,
            method = "POST",
            headers = headers,
            body = body,
        })
        if ok and type(reply) == "table" then
            local status = tonumber(reply.status) or 0
            if status >= 200 and status < 300 then
                local okDec, data = pcall(api.json_decode, tostring(reply.body or "{}"))
                return true, status, (okDec and type(data) == "table") and data or {}
            end
            if status == 429 or status >= 500 then
                if attempt < attempts then
                    local waitSec = tonumber(reply.headers and reply.headers["retry-after"]) or (attempt * 2)
                    api.wait(math.min(10, math.max(1, waitSec)))
                else
                    return false, status, {}
                end
            else
                local okDec, data = pcall(api.json_decode, tostring(reply.body or "{}"))
                return false, status, (okDec and type(data) == "table") and data or {}
            end
        else
            if attempt < attempts then
                api.wait(attempt * 1.5)
            end
        end
    end
    return false, 0, {}
end

local licenseKey = S.trim(config.LicenseKey):upper()
if licenseKey == "" or licenseKey == "QBH-YOUR-LICENSE-KEY" then
    S.setStatus("Missing LicenseKey")
    S.setStat("License", "Missing")
    S.setStat("HealthStatus", "Missing License")
    warn("[QBX-SDK] Set LicenseKey (QBH-XXXX-XXXX-XXXX) in W Service Script Settings.")
    return
end

S.setStatus("Verifying license...")
local username = S.lp and S.lp:name() or "Player"
local vOk, vStatus, vData = httpJson(VERIFY_URL, {
    key = licenseKey,
    username = username,
}, {
    ["x-license-key"] = licenseKey,
})

if not vOk or vData.valid ~= true then
    local reason = tostring((vData and (vData.message or vData.reason)) or ("HTTP " .. tostring(vStatus)))
    S.setStatus("License failed: " .. reason)
    S.setStat("License", "Invalid")
    S.setStat("HealthStatus", "License Invalid")
    warn("[QBX-SDK] License verification failed: " .. reason)
    return
end

S.setStat("License", "Active")
S.setStat("HealthStatus", "Healthy")
S.setStatus("Binding remotes...")
S.bindRemotes()

local startedAt = api.now()
local lastInvSig = ""

local function hasAnyActiveApl()
    if S.remoteRev <= 0 or not config.FollowWebRemote then
        return config.FinishTutorial or config.AutoClaimCodes or config.AutoStory or config.AutoBattle or config.AutoFreeSummon or config.AutoEquipSmartTeam or config.AutoClaimRewards or config.AutoGuildCheckIn
    end
    for _, v in pairs(S.cfg) do
        if v == true then
            return true
        end
    end
    return false
end

local function updateInventoryAndCounts(d)
    local fighters = 0
    local highRarity = 0
    local wsrbInv = {}
    local sigParts = {}

    if type(d.owned) == "table" then
        for fid, grade in pairs(d.owned) do
            fighters = fighters + 1
            local dupes = type(d.dupes) == "table" and (tonumber(d.dupes[fid]) or 0) or 0
            local evo = type(d.evo) == "table" and d.evo[fid] == true
            if evo or (tonumber(grade) or 1) >= 3 or dupes >= 3 then
                highRarity = highRarity + 1
            end
            if #wsrbInv < 60 then
                table.insert(wsrbInv, {
                    id = tostring(fid),
                    name = tostring(fid),
                    rarity = evo and "Awakened" or ("Grade " .. tostring(tonumber(grade) or 1)),
                    kind = "Fighter",
                    rank = tonumber(grade) or 1,
                    count = 1 + math.max(0, dupes),
                    value = tonumber(grade) or 1,
                })
                table.insert(sigParts, tostring(fid) .. ":" .. tostring(grade) .. ":" .. tostring(dupes))
            end
        end
    end
    if type(d.gear) == "table" then
        for gid, g in pairs(d.gear) do
            if type(g) == "table" and #wsrbInv < 80 then
                local rNum = tonumber(g.r) or 1
                local rName = DATA.RARITY_NAMES[rNum] or "Common"
                table.insert(wsrbInv, {
                    id = tostring(gid),
                    name = tostring(g.t or "Gear"),
                    rarity = rName,
                    kind = "Gear",
                    rank = rNum,
                    count = 1,
                    value = tonumber(g.l) or 0,
                })
                table.insert(sigParts, "g:" .. tostring(gid) .. ":" .. tostring(g.l or 0))
            end
        end
    end

    table.sort(sigParts)
    local sig = table.concat(sigParts, ";")
    if sig ~= lastInvSig and #wsrbInv > 0 then
        lastInvSig = sig
        pcall(api.set_inventory, wsrbInv)
    end
    return fighters, highRarity
end

local function pushTelemetry()
    local okUid, rawUid = pcall(api.get, S.lp, "UserId")
    local okDisp, rawDisp = pcall(api.get, S.lp, "DisplayName")
    local okPow, rawPow = pcall(api.get_attribute, S.lp, "Power")
    local playerList = {}
    if S.playersSvc then
        for _, p in S.playersSvc:children() do
            if p ~= S.lp and #playerList < 25 then
                local _, pUid = pcall(api.get, p, "UserId")
                local _, pDisp = pcall(api.get, p, "DisplayName")
                table.insert(playerList, {
                    username = p:name(),
                    displayName = type(pDisp) == "string" and pDisp or p:name(),
                    userId = tonumber(pUid) or 0,
                })
            end
        end
    end

    local d = S.d
    local gems = tonumber(d.gems) or 0
    local wave = tonumber(d.wave) or 0
    local ore = tonumber(d.ore) or 0
    local power = (okPow and tonumber(rawPow)) or 0
    local fighters, highRarity = updateInventoryAndCounts(d)
    local crestTokens = tonumber(d.crestTokens) or 0
    local worldLabel = "World " .. tostring(tonumber(d.world) or 1)
    local modeLabel = tostring(S.activeModeLabel or "Story")

    S.setStat("Mode", modeLabel)
    S.setStat("World", worldLabel)
    S.setStat("Wave", wave)
    S.setStat("Power", power)
    S.setStat("Gems", gems)
    S.setStat("Ore", ore)
    S.setStat("Fighters", fighters)
    S.setStat("HighRarity", highRarity)
    S.setStat("Summons", S.sessionSummons)
    S.setStat("CrestTokens", crestTokens)
    S.setStat("Trades", S.sessionTrades)
    S.setStat("HealthStatus", "Healthy")
    S.flushActions()

    local active = hasAnyActiveApl()
    S.setStatus(active and modeLabel or "Standby")
    S.setInfo(string.format("Power %s | Gems %s | Wave %d", S.formatNumber(power), S.formatNumber(gems), wave))

    local ok, httpStatus, parsed = httpJson(TELEMETRY_URL, {
        gameId = GAME_ID,
        placeId = api.place_id(),
        username = username,
        displayName = (okDisp and type(rawDisp) == "string") and rawDisp or username,
        robloxUserId = (okUid and tonumber(rawUid)) or 0,
        jobId = api.job_id(),
        currency = gems,
        currencyFormatted = S.formatNumber(gems),
        specialCurrencies = {
            gems = gems,
            power = power,
            wave = wave,
            fighters = fighters,
            crestTokens = crestTokens,
            ore = ore,
        },
        unitsOwned = fighters,
        fps = 60,
        ping = math.floor((api.ping() or 0) * 1000),
        progress = string.format("Wave %d | Power %s | Gems %s", wave, S.formatNumber(power), S.formatNumber(gems)),
        activity = active and "WSRB SDK Active" or "WSRB SDK Standby",
        uptimeSeconds = math.floor(api.now() - startedAt),
        appliedRemoteRevision = S.remoteRev,
        serverPlayers = playerList,
    }, {
        ["x-api-key"] = licenseKey,
    }, 1)

    if ok and type(parsed) == "table" then
        if type(parsed.remoteConfig) == "table" then
            local rev = tonumber(parsed.remoteConfig.revision) or 0
            if rev ~= S.remoteRev then
                S.remoteRev = rev
                local ctrls = type(parsed.remoteConfig.controls) == "table" and parsed.remoteConfig.controls or {}
                S.cfg = type(ctrls.apl) == "table" and ctrls.apl or {}
                S.setStat("RemoteRev", rev)
                F.handleOneShotNonces()
                S.setStatus(hasAnyActiveApl() and modeLabel or ("Standby (Rev " .. rev .. ")"))
            end
        end
        return true, httpStatus
    end
    return false, httpStatus
end

local telemetryErrStreak = 0
local nextTelemetryPushAt = 0
api.wait(0.2 + (math.random(0, 200) / 100))
pcall(pushTelemetry)
api.spawn(function()
    while true do
        local baseInterval = hasAnyActiveApl() and 25 or 45
        local jitter = math.random(0, 200) / 100
        api.wait(baseInterval + jitter)
        local nowTs = api.now()
        if nowTs >= nextTelemetryPushAt then
            local okCall, okPush, status = pcall(pushTelemetry)
            if okCall and okPush then
                telemetryErrStreak = 0
                nextTelemetryPushAt = 0
            else
                telemetryErrStreak = math.min(telemetryErrStreak + 1, 5)
                local backoff = math.min(90, 15 * (2 ^ (telemetryErrStreak - 1)))
                nextTelemetryPushAt = api.now() + backoff
                if tonumber(status) == 429 or (tonumber(status) or 0) >= 500 then
                    S.setStatus("Sync backoff (" .. tostring(backoff) .. "s)")
                end
            end
        end
    end
end)

while true do
    pcall(F.step)
    api.wait(2.0)
end
