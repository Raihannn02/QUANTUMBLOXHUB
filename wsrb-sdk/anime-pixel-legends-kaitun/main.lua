-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: Anime Pixel Legends KAITUN (Secret Hunter)
-- Isolated Track B Cloud Native SDK (1.0 tab, 0 game LocalScripts, Secret Hunter + Safe Trade to Main).

local S = require("./state")
local F = require("./features")
local T = require("./trade")
local DATA = S.DATA

-- 1. Bind Game Remotes Immediately Before Any Yield
S.bindRemotes()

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
    local attempts = math.max(1, tonumber(maxAttempts) or 2)
    local lastStatus = 0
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
                if attempt < attempts then
                    api.wait(math.min(8, attempt * 2))
                end
            else
                local rawBody = type(reply.body) == "string" and reply.body or "{}"
                local okDec, data = pcall(api.json_decode, rawBody ~= "" and rawBody or "{}")
                return false, status, (okDec and type(data) == "table") and data or {}
            end
        else
            lastStatus = 0
            if attempt < attempts then
                api.wait(attempt * 2)
            end
        end
    end
    return false, lastStatus, {}
end

-- 2. 1x Asynchronous License Verification + 7-Day Cached Proof + 20m Throttled Presence Ping
local licenseKey = S.trim(config.LicenseKey):upper()
if licenseKey == "" or licenseKey == "QBH-YOUR-LICENSE-KEY" then
    S.setStatus("Missing LicenseKey")
    S.setStat("License", "Missing")
    S.setStat("HealthStatus", "Missing License")
    warn("[QBX-APL-KAITUN] Set LicenseKey (QBH-XXXX-XXXX-XXXX) in W Service Script Settings.")
    return
end

local username = S.lp and S.lp:name() or "Player"
local okUidSeed, rawUidSeed = pcall(function() return S.lp and S.lp:get("UserId") end)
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

local function isDefinitiveReject(statusNum, vData)
    local rc = tostring((type(vData) == "table" and vData.reason) or "")
    return (statusNum == 400 or statusNum == 401 or statusNum == 403)
        or rc == "INVALID_KEY" or rc == "REVOKED" or rc == "UNREDEEMED" or rc == "MISSING_KEY"
end

local function applyLicenseRevoked(statusNum, vData)
    local rc = tostring((type(vData) == "table" and vData.reason) or "")
    if rc == "INVALID_KEY" or rc == "REVOKED" or rc == "UNREDEEMED" then
        api.remember("qbx_proof_" .. licenseKey, "")
        api.remember("qbx_proof_ts_" .. licenseKey, "0")
    end
    local reason = tostring((type(vData) == "table" and (vData.message or vData.reason)) or ("HTTP " .. tostring(statusNum)))
    S.licenseRevoked = true
    S.setStatus("License failed: " .. reason)
    S.setStat("License", "Invalid")
    S.setStat("HealthStatus", "License Invalid")
    T.releaseQueueSlot()
end

local proofFresh = (savedProof ~= "") and (savedProofTs > 0) and ((api.time() - savedProofTs) <= 604800)

if not proofFresh then
    api.spawn(function()
        api.wait(1 + (accountSeed % 25))
        if S.licenseRevoked then return end
        for _, waitSec in ipairs({ 0, 20, 45 }) do
            if waitSec > 0 then api.wait(waitSec + (accountSeed % 11)) end
            if S.licenseRevoked then return end
            local okV, stV, dV = httpJson(VERIFY_URL, {
                key = licenseKey,
                username = username,
                proof = savedProof ~= "" and savedProof or nil,
                clientType = "wsrb-sdk",
                gameId = "anime-pixel-legends-kaitun",
            }, verifyHeaders, 2)
            if okV and type(dV) == "table" and dV.valid == true then
                if type(dV.offlineProof) == "string" and dV.offlineProof ~= "" then
                    savedProof = dV.offlineProof
                    verifyHeaders["x-qbh-proof"] = savedProof
                    api.remember("qbx_proof_" .. licenseKey, savedProof)
                end
                local nowS = tostring(math.floor(api.time()))
                api.remember("qbx_proof_ts_" .. licenseKey, nowS)
                api.remember("qbx_last_ping_ts_" .. licenseKey, nowS)
                return
            elseif isDefinitiveReject(stV, dV) then
                applyLicenseRevoked(stV, dV)
                return
            end
        end
    end)
else
    -- Throttled 20m presence ping across rejoins (zero HTTP burst)
    local nowPing = api.time()
    local lastPing = tonumber(api.recall("qbx_last_ping_ts_" .. licenseKey)) or 0
    local lastTry = tonumber(api.recall("qbx_last_ping_try_" .. licenseKey)) or 0
    if (nowPing - lastPing) >= 1200 and (nowPing - lastTry) >= 300 then
        api.spawn(function()
            api.wait(30 + (accountSeed % 151))
            if S.licenseRevoked then return end
            local nowSend = api.time()
            if (nowSend - (tonumber(api.recall("qbx_last_ping_ts_" .. licenseKey)) or 0)) < 1200 then return end
            api.remember("qbx_last_ping_try_" .. licenseKey, tostring(math.floor(nowSend)))
            local okP, stP, dP = httpJson(VERIFY_URL, {
                key = licenseKey,
                username = username,
                proof = savedProof,
                clientType = "wsrb-sdk",
                gameId = "anime-pixel-legends-kaitun",
            }, verifyHeaders, 1)
            if okP and type(dP) == "table" and dP.valid == true then
                if type(dP.offlineProof) == "string" and dP.offlineProof ~= "" then
                    api.remember("qbx_proof_" .. licenseKey, dP.offlineProof)
                end
                local ts = tostring(math.floor(api.time()))
                api.remember("qbx_proof_ts_" .. licenseKey, ts)
                api.remember("qbx_last_ping_ts_" .. licenseKey, ts)
            elseif isDefinitiveReject(stP, dP) then
                applyLicenseRevoked(stP, dP)
            end
        end)
    end
