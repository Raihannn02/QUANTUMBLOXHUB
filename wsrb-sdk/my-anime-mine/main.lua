-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: My Anime Mine
-- Ultra-lightweight 1-script SDK runner (~1.2 tabs, 0 game LocalScripts).

local DASHBOARD_URL = "https://quantumbloxhub-dashboard.vercel.app"
local VERIFY_URL = DASHBOARD_URL .. "/api/licenses/verify"
local TELEMETRY_URL = DASHBOARD_URL .. "/api/telemetry/push"
local GAME_ID = "my-anime-mine"

local rs = api.service("ReplicatedStorage")
local workspace = api.service("Workspace")
local playersSvc = api.service("Players")
local lp = api.local_player()

local function trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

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
local licenseKey = trim(config.LicenseKey):upper()
if licenseKey == "" or licenseKey == "QBH-YOUR-LICENSE-KEY" then
    api.set_status("Missing LicenseKey in SDK settings")
    api.set_stat("License", "Missing")
    warn("[QBX-SDK] Set LicenseKey (QBH-XXXX-XXXX-XXXX) in W Service Script Settings.")
    return
end

api.set_status("Verifying QUANTUMBLOXHUB license...")
local username = lp and lp:name() or "Player"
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
api.set_status("License verified; syncing remotes...")

-- 2. Locate Core Game Remotes
local remotes = rs and rs:wait_for_child("Remotes", 60)
local gsEvent = remotes and remotes:wait_for_child("GamestateEvent", 60)
if not gsEvent then
    api.set_status("Remotes.GamestateEvent not found")
    error("[QBX-SDK] Remotes.GamestateEvent missing in ReplicatedStorage")
end

-- Send initial client load handshake once per session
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

-- 3. Web Telemetry & Remote Config State
local startedAt = api.now()
local remoteRev = 0
local remoteControls = {}
local actionsCount = 0

local function bumpActions()
    actionsCount = actionsCount + 1
    api.set_stat("Actions", actionsCount)
end

local function isEnabled(remoteKey, fallbackVal)
    if config.FollowWebRemote and remoteRev > 0 and type(remoteControls) == "table" and remoteControls[remoteKey] ~= nil then
        return remoteControls[remoteKey] == true
    end
    return fallbackVal == true
end

local function pushTelemetry()
    local okUid, rawUid = pcall(function() return lp:get("UserId") end)
    local okDisp, rawDisp = pcall(function() return lp:get("DisplayName") end)
    local playerList = {}
    if playersSvc then
        for _, p in playersSvc:children() do
            if p ~= lp and #playerList < 25 then
                local _, pUid = pcall(function() return p:get("UserId") end)
                local _, pDisp = pcall(function() return p:get("DisplayName") end)
                table.insert(playerList, {
                    username = p:name(),
                    displayName = type(pDisp) == "string" and pDisp or p:name(),
                    userId = tonumber(pUid) or 0,
                })
            end
        end
    end

    local payload = {
        gameId = GAME_ID,
        placeId = api.place_id(),
        username = username,
        displayName = (okDisp and type(rawDisp) == "string") and rawDisp or username,
        robloxUserId = (okUid and tonumber(rawUid)) or 0,
        jobId = api.job_id(),
        currency = 0,
        fps = 60,
        ping = 0,
        progress = "WSRB SDK Active",
        activity = "SDK Running",
        uptimeSeconds = math.floor(api.now() - startedAt),
        appliedRemoteRevision = remoteRev,
        serverPlayers = playerList,
    }

    local ok, _, parsed = httpJson(TELEMETRY_URL, payload, {
        ["x-api-key"] = licenseKey,
    })
    if ok and type(parsed) == "table" and type(parsed.remoteConfig) == "table" then
        local rev = tonumber(parsed.remoteConfig.revision) or 0
        if rev > 0 and rev ~= remoteRev then
            remoteRev = rev
            remoteControls = type(parsed.remoteConfig.controls) == "table" and parsed.remoteConfig.controls or {}
            api.set_stat("RemoteRev", rev)
        end
    end
end

-- Initial push + periodic 20s telemetry sync
pushTelemetry()
api.every(20, function()
    pushTelemetry()
end)

-- 4. Core Lightweight SDK Loops
local lastChestAt = 0
local lastEquipAt = 0
local lastRewardsAt = 0

api.set_status("Running (WSRB SDK Light Mode)")

while true do
    local now = api.now()

    if isEnabled("autoTapRock", config.AutoTapRocks) and workspace then
        local detector = workspace:child("NodeClick", true)
        if detector then
            local okClick = pcall(api.click, detector)
            if okClick then
                bumpActions()
            end
        end
    end

    if isEnabled("autoTakeChest", config.AutoTakeChest) and (now - lastChestAt) >= 20 then
        lastChestAt = now
        if pcall(api.fire_server, gsEvent, "MineClaimChest") then
            bumpActions()
        end
    end

    if isEnabled("autoEquipBestMiners", config.AutoEquipBestMiners) and (now - lastEquipAt) >= 25 then
        lastEquipAt = now
        if pcall(api.fire_server, gsEvent, "MineEquipBest") then
            bumpActions()
        end
    end

    if isEnabled("autoClaimRewards", config.AutoClaimRewards) and (now - lastRewardsAt) >= 45 then
        lastRewardsAt = now
        pcall(api.fire_server, gsEvent, "ClaimMailboxReward")
        api.wait(0.25)
        pcall(api.fire_server, gsEvent, "MineDailyQuestClaim")
        api.wait(0.25)
        pcall(api.fire_server, gsEvent, "MineIndexClaim")
        bumpActions()
    end

    api.wait(0.8)
end
