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
local verifyHeaders = { ["x-license-key"] = licenseKey }
if savedProof ~= "" then
    verifyHeaders["x-qbh-proof"] = savedProof
end

local vOk, vStatus, vData = httpJson(VERIFY_URL, {
    key = licenseKey,
    username = username,
    proof = savedProof ~= "" and savedProof or nil,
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

-- 4. W Service Track Stats & Prioritized Inventory Reporter (Zero QBH Website Telemetry Push)
local lastInvSig = ""
local prevRareCounts = nil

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
        or config.AutoSummon == true
        or config.AutoRollEnchant == true
        or config.AutoResearch == true
        or config.AutoUnlockBestZone == true
        or config.AutoClaimRewards == true
        or config.AutoEventClaim == true
        or config.AutoClaimTrial == true
        or config.SmartTrial == true
end

local function updateTrackInventory(mg, gems, scrolls, dice)
    local wsrbInv = {}
    local totalUnits = 0
    local rareUnits = 0
    local sigParts = {}
    local newRareSnap = {}

    local function pushEntry(id, name, rar, kind, rank, count, val)
        if #wsrbInv >= 200 then
            return
        end
        table.insert(wsrbInv, {
            id = tostring(id),
            name = tostring(name),
            rarity = tostring(rar),
            kind = tostring(kind),
            rank = tonumber(rank) or 1,
            count = math.floor(tonumber(count) or 0),
            value = tonumber(val) or 0,
        })
        table.insert(sigParts, tostring(id) .. "=" .. tostring(math.floor(tonumber(count) or 0)))
    end

    -- Priority 1: Core Consumables & Currencies so WSRB Filters always display them
    if (tonumber(scrolls) or 0) > 0 then
        pushEntry("currency:scroll", "Summon Scroll", "Consumable", "Item", 5, scrolls, 0)
    end
    if (tonumber(dice) or 0) > 0 then
        pushEntry("currency:dice", "Enchanted Dice", "Consumable", "Item", 5, dice, 0)
    end
    if (tonumber(gems) or 0) > 0 then
        pushEntry("currency:gems", "Gems", "Currency", "Currency", 5, gems, 0)
    end

    -- Priority 2: Pickaxes, Enchants, Gear, Items, Ores
    local function appendSortedMap(tbl, kind, rarLabel, rankVal, maxCap)
        if type(tbl) ~= "table" then return end
        local list = {}
        for k, cnt in pairs(tbl) do
            local qty = math.floor(tonumber(cnt) or 0)
            if qty > 0 then
                table.insert(list, { name = tostring(k), qty = qty })
            end
        end
        table.sort(list, function(a, b)
            if a.qty ~= b.qty then return a.qty > b.qty end
            return a.name < b.name
        end)
        for i = 1, math.min(maxCap or 40, #list) do
            local it = list[i]
            pushEntry(kind .. ":" .. it.name, it.name, rarLabel, kind, rankVal, it.qty, 0)
        end
    end

    appendSortedMap(mg.Pickaxes, "Pickaxe", "Tool", 4, 25)
    appendSortedMap(mg.EnchantItems, "Enchant", "Enchant", 4, 20)
    appendSortedMap(mg.GearItems, "Gear", "Gear", 4, 20)
    appendSortedMap(mg.Items, "Item", "Item", 3, 25)
    appendSortedMap(mg.Ores, "Ore", "Ore", 2, 25)

    -- Priority 3: Top Ranked Characters first (never evicted by unsorted Common dupes)
    local charList = {}
    if type(mg.Characters) == "table" then
        for k, cnt in pairs(mg.Characters) do
            local qty = math.floor(tonumber(cnt) or 0)
            if qty > 0 then
                totalUnits = totalUnits + qty
                local cname, lv, var = S.parseCharStack(tostring(k))
                local cleanName = (cname ~= "" and cname) or tostring(k)
                local rar = S.getCharRarity(cleanName)
                local rarRank = DATA.RARITY_ORDER[rar] or 1
                if S.isRarePlus(rar) then
                    rareUnits = rareUnits + qty
                    newRareSnap[cleanName] = (newRareSnap[cleanName] or 0) + qty
                    if prevRareCounts and (prevRareCounts[cleanName] or 0) < newRareSnap[cleanName] then
                        pcall(api.report_item, cleanName, rar, 0, newRareSnap[cleanName] - (prevRareCounts[cleanName] or 0))
                    end
                end
                table.insert(charList, {
                    id = tostring(k),
                    name = var and (cleanName .. " (" .. tostring(var) .. ")") or cleanName,
                    rar = rar,
                    rank = rarRank,
                    qty = qty,
                    lv = lv,
                    score = rarRank * 10000 + lv * 20 + (var and 500 or 0),
                })
            end
        end
    end
    prevRareCounts = newRareSnap

    table.sort(charList, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.name < b.name
    end)
    for _, ch in ipairs(charList) do
        if #wsrbInv >= 200 then break end
        pushEntry(ch.id, ch.name, ch.rar, "Character", ch.rank, ch.qty, ch.lv)
    end

    table.sort(sigParts)
    local sig = table.concat(sigParts, ";")
    if sig ~= lastInvSig and #wsrbInv > 0 then
        lastInvSig = sig
        pcall(api.set_inventory, wsrbInv)
    end

    return totalUnits, rareUnits
end

local function updateWsrbTrackStats()
    local mg = S.getMineGame()
    local cash = S.getMoney()
    local cashDisp = "$" .. S.formatNumber(cash)
    local gems = tonumber(mg.Gems) or 0
    local zoneNum = S.getZoneNum(mg)
    local zoneStr = "Z" .. tostring(zoneNum)
    local scrolls = tonumber(mg.SummonScrolls) or 0
    local dice = tonumber(mg.EnchantDice) or 0

    local foundCount = 0
    if type(mg.Found) == "table" then
        for _, v in pairs(mg.Found) do
            if v then foundCount = foundCount + 1 end
        end
    end

    local unitsOwned, rareUnits = updateTrackInventory(mg, gems, scrolls, dice)

    S.setStat("Zone", zoneStr)
    S.setStat("ZoneNum", zoneNum)
    S.setStat("Money", cash)
    S.setStat("CashDisplay", cashDisp)
    S.setStat("Gems", gems)
    S.setStat("Units", unitsOwned)
    S.setStat("RareUnits", rareUnits)
    S.setStat("Scrolls", scrolls)
    S.setStat("Dice", dice)
    S.setStat("IndexFound", foundCount)
    S.setStat("OresSold", S.oresSoldCount)
    S.setStat("EventsClaimed", S.eventsClaimedCount)
    S.setStat("HealthStatus", "Healthy")
    S.flushActions()

    local active = hasAnyActiveSetting()
    S.setStatus(active and ("Mining " .. zoneStr) or ("Standby " .. zoneStr))
    S.setInfo(string.format("Cash %s | Gems %s | Units %d", cashDisp, S.formatNumber(gems), unitsOwned))
end

api.wait(0.8)
pcall(updateWsrbTrackStats)
api.spawn(function()
    while true do
        api.wait(4.0)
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
        api.wait(1.5)
    end
end)

while true do
    pcall(F.stepFast)
    local tapDelay = math.max(0.5, math.min(5, tonumber(config.TapInterval) or 0.5))
    api.wait(tapDelay)
end
