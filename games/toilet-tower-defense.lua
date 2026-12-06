--[[
    QUANTUMBLOXHUB — Toilet Tower Defense Module
    Terisolasi penuh untuk Toilet Tower Defense (PlaceId: 13775256536 / GameId: 4778845442).
    Mendukung pemanggilan via router main.lua (M.init(ctx)) maupun standalone loadstring.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local LOBBY_PLACE_ID = 13775256536

local M = {}

function M.init(ctx)
    ctx = ctx or {}
    local STATE = ctx.STATE
    local UI = ctx.UI
    local WindUI = ctx.WindUI

    if not STATE then
        local initLifecycle = loadstring(game:HttpGet(BASE_URL .. "/core/lifecycle.lua?t=" .. tostring(os.time())))()
        STATE = initLifecycle(_G.STATE)
    end
    if not UI then
        UI = loadstring(game:HttpGet(BASE_URL .. "/core/ui.lua?t=" .. tostring(os.time())))()
    end
    if not WindUI then
        WindUI = UI.loadWindUI()
    end
    UI.attachNotify(STATE, WindUI)

    local HUB_VERSION = ctx.version or "v1.1.1"

    -- State & konfigurasi terisolasi khusus Toilet Tower Defense
    STATE.ttd = STATE.ttd or {}
    local ttd = STATE.ttd
    ttd.fps = ttd.fps or 0
    ttd.ping = ttd.ping or 0
    ttd.players = ttd.players or 0
    ttd.autoFarm = ttd.autoFarm == true
    ttd.autoPlace = ttd.autoPlace == true
    ttd.autoUpgrade = ttd.autoUpgrade == true
    ttd.autoSkip = ttd.autoSkip == true
    ttd.autoNext = ttd.autoNext == true
    ttd.autoClaim = ttd.autoClaim == true
    ttd.antiAfk = ttd.antiAfk == true
    ttd.unitSlot = ttd.unitSlot or "Slot 1"
    ttd.unitName = ttd.unitName or ""
    ttd.placeMode = ttd.placeMode or "Around Character"
    ttd.placeRadius = ttd.placeRadius or 12
    ttd.maxUnits = ttd.maxUnits or 12
    ttd.upgradePriority = ttd.upgradePriority or "Lowest Level"
    ttd.maxUpgradeLevel = ttd.maxUpgradeLevel or 6
    ttd.loopDelay = ttd.loopDelay or 0.8

    local cfg = STATE.cfg or {}
    STATE.cfg = cfg
    cfg.hidePlayers = cfg.hidePlayers == true
    cfg.potato = cfg.potato == true
    cfg.boostFps = cfg.boostFps == true

    -- Run tokens untuk mencegah race condition & zombie loop saat toggle ON/OFF
    local farmToken, placeToken, upgradeToken, nextToken, claimToken = 0, 0, 0, 0, 0

    local Window = UI.createWindow(STATE, WindUI, {
        title = "QUANTUMBLOXHUB",
        author = "Toilet Tower Defense",
        version = HUB_VERSION,
    })

    -- ============================================================
    -- Adapter Remote & State TTD (Aman di Lobby maupun Match)
    -- ============================================================
    local remoteCache = { scannedAt = 0, count = 0, map = {} }
    local actionBackoff = {} -- [key] = { fails = n, nextAt = os.clock() }
    local cachedUnitFolder = nil

    local REMOTE_PATTERNS = {
        place = { "placeunit", "place_unit", "place", "spawnunit" },
        upgrade = { "upgradeunit", "upgrade_unit", "upgrade" },
        sell = { "sellunit", "sell_unit", "sell" },
        skip = { "skipwave", "voteskip", "skip_wave", "skip" },
        replay = { "votereplay", "replay", "playagain", "votenext", "nextmatch", "restart" },
        claim = { "claim", "daily", "quest", "reward" },
    }

    local function discoverRemotes(force)
        local now = os.clock()
        -- Scan maksimal tiap 30 detik agar tidak membebani memori/CPU dengan GetDescendants()
        if not force and remoteCache.scannedAt > 0 and (now - remoteCache.scannedAt) < 30 then
            return remoteCache
        end
        remoteCache.scannedAt = now
        remoteCache.map = {}
        remoteCache.count = 0

        pcall(function()
            for _, obj in ipairs(ReplicatedStorage:GetDescendants()) do
                if obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction") then
                    remoteCache.count = remoteCache.count + 1
                    local lower = string.lower(obj.Name)
                    for key, patterns in pairs(REMOTE_PATTERNS) do
                        if not remoteCache.map[key] then
                            for _, pat in ipairs(patterns) do
                                if lower == pat or lower:find(pat, 1, true) then
                                    remoteCache.map[key] = obj
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end)

        return remoteCache
    end

    local function isActionCoolingDown(key)
        local b = actionBackoff[key]
        return b and os.clock() < b.nextAt
    end

    local function recordActionResult(key, ok)
        if ok then
            actionBackoff[key] = nil
            return
        end
        local b = actionBackoff[key] or { fails = 0, nextAt = 0 }
        b.fails = math.min(b.fails + 1, 6)
        local delay = math.min(2 ^ b.fails, 30) -- 2s, 4s, 8s, 16s, 30s max backoff
        b.nextAt = os.clock() + delay
        actionBackoff[key] = b
    end

    local function invokeOrFire(key, remote, ...)
        if not remote or not remote.Parent then
            recordActionResult(key, false)
            return false, "remote missing"
        end
        if isActionCoolingDown(key) then
            return false, "cooldown"
        end
        local args = { ... }
        if remote:IsA("RemoteEvent") then
            local ok, err = pcall(function()
                remote:FireServer(table.unpack(args))
            end)
            recordActionResult(key, ok)
            return ok, err
        elseif remote:IsA("RemoteFunction") then
            local ok, res = pcall(function()
                return remote:InvokeServer(table.unpack(args))
            end)
            recordActionResult(key, ok)
            return ok, res
        end
        recordActionResult(key, false)
        return false, "unsupported remote"
    end

    local function readNumericAttrOrStat(names)
        for _, name in ipairs(names) do
            local attr = LocalPlayer:GetAttribute(name)
            if type(attr) == "number" then
                return attr
            end
        end
        local ls = LocalPlayer:FindFirstChild("leaderstats")
        if ls then
            for _, name in ipairs(names) do
                local valObj = ls:FindFirstChild(name)
                if valObj and type(valObj.Value) == "number" then
                    return valObj.Value
                end
            end
        end
        for _, name in ipairs(names) do
            local attr = ReplicatedStorage:GetAttribute(name)
            if type(attr) == "number" then
                return attr
            end
        end
        return nil
    end

    local function isInLobby()
        return game.PlaceId == LOBBY_PLACE_ID
    end

    local function getOwnedUnits()
        local units = {}
        local uid = LocalPlayer.UserId
        local uname = LocalPlayer.Name

        if not cachedUnitFolder or not cachedUnitFolder.Parent then
            cachedUnitFolder = nil
            local folders = { "Units", "Towers", "PlacedUnits", "Troops" }
            for _, fname in ipairs(folders) do
                local f = Workspace:FindFirstChild(fname)
                if f then
                    cachedUnitFolder = f
                    break
                end
            end
        end

        if not cachedUnitFolder then
            return units
        end

        for _, unit in ipairs(cachedUnitFolder:GetChildren()) do
            local ok, ownerRaw, lvl, pos = pcall(function()
                local ownerAttr = unit:GetAttribute("Owner") or unit:GetAttribute("Player") or unit:GetAttribute("UserId")
                local ownerVal = unit:FindFirstChild("Owner") or unit:FindFirstChild("Player")
                local raw = ownerAttr or (ownerVal and ownerVal.Value)
                local l = unit:GetAttribute("Level")
                    or unit:GetAttribute("Upgrade")
                    or (unit:FindFirstChild("Level") and unit.Level.Value)
                    or 1
                local p = (unit:IsA("Model") and unit:GetPivot().Position)
                    or (unit:IsA("BasePart") and unit.Position)
                    or Vector3.zero
                return raw, l, p
            end)
            if ok and (ownerRaw == uid or ownerRaw == uname or ownerRaw == LocalPlayer) then
                table.insert(units, {
                    instance = unit,
                    level = tonumber(lvl) or 1,
                    pos = pos,
                })
            end
        end
        return units
    end

    local function computePlaceCFrame()
        local basePos = ttd.savedSpot
        if not basePos or ttd.placeMode == "Around Character" then
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            if hrp then
                basePos = hrp.Position
            end
        end
        if not basePos then
            basePos = Vector3.new(0, 5, 0)
        end

        local angle = math.random() * math.pi * 2
        local dist = math.random() * math.max(2, tonumber(ttd.placeRadius) or 12)
        local target = basePos + Vector3.new(math.cos(angle) * dist, 0, math.sin(angle) * dist)

        -- Raycast ke bawah agar posisi menempel di lantai/ground valid
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        if LocalPlayer.Character then
            params.FilterDescendantsInstances = { LocalPlayer.Character }
        end
        local hit = Workspace:Raycast(target + Vector3.new(0, 20, 0), Vector3.new(0, -60, 0), params)
        if hit then
            target = hit.Position
        end
        return CFrame.new(target)
    end

    local function getSelectedSlotIndex()
        local num = tonumber(string.match(tostring(ttd.unitSlot or "Slot 1"), "%d+"))
        return math.clamp(num or 1, 1, 6)
    end

    -- ============================================================
    -- Tab 1: Dashboard
    -- ============================================================
    local TabDashboard = Window:Tab({
        Title = "Dashboard",
        Icon = "layout-dashboard",
    })

    TabDashboard:Section({ Title = "Live Telemetry", Icon = "activity" })

    local Stat = {}
    local statOrder = { "mode", "wave", "cash", "remotes", "fps", "ping", "players", "identity" }
    local statTitles = {
        mode = "Game Mode",
        wave = "Current Wave",
        cash = "Match Cash",
        remotes = "Remote Adapter",
        fps = "Frame Rate",
        ping = "Network Latency",
        players = "Server Population",
        identity = "Player Account",
    }

    for _, key in ipairs(statOrder) do
        Stat[key] = TabDashboard:Paragraph({
            Title = statTitles[key],
            Desc = "Loading…",
        })
    end

    TabDashboard:Section({ Title = "Quick Guide", Icon = "book-open" })
    TabDashboard:Paragraph({
        Title = "Controls & Isolation",
        Desc = "Press RightShift to toggle the UI. Toilet Tower Defense runs in its own isolated module (PlaceId 13775256536 / Universe 4778845442) with zero impact on Own A World.",
    })

    -- ============================================================
    -- Tab 2: Match & Farm
    -- ============================================================
    local TabMatch = Window:Tab({
        Title = "Match & Farm",
        Icon = "swords",
    })

    local TtdStatus
    local function setTtdStatus(text)
        pcall(function()
            if TtdStatus then
                TtdStatus:SetDesc(text)
            end
        end)
    end

    TabMatch:Section({ Title = "Master Automation", Icon = "play" })

    local startFarmLoop
    local startPlaceLoop
    local startUpgradeLoop
    local startNextLoop
    local startClaimLoop

    local function stopAllAutomation()
        farmToken = farmToken + 1
        placeToken = placeToken + 1
        upgradeToken = upgradeToken + 1
        nextToken = nextToken + 1
        claimToken = claimToken + 1
        ttd.autoFarm = false
        ttd.autoPlace = false
        ttd.autoUpgrade = false
        ttd.autoSkip = false
        ttd.autoNext = false
        ttd.autoClaim = false
        setTtdStatus("Idle — all TTD automation stopped cleanly.")
    end

    TabMatch:Toggle({
        Title = "Auto Farm (Match Loop)",
        Desc = "Master switch — coordinates Auto Place, Auto Upgrade, Auto Skip & Auto Next in matches",
        Value = ttd.autoFarm,
        Flag = "ttd_auto_farm",
        Callback = function(state)
            ttd.autoFarm = state
            farmToken = farmToken + 1
            if state then
                startFarmLoop(farmToken)
            else
                setTtdStatus("Auto Farm disabled.")
            end
            STATE.notify("Toilet Tower Defense", "Auto Farm " .. (state and "Enabled" or "Disabled"))
        end,
    })

    TabMatch:Slider({
        Title = "Loop Interval",
        Desc = "Delay (seconds) between automation cycles",
        Value = { Min = 0.3, Max = 3.0, Default = ttd.loopDelay },
        Step = 0.1,
        Flag = "ttd_loop_delay",
        Callback = function(value)
            ttd.loopDelay = value
        end,
    })

    TabMatch:Section({ Title = "Auto Place Unit", Icon = "plus-square" })

    TabMatch:Dropdown({
        Title = "Unit Hotbar Slot",
        Desc = "Select which unit slot (1-6) to place automatically",
        Values = { "Slot 1", "Slot 2", "Slot 3", "Slot 4", "Slot 5", "Slot 6" },
        Value = ttd.unitSlot,
        Flag = "ttd_unit_slot",
        Callback = function(selected)
            if type(selected) == "table" then
                selected = selected[1]
            end
            ttd.unitSlot = tostring(selected or "Slot 1")
        end,
    })

    TabMatch:Input({
        Title = "Unit Name (Optional)",
        Desc = "Leave blank to use slot index, or type exact unit ID/name if required",
        Value = ttd.unitName,
        Placeholder = "e.g. Cameraman",
        Flag = "ttd_unit_name",
        Callback = function(value)
            ttd.unitName = tostring(value or "")
        end,
    })

    TabMatch:Dropdown({
        Title = "Placement Mode",
        Desc = "Where units should be placed",
        Values = { "Around Character", "Saved Spot" },
        Value = ttd.placeMode,
        Flag = "ttd_place_mode",
        Callback = function(selected)
            if type(selected) == "table" then
                selected = selected[1]
            end
            ttd.placeMode = tostring(selected or "Around Character")
        end,
    })

    TabMatch:Slider({
        Title = "Placement Radius",
        Desc = "Spread radius (studs) around target position",
        Value = { Min = 4, Max = 30, Default = ttd.placeRadius },
        Step = 1,
        Flag = "ttd_place_radius",
        Callback = function(value)
            ttd.placeRadius = value
        end,
    })

    TabMatch:Slider({
        Title = "Max Placed Units",
        Desc = "Stop placing once you own this many units",
        Value = { Min = 1, Max = 25, Default = ttd.maxUnits },
        Step = 1,
        Flag = "ttd_max_units",
        Callback = function(value)
            ttd.maxUnits = value
        end,
    })

    local SpotInfo = TabMatch:Paragraph({
        Title = "Saved Placement Spot",
        Desc = ttd.savedSpot
            and string.format("Locked: (%.1f, %.1f, %.1f)", ttd.savedSpot.X, ttd.savedSpot.Y, ttd.savedSpot.Z)
            or "Not set (uses character position)",
    })

    TabMatch:Button({
        Title = "Set Place Spot",
        Desc = "Lock your current position as the placement anchor",
        Callback = function()
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            if hrp then
                ttd.savedSpot = hrp.Position
                ttd.placeMode = "Saved Spot"
                local msg = string.format("Locked: (%.1f, %.1f, %.1f)", hrp.Position.X, hrp.Position.Y, hrp.Position.Z)
                pcall(function() SpotInfo:SetDesc(msg) end)
                STATE.notify("TTD Spot", msg)
            else
                STATE.notify("TTD Spot", "Character not spawned yet.")
            end
        end,
    })

    TabMatch:Button({
        Title = "Clear Place Spot",
        Desc = "Reset saved placement anchor",
        Callback = function()
            ttd.savedSpot = nil
            pcall(function() SpotInfo:SetDesc("Not set (uses character position)") end)
            STATE.notify("TTD Spot", "Placement spot cleared.")
        end,
    })

    TabMatch:Toggle({
        Title = "Auto Place Unit",
        Desc = "Automatically places units in matches up to Max Placed Units",
        Value = ttd.autoPlace,
        Flag = "ttd_auto_place",
        Callback = function(state)
            ttd.autoPlace = state
            placeToken = placeToken + 1
            if state then
                startPlaceLoop(placeToken)
            end
            STATE.notify("Auto Place", state and "Enabled" or "Disabled")
        end,
    })

    TabMatch:Section({ Title = "Auto Upgrade", Icon = "arrow-up-circle" })

    TabMatch:Dropdown({
        Title = "Upgrade Priority",
        Desc = "Order to upgrade your placed units",
        Values = { "Lowest Level", "Nearest First" },
        Value = ttd.upgradePriority,
        Flag = "ttd_upgrade_priority",
        Callback = function(selected)
            if type(selected) == "table" then
                selected = selected[1]
            end
            ttd.upgradePriority = tostring(selected or "Lowest Level")
        end,
    })

    TabMatch:Slider({
        Title = "Max Upgrade Level",
        Desc = "Target maximum upgrade tier per unit",
        Value = { Min = 1, Max = 10, Default = ttd.maxUpgradeLevel },
        Step = 1,
        Flag = "ttd_max_upgrade",
        Callback = function(value)
            ttd.maxUpgradeLevel = value
        end,
    })

    TabMatch:Toggle({
        Title = "Auto Upgrade",
        Desc = "Automatically upgrades your placed units when eligible",
        Value = ttd.autoUpgrade,
        Flag = "ttd_auto_upgrade",
        Callback = function(state)
            ttd.autoUpgrade = state
            upgradeToken = upgradeToken + 1
            if state then
                startUpgradeLoop(upgradeToken)
            end
            STATE.notify("Auto Upgrade", state and "Enabled" or "Disabled")
        end,
    })

    TabMatch:Section({ Title = "Auto Next & Utilities", Icon = "fast-forward" })

    TabMatch:Toggle({
        Title = "Auto Skip Wave",
        Desc = "Automatically votes/skips waves during matches",
        Value = ttd.autoSkip,
        Flag = "ttd_auto_skip",
        Callback = function(state)
            ttd.autoSkip = state
            nextToken = nextToken + 1
            if state or ttd.autoNext then
                startNextLoop(nextToken)
            end
            STATE.notify("Auto Skip Wave", state and "Enabled" or "Disabled")
        end,
    })

    TabMatch:Toggle({
        Title = "Auto Next / Replay Match",
        Desc = "Automatically votes Replay / Next Match when a round finishes",
        Value = ttd.autoNext,
        Flag = "ttd_auto_next",
        Callback = function(state)
            ttd.autoNext = state
            nextToken = nextToken + 1
            if state or ttd.autoSkip then
                startNextLoop(nextToken)
            end
            STATE.notify("Auto Next", state and "Enabled" or "Disabled")
        end,
    })

    TabMatch:Toggle({
        Title = "Auto Claim Rewards",
        Desc = "Periodically claims daily/quest rewards when in Lobby",
        Value = ttd.autoClaim,
        Flag = "ttd_auto_claim",
        Callback = function(state)
            ttd.autoClaim = state
            claimToken = claimToken + 1
            if state then
                startClaimLoop(claimToken)
            end
            STATE.notify("Auto Claim", state and "Enabled" or "Disabled")
        end,
    })

    local afkConn = nil
    local function setAntiAfk(enabled)
        ttd.antiAfk = enabled == true
        if afkConn then
            pcall(function() afkConn:Disconnect() end)
            afkConn = nil
        end
        if ttd.antiAfk then
            local ok, VirtualUser = pcall(function()
                return game:GetService("VirtualUser")
            end)
            if ok and VirtualUser and LocalPlayer.Idled then
                afkConn = STATE.connect(LocalPlayer.Idled, function()
                    if not STATE.alive() or not ttd.antiAfk then
                        return
                    end
                    pcall(function()
                        VirtualUser:CaptureController()
                        VirtualUser:ClickButton2(Vector2.new())
                    end)
                end)
            end
        end
    end

    TabMatch:Toggle({
        Title = "Anti-AFK",
        Desc = "Prevents idle disconnect while waiting in Lobby or endless matches",
        Value = ttd.antiAfk,
        Flag = "ttd_anti_afk",
        Callback = function(state)
            setAntiAfk(state)
            STATE.notify("Toilet Tower Defense", "Anti-AFK " .. (state and "Enabled" or "Disabled"))
        end,
    })

    if ttd.antiAfk then
        setAntiAfk(true)
    end

    TabMatch:Section({ Title = "Live Status", Icon = "radio" })
    TtdStatus = TabMatch:Paragraph({
        Title = "Automation Status",
        Desc = "Idle — enable Auto Farm or individual toggles to begin.",
    })

    -- ============================================================
    -- Engine Loops (Token-Guarded & Cleanup-Safe)
    -- ============================================================
    local function stepPlaceOnce()
        if isInLobby() then
            setTtdStatus("In Lobby — waiting for match to start Auto Place.")
            return
        end
        local remotes = discoverRemotes(false).map
        if not remotes.place then
            setTtdStatus("Place remote not found in this place.")
            return
        end
        local owned = getOwnedUnits()
        if #owned >= (tonumber(ttd.maxUnits) or 12) then
            return
        end
        local unitArg = (ttd.unitName ~= "" and ttd.unitName) or getSelectedSlotIndex()
        local cf = computePlaceCFrame()
        setTtdStatus("Placing unit (" .. tostring(unitArg) .. ")…")
        invokeOrFire("place", remotes.place, unitArg, cf)
    end

    local function stepUpgradeOnce()
        if isInLobby() then
            return
        end
        local remotes = discoverRemotes(false).map
        if not remotes.upgrade then
            return
        end
        local owned = getOwnedUnits()
        if #owned == 0 then
            return
        end

        local maxLvl = tonumber(ttd.maxUpgradeLevel) or 6
        local eligible = {}
        for _, u in ipairs(owned) do
            if u.level < maxLvl then
                table.insert(eligible, u)
            end
        end
        if #eligible == 0 then
            return
        end

        if ttd.upgradePriority == "Nearest First" then
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local ref = hrp and hrp.Position or Vector3.zero
            table.sort(eligible, function(a, b)
                return (a.pos - ref).Magnitude < (b.pos - ref).Magnitude
            end)
        else
            table.sort(eligible, function(a, b)
                return a.level < b.level
            end)
        end

        local target = eligible[1]
        if target and target.instance and target.instance.Parent then
            setTtdStatus(string.format("Upgrading %s (Lv %d)…", target.instance.Name, target.level))
            invokeOrFire("upgrade", remotes.upgrade, target.instance)
        end
    end

    local function stepNextOnce()
        if isInLobby() then
            return
        end
        local remotes = discoverRemotes(false).map
        if (ttd.autoSkip or ttd.autoFarm) and remotes.skip then
            invokeOrFire("skip", remotes.skip)
        end
        if (ttd.autoNext or ttd.autoFarm) and remotes.replay then
            invokeOrFire("replay", remotes.replay)
        end
    end

    startFarmLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and ttd.autoFarm and token == farmToken do
                if isInLobby() then
                    setTtdStatus("Auto Farm active (In Lobby — waiting for match).")
                else
                    pcall(stepPlaceOnce)
                    if not (STATE.alive() and ttd.autoFarm and token == farmToken) then break end
                    pcall(stepUpgradeOnce)
                    if not (STATE.alive() and ttd.autoFarm and token == farmToken) then break end
                    pcall(stepNextOnce)
                end
                task.wait(math.max(0.3, tonumber(ttd.loopDelay) or 0.8))
            end
        end)
    end

    startPlaceLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and ttd.autoPlace and token == placeToken do
                if not ttd.autoFarm then
                    pcall(stepPlaceOnce)
                end
                task.wait(math.max(0.4, tonumber(ttd.loopDelay) or 0.8))
            end
        end)
    end

    startUpgradeLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and ttd.autoUpgrade and token == upgradeToken do
                if not ttd.autoFarm then
                    pcall(stepUpgradeOnce)
                end
                task.wait(math.max(0.4, tonumber(ttd.loopDelay) or 0.8))
            end
        end)
    end

    startNextLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and (ttd.autoSkip or ttd.autoNext) and token == nextToken do
                if not ttd.autoFarm then
                    pcall(stepNextOnce)
                end
                task.wait(1.5)
            end
        end)
    end

    startClaimLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and ttd.autoClaim and token == claimToken do
                local remotes = discoverRemotes(false).map
                if remotes.claim then
                    setTtdStatus("Checking claimable rewards…")
                    invokeOrFire("claim", remotes.claim)
                end
                task.wait(5.0)
            end
        end)
    end

    -- ============================================================
    -- Tab 3: Changelogs
    -- ============================================================
    local TabChangelog = Window:Tab({
        Title = "Changelogs",
        Icon = "scroll-text",
    })

    local TTD_CHANGELOGS = {
        {
            version = "v1.1.1",
            date = "2026-12-06",
            items = {
                "Hardened all TTD loops with pcall guards and exponential backoff (2s..30s) on failed remote calls",
                "Reduced ReplicatedStorage/Workspace scan frequency & cached unit folder to lower memory/CPU usage",
                "Logo fetch now caches once per session so slow HTTP never retries repeatedly",
            },
        },
        {
            version = "v1.1.0",
            date = "2026-12-06",
            items = {
                "Added Auto Farm (Match Loop) master switch",
                "Added Auto Place Unit (Slot 1-6, Saved Spot / Around Character, Radius & Max Units)",
                "Added Auto Upgrade (Lowest Level / Nearest First priority & Max Level)",
                "Added Auto Skip Wave, Auto Next / Replay Match, and Auto Claim Rewards",
                "Token-guarded loops & clean unload to prevent zombie threads",
            },
        },
        {
            version = "v1.0.0",
            date = "2026-12-06",
            items = {
                "Initial isolated Toilet Tower Defense module",
                "Auto-detection for Lobby (13775256536) & Match sub-places (Universe 4778845442)",
                "Live Telemetry Dashboard + Anti-AFK + Common Performance Settings",
            },
        },
    }

    for i, log in ipairs(TTD_CHANGELOGS) do
        TabChangelog:Section({
            Title = log.version .. "  •  " .. log.date .. (i == 1 and "  (Latest)" or ""),
            Icon = i == 1 and "sparkles" or "history",
        })
        local lines = {}
        for _, item in ipairs(log.items) do
            table.insert(lines, "• " .. item)
        end
        TabChangelog:Paragraph({
            Title = i == 1 and "What's New" or "Changes",
            Desc = table.concat(lines, "\n"),
        })
    end

    -- ============================================================
    -- Tab 4: Settings
    -- ============================================================
    local TabSettings = Window:Tab({
        Title = "Settings",
        Icon = "settings",
    })
    UI.attachCommonSettings(TabSettings, Window, STATE, cfg)

    -- ============================================================
    -- Telemetry & Cleanup
    -- ============================================================
    local frames = 0
    local lastSample = os.clock()
    STATE.connect(RunService.RenderStepped, function()
        frames = frames + 1
        local now = os.clock()
        local elapsed = now - lastSample
        if elapsed >= 1 then
            ttd.fps = math.floor(frames / elapsed + 0.5)
            frames = 0
            lastSample = now
        end
    end)

    local function readPing()
        local ok, value = pcall(function()
            return Stats.Network.ServerStatsItem["Data Ping"]:GetValueString()
        end)
        if ok and value then
            local num = string.match(tostring(value), "([%d%.]+)")
            local n = num and tonumber(num)
            if n then
                return math.floor(n + 0.5)
            end
        end
        return 0
    end

    local function updateStats()
        ttd.players = #Players:GetPlayers()
        ttd.ping = readPing()

        local modeText = isInLobby()
            and ("Lobby (PlaceId " .. tostring(game.PlaceId) .. ")")
            or ("Match / Sub-Place (PlaceId " .. tostring(game.PlaceId) .. ")")

        local wave = readNumericAttrOrStat({ "Wave", "CurrentWave" })
        local cash = readNumericAttrOrStat({ "Cash", "Money", "Coins", "Gems" })
        local remInfo = discoverRemotes(false)

        local identity = LocalPlayer.Name
        if LocalPlayer.DisplayName and LocalPlayer.DisplayName ~= LocalPlayer.Name then
            identity = string.format("%s (%s)", LocalPlayer.DisplayName, LocalPlayer.Name)
        end

        if Stat.mode then
            local fpsLabel = ttd.fps >= 50 and "Smooth" or (ttd.fps >= 30 and "Stable" or "Low")
            local pingLabel = ttd.ping <= 90 and "Optimal" or (ttd.ping <= 160 and "Moderate" or "High")
            Stat.mode:SetDesc(modeText)
            Stat.wave:SetDesc(wave and tostring(wave) or (isInLobby() and "N/A (Lobby)" or "Waiting…"))
            Stat.cash:SetDesc(cash and tostring(cash) or "—")
            Stat.remotes:SetDesc(string.format("%d remotes scanned", remInfo.count))
            Stat.fps:SetDesc(string.format("%d FPS  •  %s", ttd.fps, fpsLabel))
            Stat.ping:SetDesc(string.format("%d ms  •  %s", ttd.ping, pingLabel))
            Stat.players:SetDesc(string.format("%d %s in server", ttd.players, ttd.players == 1 and "player" or "players"))
            Stat.identity:SetDesc(identity)
        end
    end

    STATE.spawn(function()
        while STATE.alive() do
            pcall(updateStats)
            task.wait(1)
        end
    end)

    STATE.onCleanup(function()
        stopAllAutomation()
        ttd.savedSpot = nil
        cachedUnitFolder = nil
        table.clear(actionBackoff)
        table.clear(remoteCache.map)
        if afkConn then
            pcall(function() afkConn:Disconnect() end)
            afkConn = nil
        end
    end)

    TabDashboard:Select()
    print(string.format("[QBX] TTD %s initialized PlaceId=%s GameId=%s", HUB_VERSION, tostring(game.PlaceId), tostring(game.GameId)))
end

-- Standalone compatibility: jika dieksekusi langsung tanpa router main.lua
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
