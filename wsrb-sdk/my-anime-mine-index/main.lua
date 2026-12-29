-- QUANTUMBLOXHUB — W Service Native SDK: My Anime Mine Complete Index
-- The main account lends units to one bot at a time, the bot returns them once its Index has them,
-- claims every Index reward and sends the chosen items back.

local S = require("./state")

-- 1. Bind Remotes Immediately Before Any Yield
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
        body = api.json_encode({ username = username, gameId = "my-anime-mine-index" }),
    })
end)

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
    while not S.dataReady do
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

S.log("v1.0.2 started as " .. (F.role == "Main" and "the main account" or "a bot"))
S.phase = "Loading the account data"
pcall(updateStats)
while not (S.dataReady and S.handshakeDone) do
    api.wait(0.25)
end

local lastStatsAt, lastPruneAt, lastError = 0, api.now(), nil
while not S.finished do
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
