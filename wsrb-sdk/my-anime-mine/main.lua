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
    local lastStatus = 0
    local lastErr = nil
    for attempt = 1, attempts do
        local ok, reply = pcall(api.http, {
            url = url,
            method = "POST",
            headers = headers,
            body = body,
        })
        if ok and type(reply) == "table" then
            local status = tonumber(reply.status) or 0
            lastStatus = status
            if status >= 200 and status < 300 then
                local rawBody = type(reply.body) == "string" and reply.body or "{}"
                local okDec, data = pcall(api.json_decode, rawBody ~= "" and rawBody or "{}")
                return true, status, (okDec and type(data) == "table") and data or {}
            end
            if status == 0 or status == 429 or status >= 500 then
                lastErr = tostring(reply.error or (status == 0 and "network/proxy error" or ("HTTP " .. tostring(status))))
                if attempt < attempts then
                    local waitSec = tonumber(reply.headers and reply.headers["retry-after"]) or (attempt * 2)
                    api.wait(math.min(10, math.max(1.5, waitSec)))
                end
            else
                local rawBody = type(reply.body) == "string" and reply.body or "{}"
                local okDec, data = pcall(api.json_decode, rawBody ~= "" and rawBody or "{}")
                return false, status, (okDec and type(data) == "table") and data or {}
            end
        else
            lastStatus = 0
            lastErr = tostring(reply or "api.http failed")
            if attempt < attempts then
                api.wait(attempt * 2)
            end
        end
    end
    return false, lastStatus, { _netErr = lastErr }
end

-- 2. Resilient Startup License Verification (staggered anti-thundering-herd + auto-retry on HTTP 0 / transient errors)
local licenseKey = S.trim(config.LicenseKey):upper()
if licenseKey == "" or licenseKey == "QBH-YOUR-LICENSE-KEY" then
    S.setStatus("Missing LicenseKey")
    S.setStat("License", "Missing")
    S.setStat("HealthStatus", "Missing License")
    warn("[QBX-SDK] Set LicenseKey (QBH-XXXX-XXXX-XXXX) in W Service Script Settings.")
    return
end

local username = S.lp and S.lp:name() or "Player"
local okUidSeed, rawUidSeed = pcall(function()
    return S.lp and S.lp:get("UserId")
end)
local accountSeed = (okUidSeed and tonumber(rawUidSeed)) or 0
if accountSeed == 0 then
    for i = 1, #username do
        accountSeed = accountSeed + (string.byte(username, i) or 0)
    end
end
accountSeed = math.abs(math.floor(accountSeed))

local savedProof = tostring(api.recall("qbx_proof_" .. licenseKey) or "")
local savedProofTs = tonumber(api.recall("qbx_proof_ts_" .. licenseKey)) or 0
local verifyHeaders = {
    ["x-license-key"] = licenseKey,
    ["x-qbh-client"] = "wsrb-sdk",
}
if savedProof ~= "" then
    verifyHeaders["x-qbh-proof"] = savedProof
end

local function isDefinitiveLicenseReject(vStatus, vData)
    local statusNum = tonumber(vStatus) or 0
    local reasonCode = tostring((type(vData) == "table" and vData.reason) or "")
    return (statusNum == 400 or statusNum == 401 or statusNum == 403)
        or reasonCode == "INVALID_KEY"
        or reasonCode == "REVOKED"
        or reasonCode == "UNREDEEMED"
        or reasonCode == "MISSING_KEY"
end

local function applyLicenseRevoked(vStatus, vData)
    local statusNum = tonumber(vStatus) or 0
    local reasonCode = tostring((type(vData) == "table" and vData.reason) or "")
    if reasonCode == "INVALID_KEY" or reasonCode == "REVOKED" or reasonCode == "UNREDEEMED" then
        api.remember("qbx_proof_" .. licenseKey, "")
        api.remember("qbx_proof_ts_" .. licenseKey, "0")
    end
    local reason = tostring((type(vData) == "table" and (vData.message or vData.reason)) or ("HTTP " .. tostring(statusNum)))
    S.licenseRevoked = true
    S.setStatus("License failed: " .. reason)
    S.setStat("License", "Invalid")
    S.setStat("HealthStatus", "License Invalid")
    warn("[QBX-SDK] License verification failed: " .. reason)
end

local proofFresh = (savedProof ~= "") and (savedProofTs > 0) and ((api.time() - savedProofTs) <= 43200)

