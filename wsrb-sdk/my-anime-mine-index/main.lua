-- QUANTUMBLOXHUB — W Service Native SDK: My Anime Mine Complete Index
-- The main account lends units to one bot at a time, the bot returns them once its Index has them,
-- claims every Index reward and sends the chosen items back.

local S = require("./state")

-- 1. Bind Remotes Immediately Before Any Yield
local remotes = S.bindRemotes()

local VERIFY_URL = "https://quantumbloxhub.my.id/api/licenses/verify"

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
                lastErr = tostring(reply.error or ("HTTP " .. tostring(status)))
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

-- 2. Resilient License Gate (Warm-Start 12h Proof Cache + Anti-HTTP-0 Retry)
local licenseKey = S.trim(config.LicenseKey):upper()
if licenseKey == "" or licenseKey == "QBH-YOUR-LICENSE-KEY" then
    S.setStatus("Missing LicenseKey")
    S.setStat("License", "Missing")
    S.setStat("Phase", "Missing License")
    warn("[QBX-INDEX] Set LicenseKey (QBH-XXXX-XXXX-XXXX) in W Service Script Settings.")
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

local function isDefinitiveReject(vStatus, vData)
    local statusNum = tonumber(vStatus) or 0
    local reasonCode = tostring((type(vData) == "table" and vData.reason) or "")
    return (statusNum == 400 or statusNum == 401 or statusNum == 403)
        or reasonCode == "INVALID_KEY"
        or reasonCode == "REVOKED"
        or reasonCode == "UNREDEEMED"
        or reasonCode == "MISSING_KEY"
end

local function applyRevoked(vStatus, vData)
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
    S.setStat("Phase", "License Invalid")
    warn("[QBX-INDEX] License verification failed: " .. reason)
end

local proofFresh = (savedProof ~= "") and (savedProofTs > 0) and ((api.time() - savedProofTs) <= 604800)
if not proofFresh then
    S.setStatus("Verifying license...")
    api.wait(0.5 + ((accountSeed % 11) * 0.4))
    local vOk, vStatus, vData = httpJson(VERIFY_URL, {
        key = licenseKey,
        username = username,
        proof = savedProof ~= "" and savedProof or nil,
        clientType = "wsrb-sdk",
        gameId = "my-anime-mine-index",
    }, verifyHeaders, 3)

    if vOk and type(vData) == "table" and vData.valid == true then
        if type(vData.offlineProof) == "string" and vData.offlineProof ~= "" then
            savedProof = vData.offlineProof
            verifyHeaders["x-qbh-proof"] = savedProof
            api.remember("qbx_proof_" .. licenseKey, savedProof)
        end
        local nowDone = tostring(math.floor(api.time()))
        api.remember("qbx_proof_ts_" .. licenseKey, nowDone)
        api.remember("qbx_last_ping_ts_" .. licenseKey, nowDone)
    elseif isDefinitiveReject(vStatus, vData) then
        applyRevoked(vStatus, vData)
        return
    else
        api.spawn(function()
            for _, waitSec in ipairs({ 12, 30, 60 }) do
                api.wait(waitSec + (accountSeed % 7))
                if S.licenseRevoked or S.finished then return end
                local rOk, rStatus, rData = httpJson(VERIFY_URL, {
                    key = licenseKey,
                    username = username,
                    proof = savedProof ~= "" and savedProof or nil,
                    clientType = "wsrb-sdk",
                    gameId = "my-anime-mine-index",
                }, verifyHeaders, 2)
                if rOk and type(rData) == "table" and rData.valid == true then
                    if type(rData.offlineProof) == "string" and rData.offlineProof ~= "" then
                        savedProof = rData.offlineProof
                        verifyHeaders["x-qbh-proof"] = savedProof
                        api.remember("qbx_proof_" .. licenseKey, savedProof)
                    end
                    local doneTs = tostring(math.floor(api.time()))
                    api.remember("qbx_proof_ts_" .. licenseKey, doneTs)
                    api.remember("qbx_last_ping_ts_" .. licenseKey, doneTs)
                    return
                elseif isDefinitiveReject(rStatus, rData) then
                    applyRevoked(rStatus, rData)
                    return
                end
            end
        end)
    end
else
    -- Already verified 1x: instant warm-start + throttled silent presence ping (max 1x per 20m across rejoins)
    local nowPingCheck = api.time()
    local lastPingTs = tonumber(api.recall("qbx_last_ping_ts_" .. licenseKey)) or 0
    local lastPingTryTs = tonumber(api.recall("qbx_last_ping_try_" .. licenseKey)) or 0
    if (nowPingCheck - lastPingTs) >= 1200 and (nowPingCheck - lastPingTryTs) >= 300 then
        api.spawn(function()
            api.wait(25 + (accountSeed % 91))
            if S.licenseRevoked or S.finished then return end
            local nowSend = api.time()
            local latestPingTs = tonumber(api.recall("qbx_last_ping_ts_" .. licenseKey)) or 0
            if (nowSend - latestPingTs) < 1200 then return end
            api.remember("qbx_last_ping_try_" .. licenseKey, tostring(math.floor(nowSend)))
            local pOk, pStatus, pData = httpJson(VERIFY_URL, {
                key = licenseKey,
                username = username,
                proof = savedProof ~= "" and savedProof or nil,
                clientType = "wsrb-sdk",
                gameId = "my-anime-mine-index",
            }, verifyHeaders, 2)
            if pOk and type(pData) == "table" and pData.valid == true then
                if type(pData.offlineProof) == "string" and pData.offlineProof ~= "" then
                    savedProof = pData.offlineProof
                    verifyHeaders["x-qbh-proof"] = savedProof
                    api.remember("qbx_proof_" .. licenseKey, savedProof)
                end
                local doneTs = tostring(math.floor(api.time()))
                api.remember("qbx_proof_ts_" .. licenseKey, doneTs)
                api.remember("qbx_last_ping_ts_" .. licenseKey, doneTs)
            elseif isDefinitiveReject(pStatus, pData) then
                applyRevoked(pStatus, pData)
            end
        end)
    end
