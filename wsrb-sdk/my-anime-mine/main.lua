-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: My Anime Mine
-- Pure W Service SDK runner (1 script, 0 game LocalScripts, W Service Track Stats only).

local S = require("./state")
local F = require("./features")
local DATA = S.DATA

-- 1. Bind Game Remotes Immediately Before Any Yield (Captures Initial PlayerDataReloaded)
local remotes = S.bindRemotes()

local DASHBOARD_URL = "https://quantumbloxhub-dashboard.vercel.app"
local VERIFY_URL = DASHBOARD_URL .. "/api/licenses/verify"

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

-- 2. One-Time Startup License Verification (with HMAC Proof fallback on server/quota spike)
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
local savedProof = tostring(api.recall("qbx_proof_" .. licenseKey) or "")
local verifyHeaders = {
    ["x-license-key"] = licenseKey,
    ["x-qbh-client"] = "wsrb-sdk",
}
if savedProof ~= "" then
    verifyHeaders["x-qbh-proof"] = savedProof
end

local vOk, vStatus, vData = httpJson(VERIFY_URL, {
    key = licenseKey,
    username = username,
    proof = savedProof ~= "" and savedProof or nil,
    clientType = "wsrb-sdk",
    gameId = "my-anime-mine",
}, verifyHeaders)

if not vOk or vData.valid ~= true then
    local reasonCode = tostring((type(vData) == "table" and vData.reason) or "")
    local isTransient = (tonumber(vStatus) == 0 or tonumber(vStatus) == 429 or (tonumber(vStatus) or 0) >= 500 or reasonCode == "SERVICE_DEGRADED")
    if isTransient and savedProof ~= "" then
        warn("[QBX-SDK] License server busy/degraded (" .. tostring(reasonCode ~= "" and reasonCode or vStatus) .. ") — continuing with cached proof.")
    else
        if reasonCode == "INVALID_KEY" or reasonCode == "REVOKED" or reasonCode == "UNREDEEMED" then
            api.remember("qbx_proof_" .. licenseKey, "")
        end
        local reason = tostring((vData and (vData.message or vData.reason)) or ("HTTP " .. tostring(vStatus)))
        S.setStatus("License failed: " .. reason)
        S.setStat("License", "Invalid")
        S.setStat("HealthStatus", "License Invalid")
        warn("[QBX-SDK] License verification failed: " .. reason)
        return
    end
elseif type(vData.offlineProof) == "string" and vData.offlineProof ~= "" then
    savedProof = vData.offlineProof
    api.remember("qbx_proof_" .. licenseKey, savedProof)
end

S.setStat("License", "Active")
S.setStat("HealthStatus", "Healthy")
S.setStatus("Syncing game data...")

-- Lightweight SDK Presence Ping (1x every 20m — keeps Global SDK Users active count accurate without telemetry bloat)
api.spawn(function()
    local okUid, rawUid = pcall(function()
        return S.lp and S.lp:get("UserId")
    end)
    local seed = (okUid and tonumber(rawUid)) or (string.byte(tostring(username or "A"), 1) or 0)
    local jitter = math.abs(math.floor(seed)) % 60
    while true do
        api.wait(1200 + jitter)
        jitter = 0
        pcall(httpJson, VERIFY_URL, {
            key = licenseKey,
            username = username,
            proof = savedProof ~= "" and savedProof or nil,
            clientType = "wsrb-sdk",
            gameId = "my-anime-mine",
        }, verifyHeaders, 1)
    end
end)

