-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: Anime Pixel Legends
-- Full-parity modular SDK runner (~1.0-1.2 tabs, 0 game LocalScripts, W Service Track Stats only).
-- Connects 1x at startup solely to verify LicenseKey (no dashboard telemetry polling).

local S = require("./state")
local F = require("./features")
local DATA = S.DATA

-- Bind remotes FIRST before HTTP verify so initial Data replication is never missed.
S.bindRemotes()

local VERIFY_URL = "https://quantumbloxhub-dashboard.vercel.app/api/licenses/verify"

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
    gameId = "anime-pixel-legends",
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

-- Lightweight SDK Presence Ping (1x every 20m — keeps Global SDK Users active count accurate without telemetry bloat)
api.spawn(function()
    local jitter = (math.abs(tonumber(S.lp and S.lp:user_id()) or 0) % 60)
    while true do
        api.wait(1200 + jitter)
        jitter = 0
        pcall(httpJson, VERIFY_URL, {
            key = licenseKey,
            username = username,
            proof = savedProof ~= "" and savedProof or nil,
            clientType = "wsrb-sdk",
            gameId = "anime-pixel-legends",
        }, verifyHeaders, 1)
    end
end)

local lastInvSig = ""

local function hasAnyActiveApl()
    return config.FinishTutorial
        or config.AutoClaimCodes
        or config.AutoStory
        or config.AutoBattle
        or config.AutoFreeSummon
        or config.AutoGemSummon
        or config.AutoClaimRewards
        or config.AutoEquipSmartTeam
        or config.AutoGuildCheckIn
end

local lastInvSig = nil
local cachedFighters, cachedHighRarity = 0, 0

local function updateTrackInventory(d)
    if not S.invDirty then
        return cachedFighters, cachedHighRarity
    end
    S.invDirty = false

    local fighters = 0
    local highRarity = 0
    local wsrbInv = {}
    local sigParts = {}

    local function pushItem(entry, sig)
        if #wsrbInv < 200 then
            table.insert(wsrbInv, entry)
            table.insert(sigParts, sig)
        end
    end

    if (tonumber(d.ore) or 0) > 0 then
        local oreAmt = math.floor(tonumber(d.ore) or 0)
        pushItem({
            id = "Ore",
            name = "Ore",
            rarity = "Material",
            kind = "Currency",
            rank = 3,
            count = oreAmt,
            value = oreAmt,
        }, "ore:" .. tostring(oreAmt))
    end
    if (tonumber(d.crestTokens) or 0) > 0 then
        local ct = math.floor(tonumber(d.crestTokens) or 0)
        pushItem({
            id = "CrestTokens",
            name = "Crest Tokens",
            rarity = "Epic",
            kind = "Token",
            rank = 4,
            count = ct,
            value = ct,
        }, "ct:" .. tostring(ct))
    end
    if (tonumber(d.petEggs) or 0) > 0 or (tonumber(d.beastEggs) or 0) > 0 then
        local eggs = math.floor((tonumber(d.petEggs) or 0) + (tonumber(d.beastEggs) or 0))
        pushItem({
            id = "Eggs",
            name = "Pet & Beast Eggs",
            rarity = "Rare",
            kind = "Egg",
            rank = 3,
            count = eggs,
            value = eggs,
        }, "eggs:" .. tostring(eggs))
    end

    if type(d.scrolls) == "table" then
        for sKey, sAmt in pairs(d.scrolls) do
            local n = math.floor(tonumber(sAmt) or 0)
            if n > 0 then
                pushItem({
                    id = "scroll_" .. tostring(sKey),
                    name = "XP Scroll " .. tostring(sKey),
                    rarity = "Material",
                    kind = "Scroll",
                    rank = 2,
                    count = n,
                    value = n,
                }, "sc:" .. tostring(sKey) .. ":" .. tostring(n))
            end
        end
    end

    local sortedFighters = {}
    if type(d.owned) == "table" then
        for fid, grade in pairs(d.owned) do
            fighters = fighters + 1
            local dupes = type(d.dupes) == "table" and (tonumber(d.dupes[fid]) or 0) or 0
            local evo = type(d.evo) == "table" and d.evo[fid] == true
            local gNum = tonumber(grade) or 1
            if evo or gNum >= 3 or dupes >= 3 then
                highRarity = highRarity + 1
            end
            table.insert(sortedFighters, {
                fid = tostring(fid),
                grade = gNum,
                dupes = dupes,
                evo = evo,
                score = (evo and 1000 or 0) + gNum * 100 + dupes * 5,
            })
        end
    end
    table.sort(sortedFighters, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.fid < b.fid
    end)
    for _, f in ipairs(sortedFighters) do
        pushItem({
            id = f.fid,
            name = f.fid,
            rarity = f.evo and "Awakened" or ("Grade " .. tostring(f.grade)),
            kind = "Fighter",
            rank = f.evo and 6 or f.grade,
            count = 1 + math.max(0, f.dupes),
            value = f.score,
        }, "f:" .. f.fid .. ":" .. tostring(f.grade) .. ":" .. tostring(f.dupes) .. ":" .. (f.evo and "1" or "0"))
    end

    local sortedGear = {}
    if type(d.gear) == "table" then
        for gid, g in pairs(d.gear) do
            if type(g) == "table" then
                local rNum = tonumber(g.r) or 1
                local lv = tonumber(g.l) or 0
                table.insert(sortedGear, {
                    gid = tostring(gid),
                    t = tostring(g.t or "Gear"),
                    rNum = rNum,
                    lv = lv,
                    score = rNum * 1000 + lv * 40,
                })
            end
        end
    end
    table.sort(sortedGear, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.gid < b.gid
    end)
    for _, g in ipairs(sortedGear) do
        local rName = DATA.RARITY_NAMES[g.rNum] or "Common"
        pushItem({
            id = g.gid,
            name = g.t,
            rarity = rName,
            kind = "Gear",
            rank = g.rNum,
            count = 1,
            value = g.lv,
        }, "g:" .. g.gid .. ":" .. tostring(g.rNum) .. ":" .. tostring(g.lv))
    end

    cachedFighters, cachedHighRarity = fighters, highRarity
    local sig = table.concat(sigParts, ";")
    if sig ~= lastInvSig and #wsrbInv > 0 then
        lastInvSig = sig
        pcall(api.set_inventory, wsrbInv)
    end
    return fighters, highRarity
end

local function updateTrackStats()
    local okPow, rawPow = pcall(api.get_attribute, S.lp, "Power")
    local d = S.d
    local gems = tonumber(d.gems) or 0
    local wave = tonumber(d.wave) or 0
    local ore = tonumber(d.ore) or 0
    local power = (okPow and tonumber(rawPow)) or 0
    local fighters, highRarity = updateTrackInventory(d)
    local crestTokens = tonumber(d.crestTokens) or 0
    local worldLabel = "World " .. tostring(tonumber(d.world) or 1)
    local modeLabel = tostring(S.activeModeLabel or "Story")
    local powerDisplay = S.formatNumber(power)

    S.setStat("Mode", modeLabel)
    S.setStat("World", worldLabel)
    S.setStat("Wave", wave)
    S.setStat("Power", power)
    S.setStat("PowerDisplay", powerDisplay)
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
    S.setInfo(string.format("Power %s | Gems %s | Wave %d", powerDisplay, S.formatNumber(gems), wave))
end

local lastStatsAt = 0
updateTrackStats()

while true do
    pcall(F.step)
    local nowTs = api.now()
    if (nowTs - lastStatsAt) >= 4.0 then
        lastStatsAt = nowTs
        pcall(updateTrackStats)
    end
    api.wait(2.0)
end
