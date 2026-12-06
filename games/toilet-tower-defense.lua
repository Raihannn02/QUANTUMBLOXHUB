--[[
    QUANTUMBLOXHUB — Toilet Tower Defense Module (v2.5.0)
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
local VirtualInputManager = game:GetService("VirtualInputManager")
local UserInputService = game:GetService("UserInputService")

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

    local Telemetry = ctx.Telemetry or STATE.telemetry
    if not Telemetry then
        local genvCfg = (type(getgenv) == "function" and getgenv().QBH_CONFIG) or _G.QBH_CONFIG
        if type(genvCfg) == "table" and type(genvCfg.ApiKey) == "string" and genvCfg.ApiKey ~= "" then
            local okTel, createTel = pcall(function()
                return loadstring(game:HttpGet(BASE_URL .. "/core/telemetry.lua?t=" .. tostring(os.time())))()
            end)
            if okTel and type(createTel) == "function" then
                Telemetry = createTel(STATE, "toilet-tower-defense")
                STATE.telemetry = Telemetry
                Telemetry.start()
            end
        end
    end

    local HUB_VERSION = ctx.version or "v2.5.0"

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
    ttd.autoReplay = ttd.autoReplay == true
    ttd.autoClaim = ttd.autoClaim == true
    ttd.antiAfk = ttd.antiAfk == true
    ttd.viewFullArea = ttd.viewFullArea == true

    ttd.selectedMap = ttd.selectedMap or "ToiletCity"
    ttd.playerCount = tonumber(ttd.playerCount) or 1
    ttd.difficulty = ttd.difficulty or "Easy"
    ttd.unitSlot = ttd.unitSlot or "Auto (Equipped)"
    ttd.unitStrategy = ttd.unitStrategy or "Balance (Best + Starter)"
    ttd.maxUnits = tonumber(ttd.maxUnits) or 15
    ttd.autoSell = ttd.autoSell == true
    ttd.autoSellFromWave = tonumber(ttd.autoSellFromWave) or 8
    ttd.upgradePriority = ttd.upgradePriority or "Smart (Best Value)"
    ttd.maxUpgradeLevel = tonumber(ttd.maxUpgradeLevel) or 6
    ttd.upgradeFromWave = tonumber(ttd.upgradeFromWave) or 1
    ttd.loopDelay = tonumber(ttd.loopDelay) or 0.8

    local cfg = STATE.cfg or {}
    STATE.cfg = cfg
    cfg.hidePlayers = cfg.hidePlayers == true
    cfg.potato = cfg.potato == true
    cfg.boostFps = cfg.boostFps == true

    -- Run tokens untuk mencegah race condition & zombie loop saat toggle ON/OFF
    local farmToken, playToken, placeToken, upgradeToken, nextToken, claimToken, sellToken = 0, 0, 0, 0, 0, 0, 0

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
    -- Smart Troop Data & Best Spot Placement Engine
    -- ============================================================
    local cachedTroopsFolder = nil
    local failedPlaceSpots = {} -- { { pos = Vector3, expiresAt = number } }

    local function getTroopData(unitId)
        if type(unitId) ~= "string" or unitId == "" then
            return nil
        end
        local fw = getFramework()
        local tds = fw and fw.SharedSettings and fw.SharedSettings.TroopDatas
        return tds and tds[unitId] or nil
    end

    local function getUnitCombatStats(unitId, level)
        local td = getTroopData(unitId)
        local lvl = tonumber(level) or 1
        local price = td and tonumber(td.Price) or 80
        local maxLvl = 6
        local radius = 10
        local dmg = 20
        local cd = 2
        local nextPrice = nil
        if td then
            if type(td.GetMaxLevel) == "function" then
                local ok, m = pcall(td.GetMaxLevel)
                if ok and tonumber(m) then maxLvl = tonumber(m) end
            end
            if type(td.GetAttackRadius) == "function" then
                local ok, r = pcall(td.GetAttackRadius, lvl)
                if ok and tonumber(r) then radius = tonumber(r) end
            end
            if type(td.GetDamage) == "function" then
                local ok, d = pcall(td.GetDamage, lvl)
                if ok and tonumber(d) then dmg = tonumber(d) end
            end
            if type(td.GetAttackCooldown) == "function" then
                local ok, c = pcall(td.GetAttackCooldown, lvl)
                if ok and tonumber(c) and tonumber(c) > 0 then cd = tonumber(c) end
            end
            if lvl < maxLvl and type(td.GetNextLevelPrice) == "function" then
                local ok, np = pcall(td.GetNextLevelPrice, lvl)
                if ok and tonumber(np) then nextPrice = tonumber(np) end
            end
        end
        local rarityWeights = {
            Basic = 1.0,
            Uncommon = 1.15,
            Rare = 1.3,
            Epic = 1.5,
            Legendary = 1.8,
            Mythic = 2.2,
            Godly = 2.8,
            Exclusive = 2.6,
            Ultimate = 3.0,
        }
        local rarity = td and td.Rarity
        local rMult = (type(rarity) == "string" and rarityWeights[rarity]) or 1.0
        local dps = dmg / math.max(0.1, cd)
        local powerScore = (dps * (1 + radius * 0.04) + price * 0.15) * rMult
        return {
            price = price,
            maxLevel = maxLvl,
            radius = radius,
            dps = dps,
            powerScore = powerScore,
            rarity = rarity or "Basic",
            nextPrice = nextPrice,
        }
    end

    local function isPlacementZoneValid(groundPos, _unitId)
        -- raycastGround sudah memverifikasi permukaan Workspace.Ground (Normal.Y > 0.65)
        -- dan menolak Path / Decoration / Barriers. Tidak memanggil checkNoCover pada template model
        -- karena template model belum memiliki Y-offset sehingga selalu mengembalikan false.
        return groundPos ~= nil
    end

    local function getAllPlacedPositions()
        local positions = {}
        if not cachedTroopsFolder or not cachedTroopsFolder.Parent then
            cachedTroopsFolder = Workspace:FindFirstChild("Troops")
                or Workspace:FindFirstChild("Units")
                or Workspace:FindFirstChild("PlacedUnits")
        end
        if not cachedTroopsFolder then
            return positions
        end
        for _, unit in ipairs(cachedTroopsFolder:GetChildren()) do
            local ok, p = pcall(function()
                return (unit:IsA("Model") and unit:GetPivot().Position)
                    or (unit:IsA("BasePart") and unit.Position)
            end)
            if ok and p then
                table.insert(positions, p)
            end
        end
        return positions
    end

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
                    or unit:GetAttribute("TroopOwner")
                local ownerObj = unit:FindFirstChild("TroopOwner")
                    or unit:FindFirstChild("Owner")
                    or unit:FindFirstChild("Player")
                local rawOwner = ownerAttr or (ownerObj and ownerObj.Value)
                local mine = (rawOwner == uid or rawOwner == uname or rawOwner == LocalPlayer)

                local l = unit:GetAttribute("Level")
                    or unit:GetAttribute("Upgrade")
                    or (unit:FindFirstChild("TroopLevel") and unit.TroopLevel.Value)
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

    local function routeOrderScore(name)
        local lname = string.lower(name or "")
        if lname == "start" or lname:find("spawn") then
            return 0
        elseif lname == "end" or lname:find("goal") then
            return 999999
        end
        local n = tonumber(string.match(lname, "(%d+)"))
        return n or 500000
    end

    local cachedPathPoints = nil
    local cachedPathMapKey = nil
    local function collectPathPoints()
        local curKey = tostring(game.JobId) .. ":" .. tostring(Workspace:GetAttribute("CurrentMapId") or "")
        if cachedPathPoints and #cachedPathPoints > 0 and cachedPathMapKey == curKey then
            return cachedPathPoints
        end

        local raw = {}
        local function addFromContainer(container)
            if not container then return end
            for _, d in ipairs(container:GetDescendants()) do
                if d:IsA("BasePart") then
                    local lname = d.Name:lower()
                    if lname:match("^point%d+$")
                        or lname:match("^%d+$")
                        or lname:find("way")
                        or lname:find("node")
                        or lname:find("path")
                        or lname == "start"
                        or lname == "end" then
                        table.insert(raw, { pos = d.Position, order = routeOrderScore(d.Name) })
                    end
                end
            end
        end

        addFromContainer(Workspace:FindFirstChild("Route"))
        addFromContainer(Workspace:FindFirstChild("Waypoints"))
        addFromContainer(Workspace:FindFirstChild("Path"))
        if #raw == 0 then
            for _, child in ipairs(Workspace:GetChildren()) do
                if child:IsA("Model") or child:IsA("Folder") then
                    local wp = child:FindFirstChild("Route")
                        or child:FindFirstChild("Waypoints")
                        or child:FindFirstChild("Path")
                        or child:FindFirstChild("Nodes")
                    if wp then
                        addFromContainer(wp)
                        if #raw > 0 then break end
                    end
                end
            end
        end

        table.sort(raw, function(a, b) return a.order < b.order end)

        -- Sampel polyline segmen jalur setiap ~4.5 studs untuk evaluasi coverage akurat
        local points = {}
        for i = 1, #raw do
            local p1 = raw[i].pos
            table.insert(points, p1)
            if i < #raw then
                local p2 = raw[i + 1].pos
                local segLen = (p2 - p1).Magnitude
                local steps = math.clamp(math.floor(segLen / 4.5), 0, 12)
                for s = 1, steps do
                    table.insert(points, p1:Lerp(p2, s / (steps + 1)))
                end
            end
        end

        if #points > 0 then
            cachedPathPoints = points
            cachedPathMapKey = curKey
            return points
        end

        -- Fallback real-time dari Attackers aktif bila route statis belum ditemukan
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

    local function isSpotFree(candidatePos, allPlacedPositions)
        local now = os.clock()
        for i = #failedPlaceSpots, 1, -1 do
            if now >= failedPlaceSpots[i].expiresAt then
                table.remove(failedPlaceSpots, i)
            else
                local dx = candidatePos.X - failedPlaceSpots[i].pos.X
                local dz = candidatePos.Z - failedPlaceSpots[i].pos.Z
                if (dx * dx + dz * dz) < (3.4 * 3.4) then
                    return false
                end
            end
        end
        for _, p in ipairs(allPlacedPositions) do
            local dx = candidatePos.X - p.X
            local dz = candidatePos.Z - p.Z
            if (dx * dx + dz * dz) < (3.6 * 3.6) then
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
        -- JANGAN kecualikan Path / Decoration / Barriers: jika ray menyentuh jalan/dekorasi terlebih dahulu,
        -- berarti titik itu berada di atas jalan/penghalang (bukan Ground valid) dan harus ditolak!
        for _, folderName in ipairs({ "Attackers", "Allies", "Effects", "Route", "ClientProjectilesContainer" }) do
            local f = Workspace:FindFirstChild(folderName)
            if f then table.insert(ignore, f) end
        end
        params.FilterDescendantsInstances = ignore

        local hit = Workspace:Raycast(pos + Vector3.new(0, 24, 0), Vector3.new(0, -64, 0), params)
        if hit and hit.Normal.Y > 0.65 then
            local groundFolder = Workspace:FindFirstChild("Ground")
            if not groundFolder or hit.Instance:IsDescendantOf(groundFolder) then
                return hit.Position
            end
        end
        return nil
    end

    local cachedHubFrame = nil
    local function getHubFrame()
        if cachedHubFrame and cachedHubFrame.Parent then
            return cachedHubFrame
        end
        pcall(function()
            local roots = { game:GetService("CoreGui") }
            if type(gethui) == "function" then
                table.insert(roots, 1, gethui())
            end
            for _, root in ipairs(roots) do
                local wui = root and root:FindFirstChild("WindUI", true)
                if wui then
                    for _, ch in ipairs(wui:GetDescendants()) do
                        if ch:IsA("GuiObject") and ch.AbsoluteSize.X >= 320 and ch.AbsoluteSize.Y >= 240 then
                            cachedHubFrame = ch
                            return
                        end
                    end
                end
            end
        end)
        return cachedHubFrame
    end

    local function isScreenPointCoveredByUi(x, y)
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if pg then
            local ok, objs = pcall(function() return pg:GetGuiObjectsAtPosition(x, y) end)
            if ok and type(objs) == "table" then
                for _, obj in ipairs(objs) do
                    if obj.Visible and (obj:IsA("GuiButton") or obj.Active) then
                        return true
                    end
                end
            end
        end
        local hf = getHubFrame()
        if hf and hf.Visible then
            local p, s = hf.AbsolutePosition, hf.AbsoluteSize
            if s.X >= 320 and s.Y >= 240 and x >= p.X and x <= (p.X + s.X) and y >= p.Y and y <= (p.Y + s.Y) then
                return true
            end
        end
        return false
    end

    local function isSpotInCameraView(worldPos)
        local cam = Workspace.CurrentCamera
        if not cam then
            return false
        end
        local vp, onScreen = cam:WorldToViewportPoint(worldPos)
        local size = cam.ViewportSize
        if not onScreen or vp.X < 40 or vp.X > (size.X - 40) or vp.Y < 40 or vp.Y > (size.Y - 40) then
            return false
        end
        if isScreenPointCoveredByUi(vp.X, vp.Y) then
            return false
        end
        -- Pastikan tidak terhalang atap/dinding antara kamera dan titik ground
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        local ignore = {}
        if LocalPlayer.Character then table.insert(ignore, LocalPlayer.Character) end
        if cachedTroopsFolder then table.insert(ignore, cachedTroopsFolder) end
        for _, folderName in ipairs({ "Attackers", "Allies", "Effects", "Route", "Path", "Barrier", "Barriers" }) do
            local f = Workspace:FindFirstChild(folderName)
            if f then table.insert(ignore, f) end
        end
        params.FilterDescendantsInstances = ignore
        local dir = worldPos - cam.CFrame.Position
        local hit = Workspace:Raycast(cam.CFrame.Position, dir.Unit * math.max(1, dir.Magnitude - 0.5), params)
        if hit then
            local groundFolder = Workspace:FindFirstChild("Ground")
            if not groundFolder or not hit.Instance:IsDescendantOf(groundFolder) then
                return false
            end
        end
        return true
    end

    -- Evaluasi & pilih titik penempatan terbaik berdasarkan path coverage, choke point, dan spacing unit.
    -- Memprioritaskan spot yang terlihat di kamera user (on-screen) agar eksekusi berjalan di background tanpa menarik kamera.
    local function findBestPlacePos(ownedUnits, unitRadius, unitId)
        local radius = math.max(5, tonumber(unitRadius) or 10)
        local radiusSq = radius * radius
        local pathPts = collectPathPoints()
        local allPlaced = getAllPlacedPositions()

        if #pathPts == 0 then
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local origin = hrp and hrp.Position or Vector3.new(0, 5, 0)
            local fallbackSpot = nil
            for r = 4, 12, 4 do
                for angleIdx = 0, 7 do
                    local angle = (angleIdx / 8) * math.pi * 2
                    local probe = origin + Vector3.new(math.cos(angle) * r, 0, math.sin(angle) * r)
                    local ground = raycastGround(probe)
                    if ground and isSpotFree(ground, allPlaced) then
                        if isSpotInCameraView(ground) then
                            return ground, true
                        end
                        fallbackSpot = fallbackSpot or ground
                    end
                end
            end
            local res = fallbackSpot or raycastGround(origin) or origin
            return res, isSpotInCameraView(res)
        end

        -- Pass 1: Evaluasi geometri ringan (yield tiap 24 probe agar 0 lag/freeze), kumpulkan kandidat terbaik
        local anchors = {}
        local step = math.max(1, math.floor(#pathPts / 8))
        for i = 1, #pathPts, step do
            table.insert(anchors, { pos = pathPts[i], weight = 1.25 - (i / math.max(1, #pathPts)) * 0.4 })
        end

        local candidates = {}
        local offsets = { 5.0, 8.0 }
        local probeCount = 0

        for _, anchor in ipairs(anchors) do
            for angleIdx = 0, 5 do
                local angle = (angleIdx / 6) * math.pi * 2
                for _, dist in ipairs(offsets) do
                    probeCount = probeCount + 1
                    if probeCount % 24 == 0 then
                        task.wait()
                    end
                    local probe = anchor.pos + Vector3.new(math.cos(angle) * dist, 0, math.sin(angle) * dist)
                    local ground = raycastGround(probe)
                    if ground and isSpotFree(ground, allPlaced) then
                        local coverage = 0
                        for pIdx = 1, #pathPts, 2 do
                            local pt = pathPts[pIdx]
                            local dx = ground.X - pt.X
                            local dz = ground.Z - pt.Z
                            if (dx * dx + dz * dz) <= radiusSq then
                                coverage = coverage + 1
                            end
                        end

                        local crowdPenalty = 0
                        for _, u in ipairs(ownedUnits) do
                            local d = (Vector3.new(ground.X, 0, ground.Z) - Vector3.new(u.pos.X, 0, u.pos.Z)).Magnitude
                            if d < radius * 0.65 then
                                crowdPenalty = crowdPenalty + 0.5
                            end
                        end

                        local score = (coverage * anchor.weight) - crowdPenalty - (dist * 0.05)
                        table.insert(candidates, { pos = ground, score = score })
                    end
                end
            end
        end

        -- Pass 2: Validasi zona resmi (SharedFunctions) & cek kamera/UI pada hingga 48 kandidat strategis teratas
        if #candidates > 0 then
            table.sort(candidates, function(a, b) return a.score > b.score end)
            local limit = math.min(#candidates, 48)
            local firstValidAny = nil
            for i = 1, limit do
                local posCand = candidates[i].pos
                if isPlacementZoneValid(posCand, unitId) then
                    firstValidAny = firstValidAny or posCand
                    if isSpotInCameraView(posCand) then
                        return posCand, true
                    end
                end
            end
            if firstValidAny then
                return firstValidAny, false
            end
            return candidates[1].pos, false
        end

        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local fallback = (hrp and hrp.Position or pathPts[1]) + Vector3.new(math.random(-8, 8), 0, math.random(-8, 8))
        local res = raycastGround(fallback) or fallback
        return res, isSpotInCameraView(res)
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

    local startFarmLoop, startPlayLoop, startPlaceLoop, startUpgradeLoop, startNextLoop, startClaimLoop, startSellLoop

    local function stopAllAutomation()
        farmToken = farmToken + 1
        playToken = playToken + 1
        placeToken = placeToken + 1
        upgradeToken = upgradeToken + 1
        nextToken = nextToken + 1
        claimToken = claimToken + 1
        sellToken = sellToken + 1
        ttd.autoFarm = false
        ttd.autoPlay = false
        ttd.autoPlace = false
        ttd.autoUpgrade = false
        ttd.autoSkip = false
        ttd.autoNext = false
        ttd.autoReplay = false
        ttd.autoClaim = false
        ttd.autoSell = false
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
        Desc = "Auto cycles/prioritizes your equipped hotbar slots, or pick a specific slot (1-6)",
        Values = { "Auto (Equipped)", "Slot 1", "Slot 2", "Slot 3", "Slot 4", "Slot 5", "Slot 6" },
        Value = ttd.unitSlot,
        Flag = "ttd_unit_slot",
        Callback = function(selected)
            if type(selected) == "table" then selected = selected[1] end
            ttd.unitSlot = tostring(selected or "Auto (Equipped)")
        end,
    })

    TabMatch:Dropdown({
        Title = "Unit Strategy",
        Desc = "Balance: starter early then best unit when cash allows | Best Affordable | Save for Best | Cycle Slots",
        Values = { "Balance (Best + Starter)", "Best Affordable", "Save for Best", "Cycle Slots" },
        Value = ttd.unitStrategy,
        Flag = "ttd_unit_strategy",
        Callback = function(selected)
            if type(selected) == "table" then selected = selected[1] end
            ttd.unitStrategy = tostring(selected or "Balance (Best + Starter)")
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

    TabMatch:Toggle({
        Title = "Auto Sell Weak Units",
        Desc = "Sells low-tier starter units at higher waves/full slots to fund & make room for Best Units",
        Value = ttd.autoSell,
        Flag = "ttd_auto_sell",
        Callback = function(state)
            ttd.autoSell = state
            sellToken = sellToken + 1
            if state then
                startSellLoop(sellToken)
            end
            STATE.notify("Auto Sell", state and "Enabled" or "Disabled")
        end,
    })

    TabMatch:Slider({
        Title = "Auto Sell From Wave",
        Desc = "Earliest wave to start selling weak/outdated units",
        Value = { Min = 3, Max = 50, Default = ttd.autoSellFromWave },
        Step = 1,
        Flag = "ttd_auto_sell_wave",
        Callback = function(value)
            ttd.autoSellFromWave = value
        end,
    })

    -- ---------- 4. Auto Upgrade ----------
    TabMatch:Section({ Title = "Auto Upgrade", Icon = "arrow-up-circle" })

    TabMatch:Dropdown({
        Title = "Upgrade Priority",
        Desc = "Order to upgrade your placed units",
        Values = { "Smart (Best Value)", "Lowest Level", "Highest Level", "Nearest Path" },
        Value = ttd.upgradePriority,
        Flag = "ttd_upgrade_priority",
        Callback = function(selected)
            if type(selected) == "table" then selected = selected[1] end
            ttd.upgradePriority = tostring(selected or "Smart (Best Value)")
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
        Desc = "Automatically skips waves during matches when Skip is available",
        Value = ttd.autoSkip,
        Flag = "ttd_auto_skip",
        Callback = function(state)
            ttd.autoSkip = state
            nextToken = nextToken + 1
            if state or ttd.autoNext or ttd.autoReplay then
                startNextLoop(nextToken)
            end
            STATE.notify("Auto Skip Wave", state and "Enabled" or "Disabled")
        end,
    })

    TabMatch:Toggle({
        Title = "Auto Next",
        Desc = "Returns to Lobby after match ends so Auto Play can start the next match",
        Value = ttd.autoNext,
        Flag = "ttd_auto_next",
        Callback = function(state)
            ttd.autoNext = state
            nextToken = nextToken + 1
            if state or ttd.autoSkip or ttd.autoReplay then
                startNextLoop(nextToken)
            end
            STATE.notify("Auto Next", state and "Enabled" or "Disabled")
        end,
    })

    TabMatch:Toggle({
        Title = "Replay Match",
        Desc = "Automatically votes Play Again at match end to replay the same match",
        Value = ttd.autoReplay,
        Flag = "ttd_auto_replay",
        Callback = function(state)
            ttd.autoReplay = state
            nextToken = nextToken + 1
            if state or ttd.autoSkip or ttd.autoNext then
                startNextLoop(nextToken)
            end
            STATE.notify("Replay Match", state and "Enabled" or "Disabled")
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

    local viewFullConn = nil
    local savedCamState = nil
    local isClickWorldRunning = false

    local function computeArenaOverviewCFrame()
        local minX, minY, minZ = math.huge, math.huge, math.huge
        local maxX, maxY, maxZ = -math.huge, -math.huge, -math.huge
        local count = 0

        local function scanContainer(container)
            if not container then return end
            for _, d in ipairs(container:GetDescendants()) do
                if d:IsA("BasePart") then
                    local p = d.Position
                    minX = math.min(minX, p.X)
                    minY = math.min(minY, p.Y)
                    minZ = math.min(minZ, p.Z)
                    maxX = math.max(maxX, p.X)
                    maxY = math.max(maxY, p.Y)
                    maxZ = math.max(maxZ, p.Z)
                    count = count + 1
                end
            end
        end

        scanContainer(Workspace:FindFirstChild("Route"))
        if count == 0 then
            scanContainer(Workspace:FindFirstChild("Path"))
        end
        if count == 0 then
            scanContainer(Workspace:FindFirstChild("Ground"))
        end
        if count == 0 then
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local c = hrp and hrp.Position or Vector3.new(0, 15, 0)
            return CFrame.lookAt(c + Vector3.new(0, 95, 45), c)
        end

        local center = Vector3.new((minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5)
        local span = math.max(maxX - minX, maxZ - minZ, 80)
        local height = math.clamp(span * 0.72, 70, 140)

        -- Raycast ke atas dari dalam arena untuk mendeteksi atap/ceiling (mis. ToiletHQ)
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        local ignore = {}
        if LocalPlayer.Character then table.insert(ignore, LocalPlayer.Character) end
        params.FilterDescendantsInstances = ignore
        local upHit = Workspace:Raycast(center + Vector3.new(0, 5, 0), Vector3.new(0, 180, 0), params)
        if upHit and upHit.Position.Y > (center.Y + 18) and upHit.Position.Y < (center.Y + height + 10) then
            height = math.max(16, (upHit.Position.Y - center.Y) - 4)
        end

        local camPos = center + Vector3.new(span * 0.45, height, span * 0.48)
        return CFrame.lookAt(camPos, center)
    end

    local VIEW_BIND_NAME = "QBX_TTD_ViewFullArea"
    local function restoreArenaCamera()
        pcall(function() RunService:UnbindFromRenderStep(VIEW_BIND_NAME) end)
        if viewFullConn then
            pcall(function() viewFullConn:Disconnect() end)
            viewFullConn = nil
        end
        local cam = Workspace.CurrentCamera
        if cam and savedCamState then
            pcall(function()
                cam.CameraType = savedCamState.camType or Enum.CameraType.Custom
                local char = LocalPlayer.Character
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                cam.CameraSubject = (savedCamState.subject and savedCamState.subject.Parent) and savedCamState.subject or hum
                if savedCamState.fov then
                    cam.FieldOfView = savedCamState.fov
                end
            end)
        end
        savedCamState = nil
    end

    local function setViewFullArea(enabled)
        ttd.viewFullArea = enabled == true
        if not ttd.viewFullArea then
            restoreArenaCamera()
            return
        end
        if viewFullConn then
            return
        end
        local cam = Workspace.CurrentCamera
        if cam and not savedCamState then
            savedCamState = {
                camType = cam.CameraType,
                subject = cam.CameraSubject,
                fov = cam.FieldOfView,
            }
        end
        local overviewCF = computeArenaOverviewCFrame()
        -- BindToRenderStep pada prioritas > Camera.Value agar tidak ditimpa PlayerModule CameraModule
        viewFullConn = {
            Disconnect = function()
                pcall(function() RunService:UnbindFromRenderStep(VIEW_BIND_NAME) end)
            end,
        }
        RunService:BindToRenderStep(VIEW_BIND_NAME, Enum.RenderPriority.Camera.Value + 5, function()
            if not (STATE.alive() and ttd.viewFullArea) then
                restoreArenaCamera()
                return
            end
            if isInLobby() or isClickWorldRunning then
                return
            end
            local c = Workspace.CurrentCamera
            if c then
                c.CameraType = Enum.CameraType.Scriptable
                c.CFrame = overviewCF
                c.FieldOfView = 82
            end
        end)
    end

    TabMatch:Toggle({
        Title = "View Full Area",
        Desc = "Moves camera to a full-arena overview during Matches (restores automatically when off or in Lobby)",
        Value = ttd.viewFullArea,
        Flag = "ttd_view_full_area",
        Callback = function(state)
            setViewFullArea(state)
            STATE.notify("Toilet Tower Defense", "View Full Area " .. (state and "Enabled" or "Disabled"))
        end,
    })

    if ttd.viewFullArea then
        setViewFullArea(true)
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

    -- ============================================================
    -- Smooth Lobby Navigator (satu coroutine kontinu, tanpa patah-patah)
    --   * Path dihitung sekali, waypoint diikuti secara kontinu: MoveTo ke waypoint
    --     berikutnya dikirim SEBELUM karakter berhenti (look-ahead radius), sehingga
    --     Humanoid tidak pernah mengerem di setiap waypoint.
    --   * Deteksi stuck berbasis progres jarak -> Jump -> replan (maks. terbatas).
    --   * Path.Blocked -> replan. Tidak bergantung pada Loop Interval / play loop.
    -- ============================================================
    local navToken = 0
    local navActive = false
    local navTarget = nil

    local function stopNavigation()
        navToken = navToken + 1
        navActive = false
        navTarget = nil
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if hum and hrp then
            pcall(function() hum:MoveTo(hrp.Position) end)
        end
    end
    STATE.onCleanup(function()
        navToken = navToken + 1
        navActive = false
    end)

    local function flatDist(a, b)
        local dx, dz = a.X - b.X, a.Z - b.Z
        return math.sqrt(dx * dx + dz * dz)
    end

    local function isQueuedNow()
        if activeQueueId then
            return true
        end
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        local lobbyGui = pg and pg:FindFirstChild("Lobby")
        local qf = lobbyGui and lobbyGui:FindFirstChild("QueueFrame")
        return qf ~= nil and qf:IsA("GuiObject") and qf.Visible == true
    end

    local function startNavigation(targetPos)
        if navActive and navTarget and (navTarget - targetPos).Magnitude < 1 then
            return -- sudah menuju target yang sama, jangan restart (mencegah MoveTo patah)
        end
        navToken = navToken + 1
        local myToken = navToken
        navActive = true
        navTarget = targetPos

        STATE.spawn(function()
            local function valid()
                return STATE.alive() and myToken == navToken and ttd.autoPlay and isInLobby() and not isQueuedNow()
            end

            local replans = 0
            while valid() and replans < 6 do
                local char = LocalPlayer.Character
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                if not (hum and hrp) or hum.Health <= 0 then
                    break
                end
                if flatDist(hrp.Position, targetPos) <= 2.5 then
                    break
                end

                local waypoints = nil
                local blocked = false
                local path = nil
                pcall(function()
                    path = PathfindingService:CreatePath({
                        AgentRadius = 2,
                        AgentHeight = 5,
                        AgentCanJump = true,
                        WaypointSpacing = 6,
                    })
                    path:ComputeAsync(hrp.Position, targetPos)
                    if path.Status == Enum.PathStatus.Success then
                        waypoints = path:GetWaypoints()
                    end
                end)
                local blockedConn = nil
                if path then
                    local okConn, conn = pcall(function()
                        return path.Blocked:Connect(function() blocked = true end)
                    end)
                    if okConn then blockedConn = conn end
                end

                if not waypoints or #waypoints < 2 then
                    -- Tanpa path valid: satu MoveTo langsung (Humanoid otomatis berjalan lurus)
                    waypoints = { { Position = targetPos, Action = Enum.PathWaypointAction.Walk } }
                end

                local idx = (#waypoints >= 2) and 2 or 1
                local lastProgressPos = hrp.Position
                local lastProgressAt = os.clock()
                local stuckCount = 0
                local currentGoal = nil
                local needReplan = false

                while valid() and idx <= #waypoints do
                    if blocked then
                        needReplan = true
                        break
                    end
                    if not (hum.Parent and hrp.Parent) or hum.Health <= 0 then
                        break
                    end

                    -- Lewati waypoint yang sudah dekat agar tidak "mengerem" di tiap titik
                    local isLast = idx == #waypoints
                    local lookAhead = isLast and 1.5 or 4.0
                    while not isLast and flatDist(hrp.Position, waypoints[idx].Position) <= lookAhead do
                        idx = idx + 1
                        isLast = idx == #waypoints
                        lookAhead = isLast and 1.5 or 4.0
                    end

                    local wp = waypoints[idx]
                    if currentGoal ~= wp.Position then
                        currentGoal = wp.Position
                        if wp.Action == Enum.PathWaypointAction.Jump then
                            hum.Jump = true
                        end
                        hum:MoveTo(wp.Position)
                    end

                    if isLast and flatDist(hrp.Position, wp.Position) <= 1.5 then
                        idx = idx + 1
                        break
                    end

                    -- Deteksi stuck berbasis progres jarak (bukan MoveToFinished yang memblok)
                    if os.clock() - lastProgressAt >= 1.0 then
                        if (hrp.Position - lastProgressPos).Magnitude < 1.0 then
                            stuckCount = stuckCount + 1
                            hum.Jump = true
                            hum:MoveTo(wp.Position)
                            if stuckCount >= 3 then
                                needReplan = true
                                break
                            end
                        else
                            stuckCount = 0
                        end
                        lastProgressPos = hrp.Position
                        lastProgressAt = os.clock()
                    end

                    RunService.Heartbeat:Wait()
                end

                if blockedConn then
                    pcall(function() blockedConn:Disconnect() end)
                end

                if not needReplan then
                    break
                end
                replans = replans + 1
            end

            if myToken == navToken then
                navActive = false
                navTarget = nil
                if not ttd.autoPlay then
                    -- Toggle dimatikan di tengah jalan: hentikan langkah terakhir dengan bersih
                    local c = LocalPlayer.Character
                    local h = c and c:FindFirstChildOfClass("Humanoid")
                    local r = c and c:FindFirstChild("HumanoidRootPart")
                    if h and r then
                        pcall(function() h:MoveTo(r.Position) end)
                    end
                end
            end
        end)
    end

    local function readQueueUiState(qf)
        local st = { visible = false }
        if not (qf and qf:IsA("GuiObject")) then
            return st
        end
        st.visible = qf.Visible == true
        local mapLbl = qf:FindFirstChild("MapName")
        st.mapText = (mapLbl and mapLbl:IsA("TextLabel")) and mapLbl.Text or ""
        local pa = qf:FindFirstChild("PlayerAmount")
        local paLbl = pa and pa:FindFirstChild("PlayerAmount")
        if paLbl and paLbl:IsA("TextLabel") then
            st.inArea = tonumber(string.match(paLbl.Text, "^(%d+)"))
        end
        local readyBtn = qf:FindFirstChild("ReadyButton")
        st.readyBtn = (readyBtn and readyBtn:IsA("GuiButton")) and readyBtn or nil
        st.readyText = st.readyBtn and st.readyBtn.Text or ""
        return st
    end

    local function stepPlayLobby()
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        local lobbyGui = pg and pg:FindFirstChild("Lobby")
        local qf = lobbyGui and lobbyGui:FindFirstChild("QueueFrame")
        local ui = readQueueUiState(qf)

        -- 1. Sudah di dalam antrean Lift sebagai leader (QueueLeaderChanged ATAU QueueFrame tampil)
        if activeQueueId or ui.visible then
            if navActive then
                stopNavigation()
            end
            local info = activeQueueInfo or {}

            local mapMatches
            if info.mapId then
                mapMatches = info.mapId == ttd.selectedMap
            else
                mapMatches = (ui.mapText == "") or (normalizeMapKey(ui.mapText) == normalizeMapKey(ttd.selectedMap))
            end
            if not mapMatches then
                setTtdStatus(string.format("In Lift for another map (%s) — leave pad to retarget %s.", tostring(info.mapId or ui.mapText), tostring(ttd.selectedMap)))
                return
            end

            local inArea = tonumber(info.playersInArea) or ui.inArea or 1
            local targetPlayers = math.clamp(tonumber(ttd.playerCount) or 1, 1, 5)

            -- Lift queue hanya mendukung "Easy" / "Hard"; difficulty lain = biarkan default game.
            local liftDiff = (ttd.difficulty == "Easy" or ttd.difficulty == "Hard") and ttd.difficulty or nil
            local queueKey = tostring(activeQueueId or ui.mapText)
            if liftDiff and lastDiffSentForQueue ~= queueKey and info.difficulty ~= nil then
                lastDiffSentForQueue = queueKey
                if info.difficulty ~= liftDiff then
                    -- Utamakan tombol resmi game (jalur identik dengan klik manual;
                    -- jangan panggil fw.Network.Fire langsung karena memicu IsVaild() -> Error 267).
                    local diffFrame = qf and qf:FindFirstChild("DifficultySelection")
                    local sel = diffFrame and diffFrame:FindFirstChild("Selection")
                    local opt = sel and sel:FindFirstChild(liftDiff)
                    local btn = opt and opt:FindFirstChild("Button")
                    if diffFrame and diffFrame.Visible and fireGuiButton(btn) then
                        lastStartSentAt = os.clock() -- beri jeda setelah ganti difficulty sebelum Start
                    end
                    return
                end
            end

            if inArea < targetPlayers then
                setTtdStatus(string.format("Waiting in Lift (%d/%d players)…", inArea, targetPlayers))
                return
            end

            -- Jangan spam Start: hanya saat mode memang siap & dengan jeda aman
            local readyMode = info.readyMode
            if readyMode == "Waiting" or (readyMode == "Ready" and info.isReady == true) then
                setTtdStatus("Lift ready — waiting for countdown…")
                return
            end
            if os.clock() - lastStartSentAt < 5.0 then
                return
            end
            lastStartSentAt = os.clock()
            setTtdStatus(string.format("Starting Lift (%s, %d/%d players)…", tostring(info.mapId or ttd.selectedMap), inArea, targetPlayers))
            if ui.visible and ui.readyBtn then
                fireGuiButton(ui.readyBtn)
            end
            return
        end

        -- 2. Belum di antrean: jalan mulus ke Lift aktif terdekat untuk map target.
        --    (CustomMatch_Create sengaja TIDAK dipakai: memicu Error Code 267 untuk akun biasa.)
        local lift, targetPos = findLiftForMap(ttd.selectedMap)
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if not (lift and targetPos) then
            setTtdStatus("Lift not found for map: " .. tostring(ttd.selectedMap))
            return
        end
        if not hrp then
            return
        end
        local dist = flatDist(hrp.Position, targetPos)
        if dist > 2.5 then
            setTtdStatus(string.format("Walking to Lift: %s (%.0f studs)…", tostring(ttd.selectedMap), dist))
            startNavigation(targetPos)
        else
            setTtdStatus("On Lift pad — waiting for queue (" .. tostring(ttd.selectedMap) .. ")…")
        end
    end

    local CURSOR_PIN_BIND = "QBX_TTD_PinCursor"
    local function clickWorldPoint(worldPos, camHeight, keepCamera)
        local cam = Workspace.CurrentCamera
        if not cam then
            return false
        end

        local function performPinnedClick()
            local oldMouse = UserInputService:GetMouseLocation()
            local oldSensitivity = UserInputService.MouseDeltaSensitivity
            local okClick = pcall(function()
                UserInputService.MouseDeltaSensitivity = 0
                -- Bind di RenderPriority.First - 1 agar berjalan SEBELUM Placement.calculatePlacement (priority 0)
                -- sehingga gerakan cursor fisik user tidak pernah sempat menggeser target ray placement.
                RunService:BindToRenderStep(CURSOR_PIN_BIND, Enum.RenderPriority.First.Value - 1, function()
                    local vpNow = cam:WorldToViewportPoint(worldPos)
                    VirtualInputManager:SendMouseMoveEvent(vpNow.X, vpNow.Y, game)
                end)
                local vp0 = cam:WorldToViewportPoint(worldPos)
                VirtualInputManager:SendMouseMoveEvent(vp0.X, vp0.Y, game)
                RunService.RenderStepped:Wait()
                RunService.RenderStepped:Wait()
                RunService.RenderStepped:Wait()
                local vp1 = cam:WorldToViewportPoint(worldPos)
                VirtualInputManager:SendMouseMoveEvent(vp1.X, vp1.Y, game)
                VirtualInputManager:SendMouseButtonEvent(vp1.X, vp1.Y, 0, true, game, 1)
                RunService.RenderStepped:Wait()
                VirtualInputManager:SendMouseButtonEvent(vp1.X, vp1.Y, 0, false, game, 1)
                task.wait(0.04)
            end)
            pcall(function() RunService:UnbindFromRenderStep(CURSOR_PIN_BIND) end)
            pcall(function() UserInputService.MouseDeltaSensitivity = oldSensitivity end)
            pcall(function() VirtualInputManager:SendMouseMoveEvent(oldMouse.X, oldMouse.Y, game) end)
            return okClick
        end

        if keepCamera then
            local vpCheck, onScreen = cam:WorldToViewportPoint(worldPos)
            if onScreen and not isScreenPointCoveredByUi(vpCheck.X, vpCheck.Y) then
                return performPinnedClick()
            end
        end

        isClickWorldRunning = true
        local oldType = cam.CameraType
        local oldCF = cam.CFrame
        local ok = pcall(function()
            cam.CameraType = Enum.CameraType.Scriptable
            cam.CFrame = CFrame.lookAt(worldPos + Vector3.new(0, camHeight or 16, 0.1), worldPos)
            performPinnedClick()
        end)
        cam.CameraType = oldType
        cam.CFrame = oldCF
        isClickWorldRunning = false
        return ok
    end

    local function getHotbarSlotButton(slotIdx)
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        local bb = pg and pg:FindFirstChild("MainFrames") and pg.MainFrames:FindFirstChild("BottomBar")
        local troops = bb and bb:FindFirstChild("Troops")
        if not troops then
            return nil
        end
        local slot = troops:FindFirstChild("Troop" .. tostring(slotIdx))
        if not slot then
            return nil
        end
        -- Slot kosong hanya punya child "TroopFrame"; slot terisi punya folder/frame id unit
        for _, ch in ipairs(slot:GetChildren()) do
            if ch.Name ~= "TroopFrame" then
                local btn = ch:FindFirstChild("InteractiveButton")
                if btn and btn:IsA("GuiButton") and btn.Visible then
                    return btn
                end
            end
        end
        return nil
    end

    local function stepPlayOnce()
        if isInLobby() then
            stepPlayLobby()
        else
            -- Di dalam Match: vote map/difficulty hanya lewat tombol UI VotingFrame
            -- (tidak memanggil fw.Network.Fire langsung agar bebas Error Code 267).
            local votingFolder = ReplicatedStorage:FindFirstChild("VotingFolder")
            if votingFolder and not isCoolingDown("voteDiff") then
                local playersFolder = votingFolder:FindFirstChild("Players")
                local myVote = playersFolder and playersFolder:FindFirstChild("Player_" .. tostring(LocalPlayer.UserId))
                if myVote and myVote:IsA("StringValue") and myVote.Value == ttd.difficulty then
                    return
                end
                local pg = LocalPlayer:FindFirstChild("PlayerGui")
                local votingUi = pg and pg:FindFirstChild("VotingUI")
                local voteFrame = votingUi and votingUi:FindFirstChild("VoteFrame")
                local mainFrame = voteFrame and voteFrame:FindFirstChild("VoteMainFrame") and voteFrame.VoteMainFrame:FindFirstChild("MainFrame")
                if mainFrame then
                    local cardHolder = mainFrame:FindFirstChild(tostring(ttd.difficulty))
                    local card = cardHolder and (cardHolder:FindFirstChild("Card") or cardHolder)
                    local voteOuter = card and card:FindFirstChild("Vote")
                    local voteBtn = voteOuter and voteOuter:FindFirstChild("Vote")
                    if voteBtn and voteBtn:IsA("GuiButton") then
                        fireGuiButton(voteBtn)
                    end
                end
                actionBackoff["voteDiff"] = { fails = 0, nextAt = os.clock() + 6 }
            end
        end
    end

    local placeCycleIdx = 0
    local playAgainSent = false
    local returnLobbySent = false
    local isMatchActionBusy = false
    local function stepPlaceOnce()
        if isInLobby() or isCoolingDown("place") or isMatchActionBusy then
            if isInLobby() then
                setTtdStatus("In Lobby — waiting for match.")
            end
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

        local cash = readMatchCash()
        if cash == nil then
            return
        end
        local chosenSlot, chosenUnit, chosenStats = nil, nil, nil
        if ttd.unitSlot == "Auto (Equipped)" then
            local strat = ttd.unitStrategy or "Balance (Best + Starter)"
            if strat == "Cycle Slots" then
                for offset = 1, #equipped do
                    local idx = ((placeCycleIdx + offset - 1) % #equipped) + 1
                    local uid = equipped[idx]
                    local st = getUnitCombatStats(uid, 1)
                    local btn = getHotbarSlotButton(idx)
                    if btn and cash >= st.price then
                        chosenSlot, chosenUnit, chosenStats = idx, uid, st
                        placeCycleIdx = idx
                        break
                    end
                end
            else
                -- Kumpulkan seluruh slot ter-equip beserta powerScore & kelayakan cash
                local strongest, bestAffordable = nil, nil
                for idx, uid in ipairs(equipped) do
                    local btn = getHotbarSlotButton(idx)
                    if btn then
                        local st = getUnitCombatStats(uid, 1)
                        local entry = { idx = idx, uid = uid, st = st }
                        if not strongest or st.powerScore > strongest.st.powerScore then
                            strongest = entry
                        end
                        if cash >= st.price and (not bestAffordable or st.powerScore > bestAffordable.st.powerScore) then
                            bestAffordable = entry
                        end
                    end
                end

                if strat == "Best Affordable" then
                    if bestAffordable then
                        chosenSlot, chosenUnit, chosenStats = bestAffordable.idx, bestAffordable.uid, bestAffordable.st
                    end
                elseif strat == "Save for Best" then
                    if #owned == 0 and bestAffordable then
                        chosenSlot, chosenUnit, chosenStats = bestAffordable.idx, bestAffordable.uid, bestAffordable.st
                    elseif strongest and cash >= strongest.st.price then
                        chosenSlot, chosenUnit, chosenStats = strongest.idx, strongest.uid, strongest.st
                    elseif strongest then
                        setTtdStatus(string.format("Saving for Best Unit: %s ($%d / $%d)…", tostring(strongest.uid), cash, strongest.st.price))
                        return
                    end
                else -- "Balance (Best + Starter)"
                    if #owned < 3 and bestAffordable then
                        -- Pertahanan awal (< 3 unit): langsung pasang unit terbaik yang terjangkau agar tidak kebobolan
                        chosenSlot, chosenUnit, chosenStats = bestAffordable.idx, bestAffordable.uid, bestAffordable.st
                    elseif strongest and bestAffordable then
                        local curWave = readMatchWave() or 1
                        local maxAllowed = tonumber(ttd.maxUnits) or 15
                        if bestAffordable.idx == strongest.idx then
                            chosenSlot, chosenUnit, chosenStats = strongest.idx, strongest.uid, strongest.st
                        elseif #owned >= 4 and cash >= (strongest.st.price * 0.80) then
                            -- Sudah punya >= 4 unit dan cash >= 80% harga unit terbaik: tahan sebentar untuk unit terbaik
                            setTtdStatus(string.format("Balancing for Best Unit: %s ($%d / $%d)…", tostring(strongest.uid), cash, strongest.st.price))
                            return
                        elseif #owned < (maxAllowed - 1) or curWave < (tonumber(ttd.autoSellFromWave) or 8) then
                            -- Gunakan unit tier biasa dulu sambil menunggu cash cukup untuk unit terbaik
                            chosenSlot, chosenUnit, chosenStats = bestAffordable.idx, bestAffordable.uid, bestAffordable.st
                        end
                    end
                end
            end
        else
            local idx = tonumber(string.match(ttd.unitSlot, "%d+")) or 1
            local uid = equipped[idx] or equipped[1]
            local st = getUnitCombatStats(uid, 1)
            local btn = getHotbarSlotButton(idx) or getHotbarSlotButton(1)
            if btn and cash >= st.price then
                chosenSlot, chosenUnit, chosenStats = idx, uid, st
            end
        end

        if not chosenUnit then
            local minCost = math.huge
            for _, uid in ipairs(equipped) do
                minCost = math.min(minCost, getUnitCombatStats(uid, 1).price)
            end
            if cash < minCost then
                setTtdStatus(string.format("Saving Cash ($%d / $%d)…", cash, minCost))
            else
                setTtdStatus("Hotbar unit slot not ready.")
            end
            return
        end

        -- Keseimbangan (Balance) Auto Place vs Auto Upgrade:
        -- * Jika #owned == 0: prioritaskan Auto Place penuh agar pertahanan segera terbentuk.
        -- * Jika #owned >= 3 dan Auto Upgrade aktif + ada upgrade terjangkau: dahulukan upgrade kecuali cash cukup surplus.
        if #owned >= 3 and (ttd.autoUpgrade or ttd.autoFarm) then
            local wave = readMatchWave()
            if not wave or wave >= (tonumber(ttd.upgradeFromWave) or 1) then
                local userMaxLvl = tonumber(ttd.maxUpgradeLevel) or 6
                local minAffordableUpgCost = nil
                for _, u in ipairs(owned) do
                    local st = getUnitCombatStats(u.instance.Name, u.level)
                    local trueMax = math.min(userMaxLvl, st.maxLevel)
                    if u.level < trueMax then
                        local nextSt = getUnitCombatStats(u.instance.Name, u.level + 1)
                        local cost = st.nextPrice or nextSt.price
                        if cash >= cost and (not minAffordableUpgCost or cost < minAffordableUpgCost) then
                            minAffordableUpgCost = cost
                        end
                    end
                end
                if minAffordableUpgCost and cash < (chosenStats.price + minAffordableUpgCost) then
                    setTtdStatus(string.format("Balanced Economy — prioritizing Upgrade ($%d)…", minAffordableUpgCost))
                    actionBackoff["place"] = { fails = 0, nextAt = os.clock() + 1.5 }
                    return
                end
            end
        end

        local slotBtn = getHotbarSlotButton(chosenSlot) or getHotbarSlotButton(1)
        if not slotBtn then
            return
        end

        local pos, isOnScreen = findBestPlacePos(owned, chosenStats.radius, chosenUnit)
        -- Hindari snap kamera (blink-blink): jika tidak ada spot on-screen, tunggu tanpa memaksa kamera berkedip
        if not isOnScreen then
            setTtdStatus("Waiting for visible valid spot (enable View Full Area)…")
            actionBackoff["place"] = { fails = 0, nextAt = os.clock() + 2.5 }
            return
        end
        local beforeCount = #owned
        setTtdStatus(string.format("Smart Place: %s ($%d, R=%d)…", tostring(chosenUnit), chosenStats.price, chosenStats.radius))
        local fw = getFramework()
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        local matchGui = pg and pg:FindFirstChild("Match")
        local im = matchGui and matchGui:FindFirstChild("InspectMenu")
        local ras = matchGui and matchGui:FindFirstChild("RotateAndStop")
        local prevRasVis = ras and ras:IsA("GuiObject") and ras.Visible or nil
        if ras and ras:IsA("GuiObject") then
            ras.Visible = false
        end
        if fw and fw.Placement then
            pcall(function()
                if im and im.Visible and fw.Placement.OpenInspectMenu then
                    fw.Placement.OpenInspectMenu:Fire(nil)
                end
                if fw.Placement.SetTroopRadiusCircleEnabled then fw.Placement.SetTroopRadiusCircleEnabled(false) end
                if fw.Placement.SetRadiusCircleUIEnabled then fw.Placement.SetRadiusCircleUIEnabled(false) end
                if fw.Placement.SetRadiusCirclePartEnabled then fw.Placement.SetRadiusCirclePartEnabled(false) end
            end)
        end
        isMatchActionBusy = true
        -- Sembunyikan sementara model ghost/preview & Highlight placement agar tidak menimbulkan efek blink-blink di layar
        local ghostHideConn = nil
        ghostHideConn = Workspace.ChildAdded:Connect(function(child)
            if child:IsA("Model") and child.Name == tostring(chosenUnit) then
                pcall(function()
                    for _, d in ipairs(child:GetDescendants()) do
                        if d:IsA("BasePart") then
                            d.LocalTransparencyModifier = 1
                        elseif d:IsA("Highlight") then
                            d.FillTransparency = 1
                            d.OutlineTransparency = 1
                        end
                    end
                end)
            end
        end)
        local okPlace = pcall(function()
            if fireGuiButton(slotBtn) then
                -- Pastikan mode placement benar-benar aktif sebelum mengirim klik agar tidak salah klik unit / Sell
                local t0 = os.clock()
                while fw and fw.Placement and not fw.Placement.CurrentlyPlacing and (os.clock() - t0 < 0.25) do
                    task.wait(0.02)
                end
                local curCash = readMatchCash()
                local curCount = #getOwnedUnits()
                local maxAllowed = tonumber(ttd.maxUnits) or 15
                if fw and fw.Placement and fw.Placement.CurrentlyPlacing
                    and (curCash == nil or curCash >= chosenStats.price)
                    and curCount < maxAllowed then
                    clickWorldPoint(pos, 18, isOnScreen)
                end
                if fw and fw.Placement and fw.Placement.Stop then
                    pcall(fw.Placement.Stop)
                end
                pcall(function()
                    if fw and fw.Placement then
                        if fw.Placement.SetTroopRadiusCircleEnabled then fw.Placement.SetTroopRadiusCircleEnabled(false) end
                        if fw.Placement.SetRadiusCircleUIEnabled then fw.Placement.SetRadiusCircleUIEnabled(false) end
                        if fw.Placement.SetRadiusCirclePartEnabled then fw.Placement.SetRadiusCirclePartEnabled(false) end
                        if im and im.Visible and fw.Placement.OpenInspectMenu then
                            fw.Placement.OpenInspectMenu:Fire(nil)
                        end
                    end
                end)
                local spawnWaitStart = os.clock()
                local afterCount = #getOwnedUnits()
                while afterCount <= beforeCount and (os.clock() - spawnWaitStart < 0.24) do
                    task.wait(0.03)
                    afterCount = #getOwnedUnits()
                end
                if afterCount <= beforeCount then
                    -- Catat titik gagal sementara agar tidak terus memaksa di spot yang terhalang
                    table.insert(failedPlaceSpots, { pos = pos, expiresAt = os.clock() + 12 })
                    actionBackoff["place"] = { fails = 1, nextAt = os.clock() + 3.0 }
                    return
                end
            end
            actionBackoff["place"] = { fails = 0, nextAt = os.clock() + 1.8 }
        end)
        if ghostHideConn then
            pcall(function() ghostHideConn:Disconnect() end)
        end
        if ras and ras:IsA("GuiObject") and prevRasVis ~= nil then
            ras.Visible = prevRasVis
        end
        isMatchActionBusy = false
        if not okPlace then
            actionBackoff["place"] = { fails = 1, nextAt = os.clock() + 1.6 }
        end
    end

    local function stepUpgradeOnce()
        if isInLobby() or isCoolingDown("upgrade") or isMatchActionBusy then
            return
        end
        local wave = readMatchWave()
        if wave and wave < (tonumber(ttd.upgradeFromWave) or 1) then
            return
        end

        local owned = getOwnedUnits()
        if #owned == 0 then
            return
        end

        -- Keseimbangan ekonomi: jika Auto Place aktif dan unit masih < 3, utamakan pasang pertahanan awal dulu
        local cash = readMatchCash()
        if (ttd.autoPlace or ttd.autoFarm) and #owned < math.min(3, tonumber(ttd.maxUnits) or 15) then
            local eq = getEquippedTroops()
            if #eq > 0 then
                local firstPrice = getUnitCombatStats(eq[1], 1).price
                if cash ~= nil and cash >= firstPrice and cash < firstPrice + 120 then
                    return
                end
            end
        end

        local userMaxLvl = tonumber(ttd.maxUpgradeLevel) or 6
        local pts = collectPathPoints()
        local refPt = pts[1] or Vector3.zero
        local eligible = {}
        local minMissingCost = math.huge

        for _, u in ipairs(owned) do
            local curStats = getUnitCombatStats(u.instance.Name, u.level)
            local trueMax = math.min(userMaxLvl, curStats.maxLevel)
            if u.level < trueMax then
                local nextStats = getUnitCombatStats(u.instance.Name, u.level + 1)
                local cost = curStats.nextPrice or nextStats.price
                if cash == nil or cash >= cost then
                    local deltaDps = math.max(0.1, nextStats.dps - curStats.dps)
                    local pathDist = (u.pos - refPt).Magnitude
                    local valueScore = (deltaDps / math.max(1, cost)) * 100 + (1 / math.max(10, pathDist)) * 15
                    table.insert(eligible, {
                        unit = u,
                        cost = cost,
                        valueScore = valueScore,
                        pathDist = pathDist,
                    })
                elseif cost < minMissingCost then
                    minMissingCost = cost
                end
            end
        end

        if #eligible == 0 then
            return
        end

        if ttd.upgradePriority == "Highest Level" then
            table.sort(eligible, function(a, b)
                if a.unit.level ~= b.unit.level then return a.unit.level > b.unit.level end
                return a.valueScore > b.valueScore
            end)
        elseif ttd.upgradePriority == "Nearest Path" then
            table.sort(eligible, function(a, b) return a.pathDist < b.pathDist end)
        elseif ttd.upgradePriority == "Lowest Level" then
            table.sort(eligible, function(a, b)
                if a.unit.level ~= b.unit.level then return a.unit.level < b.unit.level end
                return a.valueScore > b.valueScore
            end)
        else -- "Smart (Best Value)"
            table.sort(eligible, function(a, b) return a.valueScore > b.valueScore end)
        end

        local pick = eligible[1]
        local target = pick and pick.unit
        if target and target.instance and target.instance.Parent then
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            local matchGui = pg and pg:FindFirstChild("Match")
            local im = matchGui and matchGui:FindFirstChild("InspectMenu")
            local fw = getFramework()
            if im and fw and fw.Placement and fw.Placement.OpenInspectMenu then
                setTtdStatus(string.format("Smart Upgrade: %s Lv %d -> %d ($%d)…", target.instance.Name, target.level, target.level + 1, pick.cost))
                -- Sembunyikan posisi InspectMenu & matikan radius ring sebelum membuka lalu tutup bersih via OpenInspectMenu:Fire(nil)
                local prevImPos = im.Position
                im.Position = UDim2.new(5, 0, 5, 0)
                pcall(function()
                    if fw.Placement.SetTroopRadiusCircleEnabled then
                        fw.Placement.SetTroopRadiusCircleEnabled(false)
                    end
                    fw.Placement.OpenInspectMenu:Fire(target.instance)
                end)
                task.wait(0.06)
                if im.Visible then
                    local upg = im:FindFirstChild("Upgrade")
                    local upgBtn = upg and upg:FindFirstChild("UpgradeButton")
                    if upgBtn and upgBtn:IsA("GuiButton") then
                        fireGuiButton(upgBtn)
                    end
                end
                pcall(function()
                    fw.Placement.OpenInspectMenu:Fire(nil)
                    if fw.Placement.SetTroopRadiusCircleEnabled then
                        fw.Placement.SetTroopRadiusCircleEnabled(false)
                    end
                end)
                im.Visible = false
                im.Position = prevImPos
            end
            actionBackoff["upgrade"] = { fails = 0, nextAt = os.clock() + 1.4 }
        end
    end

    local function stepSellWeakOnce()
        if isInLobby() or isCoolingDown("sell") or isMatchActionBusy then
            return
        end
        local wave = readMatchWave()
        if not wave or wave < (tonumber(ttd.autoSellFromWave) or 8) then
            return
        end
        local owned = getOwnedUnits()
        -- Jangan pernah menjual jika unit tersisa <= 1 agar pertahanan tidak kosong
        if #owned <= 1 then
            return
        end

        local equipped = getEquippedTroops()
        local strongest = nil
        for idx, uid in ipairs(equipped) do
            if getHotbarSlotButton(idx) then
                local st = getUnitCombatStats(uid, 1)
                if not strongest or st.powerScore > strongest.st.powerScore then
                    strongest = { uid = uid, st = st }
                end
            end
        end
        if not strongest then
            return
        end

        local cash = readMatchCash() or 0
        local maxAllowed = tonumber(ttd.maxUnits) or 15
        local weakCandidate = nil
        for _, u in ipairs(owned) do
            local st = getUnitCombatStats(u.instance.Name, u.level)
            local baseSt = getUnitCombatStats(u.instance.Name, 1)
            -- Hanya jual unit yang tier-nya jauh di bawah unit terbaik (< 75% powerScore)
            if baseSt.powerScore < (strongest.st.powerScore * 0.75) and st.powerScore < (strongest.st.powerScore * 0.85) then
                local estRefund = math.floor(baseSt.price * 0.5)
                local canReplaceNow = (#owned >= maxAllowed) or ((#owned >= 3) and (cash + estRefund >= strongest.st.price))
                if canReplaceNow then
                    if not weakCandidate or st.powerScore < weakCandidate.score then
                        weakCandidate = { unit = u, score = st.powerScore, basePrice = baseSt.price }
                    end
                end
            end
        end

        if not weakCandidate then
            return
        end

        local target = weakCandidate.unit
        if target and target.instance and target.instance.Parent then
            local pg = LocalPlayer:FindFirstChild("PlayerGui")
            local matchGui = pg and pg:FindFirstChild("Match")
            local im = matchGui and matchGui:FindFirstChild("InspectMenu")
            local fw = getFramework()
            if im and fw and fw.Placement and fw.Placement.OpenInspectMenu then
                isMatchActionBusy = true
                local prevImPos = im.Position
                pcall(function()
                    setTtdStatus(string.format("Auto Sell Weak Unit: %s Lv %d (Wave %d)…", target.instance.Name, target.level, wave))
                    im.Position = UDim2.new(5, 0, 5, 0)
                    if fw.Placement.SetTroopRadiusCircleEnabled then
                        fw.Placement.SetTroopRadiusCircleEnabled(false)
                    end
                    fw.Placement.OpenInspectMenu:Fire(target.instance)
                    task.wait(0.06)
                    if im.Visible then
                        local sellBtn = im:FindFirstChild("SellButton")
                        if sellBtn and sellBtn:IsA("GuiButton") then
                            fireGuiButton(sellBtn)
                        end
                    end
                    fw.Placement.OpenInspectMenu:Fire(nil)
                    if fw.Placement.SetTroopRadiusCircleEnabled then
                        fw.Placement.SetTroopRadiusCircleEnabled(false)
                    end
                    im.Visible = false
                end)
                im.Position = prevImPos
                isMatchActionBusy = false
                actionBackoff["sell"] = { fails = 0, nextAt = os.clock() + 3.5 }
            end
        end
    end

    local function findSkipWaveButton(matchGui)
        if not matchGui then
            return nil
        end
        local mi = matchGui:FindFirstChild("MatchInfo")
        local topText = mi and mi:FindFirstChild("TopText")
        local skipWave = topText and topText:FindFirstChild("SkipWave")
        local skipFrame = skipWave and skipWave:FindFirstChild("SkipButton")
        local exactBtn = skipFrame and skipFrame:FindFirstChild("SkipWave")
        if exactBtn and exactBtn:IsA("GuiButton") and exactBtn.Visible then
            return exactBtn
        end
        if skipWave then
            local btn = skipWave:FindFirstChildWhichIsA("GuiButton", true)
            if btn and btn.Visible then
                return btn
            end
        end
        return nil
    end

    local function stepNextOnce()
        if isInLobby() then
            playAgainSent = false
            returnLobbySent = false
            return
        end
        local pg = LocalPlayer:FindFirstChild("PlayerGui")

        if (ttd.autoSkip or ttd.autoFarm) and not isCoolingDown("skip") then
            local md = ReplicatedStorage:FindFirstChild("MatchData")
            local skipFolder = md and md:FindFirstChild("Skip")
            local canSkip = skipFolder and skipFolder:FindFirstChild("CanSkip")
            local votedPlayers = skipFolder and skipFolder:FindFirstChild("VotedPlayers")
            local uidStr = tostring(LocalPlayer.UserId)
            local alreadyVoted = votedPlayers and votedPlayers:FindFirstChild(uidStr) ~= nil
            if canSkip and canSkip:IsA("BoolValue") and canSkip.Value == true and not alreadyVoted then
                local matchGui = pg and pg:FindFirstChild("Match")
                local skipBtn = findSkipWaveButton(matchGui)
                if skipBtn then
                    fireGuiButton(skipBtn)
                    actionBackoff["skip"] = { fails = 0, nextAt = os.clock() + 2.5 }
                end
            end
        end

        if ttd.autoReplay or ttd.autoNext or ttd.autoFarm then
            local finishUi = pg and pg:FindFirstChild("FinishUI")
            local matchFinish = finishUi and finishUi:FindFirstChild("MatchFinish")
            local mfFrame = matchFinish and matchFinish:FindFirstChild("MatchFinishFrame")
            if mfFrame and mfFrame:IsA("GuiObject") and mfFrame.Visible == true then
                local endOpts = mfFrame:FindFirstChild("EndOptions")
                if not endOpts then
                    return
                end
                -- Replay Match (PlayAgainButton) terpisah dari Auto Next (ReturnToLobbyButton)
                if (ttd.autoReplay or (ttd.autoFarm and not ttd.autoNext)) and not playAgainSent then
                    local pa = endOpts:FindFirstChild("PlayAgain")
                    local bf = pa and pa:FindFirstChild("ButtonFrame")
                    local paBtn = (bf and bf:FindFirstChild("PlayAgainButton")) or (pa and pa:FindFirstChildWhichIsA("GuiButton", true))
                    if paBtn and paBtn:IsA("GuiButton") then
                        playAgainSent = true
                        setTtdStatus("Match finished — voting Replay Match…")
                        fireGuiButton(paBtn)
                    end
                elseif ttd.autoNext and not returnLobbySent then
                    local rtl = endOpts:FindFirstChild("ReturnToLobby")
                    local rtlBtn = (rtl and rtl:FindFirstChild("ReturnToLobbyButton")) or (rtl and rtl:FindFirstChildWhichIsA("GuiButton", true))
                    if rtlBtn and rtlBtn:IsA("GuiButton") then
                        returnLobbySent = true
                        setTtdStatus("Match finished — Auto Next (returning to Lobby)…")
                        fireGuiButton(rtlBtn)
                    end
                end
            end
        end
    end

    startPlayLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and ttd.autoPlay and token == playToken do
                pcall(stepPlayOnce)
                task.wait(1.0)
            end
        end)
    end

    startFarmLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and ttd.autoFarm and token == farmToken do
                if isInLobby() then
                    if ttd.autoPlay then
                        -- Play loop sudah menangani Lobby; jangan jalankan dua kali (cegah double Start/Walk)
                        if playToken == 0 then
                            playToken = 1
                            startPlayLoop(playToken)
                        end
                    else
                        setTtdStatus("Auto Farm active (In Lobby — enable Auto Play to start match).")
                    end
                    task.wait(2.0)
                else
                    -- Jika unit masih < 3, prioritaskan Auto Place dulu; jika >= 3, dahulukan Auto Upgrade
                    if #getOwnedUnits() < 3 then
                        pcall(stepPlaceOnce)
                        if not (STATE.alive() and ttd.autoFarm and token == farmToken) then break end
                        pcall(stepUpgradeOnce)
                    else
                        pcall(stepUpgradeOnce)
                        if not (STATE.alive() and ttd.autoFarm and token == farmToken) then break end
                        pcall(stepPlaceOnce)
                    end
                    if not (STATE.alive() and ttd.autoFarm and token == farmToken) then break end
                    if ttd.autoSell then
                        pcall(stepSellWeakOnce)
                        if not (STATE.alive() and ttd.autoFarm and token == farmToken) then break end
                    end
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
            while STATE.alive() and (ttd.autoSkip or ttd.autoNext or ttd.autoReplay) and token == nextToken do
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

    startSellLoop = function(token)
        STATE.spawn(function()
            while STATE.alive() and ttd.autoSell and token == sellToken do
                if not ttd.autoFarm then
                    pcall(stepSellWeakOnce)
                end
                task.wait(2.0)
            end
        end)
    end

    -- Resume loop untuk toggle yang sudah ON (state dipertahankan saat re-execute),
    -- agar UI yang tampil ON benar-benar berjalan dan tidak "diam" tanpa loop.
    STATE.spawn(function()
        task.wait(1.0)
        if not STATE.alive() then return end
        if ttd.autoPlay then playToken = playToken + 1; startPlayLoop(playToken) end
        if ttd.autoFarm then farmToken = farmToken + 1; startFarmLoop(farmToken) end
        if ttd.autoPlace then placeToken = placeToken + 1; startPlaceLoop(placeToken) end
        if ttd.autoUpgrade then upgradeToken = upgradeToken + 1; startUpgradeLoop(upgradeToken) end
        if ttd.autoSkip or ttd.autoNext or ttd.autoReplay then nextToken = nextToken + 1; startNextLoop(nextToken) end
        if ttd.autoClaim then claimToken = claimToken + 1; startClaimLoop(claimToken) end
        if ttd.autoSell then sellToken = sellToken + 1; startSellLoop(sellToken) end
    end)

    -- ============================================================
    -- Tab 3: Changelogs
    -- ============================================================
    local TabChangelog = Window:Tab({
        Title = "Changelogs",
        Icon = "scroll-text",
    })

    local TTD_CHANGELOGS = {
        {
            version = "v2.5.0",
            date = "2026-12-07",
            items = {
                "Anti-loss tiered Balance strategy: places affordable ordinary units early (< 3 units or < 80% best-unit cash) so defense never leaks, then transitions to Best Units as cash scales",
                "Added Auto Sell Weak Units + Auto Sell From Wave slider: silently sells outdated low-tier units when slots are full or to fund Best Units without touching carry units",
            },
        },
        {
            version = "v2.4.0",
            date = "2026-12-07",
            items = {
                "Added Unit Strategy ('Balance (Best + Starter)', 'Best Affordable', 'Save for Best', 'Cycle Slots') to Auto Place Best Spot",
                "Scores equipped units by DPS, AttackRadius, Price, and Rarity so the strongest affordable unit is prioritized when Match Cash allows",
                "Balance mode places starter defense immediately when 0 units exist, then saves for/places top-tier units as cash & waves scale",
            },
        },
        {
            version = "v2.3.4",
            date = "2026-12-07",
            items = {
                "Fix Auto Place & Auto Upgrade blocked by checkNoCover returning false on un-offset template models (restores immediate placement & upgrade flow)",
            },
        },
        {
            version = "v2.3.3",
            date = "2026-12-07",
            items = {
                "Fixed cursor priority race in Auto Place Best Spot: moved CURSOR_PIN_BIND from Input + 1 (1001) to First - 1 (-1) with MouseDeltaSensitivity = 0 guard so Placement always reads the pinned target before user mouse drift",
            },
        },
        {
            version = "v2.3.2",
            date = "2026-12-07",
            items = {
                "Eliminated camera blink & spam place: skips placement when no uncovered on-screen spot exists (no camera snap) and enforces 1.8s–3.0s debounce",
                "Strict Match Cash & SharedFunctions zone validation (checkNoCover + checkNoObstruction) before every placement",
                "Balanced economy between Auto Place and Auto Upgrade: prioritizes Auto Place when 0 units are placed, then prioritizes affordable Upgrades once >= 3 units are active",
            },
        },
        {
            version = "v2.3.1",
            date = "2026-12-07",
            items = {
                "Eliminated Auto Place blink-blink & stutter: hides 3D placement ghost/Highlight via temporary ChildAdded, scans up to 48 candidates for on-screen placement without camera snap, and uses 3-frame RenderStepped lock + early spawn poll",
            },
        },
        {
            version = "v2.3.0",
            date = "2026-12-07",
            items = {
                "Optimized Auto Place Best Spot: cached Route polyline + WindUI window frame, two-pass scoring with per-24-probe yields to eliminate lag/freeze/stutter",
                "Fixed Auto Skip Wave: targets MatchInfo.TopText.SkipWave.SkipButton.SkipWave TextButton (previously skipped Frame)",
                "Separated Auto Next (ReturnToLobbyButton for next match) and Replay Match (PlayAgainButton) into distinct toggles and handlers",
            },
        },
        {
            version = "v2.2.2",
            date = "2026-12-07",
            items = {
                "Added mutual-exclusion lock (isMatchActionBusy) between Auto Place and Auto Upgrade so OpenInspectMenu cannot collide with placement",
                "Pre-click re-validation of cash, Max Placed Units, and UI obstruction + guaranteed Placement.Stop() and radius-circle cleanup",
            },
        },
        {
            version = "v2.2.1",
            date = "2026-12-07",
            items = {
                "Placement state guard: waits for Placement.CurrentlyPlacing before clicking and closes InspectMenu before/after placement so accidental unit selection or Sell cannot occur",
                "Dynamic viewport projection inside RenderPriority.Input + 1 cursor pin so moving both mouse and camera simultaneously never drifts placement",
            },
        },
        {
            version = "v2.2.0",
            date = "2026-12-07",
            items = {
                "Cursor-immune Auto Place Best Spot: binds cursor lock at RenderPriority.Input + 1 for 3 frames during placement so moving/idle mouse never drifts target, then restores original cursor position",
            },
        },
        {
            version = "v2.1.9",
            date = "2026-12-07",
            items = {
                "UI-aware & cursor-independent Auto Place: skips spots covered by WindUI/HUD and locks mouse move to RenderStepped right before click",
                "Fixed indoor View Full Area camera using upward ceiling raycast + corner-to-corner FOV 82 overview",
            },
        },
        {
            version = "v2.1.8",
            date = "2026-12-07",
            items = {
                "Fix Auto Place stuck on path: raycastGround no longer ignores Path/Decoration/Barriers so spots on roads are rejected before clicking",
                "Fix View Full Area camera: binds at Enum.RenderPriority.Camera.Value + 5 (after CameraModule) with ceiling/roof check and FOV 78 overview",
                "Disable troop radius ring before & after OpenInspectMenu in Auto Upgrade",
            },
        },
        {
            version = "v2.1.7",
            date = "2026-12-06",
            items = {
                "Silent background hide for Auto Upgrade & Auto Place: closes InspectMenu cleanly via OpenInspectMenu:Fire(nil), clears white troop radius circle, and hides RotateAndStop placement prompt",
                "Added View Full Area toggle for full-arena overview during Matches with automatic camera restore on disable, Lobby, or cleanup",
            },
        },
        {
            version = "v2.1.6",
            date = "2026-12-06",
            items = {
                "Background Full-View Auto Upgrade: uses Placement.OpenInspectMenu + auto-hides InspectMenu with zero camera movement",
                "Background Full-View Auto Place: prioritizes on-screen best spots with zero camera snap and hides radius circle overlays",
            },
        },
        {
            version = "v2.1.5",
            date = "2026-12-06",
            items = {
                "Smart Auto Place Best Spot: ordered Route polyline sampling, unit AttackRadius coverage scoring, choke-point weighting, anti-overlap with teammates, and failed-spot cooldown cache",
                "Smart Auto Upgrade: added 'Smart (Best Value)' DPS-per-dollar scoring, exact TroopDatas GetNextLevelPrice/GetMaxLevel cash checks, and early-game placement balance",
                "Clean release version display (v2.1.5) across UI header, registry, and changelogs",
            },
        },
        {
            version = "v2.1.4",
            date = "2026-12-06",
            items = {
                "Smooth continuous Lobby navigator: look-ahead waypoint tracking + distance-based stuck detection eliminates stuttered walking",
                "Prevent Error Code 267 kicks permanently: eliminated all direct MultiboxFramework.Network.Fire calls (which tripped IsVaild() stack checks) and routed all actions through official UI buttons + VirtualInputManager world clicks",
                "Aligned all Match automation with live TTD scripts: TryPlaceTroop (Vector3 + Ground raycast), UpgradeTroop, VoteSkipWave (CanSkip check), VoteMap, and FinishUI PlayMatchAgain",
                "Auto-resume active toggles across hub reloads",
            },
        },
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
        restoreArenaCamera()
        isMatchActionBusy = false
        pcall(function() RunService:UnbindFromRenderStep(CURSOR_PIN_BIND) end)
        cachedTroopsFolder = nil
        cachedFramework = nil
        cachedPathPoints = nil
        cachedPathMapKey = nil
        cachedHubFrame = nil
        activeQueueId = nil
        activeQueueInfo = nil
        lastDiffSentForQueue = nil
        table.clear(failedPlaceSpots)
        table.clear(actionBackoff)
        if afkConn then
            pcall(function() afkConn:Disconnect() end)
            afkConn = nil
        end
    end)

    -- Register isolated telemetry provider for Toilet Tower Defense
    if Telemetry and type(Telemetry.registerProvider) == "function" then
        Telemetry.registerProvider("toilet-tower-defense", function()
            local ls = LocalPlayer:FindFirstChild("leaderstats")
            local gems = 0
            local coins = tonumber(ttd.cash) or 0
            if ls then
                local gObj = ls:FindFirstChild("Gems") or ls:FindFirstChild("Diamonds")
                if gObj and typeof(gObj.Value) == "number" then
                    gems = gObj.Value
                end
                local cObj = ls:FindFirstChild("Coins") or ls:FindFirstChild("Cash")
                if cObj and typeof(cObj.Value) == "number" and coins == 0 then
                    coins = cObj.Value
                end
            end
            local waveVal = tonumber(ttd.wave) or 0
            local inLobby = (game.PlaceId == LOBBY_PLACE_ID)
            local modeParts = {}
            if ttd.autoFarm then table.insert(modeParts, "Auto Farm") end
            if ttd.autoPlace then table.insert(modeParts, "Auto Place") end
            if ttd.autoUpgrade then table.insert(modeParts, "Auto Upgrade") end
            local activityStr = #modeParts > 0 and table.concat(modeParts, " + ") or (inLobby and "Lobby" or "In Match")
            return {
                currency = gems > 0 and gems or coins,
                specialCurrencies = {
                    coins = coins,
                    crates = 0,
                    mythics = 0,
                    boosts = 0,
                },
                inventoryCounts = {
                    Units = type(cachedEquippedTroops) == "table" and #cachedEquippedTroops or 0,
                    Crates = 0,
                },
                progress = inLobby and "Lobby" or ("Wave " .. tostring(waveVal)),
                activity = activityStr,
            }
        end)
    end

    TabDashboard:Select()
    print(string.format("[QBX] TTD %s initialized PlaceId=%s GameId=%s", HUB_VERSION, tostring(game.PlaceId), tostring(game.GameId)))
end

-- Standalone compatibility: jika dieksekusi langsung tanpa router main.lua
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