end

S.setStat("License", "Active")

if S.trim(tostring(config.MainUsername or "")) == "" then
    S.setStatus("Set Main Username in the script settings")
    S.setStat("Phase", "Missing Main Username")
    warn("[QBX-INDEX] Set Main Username (the @username, not the display name) in W Service Script Settings.")
    return
end

local F = require("./features")

-- 3. Strict Join Handshake (Workspace.CanLoad + RequestData.JoinHandlerReady + ConfirmLoad)
local function runJoinHandshake()
    local sess = tostring(api.session())
    local canLoad = S.workspace and (S.workspace:child("CanLoad") or S.workspace:wait_for_child("CanLoad", 15))
    local reqData = remotes:child("RequestData") or remotes:wait_for_child("RequestData", 15)
    local deadline = api.now() + 20.0
    while api.now() < deadline do
        if not canLoad and S.workspace then canLoad = S.workspace:child("CanLoad") end
        if not reqData then reqData = remotes:child("RequestData") end
        local loadOk = (canLoad ~= nil) and (canLoad:get("Value") == true)
        local joinReady = (reqData ~= nil) and (reqData:get_attribute("JoinHandlerReady") == true)
        if loadOk and joinReady then break end
        api.wait(0.25)
    end
    if reqData then pcall(api.fire_server, reqData) end
    local syncDeadline = api.now() + 10.0
    local retriedReq = false
    while api.now() < syncDeadline do
        if S.serverLoaded or S.dataReady then break end
        if not retriedReq and (syncDeadline - api.now()) < 5.0 and reqData then
            retriedReq = true
            pcall(api.fire_server, reqData)
        end
        api.wait(0.25)
    end
    if api.recall("qbx_mam_index_loaded") ~= sess then
        local confirmLoad = remotes:child("ConfirmLoad")
        if confirmLoad then pcall(api.fire_server, confirmLoad) end
        api.remember("qbx_mam_index_loaded", sess)
    end
end
api.spawn(function()
    -- The main loop waits for this flag, so an error in the handshake must never leave it unset
    local ok, err = pcall(runJoinHandshake)
    if not ok then
        warn("[QBX-INDEX] Join handshake error: " .. tostring(err))
    end
    S.handshakeDone = true
    while not S.dataReady and not S.licenseRevoked do
        api.wait(15)
        local reqData = remotes:child("RequestData")
        if not S.dataReady and reqData then
            pcall(api.fire_server, reqData)
        end
    end
end)

-- 4. Stats
local function updateStats()
    local mg = S.getMineGame()
    local n = F.numbers()
    S.setStat("Role", F.role)
    S.setStat("Phase", S.phase)
    S.setStat("Partner", n.partner)
    S.setStat("Queue", n.waiting)
    S.setStat("BotsDone", n.done)
    S.setStat("UnitsLent", F.role == "Main" and n.lent or 0)
    S.setStat("UnitsReturned", F.role == "Main" and n.returned or 0)
    S.setStat("UnitsOut", F.role == "Main" and n.out or 0)
    S.setStat("Missing", n.missing)
    S.setStat("IndexClaimed", S.indexClaimed)
    S.setStat("ItemsSent", F.role == "Bot" and n.items or 0)
    S.setStat("Gems", tonumber(mg.Gems) or 0)
    S.setStat("Dice", tonumber(mg.EnchantDice) or 0)
    S.setStat("Scrolls", tonumber(mg.SummonScrolls) or 0)
    S.setStatus(F.role .. " · " .. S.phase)
    S.setInfo(string.format("Lent %d | Back %d | Out %d | Claimed %d", n.lent, n.returned, n.out, S.indexClaimed))
end

S.log("v1.0 started as " .. (F.role == "Main" and "the main account" or "a bot"))
S.phase = "Loading the account data"
pcall(updateStats)
while not (S.dataReady and S.handshakeDone) and not S.licenseRevoked do
    api.wait(0.25)
end

local lastStatsAt, lastPruneAt, lastError = 0, api.now(), nil
while not S.licenseRevoked and not S.finished do
    local ok, err = pcall(F.step)
    local now = api.now()
    if not ok and tostring(err) ~= lastError then
        lastError = tostring(err)
        warn("[QBX-INDEX] Step error: " .. lastError)
    end
    S.setStat("LastError", lastError or "-")
    if now - lastStatsAt >= 3 then
        lastStatsAt = now
        pcall(updateStats)
    end
    if now - lastPruneAt >= 120 then
        lastPruneAt = now
        pcall(S.pruneCooldowns)
    end
    api.wait(0.8)
end
pcall(updateStats)
