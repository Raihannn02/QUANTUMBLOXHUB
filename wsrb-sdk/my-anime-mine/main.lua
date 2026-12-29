-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: My Anime Mine
-- Pure W Service SDK runner (1 script, 0 game LocalScripts, W Service Track Stats only).

local S = require("./state")
local F = require("./features")
local DATA = S.DATA

-- 1. Bind Game Remotes Immediately Before Any Yield (Captures Initial PlayerDataReloaded)
local remotes = S.bindRemotes()

-- 2. Presence ping for the dashboard bot counter (max 1x per 20m across rejoins, the script never waits for it)
api.spawn(function()
    local username = S.lp and S.lp:name() or "Player"
    local seed = 0
    for i = 1, #username do
        seed = seed + string.byte(username, i) * i
    end
    api.wait(5 + (seed % 120))
    local now = math.floor(api.time())
    if now - (tonumber(api.recall("qbx_ping_ts")) or 0) < 1200 then
        return
    end
    api.remember("qbx_ping_ts", tostring(now))
    pcall(api.http, {
        url = "https://quantumbloxhub.my.id/api/sdk/ping",
        method = "POST",
        headers = { ["Content-Type"] = "application/json", ["x-qbh-client"] = "wsrb-sdk" },
        body = api.json_encode({ username = username, gameId = "my-anime-mine" }),
    })
end)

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
        local lastEvOpen = tonumber(api.recall("qbx_ev_open_ts")) or 0
        if (api.time() - lastEvOpen) >= 300 then
            api.wait(1.0)
            api.remember("qbx_ev_open_ts", tostring(math.floor(api.time())))
            S.sendGameEvent("MineEventsOpen")
        end
    end
end)

-- 4. Lightweight W Service Track Stats Reporter (Cash, Zone, Gems, Dice, Scrolls only — zero inventory flood)
local function hasAnyActiveSetting()
    return config.AutoTapRocks == true
        or config.AutoTakeChest == true
        or config.AutoCompleteTutorial == true
        or config.AutoSellOres == true
        or config.AutoSellJunk == true
        or config.AutoSellUnits == true
        or config.AutoEquipBestMiners == true
        or config.AutoEquipBestAces == true
        or config.AutoBuyPickaxes == true
        or config.AutoEquipBestPickaxes == true
        or config.UpgradeDamage == true
        or config.UpgradeWalkSpeed == true
        or config.UpgradeMiningSpeed == true
        or config.AutoRollMutation == true
        or config.AutoRollEnchant == true
        or config.AutoEquipBestEnchants == true
        or config.AutoResearch == true
        or config.AutoUpgradeTapPower == true
        or config.AutoBuyMinerSlots == true
        or config.AutoUnlockBestZone == true
        or config.AutoColossusMaxLevel == true
        or config.AutoEquipBestGear == true
        or config.AutoClaimRewards == true
        or config.AutoClaimIndexRewards == true
        or config.AutoEventClaim == true
        or config.AutoRedeemCodes == true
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

    local okOpen, attrOpen = pcall(api.get_attribute, S.lp, "MineTradeOpen")
    local okPolicy, attrPolicy = pcall(api.get_attribute, S.lp, "PolicyNoPaidTrading")
    local tradeUnlocked = (okOpen and attrOpen == true)
        or (not okOpen and mg.TradeUnlocked == true)
    if okPolicy and attrPolicy == true then
        tradeUnlocked = false
    end

    S.setStat("Zone", zoneStr)
    S.setStat("ZoneNum", zoneNum)
    S.setStat("TradeStatus", tradeUnlocked and "Unlocked" or "Locked")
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
        api.wait(20.0)
        pcall(updateWsrbTrackStats)
    end
end)

-- 5. Strict Join Handshake Gate: wait for PlayerData & ConfirmLoad before starting automation loops
local waitReadyStart = api.now()
while not (S.dataReady and S.handshakeDone) and (api.now() - waitReadyStart) < 30.0 do
    api.wait(0.25)
end
pcall(updateWsrbTrackStats)

-- 6. Execution Loops (Fast Tap Loop with human-like jitter + Slow Automation Coordinator + Gentle Anti-Idle)
api.spawn(function()
    while true do
        api.wait(540)
        if not S.sellTravelActive then
            local pos = api.position()
            if pos then
                local yaw = ((api.now() % 6) - 3) * 0.5
                pcall(api.face, vector.create(pos.x + math.cos(yaw), pos.y, pos.z + math.sin(yaw)))
            end
        end
    end
end)

api.spawn(function()
    while true do
        pcall(F.stepSlow)
        api.wait(F.isFreshBootstrapNeeded() and 2.5 or 3.5)
    end
end)

while true do
    if config.AutoTapRocks == true then
        pcall(F.stepFast)
        local tapDelay = math.max(0.85, math.min(5, tonumber(config.TapInterval) or 2.0))
        local jitter = ((api.now() * 1000) % 7) * 0.01
        api.wait(tapDelay + jitter)
    elseif F.isFreshBootstrapNeeded() then
        pcall(F.stepFast)
        api.wait(0.9)
    else
        api.wait(15.0)
    end
end