end

S.setStat("License", "Active")
S.setStat("HealthStatus", "Healthy")

-- 3. Track Stats Telemetry Updater (15 Stats <= 16 W Service Limit)
local function updateTrackStats()
    local d = S.d
    local lv = S.getLevel(d)
    local storyStage = math.max(S.getWorld1StoryStage(d), tonumber(S.localClearedStage) or 0)
    local gems = math.floor(tonumber(d.gems) or 0)
    local beastEggs = math.floor(tonumber(d.beastEggs) or 0)
    local petEggs = math.floor(tonumber(d.petEggs) or 0)

    local soulKingTotal = 0
    local secretFighterTotal = 0
    local countedOwned = {}
    if type(d.owned) == "table" then
        for fid, _ in pairs(d.owned) do
            local key = tostring(fid)
            if not countedOwned[key] then
                countedOwned[key] = true
                if S.resolveDivineName(fid) then
                    soulKingTotal = soulKingTotal + 1
                elseif S.resolveSecretFighterName(fid) then
                    secretFighterTotal = secretFighterTotal + 1
                end
            end
        end
    end
    if type(d.dupes) == "table" then
        for fid, cnt in pairs(d.dupes) do
            local n = math.floor(tonumber(cnt) or 0)
            if n > 0 then
                if S.resolveDivineName(fid) then
                    soulKingTotal = soulKingTotal + n
                elseif S.resolveSecretFighterName(fid) then
                    secretFighterTotal = secretFighterTotal + n
                end
            end
        end
    end
    if type(d.packs) == "table" then
        for pk, cnt in pairs(d.packs) do
            local n = math.floor(tonumber(cnt) or 0)
            if n > 0 then
                if S.resolveDivineName(pk) then
                    soulKingTotal = soulKingTotal + n
                elseif S.resolveSecretFighterName(pk) then
                    secretFighterTotal = secretFighterTotal + n
                end
            end
        end
    end

    local secretPets = 0
    if type(d.petBag) == "table" then
        for pid, p in pairs(d.petBag) do
            if type(p) == "table" and S.resolveSecretPetName(p, pid) ~= nil then
                secretPets = secretPets + 1
            end
        end
    end

    local mythicGear = 0
    local scytheMaw = 0
    if type(d.gear) == "table" then
        local worn = S.getWornGearSet(d)
        local pendingId = type(d.smithPending) == "table" and d.smithPending.id or nil
        for gid, piece in pairs(d.gear) do
            if type(piece) == "table" then
                if S.isScytheOrMawGear(piece) or (tonumber(piece.r) or 0) >= 6 then
                    scytheMaw = scytheMaw + 1
                end
                if not piece.lk and not worn[tostring(gid)] and tostring(gid) ~= tostring(pendingId or "") then
                    local rName = string.lower(DATA.RARITY_NAMES[tonumber(piece.r) or 1] or "common")
                    if DATA.MYTHIC_PLUS_RARITY_SET[rName] or S.isSpecialGearPiece(piece) then
                        mythicGear = mythicGear + 1
                    end
                end
            end
        end
    end

    local rareHoldings = secretFighterTotal + soulKingTotal + secretPets + scytheMaw

    S.setStat("Level", lv)
    S.setStat("StoryStage", storyStage)
    S.setStat("TradeReady", lv >= 25 and "Yes" or "No")
    S.setStat("Gems", gems)
    S.setStat("Summons", S.sessionSummons)
    S.setStat("RareHoldings", rareHoldings)
    S.setStat("SoulKing", soulKingTotal)
    S.setStat("SecretFighter", secretFighterTotal)
    S.setStat("SecretPets", secretPets)
    S.setStat("BeastEggs", beastEggs)
    S.setStat("PetEggs", petEggs)
    S.setStat("ScytheMaw", scytheMaw)
    S.setStat("MythicGear", mythicGear)
    S.setStat("Deliveries", S.sessionDeliveries)

    if not S.tradeSession.active then
        S.setStatus("Secret Hunter · Lv " .. tostring(lv) .. " · S" .. tostring(storyStage))
    end
end

-- 4. Wait briefly for initial Data replication
S.setStatus("Syncing APL Data...")
for _ = 1, 20 do
    if S.dataReady or S.licenseRevoked then
        break
    end
    api.wait(0.5)
end
if S.licenseRevoked then
    return
end

-- 5. Main Autonomous Loop (Secret Hunter + Trade to Main)
local lastStatsAt = 0
while not S.licenseRevoked do
    local tradingNow = false
    local okT, resT = pcall(T.step)
    if okT and resT == true then
        tradingNow = true
    end

    if not tradingNow then
        pcall(F.step)
    end

    local nowT = api.now()
    if (nowT - lastStatsAt) >= 4 then
        lastStatsAt = nowT
        pcall(updateTrackStats)
    end

    api.wait(tradingNow and 1.5 or 2.5)
end

T.releaseQueueSlot()
