--[[
    QUANTUMBLOXHUB — Toilet Tower Defense Module (v2.0.0)
    Terisolasi penuh untuk Toilet Tower Defense (PlaceId: 13775256536 / GameId: 4778845442).
    Mendukung pemanggilan via router main.lua (M.init(ctx)) maupun standalone loadstring.

    Arsitektur Match & Farm:
      - Menggunakan MultiboxFramework.Network (Fire/Invoke) + fallback UI/Remote aman.
      - Auto Play / Start Match (Map, Player Count 1-5, Difficulty Vote: Easy/Medium/Hard/Nightmare/Endless).
      - Auto Place Best Spot (deteksi jalur/waypoint/attacker otomatis, tanpa setting koordinat manual).
      - Auto Upgrade (prioritas Lowest Level / Highest Level / Nearest Path + batas level & wave).
      - Auto Next (Auto Skip Wave + Auto Replay / Next Match saat ResultsGui muncul).
      - Seluruh loop memakai run-token & pcall + exponential backoff agar bebas zombie thread & error spam.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local PathfindingService = game:GetService("PathfindingService")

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

    local HUB_VERSION = ctx.version or "v2.1.3"

    -- State & konfigurasi terisolasi khusus Toilet Tower Defense
    STATE.ttd = STATE.ttd or {}
    local ttd = STATE.ttd
    ttd.fps = ttd.fps or 0
    ttd.ping = ttd.ping or 0
    ttd.players = ttd.players or 0

    -- Match & Farm Config
    ttd.autoFarm = ttd.autoFarm == true
    ttd.autoPlay = ttd.autoPlay == true
    ttd.autoPlace = ttd.autoPlace == true
    ttd.autoUpgrade = ttd.autoUpgrade == true
    ttd.autoSkip = ttd.autoSkip == true
    ttd.autoNext = ttd.autoNext == true
    ttd.autoClaim = ttd.autoClaim == true
    ttd.antiAfk = ttd.antiAfk == true

    ttd.selectedMap = ttd.selectedMap or "ToiletCity"
    ttd.playerCount = tonumber(ttd.playerCount) or 1
    ttd.difficulty = ttd.difficulty or "Easy"
    ttd.unitSlot = ttd.unitSlot or "Auto (Equipped)"
    ttd.maxUnits = tonumber(ttd.maxUnits) or 15
    ttd.upgradePriority = ttd.upgradePriority or "Lowest Level"
    ttd.maxUpgradeLevel = tonumber(ttd.maxUpgradeLevel) or 6
    ttd.upgradeFromWave = tonumber(ttd.upgradeFromWave) or 1
    ttd.loopDelay = tonumber(ttd.loopDelay) or 0.8

    local cfg = STATE.cfg or {}
    STATE.cfg = cfg
    cfg.hidePlayers = cfg.hidePlayers == true
    cfg.potato = cfg.potato == true
    cfg.boostFps = cfg.boostFps == true

    -- Run tokens untuk mencegah race condition & zombie loop saat toggle ON/OFF
    local farmToken, playToken, placeToken, upgradeToken, nextToken, claimToken = 0, 0, 0, 0, 0, 0

    local Window = UI.createWindow(STATE, WindUI, {
        title = "QUANTUMBLOXHUB",
        author = "Toilet Tower Defense",
        version = HUB_VERSION,
    })

    -- ============================================================
    -- MultiboxFramework & Network Adapter (Non-Blocking + Backoff)
    -- ============================================================
    local cachedFramework = nil
    local function getFramework()
        if cachedFramework then
            return cachedFramework
        end
        local mod = ReplicatedStorage:FindFirstChild("MultiboxFramework")
        if not mod then
            return nil
        end
        local ok, fw = pcall(require, mod)
        if ok and type(fw) == "table" and fw.Loaded then
            cachedFramework = fw
            return fw
        end
        return nil
    end

    local actionBackoff = {} -- [key] = { fails = n, nextAt = os.clock() }
    local function isCoolingDown(key)
        local b = actionBackoff[key]
        return b and os.clock() < b.nextAt
    end

    local function recordResult(key, ok)
        if ok then
            actionBackoff[key] = nil
            return
        end
        local b = actionBackoff[key] or { fails = 0, nextAt = 0 }
        b.fails = math.min(b.fails + 1, 5)
        b.nextAt = os.clock() + math.min(2 ^ b.fails, 30)
        actionBackoff[key] = b
    end

    local function hasVerifiedRemote(name)
        local fw = getFramework()
        if not (fw and fw.Network and type(fw.Network.GetIdentifierByName) == "function") then
            return false
        end
        local ok, id = pcall(fw.Network.GetIdentifierByName, name)
        return ok and type(id) == "string" and id ~= "" and not id:find("NilIdentifier", 1, true)
    end

    local function fwFire(key, eventName, ...)
        if isCoolingDown(key) then
            return false, "cooldown"
        end
        local fw = getFramework()
        if not (fw and fw.Network and type(fw.Network.Fire) == "function") then
            recordResult(key, false)
            return false, "network unavailable"
        end
        local args = { ... }
        local ok, err = pcall(function()
            fw.Network.Fire(eventName, table.unpack(args))
        end)
        recordResult(key, ok)
        return ok, err
    end

    local function fwFireSafe(key, eventName, ...)
        if not hasVerifiedRemote(eventName) then
            return false, "unverified remote"
        end
        return fwFire(key, eventName, ...)
    end

    local function fwInvoke(key, funcName, ...)
        if isCoolingDown(key) then
            return false, "cooldown"
        end
        local fw = getFramework()
        if not (fw and fw.Network and type(fw.Network.Invoke) == "function") then
            recordResult(key, false)
            return false, "network unavailable"
        end
        local args = { ... }
        local ok, res = pcall(function()
            return fw.Network.Invoke(funcName, table.unpack(args))
        end)
        recordResult(key, ok)
        return ok, res
    end

    local function isInLobby()
        local fw = getFramework()
        if fw and fw.Universe and type(fw.Universe.PlaceType) == "string" then
            return fw.Universe.PlaceType == "Lobby"
        end
        return game.PlaceId == LOBBY_PLACE_ID
    end

    -- ============================================================
    -- Game State Readers (Aman tanpa WaitForChild tak terbatas)
    -- ============================================================
    local cachedEquippedTroops = {}
    local equippedFetchRunning = false

    local function refreshEquippedTroopsAsync()
        if equippedFetchRunning then
            return
        end
        equippedFetchRunning = true
        STATE.spawn(function()
            local fw = getFramework()
            local list = {}
            if fw and fw.PlrDataHandler and type(fw.PlrDataHandler.GetLocalPlayerData) == "function" then
                pcall(function()
                    local data = fw.PlrDataHandler.GetLocalPlayerData()
                    if type(data) == "table" and type(data.EquippedTroops) == "table" then
                        for _, unitId in ipairs(data.EquippedTroops) do
                            table.insert(list, tostring(unitId))
                        end
                    end
                end)
            end
            if #list > 0 then
                cachedEquippedTroops = list
            end
            equippedFetchRunning = false
        end)
    end

    local function getEquippedTroops()
        if #cachedEquippedTroops == 0 then
            refreshEquippedTroopsAsync()
        end
        return cachedEquippedTroops
    end

    local function getLiftWalkPos(lift)
        if not lift then
            return nil
        end
        local base = lift:FindFirstChild("BasePart") or lift:FindFirstChild("Base")
        if base and base:IsA("BasePart") then
            return base.Position + Vector3.new(0, 3, 0)
        end
        local area = lift:FindFirstChild("Area")
        if area and area:IsA("BasePart") then
            return area.Position - Vector3.new(0, 5, 0)
        end
        local anyPart = lift:FindFirstChildWhichIsA("BasePart", true)
        if anyPart then
            return anyPart.Position + Vector3.new(0, 3, 0)
        end
        return nil
    end

    local function collectActiveLifts()
        local list = {}
        local seen = {}
        local nw = Workspace:FindFirstChild("NewWorlds")
        if nw then
            for _, d in ipairs(nw:GetDescendants()) do
                local mapId = d:GetAttribute("Map")
                if type(mapId) == "string" and mapId ~= "" then
                    local pos = getLiftWalkPos(d)
                    if pos and pos.Y > -50 and not seen[d] then
                        seen[d] = true
                        table.insert(list, { instance = d, mapId = mapId, pos = pos })
                    end
                end
            end
        end
        if #list == 0 then
            local lifts = Workspace:FindFirstChild("Lifts")
            if lifts then
                for _, lift in ipairs(lifts:GetChildren()) do
                    local mapId = lift:GetAttribute("Map") or lift.Name
                    local pos = getLiftWalkPos(lift)
                    if type(mapId) == "string" and mapId ~= "" and pos and pos.Y > -50 and not seen[lift] then
                        seen[lift] = true
                        table.insert(list, { instance = lift, mapId = mapId, pos = pos })
                    end
                end
            end
        end
        return list
    end

    local function getAvailableMaps()
        local maps = {}
        local seen = {}
        for _, entry in ipairs(collectActiveLifts()) do
            if not seen[entry.mapId] then
                seen[entry.mapId] = true
                table.insert(maps, entry.mapId)
            end
        end
        table.sort(maps)
        if #maps == 0 then
            maps = { "ToiletCity", "ToiletHQ", "Desert", "CameramanHQ", "PalmParadise", "ToiletLab", "ToiletFortress", "ApocalypseMap" }
        end
        return maps
    end

    local function parseCurrencyText(txt)
        if type(txt) ~= "string" then
            return nil
        end
        local clean = txt:gsub(",", ""):gsub("%$", "")
        local num = tonumber(string.match(clean, "(%d+%.?%d*)"))
        return num
    end

    local function readMatchCash()
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if pg then
            local matchGui = pg:FindFirstChild("Match")
            if matchGui then
                local mf = matchGui:FindFirstChild("MoneyFrame")
                if mf then
                    for _, d in ipairs(mf:GetDescendants()) do
                        if d:IsA("TextLabel") and d.Text:find("%$") then
                            local v = parseCurrencyText(d.Text)
                            if v then return v end
                        end
                    end
                end
            end
        end
        local attr = LocalPlayer:GetAttribute("Money") or LocalPlayer:GetAttribute("Cash")
        return type(attr) == "number" and attr or nil
    end

    local function readMatchWave()
        if isInLobby() then
            return nil
        end
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        local matchGui = pg and pg:FindFirstChild("Match")
        if matchGui then
            for _, d in ipairs(matchGui:GetDescendants()) do
                if d:IsA("TextLabel") and d.Visible then
                    local w = string.match(d.Text, "^[Ww]ave%s*(%d+)")
                    if w then
                        return tonumber(w)
                    end
                end
            end
        end
        local attr = ReplicatedStorage:GetAttribute("Wave") or ReplicatedStorage:GetAttribute("CurrentWave")
        return type(attr) == "number" and attr or nil
    end

    local function fireGuiButton(btn)
        if not btn or not btn:IsA("GuiButton") or not btn.Visible then
            return false
        end
        if type(firesignal) == "function" then
            local ok = pcall(function()
                firesignal(btn.Activated)
            end)
            if ok then return true end
        end
        return false
    end

    -- ============================================================
    -- Unit & Best Spot Placement Engine (Tanpa Setting Manual)
    -- ============================================================
    local cachedTroopsFolder = nil
    local function getOwnedUnits()
        local units = {}
        local uid = LocalPlayer.UserId
        local uname = LocalPlayer.Name

        if not cachedTroopsFolder or not cachedTroopsFolder.Parent then
            cachedTroopsFolder = Workspace:FindFirstChild("Troops")
                or Workspace:FindFirstChild("Units")
                or Workspace:FindFirstChild("PlacedUnits")
        end
        if not cachedTroopsFolder then
            return units
        end

        for _, unit in ipairs(cachedTroopsFolder:GetChildren()) do
            local ok, isMine, lvl, pos = pcall(function()
                local ownerAttr = unit:GetAttribute("Owner")
                    or unit:GetAttribute("OwnerId")
                    or unit:GetAttribute("Player")
                    or unit:GetAttribute("UserId")
                local ownerObj = unit:FindFirstChild("Owner") or unit:FindFirstChild("Player")
                local rawOwner = ownerAttr or (ownerObj and ownerObj.Value)
                local mine = (rawOwner == uid or rawOwner == uname or rawOwner == LocalPlayer)

                local l = unit:GetAttribute("Level")
                    or unit:GetAttribute("Upgrade")
                    or (unit:FindFirstChild("Level") and unit.Level.Value)
                    or 1
                local p = (unit:IsA("Model") and unit:GetPivot().Position)
                    or (unit:IsA("BasePart") and unit.Position)
                    or Vector3.zero
                return mine, tonumber(l) or 1, p
            end)
            if ok and isMine then
                table.insert(units, { instance = unit, level = lvl, pos = pos })
            end
        end
        return units
    end

    local function collectPathPoints()
        local points = {}
        local function addFromContainer(container)
            if not container then return end
            for _, d in ipairs(container:GetDescendants()) do
                if d:IsA("BasePart") and (d.Name:match("^%d+$") or d.Name:lower():find("way") or d.Name:lower():find("node") or d.Name:lower():find("path")) then
                    table.insert(points, d.Position)
                end
            end
        end

        -- 1. Cari folder Waypoints / Path di Workspace atau Map aktif
        addFromContainer(Workspace:FindFirstChild("Waypoints"))
        addFromContainer(Workspace:FindFirstChild("Path"))
        if #points == 0 then
            for _, child in ipairs(Workspace:GetChildren()) do
                if child:IsA("Model") or child:IsA("Folder") then
                    local wp = child:FindFirstChild("Waypoints") or child:FindFirstChild("Path") or child:FindFirstChild("Nodes")
                    if wp then
                        addFromContainer(wp)
                        if #points > 0 then break end
                    end
                end
            end
        end

        -- 2. Tambahkan posisi Attackers aktif sebagai referensi jalur real-time
        local attackers = Workspace:FindFirstChild("Attackers")
        if attackers then
            for i, atk in ipairs(attackers:GetChildren()) do
                if i > 8 then break end
                local ok, pos = pcall(function()
                    return atk:IsA("Model") and atk:GetPivot().Position or (atk:IsA("BasePart") and atk.Position)
                end)
                if ok and pos then
                    table.insert(points, pos)
                end
            end
        end

        return points
    end

    local function isSpotFree(candidatePos, ownedUnits)
        for _, u in ipairs(ownedUnits) do
            local dx = candidatePos.X - u.pos.X
            local dz = candidatePos.Z - u.pos.Z
            if (dx * dx + dz * dz) < (3.4 * 3.4) then
                return false
            end
        end
        return true
    end

    local function raycastGround(pos)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        local ignore = {}
        if LocalPlayer.Character then table.insert(ignore, LocalPlayer.Character) end
        if cachedTroopsFolder then table.insert(ignore, cachedTroopsFolder) end
        local atk = Workspace:FindFirstChild("Attackers")
        if atk then table.insert(ignore, atk) end
        params.FilterDescendantsInstances = ignore

        local hit = Workspace:Raycast(pos + Vector3.new(0, 24, 0), Vector3.new(0, -64, 0), params)
        if hit and hit.Normal.Y > 0.65 then
            return hit.Position
        end
        return nil
    end

    -- Memilih titik penempatan terbaik otomatis di sepanjang jalur musuh tanpa input manual
    local function findBestPlaceCFrame(ownedUnits)
        local pathPts = collectPathPoints()
        local anchors = {}

        if #pathPts > 0 then
            -- Prioritaskan titik tengah jalur & tikungan (sebaran merata sepanjang rute)
            local step = math.max(1, math.floor(#pathPts / 6))
            for i = 1, #pathPts, step do
                table.insert(anchors, pathPts[i])
            end
        else
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            table.insert(anchors, hrp and hrp.Position or Vector3.new(0, 5, 0))
        end

        -- Evaluasi kandidat offset di sisi kiri/kanan jalur (jarak 4.5 - 9 studs dari pusat jalur)
        local offsets = { 5, -5, 7.5, -7.5, 10, -10 }
        for _, anchor in ipairs(anchors) do
            for angleIdx = 0, 5 do
                local angle = (angleIdx / 6) * math.pi * 2
                for _, dist in ipairs(offsets) do
                    local probe = anchor + Vector3.new(math.cos(angle) * math.abs(dist), 0, math.sin(angle) * math.abs(dist))
                    local ground = raycastGround(probe)
                    if ground and isSpotFree(ground, ownedUnits) then
                        return CFrame.new(ground)
                    end
                end
            end
        end

        -- Fallback aman di sekitar karakter
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local fallback = (hrp and hrp.Position or Vector3.new(0, 5, 0)) + Vector3.new(math.random(-8, 8), 0, math.random(-8, 8))
        return CFrame.new(raycastGround(fallback) or fallback)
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
    local statOrder = { "mode", "wave", "cash", "equipped", "fps", "ping", "players", "identity" }
    local statTitles = {
        mode = "Game Mode",
        wave = "Current Wave",
        cash = "Match Cash",
        equipped = "Equipped Units",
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

    -- Pilih TabDashboard segera agar konten kanan langsung tampil tanpa menunggu tab lain selesai dibangun
    pcall(function() TabDashboard:Select() end)

    -- ============================================================
    -- Tab 2: Match & Farm (Perombakan Total)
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

    local startFarmLoop, startPlayLoop, startPlaceLoop, startUpgradeLoop, startNextLoop, startClaimLoop

    local function stopAllAutomation()
        farmToken = farmToken + 1
        playToken = playToken + 1
        placeToken = placeToken + 1
        upgradeToken = upgradeToken + 1
        nextToken = nextToken + 1
        claimToken = claimToken + 1
        ttd.autoFarm = false
        ttd.autoPlay = false
        ttd.autoPlace = false
        ttd.autoUpgrade = false
        ttd.autoSkip = false
        ttd.autoNext = false
        ttd.autoClaim = false
        setTtdStatus("Idle — all Match & Farm automation stopped cleanly.")
    end

    -- ---------- 1. Master Automation ----------
    TabMatch:Section({ Title = "Master Automation", Icon = "play" })

    TabMatch:Toggle({
        Title = "Auto Farm (Match Loop)",
        Desc = "Master switch — orchestrates Auto Place Best Spot, Auto Upgrade & Auto Next in matches",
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

    -- ---------- 2. Auto Play / Start + Player Count + Difficulty Vote ----------
    TabMatch:Section({ Title = "Auto Play & Match Setup", Icon = "users" })

    TabMatch:Dropdown({
        Title = "Target Map",
        Desc = "Map used when creating a match from Lobby",
        Values = getAvailableMaps(),
        Value = ttd.selectedMap,
        Flag = "ttd_selected_map",
        Callback = function(selected)
            if type(selected) == "table" then selected = selected[1] end
            ttd.selectedMap = tostring(selected or "ToiletCity")
        end,
    })

    TabMatch:Dropdown({
        Title = "Player Count",
        Desc = "Player limit when starting a match (1 = Solo, 2, 3, etc.)",
        Values = { "1", "2", "3", "4", "5" },
        Value = tostring(ttd.playerCount),
        Flag = "ttd_player_count",
        Callback = function(selected)
            if type(selected) == "table" then selected = selected[1] end
            ttd.playerCount = tonumber(selected) or 1
        end,
    })

    TabMatch:Dropdown({
        Title = "Difficulty Vote",
        Desc = "Difficulty selected for Lobby match & voted inside Match",
        Values = { "Easy", "Medium", "Hard", "Nightmare", "Endless" },
        Value = ttd.difficulty,
        Flag = "ttd_difficulty",
        Callback = function(selected)
            if type(selected) == "table" then selected = selected[1] end
            ttd.difficulty = tostring(selected or "Easy")
        end,
    })

    TabMatch:Toggle({
        Title = "Auto Play / Start Match",
        Desc = "Lobby: creates/starts match with Player Count & Difficulty  |  Match: votes Difficulty",
        Value = ttd.autoPlay,
        Flag = "ttd_auto_play",
        Callback = function(state)
            ttd.autoPlay = state
            playToken = playToken + 1
            if state then
                startPlayLoop(playToken)
            end
            STATE.notify("Auto Play", state and "Enabled" or "Disabled")
        end,
    })

    -- ---------- 3. Auto Place Best Spot ----------
    TabMatch:Section({ Title = "Auto Place Best Spot", Icon = "map-pin" })

    TabMatch:Dropdown({
        Title = "Unit Selection",
        Desc = "Auto cycles your equipped hotbar slots, or pick a specific slot (1-6)",
        Values = { "Auto (Equipped)", "Slot 1", "Slot 2", "Slot 3", "Slot 4", "Slot 5", "Slot 6" },
        Value = ttd.unitSlot,
        Flag = "ttd_unit_slot",
        Callback = function(selected)
            if type(selected) == "table" then selected = selected[1] end
            ttd.unitSlot = tostring(selected or "Auto (Equipped)")
        end,
    })

    TabMatch:Slider({
        Title = "Max Placed Units",
        Desc = "Maximum units to place automatically in a match",
        Value = { Min = 1, Max = 25, Default = ttd.maxUnits },
        Step = 1,
        Flag = "ttd_max_units",
        Callback = function(value)
            ttd.maxUnits = value
        end,
    })

    TabMatch:Toggle({
        Title = "Auto Place Best Spot",
        Desc = "Automatically finds optimal path/ground spots and places units (no manual setup)",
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

    -- ---------- 4. Auto Upgrade ----------
    TabMatch:Section({ Title = "Auto Upgrade", Icon = "arrow-up-circle" })

    TabMatch:Dropdown({
        Title = "Upgrade Priority",
        Desc = "Order to upgrade your placed units",
        Values = { "Lowest Level", "Highest Level", "Nearest Path" },
        Value = ttd.upgradePriority,
        Flag = "ttd_upgrade_priority",
        Callback = function(selected)
            if type(selected) == "table" then selected = selected[1] end
            ttd.upgradePriority = tostring(selected or "Lowest Level")
        end,
    })

    TabMatch:Slider({
        Title = "Max Upgrade Level",
        Desc = "Stop upgrading a unit once it reaches this level",
        Value = { Min = 1, Max = 10, Default = ttd.maxUpgradeLevel },
        Step = 1,
        Flag = "ttd_max_upgrade",
        Callback = function(value)
            ttd.maxUpgradeLevel = value
        end,
    })

    TabMatch:Slider({
        Title = "Upgrade From Wave",
        Desc = "Start upgrading only when current wave reaches this number",
        Value = { Min = 1, Max = 50, Default = ttd.upgradeFromWave },
        Step = 1,
        Flag = "ttd_upgrade_wave",
        Callback = function(value)
            ttd.upgradeFromWave = value
        end,
    })

    TabMatch:Toggle({
        Title = "Auto Upgrade",
        Desc = "Automatically upgrades placed units without spamming when max or low cash",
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

    -- ---------- 5. Auto Next & Utilities ----------
    TabMatch:Section({ Title = "Auto Next & Utilities", Icon = "fast-forward" })

    TabMatch:Toggle({
        Title = "Auto Skip Wave",
        Desc = "Automatically skips waves during matches",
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
        Desc = "Automatically votes Replay / Next Match when Results screen appears",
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
        Desc = "Claims Christmas Pass / Advent rewards periodically in Lobby",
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
        Desc = "Prevents idle disconnect in Lobby or endless matches",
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
    -- Engine Implementations (Safe, Token-Guarded, Backoff-Protected)
    -- ============================================================
    local activeQueueId = nil
    local activeQueueInfo = nil
    local lastLiftMoveAt = 0
    local lastDiffSentForQueue = nil
    local lastStartSentAt = 0

    -- Hubungkan QueueLeaderChanged di thread terpisah & HANYA saat di Lobby,
    -- karena di dalam Match identifier "QueueLeaderChanged" tidak ada dan Fired() akan yield selamanya.
    if isInLobby() then
        STATE.spawn(function()
            local fw = getFramework()
            if fw and fw.Network and type(fw.Network.Fired) == "function" then
                local sig = fw.Network.Fired("QueueLeaderChanged")
                if STATE.alive() and sig and sig.Connect then
                    STATE.connect(sig, function(info)
                        if type(info) == "table" and info.queueLeader == LocalPlayer then
                            activeQueueId = info.queueId
                            activeQueueInfo = info
                        elseif type(info) == "table" and activeQueueId == info.queueId and info.queueLeader ~= LocalPlayer then
                            activeQueueId = nil
                            activeQueueInfo = nil
                        end
                    end)
                end
            end
        end)
    end

    local function findLiftForMap(mapId)
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local origin = hrp and hrp.Position or Vector3.zero
        local bestEntry = nil
        local bestDist = math.huge
        for _, entry in ipairs(collectActiveLifts()) do
            if entry.mapId == mapId or entry.instance.Name == mapId then
                local d = (entry.pos - origin).Magnitude
                if d < bestDist then
                    bestDist = d
                    bestEntry = entry
                end
            end
        end
        return bestEntry and bestEntry.instance or nil, bestEntry and bestEntry.pos or nil
    end

    local function normalizeMapKey(str)
        return string.lower((tostring(str or "")):gsub("[%s_%-]", ""))
    end

    local function stepPlayOnce()
        if isInLobby() then
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            local lobbyGui = pg and pg:FindFirstChild("Lobby")
            local qf = lobbyGui and lobbyGui:FindFirstChild("QueueFrame")
            local qfVisible = qf and qf:IsA("GuiObject") and qf.Visible == true

            -- 1. Jika sudah masuk antrean Lift (baik via QueueLeaderChanged maupun QueueFrame sudah tampil)
            local mapMatches = false
            if activeQueueId then
                local qMap = activeQueueInfo and activeQueueInfo.mapId
                mapMatches = (not qMap) or (qMap == ttd.selectedMap)
            elseif qfVisible then
                local mapLbl = qf:FindFirstChild("MapName")
                local shownMap = (mapLbl and mapLbl:IsA("TextLabel")) and mapLbl.Text or ""
                mapMatches = (shownMap == "") or (normalizeMapKey(shownMap) == normalizeMapKey(ttd.selectedMap))
            end

            if (activeQueueId or qfVisible) and mapMatches then
                local info = activeQueueInfo or {}
                local inArea = tonumber(info.playersInArea)
                if not inArea and qf then
                    local pa = qf:FindFirstChild("PlayerAmount")
                    local paLbl = pa and pa:FindFirstChild("PlayerAmount")
                    if paLbl and paLbl:IsA("TextLabel") then
                        inArea = tonumber(string.match(paLbl.Text, "^(%d+)"))
                    end
                end
                inArea = inArea or 1
                local targetPlayers = math.clamp(tonumber(ttd.playerCount) or 1, 1, 5)
                local liftDiff = (ttd.difficulty == "Easy") and "Easy" or "Hard"

                -- Lift queue hanya mendukung "Easy" / "Hard"
                if activeQueueId then
                    if info.difficulty ~= nil and lastDiffSentForQueue ~= activeQueueId then
                        if info.difficulty ~= liftDiff then
                            fwFire("liftDiff", "SetLiftDifficulty", activeQueueId, liftDiff)
                        end
                        lastDiffSentForQueue = activeQueueId
                    end
                elseif qf then
                    local diffFrame = qf:FindFirstChild("DifficultySelection")
                    local sel = diffFrame and diffFrame.Visible and diffFrame:FindFirstChild("Selection")
                    local opt = sel and sel:FindFirstChild(liftDiff)
                    local stroke = opt and opt:FindFirstChildOfClass("UIStroke")
                    local btn = opt and opt:FindFirstChild("Button")
                    if btn and btn:IsA("GuiButton") and (not stroke or stroke.Enabled ~= true) then
                        fireGuiButton(btn)
                    end
                end

                if inArea >= targetPlayers then
                    if os.clock() - lastStartSentAt >= 3.5 then
                        lastStartSentAt = os.clock()
                        setTtdStatus(string.format("Starting Lift (%s, %d/%d players)…", tostring(info.mapId or ttd.selectedMap), inArea, targetPlayers))
                        if activeQueueId then
                            fwFire("liftStart", "StartTeleport", activeQueueId)
                        elseif qf then
                            local readyBtn = qf:FindFirstChild("ReadyButton")
                            if readyBtn and readyBtn:IsA("GuiButton") then
                                fireGuiButton(readyBtn)
                            end
                        end
                    end
                else
                    setTtdStatus(string.format("Waiting in Lift (%d/%d players)…", inArea, targetPlayers))
                end
                return
            end

            -- 2. CustomMatch_Create HANYA aman jika CustomMatchUI memang terbuka/aktif untuk akun ini.
            -- Jika dipanggil saat CustomMatchUI nonaktif, server mendeteksinya sebagai exploit (Error 267).
            local cmUi = pg and pg:FindFirstChild("CustomMatchUI")
            if cmUi and cmUi.Enabled == true then
                if not isCoolingDown("customMatch") then
                    setTtdStatus(string.format("Creating Custom Match: %s (%s, %dP)…", ttd.selectedMap, ttd.difficulty, ttd.playerCount))
                    local ok = fwInvoke("customMatch", "CustomMatch_Create", ttd.playerCount, ttd.difficulty, ttd.selectedMap)
                    actionBackoff["customMatch"] = { fails = ok and 0 or 2, nextAt = os.clock() + 8 }
                end
                return
            end

            -- 3. Jalur resmi & aman di Lobby: berjalan ke Lift fisik map target di Workspace.NewWorlds / Lifts
            -- Menggunakan PathfindingService + Humanoid:MoveTo agar bisa melewati rintangan Lobby.
            local lift, targetPos = findLiftForMap(ttd.selectedMap)
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if lift and targetPos and hrp and hum then
                local dist = (hrp.Position - targetPos).Magnitude
                if dist > 4.5 and (os.clock() - lastLiftMoveAt >= 1.5) then
                    lastLiftMoveAt = os.clock()
                    setTtdStatus(string.format("Walking to Lift: %s (%.0f studs)…", tostring(ttd.selectedMap), dist))
                    local movedViaPath = false
                    pcall(function()
                        local path = PathfindingService:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = true })
                        path:ComputeAsync(hrp.Position, targetPos)
                        if path.Status == Enum.PathStatus.Success then
                            local wps = path:GetWaypoints()
                            if #wps >= 2 then
                                movedViaPath = true
                                for i = 2, math.min(#wps, 8) do
                                    if not (STATE.alive() and ttd.autoPlay and not activeQueueId) then break end
                                    if wps[i].Action == Enum.PathWaypointAction.Jump then
                                        hum.Jump = true
                                    end
                                    hum:MoveTo(wps[i].Position)
                                    local t0 = os.clock()
                                    while STATE.alive() and ttd.autoPlay and not activeQueueId and (os.clock() - t0 < 1.5) do
                                        if (hrp.Position - wps[i].Position).Magnitude <= 3.5 then
                                            break
                                        end
                                        task.wait(0.1)
                                    end
                                end
                            end
                        end
                    end)
                    if not movedViaPath then
                        pcall(function() hum:MoveTo(targetPos) end)
                    end
                else
                    setTtdStatus("Waiting for Lift queue (" .. tostring(ttd.selectedMap) .. ")…")
                end
            else
                setTtdStatus("Lift not found for map: " .. tostring(ttd.selectedMap))
            end
        else
            -- Di dalam Match: vote difficulty lewat tombol UI resmi atau remote terverifikasi
            local wave = readMatchWave()
            if (not wave or wave <= 1) and not isCoolingDown("voteDiff") then
                local pg = LocalPlayer:FindFirstChild("PlayerGui")
                local votedUi = false
                if pg then
                    local matchGui = pg:FindFirstChild("Match")
                    if matchGui then
                        local targetLower = string.lower(tostring(ttd.difficulty or "Easy"))
                        for _, d in ipairs(matchGui:GetDescendants()) do
                            if d:IsA("GuiButton") and d.Visible and string.lower(d.Name):find(targetLower, 1, true) then
                                votedUi = fireGuiButton(d)
                                if votedUi then break end
                            end
                        end
                    end
                end
                if not votedUi then
                    fwFireSafe("voteDiff", "VoteDifficulty", ttd.difficulty)
                end
                actionBackoff["voteDiff"] = { fails = 0, nextAt = os.clock() + 6 }
            end
        end
    end

    local placeCycleIdx = 0
    local function stepPlaceOnce()
        if isInLobby() then
            setTtdStatus("In Lobby — waiting for match.")
            return
        end
        local cash = readMatchCash()
        if cash ~= nil and cash < 50 then
            setTtdStatus("Waiting for Cash ($" .. tostring(cash) .. ")…")
            return
        end
        local owned = getOwnedUnits()
        if #owned >= (tonumber(ttd.maxUnits) or 15) then
            return
        end

        local equipped = getEquippedTroops()
        if #equipped == 0 then
            setTtdStatus("No equipped units detected.")
            return
        end

        local unitArg = nil
        if ttd.unitSlot == "Auto (Equipped)" then
            placeCycleIdx = (placeCycleIdx % #equipped) + 1
            unitArg = equipped[placeCycleIdx]
        else
            local idx = tonumber(string.match(ttd.unitSlot, "%d+")) or 1
            unitArg = equipped[idx] or equipped[1]
        end

        local placeRemoteName = hasVerifiedRemote("PlaceTroop") and "PlaceTroop"
            or (hasVerifiedRemote("PlaceUnit") and "PlaceUnit" or nil)
        if not placeRemoteName then
            setTtdStatus("Place remote unverified in this mode (skipped to stay safe from kick).")
            return
        end

        local cf = findBestPlaceCFrame(owned)
        setTtdStatus("Best Spot Place: " .. tostring(unitArg))
        fwFireSafe("place", placeRemoteName, unitArg, cf)
    end

    local function stepUpgradeOnce()
        if isInLobby() then
            return
        end
        local cash = readMatchCash()
        if cash ~= nil and cash < 50 then
            return
        end
        local wave = readMatchWave()
        if wave and wave < (tonumber(ttd.upgradeFromWave) or 1) then
            return
        end

        local upgradeRemoteName = hasVerifiedRemote("UpgradeTroop") and "UpgradeTroop"
            or (hasVerifiedRemote("UpgradeUnit") and "UpgradeUnit" or nil)
        if not upgradeRemoteName then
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

        if ttd.upgradePriority == "Highest Level" then
            table.sort(eligible, function(a, b) return a.level > b.level end)
        elseif ttd.upgradePriority == "Nearest Path" then
            local pts = collectPathPoints()
            local ref = pts[1] or Vector3.zero
            table.sort(eligible, function(a, b) return (a.pos - ref).Magnitude < (b.pos - ref).Magnitude end)
        else
            table.sort(eligible, function(a, b) return a.level < b.level end)
        end

        local target = eligible[1]
        if target and target.instance and target.instance.Parent then
            setTtdStatus(string.format("Upgrading %s (Lv %d)…", target.instance.Name, target.level))
            fwFireSafe("upgrade", upgradeRemoteName, target.instance)
        end
    end

    local function stepNextOnce()
        if isInLobby() then
            return
        end
        local pg = LocalPlayer:FindFirstChild("PlayerGui")

        if ttd.autoSkip or ttd.autoFarm then
            local clickedSkip = false
            if pg then
                local matchGui = pg:FindFirstChild("Match")
                if matchGui then
                    local skipBtn = matchGui:FindFirstChild("Skip", true)
                    if skipBtn and skipBtn:IsA("GuiButton") then
                        clickedSkip = fireGuiButton(skipBtn)
                    end
                end
            end
            if not clickedSkip then
                fwFireSafe("skip", "SkipWave")
            end
        end

        if ttd.autoNext or ttd.autoFarm then
            local results = pg and pg:FindFirstChild("ResultsGui")
            if results and results.Enabled ~= false then
                setTtdStatus("Match finished — voting Next / Replay…")
                local clickedReplay = false
                for _, d in ipairs(results:GetDescendants()) do
                    if d:IsA("GuiButton") and d.Visible then
                        local lname = string.lower(d.Name)
                        if lname:find("replay") or lname:find("again") or lname:find("next") then
                            clickedReplay = fireGuiButton(d)
                            if clickedReplay then break end
                        end
                    end
                end
                if not clickedReplay then
                    fwFireSafe("replay", "VoteReplay")
                end
            end
        end
    end

    startPlayLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and ttd.autoPlay and token == playToken do
                pcall(stepPlayOnce)
                task.wait(2.0)
            end
        end)
    end

    startFarmLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and ttd.autoFarm and token == farmToken do
                if isInLobby() then
                    if ttd.autoPlay then
                        pcall(stepPlayOnce)
                    else
                        setTtdStatus("Auto Farm active (In Lobby — enable Auto Play to start match).")
                    end
                    task.wait(2.0)
                else
                    pcall(stepPlaceOnce)
                    if not (STATE.alive() and ttd.autoFarm and token == farmToken) then break end
                    pcall(stepUpgradeOnce)
                    if not (STATE.alive() and ttd.autoFarm and token == farmToken) then break end
                    pcall(stepNextOnce)
                    task.wait(math.max(0.3, tonumber(ttd.loopDelay) or 0.8))
                end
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
                if isInLobby() and not isCoolingDown("claimAll") then
                    pcall(function()
                        local cp = ReplicatedStorage:FindFirstChild("ChristmasPass")
                        local claimAll = cp and cp:FindFirstChild("ClaimAll")
                        if claimAll and claimAll:IsA("RemoteEvent") then
                            claimAll:FireServer()
                        end
                    end)
                    actionBackoff["claimAll"] = { fails = 0, nextAt = os.clock() + 15 }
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
            version = "v2.1.3",
            date = "2026-12-06",
            items = {
                "Fix Lobby Auto Play Lift detection: scan Workspace.NewWorlds active lifts (Y > -50) instead of hidden underground Workspace.Lifts",
                "Target ground-level BasePart for PathfindingService so character walks directly onto the selected map's Lift pad",
                "Added QueueFrame UI fallback when already standing on a Lift pad before hub execution (DifficultySelection + ReadyButton)",
            },
        },
        {
            version = "v2.1.2",
            date = "2026-12-06",
            items = {
                "Fix Live Telemetry freeze: moved PlrDataHandler.GetLocalPlayerData() to non-blocking async cache",
                "All 8 Dashboard cards (FPS, Ping, Population, Account, Mode, Wave, Cash, Equipped Units) now update immediately",
                "Current Wave now only scans Match GUI so Lobby no longer shows stale wave text",
            },
        },
        {
            version = "v2.1.1",
            date = "2026-12-06",
            items = {
                "Fix Live Telemetry stuck on 'Loading...' with per-metric pcall isolation & immediate initial refresh",
                "Added Player:GetNetworkPing() fallback, MaxPlayers capacity, and hotbar unit fallback",
                "Improved Auto Play Lift walking using PathfindingService around Lift walls",
            },
        },
        {
            version = "v2.1.0",
            date = "2026-12-06",
            items = {
                "Eliminated Error Code 267 kicks in Match & Farm: never fires unverified remote names (checks GetIdentifierByName first)",
                "Lobby Auto Play now walks naturally via Humanoid:MoveTo instead of instant CFrame teleport",
                "Match controls (Difficulty Vote, Skip Wave, Replay/Next) prioritize safe UI button signals before remote fallback",
                "Added Cash >= 50 & EquippedTroops validation before placement/upgrade",
            },
        },
        {
            version = "v2.0.2",
            date = "2026-12-06",
            items = {
                "Fix blank UI / missing Changelogs & Settings tabs inside Matches",
                "Moved QueueLeaderChanged listener to Lobby-only non-blocking spawn (fixed infinite yield in Matches)",
                "Select Dashboard immediately after creation so right content pane always renders",
            },
        },
        {
            version = "v2.0.1",
            date = "2026-12-06",
            items = {
                "Fix Error Code 267 kick when enabling Auto Play / Start Match",
                "Replaced locked CustomMatch_Create call with safe Workspace.Lifts matchmaking (SetLiftDifficulty + StartTeleport)",
                "Target Map dropdown now lists only active Lift maps in Lobby to prevent invalid map selection",
                "Added Player Count wait check & cooldowns before firing StartTeleport",
            },
        },
        {
            version = "v2.0.0",
            date = "2026-12-06",
            items = {
                "Complete Match & Farm overhaul aligned with MultiboxFramework.Network",
                "Added Auto Play / Start Match with Target Map, Player Count (1-5), and Difficulty Vote (Easy..Endless)",
                "Added Auto Place Best Spot (automatic path/waypoint/ground detection, no manual coordinates)",
                "Added Auto Upgrade with Priority (Lowest/Highest/Nearest Path), Max Level & From Wave",
                "Added Auto Skip Wave & Auto Next / Replay Match + exponential backoff on failures",
            },
        },
        {
            version = "v1.1.1",
            date = "2026-12-06",
            items = {
                "Hardened loops with pcall guards and exponential backoff",
                "Reduced scan frequency & cached unit folder",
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
            if n and n > 0 then
                return math.floor(n + 0.5)
            end
        end
        local ok2, netPing = pcall(function()
            return LocalPlayer:GetNetworkPing() * 1000
        end)
        if ok2 and type(netPing) == "number" then
            return math.max(0, math.floor(netPing + 0.5))
        end
        return 0
    end

    local function setStatDesc(key, text)
        local card = Stat[key]
        if not card then return end
        pcall(function()
            if type(card.SetDesc) == "function" then
                card:SetDesc(text)
            elseif type(card.SetDescription) == "function" then
                card:SetDescription(text)
            end
        end)
    end

    local function updateStats()
        local lobby = true
        pcall(function() lobby = isInLobby() end)

        pcall(function()
            local modeText = lobby
                and string.format("Lobby  •  PlaceId %s", tostring(game.PlaceId))
                or string.format("In-Match (%s)  •  PlaceId %s", tostring(ttd.difficulty), tostring(game.PlaceId))
            setStatDesc("mode", modeText)
        end)

        pcall(function()
            local wave = readMatchWave()
            setStatDesc("wave", wave and ("Wave " .. tostring(wave)) or (lobby and "Not in Match (Lobby)" or "Wave 0 / Voting…"))
        end)

        pcall(function()
            local cash = readMatchCash()
            setStatDesc("cash", cash and ("$" .. tostring(cash)) or (lobby and "Not in Match (Lobby)" or "$0"))
        end)

        pcall(function()
            local fpsLabel = ttd.fps >= 50 and "Smooth" or (ttd.fps >= 30 and "Stable" or "Low")
            setStatDesc("fps", string.format("%d FPS  •  %s", ttd.fps, fpsLabel))
        end)

        pcall(function()
            ttd.ping = readPing()
            local pingLabel = ttd.ping <= 90 and "Optimal" or (ttd.ping <= 160 and "Moderate" or "High")
            setStatDesc("ping", string.format("%d ms  •  %s", ttd.ping, pingLabel))
        end)

        pcall(function()
            ttd.players = #Players:GetPlayers()
            local maxP = Players.MaxPlayers or 0
            setStatDesc("players", maxP > 0 and string.format("%d / %d players", ttd.players, maxP) or string.format("%d players", ttd.players))
        end)

        pcall(function()
            local dn = LocalPlayer.DisplayName
            local un = LocalPlayer.Name
            local idStr = (dn and dn ~= un)
                and string.format("%s (@%s)  •  ID %s", dn, un, tostring(LocalPlayer.UserId))
                or string.format("@%s  •  ID %s", un, tostring(LocalPlayer.UserId))
            setStatDesc("identity", idStr)
        end)

        pcall(function()
            refreshEquippedTroopsAsync()
            local eq = cachedEquippedTroops
            setStatDesc("equipped", #eq > 0 and (tostring(#eq) .. " equipped: " .. table.concat(eq, ", ")) or "Syncing loadout…")
        end)
    end

    -- Panggil segera sekali agar Dashboard tidak stuck di "Loading…" pada detik pertama
    task.defer(updateStats)
    STATE.spawn(function()
        while STATE.alive() do
            updateStats()
            task.wait(1)
        end
    end)

    STATE.onCleanup(function()
        stopAllAutomation()
        cachedTroopsFolder = nil
        cachedFramework = nil
        activeQueueId = nil
        activeQueueInfo = nil
        lastDiffSentForQueue = nil
        table.clear(actionBackoff)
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