if not proofFresh then
    -- First-time or expired cache: staggered blocking verify with auto-retry on HTTP 0 / transient errors
    S.setStatus("Verifying license...")
    api.wait(0.5 + ((accountSeed % 11) * 0.5))

    local backoffSec = 4
    local retryCount = 0
    while true do
        local vOk, vStatus, vData = httpJson(VERIFY_URL, {
            key = licenseKey,
            username = username,
            proof = savedProof ~= "" and savedProof or nil,
            clientType = "wsrb-sdk",
            gameId = "my-anime-mine",
        }, verifyHeaders, 3)

        if vOk and type(vData) == "table" and vData.valid == true then
            if type(vData.offlineProof) == "string" and vData.offlineProof ~= "" then
                savedProof = vData.offlineProof
                verifyHeaders["x-qbh-proof"] = savedProof
                api.remember("qbx_proof_" .. licenseKey, savedProof)
            end
            api.remember("qbx_proof_ts_" .. licenseKey, tostring(math.floor(api.time())))
            break
        end

        if isDefinitiveLicenseReject(vStatus, vData) then
            applyLicenseRevoked(vStatus, vData)
            return
        end

        -- Transient network/proxy/server error (HTTP 0 / 429 / 5xx / SERVICE_DEGRADED)
        if savedProof ~= "" then
            warn("[QBX-SDK] License server busy/network (HTTP " .. tostring(tonumber(vStatus) or 0) .. ") — continuing with cached proof.")
            break
        end

        retryCount = retryCount + 1
        local netDetail = (type(vData) == "table" and vData._netErr) or ("HTTP " .. tostring(tonumber(vStatus) or 0))
        S.setStatus("Retrying license (network)...")
        S.setStat("License", "Retrying")
        S.setStat("HealthStatus", "Retrying")
        if retryCount == 1 or retryCount % 5 == 0 then
            warn("[QBX-SDK] Transient license verify error (" .. tostring(netDetail) .. ") — retrying in " .. tostring(backoffSec) .. "s.")
        end
        local jitter = ((accountSeed + retryCount) % 5) * 0.5
        api.wait(backoffSec + jitter)
        backoffSec = math.min(30, math.floor(backoffSec * 1.8))
    end
end

S.setStat("License", "Active")
S.setStat("HealthStatus", "Healthy")
S.setStatus("Syncing game data...")

-- Background License Refresh (async on warm-start after 15-45s jitter, then 1x every 20m for Global SDK Users)
api.spawn(function()
    local firstWait = proofFresh and (15 + (accountSeed % 31)) or (1200 + (accountSeed % 60))
    while not S.licenseRevoked do
        api.wait(firstWait)
        firstWait = 1200
        if S.licenseRevoked then break end
        local pOk, pStatus, pData = httpJson(VERIFY_URL, {
            key = licenseKey,
            username = username,
            proof = savedProof ~= "" and savedProof or nil,
            clientType = "wsrb-sdk",
            gameId = "my-anime-mine",
        }, verifyHeaders, 2)
        if pOk and type(pData) == "table" and pData.valid == true then
            if type(pData.offlineProof) == "string" and pData.offlineProof ~= "" then
                savedProof = pData.offlineProof
                verifyHeaders["x-qbh-proof"] = savedProof
                api.remember("qbx_proof_" .. licenseKey, savedProof)
            end
            api.remember("qbx_proof_ts_" .. licenseKey, tostring(math.floor(api.time())))
        elseif isDefinitiveLicenseReject(pStatus, pData) then
            applyLicenseRevoked(pStatus, pData)
            break
        end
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

-- 5. Strict Join Handshake Gate: wait for PlayerData & ConfirmLoad before starting automation loops
local waitReadyStart = api.now()
while not (S.dataReady and S.handshakeDone) and (api.now() - waitReadyStart) < 30.0 do
    api.wait(0.25)
end
pcall(updateWsrbTrackStats)

-- 6. Execution Loops (Fast Tap Loop with human-like jitter + Slow Automation Coordinator)
api.spawn(function()
    while true do
        pcall(F.stepSlow)
        api.wait(2.0)
    end
end)

while true do
    pcall(F.stepFast)
    local tapDelay = math.max(0.55, math.min(5, tonumber(config.TapInterval) or 0.6))
    local jitter = ((api.now() * 1000) % 7) * 0.01
    api.wait(tapDelay + jitter)
end
