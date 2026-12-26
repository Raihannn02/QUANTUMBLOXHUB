-- QUANTUMBLOXHUB — W Service Native SDK: My Anime Mine Dedicated Trade Runner
-- Strict 4-Phase Priority: Index Trade Back (Ping-Pong) -> Claim Index Rewards -> Trade Items -> Auto Leave & OFF.

local S = require("./state")
local F = require("./features")

-- 1. Bind Remotes Immediately Before Any Yield
local remotes = S.bindRemotes()

local DASHBOARD_URL = "https://quantumbloxhub.my.id"
local VERIFY_URL = DASHBOARD_URL .. "/api/licenses/verify"
local PS_QUEUE_URL = DASHBOARD_URL .. "/api/sdk/ps-queue"
local PLACE_ID = 79389059854988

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
    warn("[QBX-TRADE] Set LicenseKey (QBH-XXXX-XXXX-XXXX) in W Service Script Settings.")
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
    pcall(S.releasePsQueue)
    S.setStatus("License failed: " .. reason)
    S.setStat("License", "Invalid")
    S.setStat("Phase", "License Invalid")
    warn("[QBX-TRADE] License verification failed: " .. reason)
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
        gameId = "my-anime-mine-trade",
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
                if S.licenseRevoked or S.tradeComplete then return end
                local rOk, rStatus, rData = httpJson(VERIFY_URL, {
                    key = licenseKey,
                    username = username,
                    proof = savedProof ~= "" and savedProof or nil,
                    clientType = "wsrb-sdk",
                    gameId = "my-anime-mine-trade",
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
            if S.licenseRevoked or S.tradeComplete then return end
            local nowSend = api.time()
            local latestPingTs = tonumber(api.recall("qbx_last_ping_ts_" .. licenseKey)) or 0
            if (nowSend - latestPingTs) < 1200 then return end
            api.remember("qbx_last_ping_try_" .. licenseKey, tostring(math.floor(nowSend)))
            local pOk, pStatus, pData = httpJson(VERIFY_URL, {
                key = licenseKey,
                username = username,
                proof = savedProof ~= "" and savedProof or nil,
                clientType = "wsrb-sdk",
                gameId = "my-anime-mine-trade",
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
S.setStat("TradeComplete", 0)
S.initTargetMemory()

-- 3. Auto Join Private Server + 1-by-1 PS Queue Mode (Anti-Flood)
local function parsePrivateServerCode(raw)
    local s = S.trim(tostring(raw or ""))
    if s == "" then return "" end
    if s:sub(1, 6) == "share:" then
        return s
    end
    local shareCode = s:match("[?&]code=([^&]+)")
    if shareCode and shareCode ~= "" then
        return "share:" .. shareCode
    end
    local linkCode = s:match("[?&]privateServerLinkCode=([^&]+)")
    if linkCode and linkCode ~= "" then
        return linkCode
    end
    if not s:find("://", 1, true) and not s:find("/", 1, true) then
        return s
    end
    return ""
end

local function isTargetInServer()
    return S.resolveTarget() ~= nil
end

-- Resolve the target's UserId once so requests match even when the display name differs from the username
local function resolveTargetUserId()
    local name = S.trim(tostring(config.TargetUsername or ""))
    if name == "" then
        return
    end
    local memKey = "qbx_target_uid_" .. string.lower(name)
    S.targetUid = tonumber(api.recall(memKey))
    if S.targetUid then
        return
    end
    for attempt = 1, 3 do
        local ok, reply = pcall(api.http, {
            url = DASHBOARD_URL .. "/api/roblox/avatar?username=" .. name,
            method = "GET",
            headers = { ["Accept"] = "application/json" },
        })
        if ok and type(reply) == "table" and tonumber(reply.status) == 200 then
            local okDec, data = pcall(api.json_decode, reply.body)
            local uid = okDec and type(data) == "table" and tonumber(data.userId) or nil
            if uid then
                S.targetUid = uid
                api.remember(memKey, tostring(math.floor(uid)))
                return
            end
        elseif ok and type(reply) == "table" and tonumber(reply.status) == 404 then
            warn("[QBX-TRADE] Roblox username not found: @" .. name .. " (use the @username, not the display name)")
            return
        end
        api.wait(attempt * 2)
    end
end
resolveTargetUserId()

local psCode = parsePrivateServerCode(config.PrivateServerUrl)
local targetLowInit = string.lower(S.trim(tostring(config.TargetUsername or "")))
local psQueueHeaders = { ["x-qbh-client"] = "wsrb-sdk" }
if psCode ~= "" then
    S.psQueueKey = (targetLowInit ~= "" and targetLowInit or "any") .. "|" .. psCode
end

S.rejoinServer = function()
    local lastTs = tonumber(api.recall("qbx_stuck_rejoin_ts")) or 0
    if (api.time() - lastTs) < 300 then
        return
    end
    api.remember("qbx_stuck_rejoin_ts", tostring(math.floor(api.time())))
    warn("[QBX-TRADE] Trade state stuck on the server, rejoining")
    if psCode ~= "" then
        pcall(api.join_private_server, PLACE_ID, psCode)
    else
        pcall(api.rejoin)
    end
    api.wait(6)
end

S.releasePsQueue = function()
    if S.psQueueKey == "" or not S.psQueueGranted then
        return
    end
    S.psQueueGranted = false
    pcall(httpJson, PS_QUEUE_URL, {
        action = "release",
        queueKey = S.psQueueKey,
        account = username,
        session = tostring(api.session()),
    }, psQueueHeaders, 1)
end

if psCode ~= "" then
    -- Brief wait so Players list replicates before checking whether TargetUsername is already here
    api.wait(1.5)
    local alreadyWithTarget = isTargetInServer()

    -- Layer 2 SDK PS Queue: if multiple bots run concurrently, queue strictly 1-by-1 before entering PS
    if config.PSQueueMode == true and S.psQueueKey ~= "" then
        if alreadyWithTarget then
            S.psQueueGranted = true
            pcall(httpJson, PS_QUEUE_URL, {
                action = "acquire",
                queueKey = S.psQueueKey,
                account = username,
                session = tostring(api.session()),
            }, psQueueHeaders, 1)
        else
            local failCount = 0
            while not S.licenseRevoked and not S.tradeComplete do
                if isTargetInServer() then
                    alreadyWithTarget = true
                    S.psQueueGranted = true
                    break
                end
                local qOk, _, qData = httpJson(PS_QUEUE_URL, {
                    action = "acquire",
                    queueKey = S.psQueueKey,
                    account = username,
                    session = tostring(api.session()),
                }, psQueueHeaders, 1)
                if qOk and type(qData) == "table" and qData.ok == true then
                    failCount = 0
                    S.psQueuePosition = tonumber(qData.position) or 1
                    if qData.granted == true then
                        S.psQueueGranted = true
                        break
                    end
                    local posLabel = "Queued (#" .. tostring(S.psQueuePosition) .. ")"
                    S.phase = posLabel
                    S.setStat("Phase", posLabel)
                    S.setStatus(posLabel .. " — Waiting PS Slot")
                    api.wait(math.max(12, math.min(45, tonumber(qData.retryAfterSec) or 12)))
                else
                    failCount = failCount + 1
                    if failCount >= 2 then
                        -- Fail-open if queue service is briefly unreachable so bot never blocks
                        S.psQueueGranted = true
                        break
                    end
                    api.wait(5)
                end
            end
        end

        -- Renew active PS slot lock every 30s while trading (auto-expires after 75s if bot disconnects)
        if S.psQueueGranted then
            api.spawn(function()
                while S.psQueueGranted and not S.licenseRevoked and not S.tradeComplete do
                    api.wait(30)
                    if not S.psQueueGranted or S.licenseRevoked or S.tradeComplete then
                        break
                    end
                    pcall(httpJson, PS_QUEUE_URL, {
                        action = "heartbeat",
                        queueKey = S.psQueueKey,
                        account = username,
                        session = tostring(api.session()),
                    }, psQueueHeaders, 1)
                end
            end)
        end
    end

    if not alreadyWithTarget and not isTargetInServer() and not S.licenseRevoked and not S.tradeComplete then
        local lastTryTs = tonumber(api.recall("qbx_ps_join_ts_" .. psCode)) or 0
        local nowTs = math.floor(api.time())
        -- Always join if we have not joined this PS code in the last 60s (works even when folder has own_private_server=true!)
        if (nowTs - lastTryTs) >= 60 then
            api.remember("qbx_ps_join_ts_" .. psCode, tostring(nowTs))
            S.setStatus("Joining Private Server...")
            S.setStat("Phase", "Joining PS")
            local okJoin, joinErr = pcall(api.join_private_server, PLACE_ID, psCode)
            if not okJoin then
                warn("[QBX-TRADE] Private Server join failed: " .. tostring(joinErr))
            end
            api.wait(6)
        end
    end
end

-- 4. Strict Join Handshake (Workspace.CanLoad + RequestData.JoinHandlerReady + ConfirmLoad)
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
    if api.recall("qbx_mam_trade_loaded") ~= sess then
        local confirmLoad = remotes:child("ConfirmLoad")
        if confirmLoad then pcall(api.fire_server, confirmLoad) end
        api.remember("qbx_mam_trade_loaded", sess)
    end
end
api.spawn(function()
    -- The trade loop waits for this flag, so an error in the handshake must never leave it unset
    local ok, err = pcall(runJoinHandshake)
    if not ok then
        warn("[QBX-TRADE] Join handshake error: " .. tostring(err))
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

-- 5. Track Stats Updater
local function updateTrackStats()
    local mg = S.getMineGame()
    local gems = tonumber(mg.Gems) or 0
    local dice = tonumber(mg.EnchantDice) or 0
    local scrolls = tonumber(mg.SummonScrolls) or 0
    local targetStr = S.trim(tostring(config.TargetUsername or ""))
    if targetStr == "" then targetStr = "Any" end

    S.setStat("Phase", S.phase)
    S.setStat("Target", targetStr)
    S.setStat("UnitsReturned", S.unitsReturnedCount)
    S.setStat("ItemsSent", S.itemsSentCount)
    S.setStat("IndexClaimed", S.indexClaimedCount)
    S.setStat("Gems", gems)
    S.setStat("Dice", dice)
    S.setStat("Scrolls", scrolls)
    S.setStat("TradeComplete", S.tradeComplete and 1 or 0)
    S.setStatus(F.formatLiveStatus(mg))
    S.setInfo(string.format("Ret %d | Idx +%d | Sent %s | Gems %s | Dice %d | Scr %d",
        S.unitsReturnedCount,
        S.indexClaimedCount,
        S.formatCompact(S.itemsSentCount),
        S.formatCompact(gems),
        dice,
        scrolls
    ))
end

pcall(updateTrackStats)
local waitStart = api.now()
while not (S.dataReady and S.handshakeDone) and (api.now() - waitStart) < 30.0 do
    api.wait(0.25)
end
pcall(updateTrackStats)

local lastStatsAt = 0
local lastPruneAt = api.now()
local thisSess = tostring(api.session())
if api.recall("qbx_trade_finished_sess") == thisSess then
    S.phase = "Completed"
    S.tradeComplete = true
end

local lastStepError = nil
while not S.licenseRevoked and not S.tradeComplete do
    local stepOk, stepErr = pcall(F.step)
    local nowTs = api.now()
    if not stepOk and tostring(stepErr) ~= lastStepError then
        lastStepError = tostring(stepErr)
        warn("[QBX-TRADE] Step error: " .. lastStepError)
    end
    if (nowTs - lastStatsAt) >= 3.0 then
        lastStatsAt = nowTs
        pcall(updateTrackStats)
    end
    if (nowTs - lastPruneAt) >= 120.0 then
        lastPruneAt = nowTs
        pcall(S.pruneCooldowns)
    end
    api.wait(0.8)
end
pcall(updateTrackStats)

-- Safe post-finish standby: never accept/send trades again; notify clearly if Folder Setup lacks 'Finished accounts go to'
if S.tradeComplete and not S.licenseRevoked then
    S.setStat("Phase", "Completed")
    S.setStat("TradeComplete", 1)
    if config.AutoLeaveWhenDone == true then
        S.setStatus("Done — Moving to Finished Pool")
        api.wait(15)
        if not S.licenseRevoked then
            S.setStatus("Done — Set 'Finished accounts go to' in Folder Setup")
        end
    else
        S.setStatus("All Trades Complete (Standby)")
    end
    while not S.licenseRevoked do
        api.wait(30)
    end
end