-- 3. Wait for Server Readiness (Workspace.CanLoad + RequestData.JoinHandlerReady) Before Handshake
api.spawn(function()
    local sess = tostring(api.session())
    local canLoad = S.workspace and (S.workspace:child("CanLoad") or S.workspace:wait_for_child("CanLoad", 15))
    local reqData = remotes:child("RequestData") or remotes:wait_for_child("RequestData", 15)
    local deadline = api.now() + 20.0
    while api.now() < deadline do
        if not canLoad and S.workspace then
            canLoad = S.workspace:child("CanLoad")
        end
        if not reqData then
            reqData = remotes:child("RequestData")
        end
        local loadOk = (canLoad ~= nil) and (canLoad:get("Value") == true)
        local joinReady = (reqData ~= nil) and (reqData:get_attribute("JoinHandlerReady") == true)
        if loadOk and joinReady then
            break
        end
        api.wait(0.25)
    end

    if reqData then
        pcall(api.fire_server, reqData)
    end

    local syncDeadline = api.now() + 10.0
    local retriedReq = false
    while api.now() < syncDeadline do
        if S.serverLoaded or S.dataReady then
            break
        end
        if not retriedReq and (syncDeadline - api.now()) < 5.0 and reqData then
            retriedReq = true
            pcall(api.fire_server, reqData)
        end
        api.wait(0.25)
    end

    if api.recall("qbx_mam_loaded") ~= sess then
        local confirmLoad = remotes:child("ConfirmLoad")
        if confirmLoad then pcall(api.fire_server, confirmLoad) end
        api.remember("qbx_mam_loaded", sess)
    end

    S.handshakeDone = true
    if config.AutoEventClaim == true then
        api.wait(1.0)
        S.sendGameEvent("MineEventsOpen")
    end
end)

-- 4. Lightweight W Service Track Stats Reporter (Cash, Zone, Gems, Dice, Scrolls only — zero inventory flood)
local function hasAnyActiveSetting()
    return config.AutoTapRocks == true
        or config.AutoTakeChest == true
        or config.AutoSellOres == true
        or config.AutoSellJunk == true
        or config.AutoSellUnits == true
        or config.AutoEquipBestMiners == true
        or config.AutoBuyPickaxes == true
        or config.AutoEquipBestPickaxes == true
        or config.UpgradeDamage == true
        or config.UpgradeWalkSpeed == true
        or config.UpgradeMiningSpeed == true
        or config.AutoRollMutation == true
        or config.AutoRollEnchant == true
        or config.AutoResearch == true
        or config.AutoUnlockBestZone == true
        or config.AutoClaimRewards == true
        or config.AutoClaimIndexRewards == true
        or config.AutoEventClaim == true
        or config.SmartTrial == true
        or config.AutoTradeIndex == true
        or config.AutoTradeItems == true
        or config.AutoAcceptTrade == true
end

local function updateWsrbTrackStats()
    local mg = S.getMineGame()
    local cash = S.getMoney()
    local cashDisp = "$" .. S.formatNumber(cash)
    local cashSpd = (cash > 0) and (cash / 1e54) or 0
    local gems = tonumber(mg.Gems) or 0
    local zoneNum = S.getZoneNum(mg)
    local zoneStr = "Zone " .. tostring(zoneNum)
    local scrolls = tonumber(mg.SummonScrolls) or 0
    local dice = tonumber(mg.EnchantDice) or 0

    S.setStat("Zone", zoneStr)
    S.setStat("ZoneNum", zoneNum)
    S.setStat("CashSpd", cashSpd)
    S.setStat("CashDisplay", cashDisp)
    S.setStat("Gems", gems)
    S.setStat("Scrolls", scrolls)
    S.setStat("Dice", dice)
    S.setStat("OresSold", S.oresSoldCount)
    S.setStat("EventsClaimed", S.eventsClaimedCount)
    S.setStat("HealthStatus", "Healthy")
    S.flushActions()

    local active = hasAnyActiveSetting()
    S.setStatus(active and ("Mining Z" .. tostring(zoneNum)) or ("Standby Z" .. tostring(zoneNum)))
    S.setInfo(string.format("%s | Gems %s | Dice %d | Scrolls %d", cashDisp, S.formatNumber(gems), dice, scrolls))
end

api.wait(0.8)
pcall(updateWsrbTrackStats)
api.spawn(function()
    while true do
        api.wait(10.0)
        pcall(updateWsrbTrackStats)
    end
end)

-- 5. Wait cleanly for initial PlayerData / Handshake before starting automation loops
local waitReadyStart = api.now()
while not (S.dataReady or S.handshakeDone) and (api.now() - waitReadyStart) < 25.0 do
    api.wait(0.25)
end
pcall(updateWsrbTrackStats)

-- 6. Execution Loops (Fast Tap Loop + Slow Automation Coordinator)
api.spawn(function()
    while true do
        pcall(F.stepSlow)
        api.wait(2.0)
    end
end)

while true do
    pcall(F.stepFast)
    local tapDelay = math.max(0.6, math.min(5, tonumber(config.TapInterval) or 0.6))
    api.wait(tapDelay)
end
