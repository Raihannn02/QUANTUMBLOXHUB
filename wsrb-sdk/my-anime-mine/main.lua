-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: My Anime Mine
-- Full-parity modular SDK runner (~1.2 tabs, 0 game LocalScripts).

local S = require("./state")
local F = require("./features")

local DASHBOARD_URL = "https://quantumbloxhub-dashboard.vercel.app"
local VERIFY_URL = DASHBOARD_URL .. "/api/licenses/verify"
local TELEMETRY_URL = DASHBOARD_URL .. "/api/telemetry/push"
local GAME_ID = "my-anime-mine"

local function httpJson(url, payload, extraHeaders)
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
    for attempt = 1, 3 do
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
                local waitSec = tonumber(reply.headers and reply.headers["retry-after"]) or (attempt * 2)
                api.wait(math.min(10, math.max(1, waitSec)))
            else
                local okDec, data = pcall(api.json_decode, tostring(reply.body or "{}"))
                return false, status, (okDec and type(data) == "table") and data or {}
            end
        else
            api.wait(attempt * 1.5)
        end
    end
    return false, 0, {}
end

-- 1. Mandatory License Verification
local licenseKey = S.trim(config.LicenseKey):upper()
if licenseKey == "" or licenseKey == "QBH-YOUR-LICENSE-KEY" then
    api.set_status("Missing LicenseKey in SDK settings")
    api.set_stat("License", "Missing")
    warn("[QBX-SDK] Set LicenseKey (QBH-XXXX-XXXX-XXXX) in W Service Script Settings.")
    return
end

api.set_status("Verifying QUANTUMBLOXHUB license...")
local username = S.lp and S.lp:name() or "Player"
local vOk, vStatus, vData = httpJson(VERIFY_URL, {
    key = licenseKey,
    username = username,
}, {
    ["x-license-key"] = licenseKey,
})

if not vOk or vData.valid ~= true then
    local reason = tostring((vData and (vData.message or vData.reason)) or ("HTTP " .. tostring(vStatus)))
    api.set_status("License failed: " .. reason)
    api.set_stat("License", "Invalid")
    warn("[QBX-SDK] License verification failed: " .. reason)
    return
end

api.set_stat("License", "Active")
api.set_status("License verified; binding remotes...")

-- 2. Bind Game Remotes & Send Initial Client Handshake Once Per Session
local remotes = S.bindRemotes()
api.spawn(function()
    local sess = tostring(api.session())
    if api.recall("qbx_mam_loaded") == sess then
        return
    end
    api.wait(1.5)
    local confirmLoad = remotes:child("ConfirmLoad")
    local clientLoaded = remotes:child("PlayerClientLoaded")
    local reqData = remotes:child("RequestData")
    if confirmLoad then pcall(api.fire_server, confirmLoad) end
    if clientLoaded then pcall(api.fire_server, clientLoaded) end
    if reqData then pcall(api.fire_server, reqData) end
    api.remember("qbx_mam_loaded", sess)
end)

-- 3. Web Telemetry & Piggybacked Remote Config Sync
local startedAt = api.now()

local function hasAnyActiveControl()
    if S.remoteRev <= 0 then
        return config.AutoTapRocks or config.AutoTakeChest or config.AutoSellOres or config.AutoEquipBestMiners or config.AutoClaimRewards
    end
    for _, v in pairs(S.controls) do
        if v == true then
            return true
        end
    end
    return false
end

local function buildInventorySummary(mg)
    local out = {}
    local function addGroup(map, kind)
        if type(map) ~= "table" then return end
        for k, cnt in pairs(map) do
            local qty = math.floor(tonumber(cnt) or 0)
            if qty > 0 and #out < 60 then
                local name = S.parseCharStack(tostring(k))
                table.insert(out, {
                    key = tostring(k),
                    name = (name ~= "" and name) or tostring(k),
                    kind = kind,
                    count = qty,
                })
            end
        end
    end
    addGroup(mg.Characters, "Character")
    addGroup(mg.Pickaxes, "Pickaxe")
    addGroup(mg.Items, "Item")
    return out
end

local function pushTelemetry()
    local okUid, rawUid = pcall(api.get, S.lp, "UserId")
    local okDisp, rawDisp = pcall(api.get, S.lp, "DisplayName")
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

    local mg = S.getMineGame()
    local cash = S.getMoney()
    local gems = tonumber(mg.Gems) or 0
    local zoneStr = tostring(mg.CurrentZone or "Z1")
    api.set_stat("Zone", zoneStr)

    local unitsOwned = 0
    if type(mg.Characters) == "table" then
        for _, c in pairs(mg.Characters) do
            unitsOwned = unitsOwned + (math.floor(tonumber(c) or 0))
        end
    end
    local foundCount = 0
    if type(mg.Found) == "table" then
        for _, v in pairs(mg.Found) do
            if v then foundCount = foundCount + 1 end
        end
    end

    local ok, _, parsed = httpJson(TELEMETRY_URL, {
        gameId = GAME_ID,
        placeId = api.place_id(),
        username = username,
        displayName = (okDisp and type(rawDisp) == "string") and rawDisp or username,
        robloxUserId = (okUid and tonumber(rawUid)) or 0,
        jobId = api.job_id(),
        currency = cash,
        currencyFormatted = "$" .. S.formatNumber(cash),
        specialCurrencies = { gems = gems },
        unitsOwned = unitsOwned,
        indexStats = { found = foundCount, total = 0 },
        inventory = buildInventorySummary(mg),
        fps = 60,
        ping = math.floor((api.ping() or 0) * 1000),
        progress = zoneStr .. " | Cash $" .. S.formatNumber(cash),
        activity = hasAnyActiveControl() and "WSRB SDK Active" or "WSRB SDK Standby",
        uptimeSeconds = math.floor(api.now() - startedAt),
        appliedRemoteRevision = S.remoteRev,
        serverPlayers = playerList,
    }, {
        ["x-api-key"] = licenseKey,
    })

    if ok and type(parsed) == "table" and type(parsed.remoteConfig) == "table" then
        local rev = tonumber(parsed.remoteConfig.revision) or 0
        if rev ~= S.remoteRev then
            S.remoteRev = rev
            S.controls = type(parsed.remoteConfig.controls) == "table" and parsed.remoteConfig.controls or {}
            api.set_stat("RemoteRev", rev)
            F.handleOneShotNonces()
            api.set_status(hasAnyActiveControl() and ("Web Control Active (Rev " .. rev .. ")") or ("Standby (Rev " .. rev .. ")"))
        end
    end
end

pushTelemetry()
api.spawn(function()
    while true do
        local interval = hasAnyActiveControl() and 15 or 25
        api.wait(interval)
        pcall(pushTelemetry)
    end
end)

-- 4. Execution Loops (Fast Tap Loop + Slow Automation Coordinator)
api.set_status("Running (WSRB SDK Full Mode)")

api.spawn(function()
    while true do
        pcall(F.stepSlow)
        api.wait(1.5)
    end
end)

while true do
    pcall(F.stepFast)
    local tapDelay = math.max(0.5, math.min(5, tonumber(S.getControlVal("tapIntervalSec", 0.5)) or 0.5))
    api.wait(tapDelay)
end
