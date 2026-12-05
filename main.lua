--[[
    QUANTUMBLOXHUB — Own A World
    UI: WindUI | Toggle: RightShift
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local Stats = game:GetService("Stats")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer

-- ============================================================
-- State (kompatibel dengan live-reload maupun standalone loadstring)
-- ============================================================
local STATE = STATE
if type(STATE) ~= "table" or not STATE.alive then
    local genv = type(getgenv) == "function" and getgenv() or _G
    if type(genv.__QBX_CLEANUP) == "function" then
        pcall(genv.__QBX_CLEANUP)
    end

    local alive = true
    local conns = {}
    local cleanups = {}

    STATE = {}
    function STATE.alive()
        return alive
    end
    function STATE.connect(signal, fn)
        local c = signal:Connect(fn)
        table.insert(conns, c)
        return c
    end
    function STATE.onCleanup(fn)
        table.insert(cleanups, fn)
    end
    function STATE.namecallHook(methodName, fn)
        if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
            return
        end
        local old
        old = hookmetamethod(game, "__namecall", function(self, ...)
            if alive and getnamecallmethod() == methodName then
                local r = fn(self, methodName, ...)
                if r ~= nil then
                    return r
                end
            end
            return old(self, ...)
        end)
    end

    genv.__QBX_CLEANUP = function()
        alive = false
        for _, c in ipairs(conns) do
            pcall(function() c:Disconnect() end)
        end
        for _, fn in ipairs(cleanups) do
            pcall(fn)
        end
    end
end

STATE.data = STATE.data or {
    gems = 0,
    world = "Unknown",
    fps = 0,
    ping = "…",
    players = 0,
}

local cfg = STATE.cfg or {}
STATE.cfg = cfg
cfg.autoFishing = cfg.autoFishing or false
cfg.autoCast = cfg.autoCast or false
cfg.autoReel = cfg.autoReel or false
cfg.bait = cfg.bait or "Worm"
cfg.castDelay = cfg.castDelay or 1.5
cfg.hidePlayers = cfg.hidePlayers or false
cfg.potato = cfg.potato or false
cfg.boostFps = cfg.boostFps or false

-- notifikasi (didefinisikan awal karena bisa dipanggil callback saat load)
STATE.notify = STATE.notify or function(title, content)
    pcall(function()
        if WindUIRef then
            WindUIRef:Notify({
                Title = title,
                Content = content,
                Duration = 2,
            })
        end
    end)
end

-- ============================================================
-- WindUI
-- ============================================================
local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
WindUIRef = WindUI

-- bersihkan window lama kalau ada (anti dobel saat reload)
if STATE.window and STATE.window.Destroy then
    pcall(function() STATE.window:Destroy() end)
    STATE.window = nil
end

local Window = WindUI:CreateWindow({
    Title = "QUANTUMBLOXHUB",
    Icon = "fish",
    Author = "Own A World",
    Folder = "QUANTUMBLOXHUB",
    Size = UDim2.fromOffset(580, 460),
    Theme = "Dark",
    ToggleKey = Enum.KeyCode.RightShift,
    Topbar = { Height = 52, ButtonsType = "Mac" }, -- traffic light seperti referensi
    User = { Enabled = true, Anonymous = false },
})
STATE.window = Window

-- ============================================================
-- Tab 1: Dashboard
-- ============================================================
local TabDashboard = Window:Tab({
    Title = "Dashboard",
    Icon = "layout-dashboard",
})

TabDashboard:Paragraph({
    Title = "Statistic Player",
    Desc = "Live player & server statistics",
})

local Stat = {}
local statOrder = { "gems", "fps", "ping", "players", "identity", "world" }
local statTitles = {
    gems = "Gems",
    fps = "FPS",
    ping = "Ping",
    players = "Players",
    identity = "Identity",
    world = "World",
}

for _, key in ipairs(statOrder) do
    Stat[key] = TabDashboard:Paragraph({
        Title = statTitles[key],
        Desc = "…",
    })
end

-- ============================================================
-- Tab 2: Auto Fishing
-- ============================================================
local TabFishing = Window:Tab({
    Title = "Auto Fishing",
    Icon = "fish",
})

TabFishing:Section({ Title = "Fishing", Icon = "fish" })

TabFishing:Toggle({
    Title = "Auto Fishing",
    Desc = "Master switch — mengaktifkan cast & reel otomatis",
    Value = cfg.autoFishing,
    Flag = "auto_fishing",
    Callback = function(state)
        cfg.autoFishing = state
        STATE.notify("Auto Fishing", state and "ON" or "OFF")
    end,
})

TabFishing:Toggle({
    Title = "Auto Cast",
    Desc = "Menekan di puncak meter tenaga (Perfect Cast)",
    Value = cfg.autoCast,
    Flag = "auto_cast",
    Callback = function(state)
        cfg.autoCast = state
    end,
})

TabFishing:Toggle({
    Title = "Auto Reel",
    Desc = "Menjaga bar ikan tetap di zona aman",
    Value = cfg.autoReel,
    Flag = "auto_reel",
    Callback = function(state)
        cfg.autoReel = state
    end,
})

-- daftar bait diambil dari konten game (array { id, name }), fallback ke daftar statis
local baitValues = { "Worm Bait", "Shrimp Lure", "Glowing Lure" }
local baitMap = {
    ["Worm Bait"] = 3633,
    ["Shrimp Lure"] = 3634,
    ["Glowing Lure"] = 3635,
}
pcall(function()
    local Fishing = require(ReplicatedStorage.Sprout.Content.Fishing)
    if Fishing and Fishing.BAITS then
        local list = {}
        local map = {}
        for _, entry in pairs(Fishing.BAITS) do
            if type(entry) == "table" and entry.name and entry.id then
                local name = tostring(entry.name)
                table.insert(list, name)
                map[name] = entry.id
            end
        end
        if #list > 0 then
            baitValues = list
            baitMap = map
        end
    end
end)

local selectedBait = cfg.bait
if not table.find(baitValues, selectedBait) then
    selectedBait = baitValues[1]
    cfg.bait = selectedBait
end

TabFishing:Dropdown({
    Title = "Bait",
    Desc = "Bait yang dipakai saat cast",
    Values = baitValues,
    Value = selectedBait,
    Flag = "bait",
    Callback = function(selected)
        cfg.bait = selected
    end,
})

TabFishing:Slider({
    Title = "Delay Antar Cast",
    Desc = "Jeda (detik) sebelum cast berikutnya",
    Value = { Min = 0.5, Max = 5, Default = cfg.castDelay },
    Step = 0.1,
    Flag = "cast_delay",
    Callback = function(value)
        cfg.castDelay = value
    end,
})

local FishStatus = TabFishing:Paragraph({
    Title = "Status",
    Desc = "Idle — aktifkan Auto Fishing untuk mulai.",
})

-- ============================================================
-- Tab 3: Auto BFG
-- ============================================================
local TabBfg = Window:Tab({
    Title = "Auto BFG",
    Icon = "rocket",
})

TabBfg:Paragraph({
    Title = "COMING SOON",
    Desc = "Fitur ini sedang dalam pengembangan. Pantau terus update QUANTUMBLOXHUB.",
    Image = "clock",
    ImageSize = 32,
})

-- ============================================================
-- Tab 4: Settings
-- ============================================================
local TabSettings = Window:Tab({
    Title = "Settings",
    Icon = "settings",
})

TabSettings:Section({ Title = "Performance", Icon = "gauge" })

-- ---------- Hide All Player ----------
local hiddenConnections = {}

local function applyHide(player)
    if player == LocalPlayer then
        return
    end
    local char = player.Character
    if not char then
        return
    end
    for _, part in ipairs(char:GetDescendants()) do
        if part:IsA("BasePart") then
            part.LocalTransparencyModifier = 1
        elseif part:IsA("Decal") then
            part.Transparency = 1
        end
    end
end

local function setHideAll(enabled)
    cfg.hidePlayers = enabled

    for _, conn in ipairs(hiddenConnections) do
        conn:Disconnect()
    end
    hiddenConnections = {}

    if not enabled then
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and player.Character then
                for _, part in ipairs(player.Character:GetDescendants()) do
                    if part:IsA("BasePart") then
                        part.LocalTransparencyModifier = 0
                    elseif part:IsA("Decal") then
                        part.Transparency = 0
                    end
                end
            end
        end
        return
    end

    for _, player in ipairs(Players:GetPlayers()) do
        applyHide(player)
        if player ~= LocalPlayer then
            STATE.connect(player.CharacterAdded, function()
                task.defer(applyHide, player)
            end)
        end
    end
end

TabSettings:Toggle({
    Title = "Hide All Player",
    Desc = "Menyembunyikan karakter player lain secara lokal",
    Value = cfg.hidePlayers,
    Flag = "hide_players",
    Callback = function(state)
        setHideAll(state)
    end,
})

-- ---------- Potato Mode / Boost FPS ----------
local savedQuality = nil
local savedShadows = nil

local function setPotato(enabled)
    cfg.potato = enabled
    pcall(function()
        local Settings = game:GetService("Settings")
        if enabled then
            if savedQuality == nil then
                savedQuality = Settings.RenderingQualityLevel
            end
            Settings.RenderingQualityLevel = 1
            Lighting.GlobalShadows = false
        else
            if savedQuality then
                Settings.RenderingQualityLevel = savedQuality
                savedQuality = nil
            end
            if not cfg.boostFps then
                Lighting.GlobalShadows = true
            end
        end
    end)
end

local function setBoostFps(enabled)
    cfg.boostFps = enabled
    pcall(function()
        if enabled then
            Lighting.GlobalShadows = false
            for _, item in ipairs(Lighting:GetChildren()) do
                if item:IsA("Atmosphere") or item:IsA("BloomEffect") or item:IsA("SunRaysEffect") then
                    item.Enabled = false
                end
            end
        else
            for _, item in ipairs(Lighting:GetChildren()) do
                if item:IsA("Atmosphere") or item:IsA("BloomEffect") or item:IsA("SunRaysEffect") then
                    item.Enabled = true
                end
            end
            if not cfg.potato then
                Lighting.GlobalShadows = true
            end
        end
    end)
end

TabSettings:Toggle({
    Title = "Potato Mode",
    Desc = "Turunkan kualitas rendering seminimal mungkin",
    Value = cfg.potato,
    Flag = "potato",
    Callback = function(state)
        setPotato(state)
    end,
})

TabSettings:Toggle({
    Title = "Boost FPS",
    Desc = "Matikan shadow & efek cahaya berat",
    Value = cfg.boostFps,
    Flag = "boost_fps",
    Callback = function(state)
        setBoostFps(state)
    end,
})

TabSettings:Section({ Title = "Interface", Icon = "monitor" })

TabSettings:Dropdown({
    Title = "Theme",
    Values = { "Dark", "Light" },
    Value = "Dark",
    Flag = "theme",
    Callback = function(selected)
        pcall(function()
            Window:SetTheme(selected)
        end)
    end,
})

TabSettings:Paragraph({
    Title = "QUANTUMBLOXHUB",
    Desc = "Toggle UI: RightShift",
})

-- ============================================================
-- Pengumpulan data Dashboard
-- ============================================================

-- sumber data langsung dari HUD game (lebih andal daripada menunggu pesan Net)
local function findHud()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    return pg and pg:FindFirstChild("SproutHud")
end

-- jalur relatif terhadap SproutHud; langkah pertama dicari rekursif (nama "Frame" ambigu)
local function walkHud(path)
    local hud = findHud()
    if not hud or #path == 0 then
        return nil
    end
    local obj = hud:FindFirstChild(path[1], true)
    if not obj then
        return nil
    end
    for i = 2, #path do
        obj = obj:FindFirstChild(path[i])
        if not obj then
            return nil
        end
    end
    return obj
end

local function readHudNumber(path)
    local obj = walkHud(path)
    local text = obj and obj.Text
    if type(text) ~= "string" then
        return nil
    end
    local clean = text:gsub(",", "")
    return tonumber(clean)
end

local function readHudText(path)
    local obj = walkHud(path)
    local text = obj and obj.Text
    if type(text) == "string" and text ~= "" then
        return text
    end
    return nil
end

local GEMS_PATH = { "Frame", "WorldHud", "PlayerCard", "Frame", "Frame", "TextLabel" }
local WORLD_PATH = { "Frame", "WorldHud", "TextLabel" }

-- ============================================================
-- Auto Fishing Engine
-- ============================================================
STATE.fish = STATE.fish or {
    active = false,
    phase = "done",
    lastTile = nil,
    boltQueue = {},
}

local function setFishStatus(text)
    pcall(function()
        if FishStatus then
            FishStatus:SetDesc(text)
        end
    end)
end

-- dengarkan Net sebagai pelengkap & event fishing
local netOk, net = pcall(function()
    return ReplicatedStorage:WaitForChild("Sprout"):WaitForChild("Net"):WaitForChild("Net")
end)

local FishReel = nil
pcall(function()
    FishReel = require(ReplicatedStorage:WaitForChild("Sprout"):WaitForChild("FishReel"))
end)

-- tangkap koordinat air terakhir dari packet "use" agar cast berikutnya bisa berjalan walau window tidak fokus
if netOk and net and STATE.namecallHook then
    STATE.namecallHook("FireServer", function(self, method, a1, a2, a3)
        if self == net and a1 == "use" and type(a2) == "number" and type(a3) == "number" then
            STATE.fish.lastTile = { x = a2, y = a3 }
        end
    end)
end

local function runAutoReel(payload)
    if not FishReel or not net then
        return
    end
    local seed = payload.seed or math.random(1, 2147483646)
    local sim = FishReel.new(payload, seed)
    local toggles = {}
    local boltSteps = {}
    local prevHolding = false
    local acc = 0
    local stepDt = FishReel.STEP or (1 / 60)

    while STATE.alive() and STATE.fish.phase == "reel" and cfg.autoFishing and cfg.autoReel do
        local dt = RunService.Heartbeat:Wait()
        acc = acc + math.min(dt, 0.05)

        local finished = nil
        while acc >= stepDt and not finished do
            acc = acc - stepDt

            -- terapkan bolt jika ada
            if #STATE.fish.boltQueue > 0 then
                for _, b in ipairs(STATE.fish.boltQueue) do
                    if b.seed == seed and b.idx == #boltSteps + 1 then
                        FishReel.bolt(sim, b.val)
                        table.insert(boltSteps, sim.n)
                    end
                end
                table.clear(STATE.fish.boltQueue)
            end

            -- kejar posisi ikan di tengah zona hijau (dengan sedikit lookahead kecepatan)
            local zoneCenter = sim.x + sim.width * 0.5 + (sim.v or 0) * 0.06
            local holding = sim.fish > zoneCenter
            if holding ~= prevHolding then
                prevHolding = holding
                table.insert(toggles, sim.n)
            end

            finished = FishReel.step(sim, holding)
        end

        if finished == "win" then
            net:FireServer("fishReel", "win", sim.n, FishReel.encode(toggles), table.concat(boltSteps, ","))
            setFishStatus("Catch! (" .. (sim.perfect and "Perfect" or "OK") .. ")")
            break
        elseif finished == "lose" then
            net:FireServer("fishReel", payload.heavy and "snap" or "lose")
            setFishStatus("Terlepas…")
            break
        end
    end
end

if netOk and net then
    STATE.connect(net.OnClientEvent, function(cmd, a1, a2, a3)
        if cmd == "inv" and type(a1) == "table" and a1.gems then
            STATE.data.gems = a1.gems
        elseif cmd == "worldInit" and type(a1) == "table" and a1.name then
            STATE.data.world = tostring(a1.name)
        elseif cmd == "fishBolt" then
            table.insert(STATE.fish.boltQueue, { seed = a1, idx = a2, val = a3 })
        elseif cmd == "fishResult" then
            STATE.fish.active = false
            STATE.fish.phase = "done"
            if cfg.autoFishing then
                setFishStatus("Caught! Menunggu delay…")
            end
        elseif cmd == "fishState" and type(a1) == "table" then
            local phase = a1.phase or "done"
            STATE.fish.phase = phase
            STATE.fish.active = (phase ~= "done")

            if phase == "charge" and cfg.autoFishing and cfg.autoCast then
                setFishStatus("Charging (Perfect Cast)…")
                task.spawn(function()
                    task.wait(0.06)
                    if STATE.fish.phase ~= "charge" or not cfg.autoFishing or not cfg.autoCast or not STATE.alive() then
                        return
                    end
                    net:FireServer("fishReel", "charge")
                    local sweet = a1.sweet or { 0.78, 0.92 }
                    local mid = (sweet[1] + sweet[2]) * 0.5
                    task.wait((a1.period or 1.2) * mid)
                    if STATE.fish.phase == "charge" and cfg.autoFishing and cfg.autoCast and STATE.alive() then
                        net:FireServer("fishReel", "cast")
                    end
                end)
            elseif phase == "wait" and cfg.autoFishing then
                setFishStatus("Menunggu ikan menggigit…")
            elseif phase == "reel" and cfg.autoFishing and cfg.autoReel then
                setFishStatus("Reeling…")
                table.clear(STATE.fish.boltQueue)
                task.spawn(runAutoReel, a1)
            elseif phase == "done" then
                STATE.fish.active = false
                setFishStatus(cfg.autoFishing and "Siap cast berikutnya…" or "Idle")
            end
        end
    end)
end

-- Loop Auto Cast
task.spawn(function()
    local nextCastAt = 0
    while STATE.alive() do
        if cfg.autoFishing and not STATE.fish.active and os.clock() >= nextCastAt then
            if STATE.fish.lastTile and netOk and net then
                local baitId = baitMap[cfg.bait] or 3633
                setFishStatus("Casting (" .. tostring(cfg.bait) .. ")…")
                net:FireServer("use", STATE.fish.lastTile.x, STATE.fish.lastTile.y, baitId)
                nextCastAt = os.clock() + (cfg.castDelay or 1.5)
            elseif type(isrbxactive) == "function" and isrbxactive() and type(keypress) == "function" and type(keyrelease) == "function" then
                setFishStatus("Mencari air (tap F)…")
                keypress(0x46)
                task.wait(0.05)
                keyrelease(0x46)
                nextCastAt = os.clock() + (cfg.castDelay or 1.5)
            else
                setFishStatus("Cast 1x manual (F) di dekat air dulu.")
                nextCastAt = os.clock() + 1.5
            end
        elseif not cfg.autoFishing and not STATE.fish.active then
            setFishStatus("Idle — aktifkan Auto Fishing untuk mulai.")
        end
        task.wait(0.25)
    end
end)

-- FPS counter: jumlah frame dalam jendela 1 detik
local frames = 0
local lastSample = os.clock()
STATE.connect(RunService.RenderStepped, function()
    frames = frames + 1
    local now = os.clock()
    local elapsed = now - lastSample
    if elapsed >= 1 then
        STATE.data.fps = math.floor(frames / elapsed + 0.5)
        frames = 0
        lastSample = now
    end
end)

local function readPing()
    local ok, value = pcall(function()
        return Stats.Network.ServerStatsItem["Data Ping"]:GetValueString()
    end)
    if ok and value then
        -- "74.98 (12%CV)" -> ambil angka di depan
        local num = string.match(tostring(value), "([%d%.]+)")
        if num then
            return math.floor(tonumber(num) + 0.5)
        end
    end
    return 0
end

local function updateStats()
    local d = STATE.data
    d.players = #Players:GetPlayers()
    d.ping = readPing()

    -- Gems & World: baca langsung dari HUD game
    local gems = readHudNumber(GEMS_PATH)
    if gems then
        d.gems = gems
    end

    local worldText = readHudText(WORLD_PATH)
    if worldText then
        -- "FISHONMARS  [Locked: weyang]" -> ambil nama sebelum "["
        local name = worldText:match("^(.-)%s*%[") or worldText
        name = name:gsub("%s+$", "")
        if name ~= "" then
            d.world = name
        end
    end

    local identity = LocalPlayer.Name
    if LocalPlayer.DisplayName and LocalPlayer.DisplayName ~= LocalPlayer.Name then
        identity = string.format("%s (%s)", LocalPlayer.DisplayName, LocalPlayer.Name)
    end

    if Stat.gems then
        Stat.gems:SetDesc(string.format("%d", d.gems))
        Stat.fps:SetDesc(string.format("%d FPS", d.fps))
        Stat.ping:SetDesc(string.format("%d ms", d.ping))
        Stat.players:SetDesc(string.format("%d player di server", d.players))
        Stat.identity:SetDesc(identity)
        Stat.world:SetDesc(d.world)
    end
end

task.spawn(function()
    while STATE.alive() do
        pcall(updateStats)
        task.wait(1)
    end
end)

-- restore efek kalau script dimatikan
STATE.onCleanup(function()
    for _, conn in ipairs(hiddenConnections) do
        conn:Disconnect()
    end
    pcall(function()
        if STATE.window and STATE.window.Destroy then
            STATE.window:Destroy()
        end
    end)
end)

TabDashboard:Select()
