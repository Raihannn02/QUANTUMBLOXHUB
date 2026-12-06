--[[
    QUANTUMBLOXHUB — Own A World
    UI: WindUI | Toggle: RightShift
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local Stats = game:GetService("Stats")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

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
    local hooks = {}

    STATE = { _hooks = hooks }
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
        hooks[methodName] = fn
        if STATE._hookInstalled then return end

        if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
            return
        end
        
        STATE._hookInstalled = true
        local old
        old = hookmetamethod(game, "__namecall", function(self, ...)
            if alive then
                local m = getnamecallmethod()
                local h = hooks[m]
                if h then
                    local r = h(self, m, ...)
                    if r ~= nil then
                        return r
                    end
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
cfg.autoFishing = cfg.autoFishing == true
cfg.perfectCast = cfg.perfectCast == true
cfg.autoCast = nil -- migrated to the Auto Fishing master toggle
cfg.autoReel = nil -- migrated to the Auto Fishing master toggle
cfg.bait = cfg.bait or "Worm"
cfg.castDelay = cfg.castDelay or 1.5
cfg.webhookEnabled = cfg.webhookEnabled or false
cfg.webhookUrl = cfg.webhookUrl or ""
cfg.hidePlayers = cfg.hidePlayers or false
cfg.potato = cfg.potato or false
cfg.boostFps = cfg.boostFps or false

-- Generation tokens prevent an old phase worker from overlapping a new one.
local chargeToken, reelinToken, reelToken = 0, 0, 0
local autoFishResume
local stopAutoFishing
local setFishStatus
local netOk, net, sendFishStopAction
local requestServerFishCancel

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

local HUB_VERSION = "v1.6.5"
local QBX_DEBUG = true
local QBX_TEST_NO_SEND = false

local function dbg(msg)
    if QBX_DEBUG then
        print("[QBX] " .. msg)
    end
end
local LOGO_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/assets/logo.png"

-- Signature QuantumBlue theme matching the QB logo (#38BDF8 cyan -> #2563EB electric blue)
pcall(function()
    if WindUI.AddTheme then
        WindUI:AddTheme({
            Name = "QuantumBlue",
            Accent = Color3.fromHex("#0F172A"),
            Background = Color3.fromHex("#090E1A"),
            Button = Color3.fromHex("#1D4ED8"),
            Checkbox = Color3.fromHex("#38BDF8"),
            Dialog = Color3.fromHex("#0F172A"),
            ElementBackground = Color3.fromHex("#111C33"),
            ElementBackgroundTransparency = 0,
            Icon = Color3.fromHex("#7DD3FC"),
            LabelBackground = Color3.fromHex("#0B1324"),
            LabelBackgroundTransparency = 0.25,
            Outline = Color3.fromHex("#38BDF8"),
            PanelBackground = Color3.fromHex("#1E3A8A"),
            PanelBackgroundTransparency = 0.88,
            Placeholder = Color3.fromHex("#64748B"),
            Primary = Color3.fromHex("#2563EB"),
            Slider = Color3.fromHex("#38BDF8"),
            SliderIcon = Color3.fromHex("#BAE6FD"),
            Text = Color3.fromHex("#F8FAFC"),
            Toggle = Color3.fromHex("#2563EB"),
        })
    end
end)

local function loadHubLogo()
    if type(getcustomasset) ~= "function" then
        return "fish"
    end
    local filename = "qbx_logo.png"
    if type(isfile) == "function" and not isfile(filename) and type(writefile) == "function" then
        local ok, data = pcall(function()
            return game:HttpGet(LOGO_URL)
        end)
        if ok and type(data) == "string" and #data > 100 then
            pcall(writefile, filename, data)
        end
    end
    if type(isfile) == "function" and isfile(filename) then
        local ok, asset = pcall(getcustomasset, filename)
        if ok and type(asset) == "string" and asset ~= "" then
            return asset
        end
    end
    return "fish"
end

local Window = WindUI:CreateWindow({
    Title = "QUANTUMBLOXHUB",
    Icon = loadHubLogo(),
    Author = "Own A World  •  " .. HUB_VERSION,
    Folder = "QUANTUMBLOXHUB",
    Size = UDim2.fromOffset(620, 480),
    Theme = "QuantumBlue",
    ToggleKey = Enum.KeyCode.RightShift,
    Topbar = { Height = 52, ButtonsType = "Default" },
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

TabDashboard:Section({ Title = "Live Telemetry", Icon = "activity" })

local Stat = {}
local statOrder = { "gems", "fps", "ping", "players", "world", "identity" }
local statTitles = {
    gems = "Gems Balance",
    fps = "Frame Rate",
    ping = "Network Latency",
    players = "Server Population",
    world = "Current World",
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
    Title = "Controls & Tips",
    Desc = "Press RightShift to toggle the UI. Use Set Spot Cast in Auto Fishing to lock your favorite water tile with a visual marker.",
})

-- ============================================================
-- Tab 2: Auto Fishing
-- ============================================================
local TabFishing = Window:Tab({
    Title = "Auto Fishing",
    Icon = "fish",
})

TabFishing:Section({ Title = "Automation Controls", Icon = "sliders-horizontal" })

TabFishing:Toggle({
    Title = "Auto Fishing",
    Desc = "One switch for casting, charging, waiting for bites, and reeling fish",
    Value = cfg.autoFishing,
    Flag = "auto_fishing",
    Callback = function(state)
        cfg.autoFishing = state
        if not state and stopAutoFishing then
            stopAutoFishing()
        else
            chargeToken = chargeToken + 1
            reelinToken = reelinToken + 1
            reelToken = reelToken + 1
            if STATE.fish then
                if STATE.fish.chargeCtrl then
                    pcall(function() STATE.fish.chargeCtrl.held = false end)
                    STATE.fish.chargeCtrl = nil
                end
                STATE.fish.chargeTaskActive = false
                STATE.fish.reelinTaskActive = false
                STATE.fish.reelTaskActive = false
            end
        end
        STATE.notify("Auto Fishing", state and "Enabled" or "Disabled")
        if state then
            task.defer(function()
                if STATE.fish and STATE.fish.stopPending then
                    setFishStatus("Releasing the previous fishing round…")
                elseif autoFishResume then
                    autoFishResume()
                end
            end)
        end
    end,
})

TabFishing:Toggle({
    Title = "Always Perfect Cast",
    Desc = "ON = Hits the sweet spot (Perfect Cast)  |  OFF = Standard cast",
    Value = cfg.perfectCast,
    Flag = "perfect_cast",
    Callback = function(state)
        cfg.perfectCast = state
        STATE.notify("Always Perfect Cast", state and "ON (Perfect)" or "OFF (Standard)")
    end,
})

-- Bait list filtered by player's actual inventory (u298.inv.inv)
local baitValues = { "No Bait Owned" }
local baitMap = {}

local function getOwnedBaits()
    local list = {}
    local map = {}
    local ok = pcall(function()
        local Fishing = require(ReplicatedStorage.Sprout.Content.Fishing)
        if not (Fishing and Fishing.BAITS) then
            return
        end

        local counts = nil
        if type(filtergc) == "function" then
            local st = filtergc("table", { Keys = { "world", "uid", "inv" } }, true)
            local invArr = st and st.inv and st.inv.inv
            if type(invArr) == "table" then
                counts = {}
                for _, slot in pairs(invArr) do
                    if type(slot) == "table" then
                        local id = slot[1] or slot.id
                        local qty = slot[2] or slot.count or slot.qty or 0
                        if id and qty > 0 then
                            counts[id] = (counts[id] or 0) + qty
                        end
                    end
                end
            end
        end

        for _, entry in ipairs(Fishing.BAITS) do
            if type(entry) == "table" and entry.name and entry.id then
                if counts == nil or (counts[entry.id] or 0) > 0 then
                    local name = tostring(entry.name)
                    table.insert(list, name)
                    map[name] = entry.id
                end
            end
        end
    end)

    if ok and #list == 0 then
        list = { "No Bait Owned" }
    end
    return list, map
end

baitValues, baitMap = getOwnedBaits()

local selectedBait = cfg.bait
if not table.find(baitValues, selectedBait) then
    selectedBait = baitValues[1]
    cfg.bait = selectedBait
end

TabFishing:Section({ Title = "Bait & Timing", Icon = "anchor" })

local BaitDropdown = TabFishing:Dropdown({
    Title = "Bait Selection",
    Desc = "Only shows baits currently in your inventory",
    Values = baitValues,
    Value = selectedBait,
    Flag = "bait",
    Callback = function(selected)
        if type(selected) == "table" then
            selected = selected[1] or selected.Title or selected.Name
        end
        cfg.bait = tostring(selected or "")
    end,
})

TabFishing:Slider({
    Title = "Cast Delay",
    Desc = "Wait time (seconds) before starting the next cast",
    Value = { Min = 0.5, Max = 5, Default = cfg.castDelay },
    Step = 0.1,
    Flag = "cast_delay",
    Callback = function(value)
        cfg.castDelay = value
    end,
})

-- ============================================================
-- Helper posisi 2D & deteksi air (Own A World memakai grid 2D, bukan HumanoidRootPart)
-- ============================================================
local WaterMod, WorldSizeMod
pcall(function()
    local Sprout = ReplicatedStorage:WaitForChild("Sprout")
    WaterMod = require(Sprout:WaitForChild("Water"))
    WorldSizeMod = require(Sprout:WaitForChild("WorldSize"))
end)

local clientRefs = {}
local function getClientRefs()
    if type(filtergc) ~= "function" then
        return clientRefs
    end
    if not clientRefs.view or type(clientRefs.view.worldToScreen) ~= "function" then
        clientRefs.view = filtergc("table", { Keys = { "worldToScreen", "punch", "bubble" } }, true)
    end
    if not clientRefs.state or clientRefs.state.world == nil then
        local st = filtergc("table", { Keys = { "world", "uid", "inv" } }, true)
        if st and st.uid == LocalPlayer.UserId then
            clientRefs.state = st
        end
    end
    if not clientRefs.net or type(clientRefs.net.castNearby) ~= "function" then
        clientRefs.net = filtergc("table", { Keys = { "castNearby", "send" } }, true)
    end
    if clientRefs.view and type(clientRefs.view.avatar) == "function" then
        local uid = (clientRefs.state and clientRefs.state.uid) or LocalPlayer.UserId
        local av = clientRefs.view.avatar(uid)
        if av and av.x ~= nil then
            clientRefs.avatar = av
        end
    end
    return clientRefs
end

local function getGameFishingContext()
    if type(filtergc) ~= "function" then
        return nil
    end
    local ok, contexts = pcall(filtergc, "table", { Keys = { "fishing", "state", "send", "castNearby" } }, false)
    if not ok or type(contexts) ~= "table" then
        return nil
    end
    for i = #contexts, 1, -1 do
        local context = contexts[i]
        if type(context) == "table"
            and type(context.fishing) == "boolean"
            and type(context.state) == "table"
            and type(context.send) == "function"
        then
            return context
        end
    end
    return nil
end

local activeSpotGui = nil
local function showSpotMarker(tileX, tileY, duration)
    pcall(function()
        if activeSpotGui then
            activeSpotGui:Destroy()
            activeSpotGui = nil
        end

        local parent = (type(gethui) == "function" and gethui()) or game:GetService("CoreGui")
        local gui = Instance.new("ScreenGui")
        gui.Name = "QBX_SpotMarker"
        gui.IgnoreGuiInset = true
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 100
        gui.Parent = parent
        activeSpotGui = gui

        local box = Instance.new("Frame")
        box.BackgroundColor3 = Color3.fromRGB(34, 197, 94)
        box.BackgroundTransparency = 0.72
        box.BorderSizePixel = 0
        box.Parent = gui

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 8)
        corner.Parent = box

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromRGB(74, 222, 128)
        stroke.Thickness = 2.5
        stroke.Parent = box

        local tag = Instance.new("TextLabel")
        tag.BackgroundColor3 = Color3.fromRGB(15, 23, 42)
        tag.BackgroundTransparency = 0.2
        tag.Size = UDim2.fromOffset(96, 22)
        tag.Position = UDim2.new(0.5, -48, 0, -28)
        tag.Font = Enum.Font.GothamBold
        tag.TextSize = 11
        tag.TextColor3 = Color3.fromRGB(74, 222, 128)
        tag.Text = string.format("SPOT (%d, %d)", tileX, tileY)
        tag.Parent = box

        local tagCorner = Instance.new("UICorner")
        tagCorner.CornerRadius = UDim.new(0, 6)
        tagCorner.Parent = tag

        local expireAt = os.clock() + (duration or 3.5)
        local conn
        conn = RunService.RenderStepped:Connect(function()
            if not STATE.alive() or activeSpotGui ~= gui or os.clock() >= expireAt then
                conn:Disconnect()
                if activeSpotGui == gui then
                    activeSpotGui = nil
                end
                gui:Destroy()
                return
            end
            local view = getClientRefs().view
            if view and view.worldToScreen then
                local sx, sy, sz = view.worldToScreen(tileX + 0.5, tileY + 0.5)
                if sx and sy and sz then
                    box.Visible = true
                    box.Size = UDim2.fromOffset(sz, sz)
                    box.Position = UDim2.fromOffset(sx - sz * 0.5, sy - sz * 0.5)
                else
                    box.Visible = false
                end
            end
        end)
    end)
end

local diagWaterFail, diagWaterEmpty = 0, 0

local function findNearestWaterTile()
    local refs = getClientRefs()
    local avatar = refs.avatar
    local st = refs.state
    if not avatar or not st or not st.world or not WaterMod then
        diagWaterFail = (diagWaterFail or 0) + 1
        if diagWaterFail % 10 == 1 then
            dbg(string.format("WATER: guard fail avatar=%s st=%s world=%s WaterMod=%s",
                tostring(avatar ~= nil), tostring(st ~= nil),
                tostring(st and st.world ~= nil), tostring(WaterMod ~= nil)))
        end
        return nil
    end
    local world = st.world
    local w = (WorldSizeMod and WorldSizeMod.width and WorldSizeMod.width(world)) or 100
    local h = (WorldSizeMod and WorldSizeMod.height and WorldSizeMod.height(world)) or 60
    local px, py = math.floor(avatar.x), math.floor(avatar.y)

    local function isPool(tx, ty)
        for ox = -1, 0 do
            for oy = -1, 0 do
                local ok = true
                for dx = 0, 1 do
                    for dy = 0, 1 do
                        local cx, cy = tx + ox + dx, ty + oy + dy
                        if cx < 0 or cx >= w or cy < 0 or cy >= h or not WaterMod.has(world, cy * w + cx) then
                            ok = false
                            break
                        end
                    end
                    if not ok then break end
                end
                if ok then return true end
            end
        end
        return false
    end

    local bestX, bestY, bestScore = nil, nil, math.huge
    local facing = avatar.facing or 1
    for dy = -6, 6 do
        for dx = -6, 6 do
            local tx, ty = px + dx, py + dy
            if tx >= 0 and tx < w and ty >= 0 and ty < h and WaterMod.has(world, ty * w + tx) and isPool(tx, ty) then
                local rx = (tx + 0.5) - avatar.x
                local ry = (ty + 0.5) - avatar.y
                local score = rx * rx + ry * ry + (rx * facing < 0 and 4 or 0)
                if score < bestScore then
                    bestScore = score
                    bestX, bestY = tx, ty
                end
            end
        end
    end
    if bestX then
        return { x = bestX, y = bestY }
    end
    diagWaterEmpty = (diagWaterEmpty or 0) + 1
    if diagWaterEmpty % 10 == 1 then
        dbg(string.format("WATER: scan empty px=%d py=%d w=%d h=%d", px, py, w, h))
    end
    return nil
end

TabFishing:Section({ Title = "Spot Lock", Icon = "map-pin" })

local SpotLabel = TabFishing:Paragraph({
    Title = "Current Spot",
    Desc = (STATE.fish and STATE.fish.spotTile)
        and string.format("Locked: Tile (%d, %d)", STATE.fish.spotTile.x, STATE.fish.spotTile.y)
        or "Not set (uses nearest water tile)",
})

TabFishing:Button({
    Title = "Set Spot Cast",
    Desc = "Lock your current position & nearest water tile (shows a 3.5s marker)",
    Callback = function()
        local refs = getClientRefs()
        local avatar = refs.avatar
        if not avatar then
            if STATE.fish.lastTile then
                STATE.fish.spotTile = { x = STATE.fish.lastTile.x, y = STATE.fish.lastTile.y }
                STATE.fish.spotPos = nil
                STATE.fish.pendingSpot = false
                local msg = string.format("Locked: Tile (%d, %d)", STATE.fish.spotTile.x, STATE.fish.spotTile.y)
                pcall(function() SpotLabel:SetDesc(msg) end)
                showSpotMarker(STATE.fish.spotTile.x, STATE.fish.spotTile.y, 3.5)
                STATE.notify("Spot Cast", msg)
            else
                STATE.fish.pendingSpot = true
                pcall(function() SpotLabel:SetDesc("Waiting for 1 manual cast (press F) to lock tile…") end)
                STATE.notify("Spot Cast", "Press F once near water to lock the tile.")
            end
            return
        end

        STATE.fish.spotPos = { x = avatar.x, y = avatar.y }

        local tile = findNearestWaterTile()
        if not tile and STATE.fish.lastTile and STATE.fish.lastCastPos then
            local dx = avatar.x - STATE.fish.lastCastPos.x
            local dy = avatar.y - STATE.fish.lastCastPos.y
            if (dx * dx + dy * dy) <= 36 then
                tile = { x = STATE.fish.lastTile.x, y = STATE.fish.lastTile.y }
            end
        end

        if tile then
            STATE.fish.spotTile = tile
            STATE.fish.pendingSpot = false
            local msg = string.format("Locked: Tile (%d, %d)  •  Pos (%.1f, %.1f)", tile.x, tile.y, avatar.x, avatar.y)
            pcall(function() SpotLabel:SetDesc(msg) end)
            showSpotMarker(tile.x, tile.y, 3.5)
            STATE.notify("Spot Cast", msg)
        else
            STATE.fish.spotTile = nil
            STATE.fish.pendingSpot = true
            pcall(function() SpotLabel:SetDesc("No water nearby — press F once at a water spot") end)
            STATE.notify("Spot Cast", "No water found nearby! Stand near water and press F once.")
        end
    end,
})

TabFishing:Button({
    Title = "Reset Spot Cast",
    Desc = "Clear the locked spot and return to nearest water",
    Callback = function()
        STATE.fish.spotTile = nil
        STATE.fish.spotPos = nil
        STATE.fish.pendingSpot = false
        pcall(function() SpotLabel:SetDesc("Not set (uses nearest water tile)") end)
        STATE.notify("Spot Cast", "Spot Cast has been reset.")
    end,
})

local function sendWebhook(title, description, fields, color)
    local url = tostring(cfg.webhookUrl or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if url == "" then
        return false, "Webhook URL is empty"
    end
    local req = (type(request) == "function" and request)
        or (type(http_request) == "function" and http_request)
        or (type(syn) == "table" and type(syn.request) == "function" and syn.request)
    if not req then
        return false, "HTTP request function unavailable"
    end

    task.spawn(function()
        pcall(function()
            local payload = {
                username = "QUANTUMBLOXHUB",
                avatar_url = LOGO_URL,
                embeds = {
                    {
                        title = title,
                        description = description,
                        color = color or 2450411, -- #2563EB
                        fields = fields or {},
                        thumbnail = { url = LOGO_URL },
                        footer = { text = "QUANTUMBLOXHUB " .. HUB_VERSION .. "  •  Own A World" },
                        timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
                    },
                },
            }
            req({
                Url = url,
                Method = "POST",
                Headers = { ["Content-Type"] = "application/json" },
                Body = HttpService:JSONEncode(payload),
            })
        end)
    end)
    return true
end

TabFishing:Section({ Title = "Discord Webhook", Icon = "send" })

TabFishing:Input({
    Title = "Webhook URL",
    Desc = "Paste your Discord webhook URL for catch notifications",
    Value = cfg.webhookUrl,
    Placeholder = "https://discord.com/api/webhooks/...",
    Flag = "webhook_url",
    Callback = function(value)
        cfg.webhookUrl = tostring(value or "")
    end,
})

TabFishing:Toggle({
    Title = "Enable Webhook",
    Desc = "Automatically sends a Discord embed whenever a fish is caught",
    Value = cfg.webhookEnabled,
    Flag = "webhook_enabled",
    Callback = function(state)
        cfg.webhookEnabled = state
        STATE.notify("Discord Webhook", state and "Enabled" or "Disabled")
    end,
})

TabFishing:Button({
    Title = "Test Webhook",
    Desc = "Send a test notification to verify your webhook URL",
    Callback = function()
        local ok, err = sendWebhook(
            "Webhook Connected",
            "QUANTUMBLOXHUB webhook test succeeded!",
            {
                { name = "Player", value = LocalPlayer.Name, inline = true },
                { name = "World", value = tostring(STATE.data.world or "Unknown"), inline = true },
                { name = "Gems", value = tostring(STATE.data.gems or 0), inline = true },
            },
            3719160 -- #38BDF8
        )
        STATE.notify("Discord Webhook", ok and "Test message sent!" or tostring(err))
    end,
})

TabFishing:Section({ Title = "Live Status", Icon = "radio" })

local FishStatus = TabFishing:Paragraph({
    Title = "Fishing Status",
    Desc = "Idle — enable Auto Fishing to begin.",
})

-- ============================================================
-- Tab 3: Auto BFG
-- ============================================================
local TabBfg = Window:Tab({
    Title = "Auto BFG",
    Icon = "rocket",
})

TabBfg:Section({ Title = "BFG Automation", Icon = "hammer" })

TabBfg:Paragraph({
    Title = "Coming Soon",
    Desc = "This module is currently under active development. Stay tuned for upcoming QUANTUMBLOXHUB updates.",
    Image = "clock",
    ImageSize = 32,
})

-- ============================================================
-- Tab: Changelogs
-- ============================================================
local TabChangelog = Window:Tab({
    Title = "Changelogs",
    Icon = "scroll-text",
})

local CHANGELOGS = {
    {
        version = "v1.6.5",
        date = "2026-12-06",
        items = {
            "Cancel the active server fishing phase when Auto Fishing is turned off",
            "Retry bite and stop requests a bounded number of times",
            "Do not start a new cast until the previous server round ends",
        },
    },
    {
        version = "v1.6.4",
        date = "2026-12-06",
        items = {
            "Turning Auto Fishing off now cancels workers and clears fishing UI state",
            "Late fishing events cannot relock the player while automation is off",
        },
    },
    {
        version = "v1.6.3",
        date = "2026-12-06",
        items = {
            "Auto Fishing is now the only fishing automation switch",
            "Auto Cast and Auto Reel run automatically with Auto Fishing",
            "Prevent duplicate charge, bite, and reel workers",
            "Use phase-aware timeouts and recover from stuck rounds",
        },
    },
    {
        version = "v1.6.2",
        date = "2026-12-06",
        items = {
            "Fix Auto Reel: reel bar now follows the fish instead of staying still",
            "Fix 'Reel In' never being sent (test flag left enabled)",
            "Auto Fishing / Cast / Reel now default OFF on load",
            "Detect the live reel minigame (ignore stale data from previous rounds)",
            "Velocity-aware bar control for smoother fish tracking",
            "Wait up to 4s for the reel panel before using fallback",
            "No more conflicting hidden-sim result while the panel is active",
            "Added Changelogs tab",
        },
    },
    {
        version = "v1.6.1",
        items = {
            "Fix Auto Reel fallback when state disappears",
            "Fix Auto Reel holding loop exit via sent/timeout/state",
        },
    },
    {
        version = "v1.6.0",
        items = {
            "Auto Fishing fixes: safe tonumber, anti-stuck reset, cast phase guard",
            "REEL debug traces",
        },
    },
}

for i, log in ipairs(CHANGELOGS) do
    TabChangelog:Section({
        Title = log.version .. (log.date and ("  •  " .. log.date) or "") .. (i == 1 and "  (Latest)" or ""),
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

TabSettings:Section({ Title = "Performance & Visuals", Icon = "cpu" })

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
    Title = "Hide All Players",
    Desc = "Hides other player avatars locally to reduce screen clutter",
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
        local Settings = settings()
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
    Desc = "Lowers rendering quality to minimum for maximum performance",
    Value = cfg.potato,
    Flag = "potato",
    Callback = function(state)
        setPotato(state)
    end,
})

TabSettings:Toggle({
    Title = "FPS Boost",
    Desc = "Disables global shadows and heavy lighting effects",
    Value = cfg.boostFps,
    Flag = "boost_fps",
    Callback = function(state)
        setBoostFps(state)
    end,
})

TabSettings:Section({ Title = "Interface", Icon = "palette" })

TabSettings:Dropdown({
    Title = "Theme",
    Desc = "Switch between QuantumBlue, Dark, and Light appearance",
    Values = { "QuantumBlue", "Dark", "Light" },
    Value = "QuantumBlue",
    Flag = "theme",
    Callback = function(selected)
        pcall(function()
            Window:SetTheme(selected)
        end)
    end,
})

TabSettings:Paragraph({
    Title = "Keybind",
    Desc = "Press RightShift to hide or show QUANTUMBLOXHUB",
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
    local ok, clean = pcall(function()
        return tostring(text):gsub(",", "")
    end)
    if not ok or type(clean) ~= "string" then
        return nil
    end
    local n = tonumber(clean)
    if type(n) ~= "number" then
        return nil
    end
    return n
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
STATE.fish.boltQueue = STATE.fish.boltQueue or {}
STATE.fish.phase = STATE.fish.phase or "done"
STATE.fish.active = STATE.fish.active == true

setFishStatus = function(text)
    pcall(function()
        if FishStatus then
            FishStatus:SetDesc(text)
        end
    end)
end

local function resetGameFishingUi()
    if type(filtergc) == "function" then
        local ok, handlers = pcall(filtergc, "table", { Keys = { "fishState", "fishResult", "fishEnd" } }, false)
        if ok and type(handlers) == "table" then
            for i = #handlers, 1, -1 do
                local client = handlers[i]
                if type(client) == "table" and type(client.fishState) == "function" then
                    local reset = pcall(function()
                        client.fishState({ phase = "done" })
                    end)
                    if reset then
                        local state = getClientRefs().state
                        if not state or not state.fishingLocked then
                            return true
                        end
                    end
                end
            end
        end
    end

    local state = getClientRefs().state
    if state then
        pcall(function() state.fishingLocked = false end)
    end
    return false
end

stopAutoFishing = function()
    chargeToken, reelinToken, reelToken = chargeToken + 1, reelinToken + 1, reelToken + 1
    if STATE.fish then
        if requestServerFishCancel then
            requestServerFishCancel(STATE.fish.phase, STATE.fish.payload)
        end

        if STATE.fish.chargeCtrl then
            pcall(function() STATE.fish.chargeCtrl.held = false end)
            STATE.fish.chargeCtrl = nil
        end
        STATE.fish.active = false
        STATE.fish.phase = "done"
        STATE.fish.phaseChangedAt = os.clock()
        STATE.fish.payload = nil
        STATE.fish.chargeTaskActive = false
        STATE.fish.reelinTaskActive = false
        STATE.fish.reelTaskActive = false
        table.clear(STATE.fish.boltQueue or {})
    end
    resetGameFishingUi()
    setFishStatus("Auto Fishing is off. Fishing controls released.")
end

-- dengarkan Net sebagai pelengkap & event fishing
netOk, net = pcall(function()
    return ReplicatedStorage:WaitForChild("Sprout"):WaitForChild("Net"):WaitForChild("Net")
end)

sendFishStopAction = function(action)
    if not netOk or not net then
        return false
    end
    local ok = pcall(function()
        if not QBX_TEST_NO_SEND then
            net:FireServer("fishReel", action)
        end
    end)
    if not ok then
        dbg("STOP: server cancel failed for " .. tostring(action))
    else
        dbg("STOP: sent " .. tostring(action))
    end
    return ok
end

requestServerFishCancel = function(phase, payload)
    if STATE.fish.stopPending then
        return true
    end
    phase = phase or "done"
    if phase == "done" then
        local context = getGameFishingContext()
        if not (context and context.fishing) then
            return false
        end
        phase = context.state and context.state.fishingLocked and "reel" or "wait"
    end

    STATE.fish.stopPending = true
    STATE.fish.stopStage = "pending"
    STATE.fish.stopRetries = 0
    payload = type(payload) == "table" and payload or {}
    if phase == "charge" then
        sendFishStopAction("charge")
        sendFishStopAction("cast")
        STATE.fish.stopStage = "castSent"
        STATE.fish.stopAction = "cast"
    elseif phase == "wait" then
        sendFishStopAction("reelin")
        STATE.fish.stopStage = "reelinSent"
        STATE.fish.stopAction = "reelin"
    elseif phase == "reel" then
        STATE.fish.stopAction = payload.heavy and "snap" or "lose"
        sendFishStopAction(STATE.fish.stopAction)
        STATE.fish.stopStage = "loseSent"
    else
        STATE.fish.stopPending = false
        STATE.fish.stopStage = "done"
        return false
    end
    STATE.fish.stopLastAt = os.clock()
    return true
end

local function advanceServerFishStop(phase, payload)
    if not STATE.fish.stopPending then
        return
    end
    if phase == "done" then
        STATE.fish.stopPending = false
        STATE.fish.stopStage = "done"
        STATE.fish.stopAction = nil
        return
    end

    local stage = STATE.fish.stopStage
    local advanced = false
    if phase == "charge" and stage == "pending" then
        sendFishStopAction("charge")
        sendFishStopAction("cast")
        STATE.fish.stopStage = "castSent"
        STATE.fish.stopAction = "cast"
        advanced = true
    elseif phase == "wait" and (stage == "pending" or stage == "castSent") then
        sendFishStopAction("reelin")
        STATE.fish.stopStage = "reelinSent"
        STATE.fish.stopAction = "reelin"
        advanced = true
    elseif phase == "reel" and (stage == "pending" or stage == "castSent" or stage == "reelinSent") then
        payload = type(payload) == "table" and payload or STATE.fish.payload or {}
        STATE.fish.stopAction = payload.heavy and "snap" or "lose"
        sendFishStopAction(STATE.fish.stopAction)
        STATE.fish.stopStage = "loseSent"
        advanced = true
    end
    if advanced then
        STATE.fish.stopLastAt = os.clock()
        STATE.fish.stopRetries = 0
    end
end

local FishReel = nil
pcall(function()
    FishReel = require(ReplicatedStorage:WaitForChild("Sprout"):WaitForChild("FishReel"))
end)

-- tangkap koordinat air terakhir dari packet "use" agar cast berikutnya bisa berjalan walau window tidak fokus
if netOk and net and STATE.namecallHook then
    STATE.namecallHook("FireServer", function(self, method, a1, a2, a3)
        if self == net and a1 == "use" and type(a2) == "number" and type(a3) == "number" then
            STATE.fish.lastTile = { x = a2, y = a3 }
            local avatar = getClientRefs().avatar
            if avatar then
                STATE.fish.lastCastPos = { x = avatar.x, y = avatar.y }
            end
            if STATE.fish.pendingSpot then
                STATE.fish.spotTile = { x = a2, y = a3 }
                if avatar then
                    STATE.fish.spotPos = { x = avatar.x, y = avatar.y }
                end
                STATE.fish.pendingSpot = false
                local msg = string.format("Locked: Tile (%d, %d)", a2, a3)
                pcall(function() SpotLabel:SetDesc(msg) end)
                showSpotMarker(a2, a3, 3.5)
                STATE.notify("Spot Cast", msg)
            end
        end
    end)
end

local function findActiveCtrl(keys)
    if type(filtergc) ~= "function" then
        return nil
    end
    local ok, matches = pcall(filtergc, "table", { Keys = keys }, false)
    if not ok or type(matches) ~= "table" then
        return nil
    end
    -- GC bisa masih menyimpan ctrl lama yang belum "sent" (panel ditutup paksa).
    -- Ambil ctrl terbaru = nilai t (waktu hidup panel) paling kecil.
    local best, bestT = nil, math.huge
    for i = #matches, 1, -1 do
        local t = matches[i]
        if type(t) == "table" and not t.sent and t.blocker ~= nil then
            local age = tonumber(t.t) or 0
            if age < bestT then
                best, bestT = t, age
            end
        end
    end
    return best
end

local function isSimTable(t)
    return type(t) == "table"
        and type(t.fish) == "number"
        and type(t.x) == "number"
        and type(t.width) == "number"
        and t.width > 0
        and t.width <= 1
        and type(t.progress) == "number"
        and t.progress >= 0
        and t.progress <= 1
        and type(t.n) == "number"
end

-- Cari sim yang benar-benar sedang di-step oleh FishingPanel (n bertambah).
-- Sim dari ronde sebelumnya masih ada di GC dan nilainya beku; memakai sim itu
-- membuat bar hanya diam / tidak mengikuti ikan.
local function findActiveSim()
    if type(filtergc) ~= "function" then
        return nil
    end
    local ok, matches = pcall(filtergc, "table", { Keys = { "fish", "x", "width", "progress", "n" } }, false)
    if not ok or type(matches) ~= "table" then
        return nil
    end
    local cands, snap = {}, {}
    for _, t in ipairs(matches) do
        if isSimTable(t) then
            table.insert(cands, t)
            snap[t] = t.n
        end
    end
    if #cands == 0 then
        return nil
    end
    RunService.RenderStepped:Wait()
    local best, bestN = nil, math.huge
    for _, t in ipairs(cands) do
        if t.n ~= snap[t] and t.n < bestN then
            best, bestN = t, t.n
        end
    end
    return best
end

local function runAutoReel(payload, token)
    if not FishReel or not net then
        return
    end
    payload = type(payload) == "table" and payload or {}

    local function isCurrentReel()
        return token == nil or token == reelToken
    end

    -- Prioritas 1: kendalikan UI reel asli FishingPanel agar bar hijau bergerak mengikuti ikan secara visual
    if type(filtergc) == "function" then
        local panelCtrl, simState
        -- Panel reel bisa muncul beberapa frame setelah phase "reel" (tween/UI build).
        -- Tunggu sampai 4 detik; sebelumnya hanya 30 frame lalu jatuh ke fallback
        -- tersembunyi sehingga bar asli terlihat diam.
        local searchStart = os.clock()
        while os.clock() - searchStart < 4 do
            if not STATE.alive() or not cfg.autoFishing or not isCurrentReel() then
                return
            end
            panelCtrl = findActiveCtrl({ "holding", "acc", "sent", "blocker" })
            if panelCtrl then
                simState = findActiveSim()
                if simState then
                    break
                end
            end
            RunService.Heartbeat:Wait()
        end

        if panelCtrl and simState then
            dbg("REEL: panelCtrl + simState found, entering holding loop")
            local startAt = os.clock()
            local lastN, lastNAt = simState.n, os.clock()
            local tick = 0
            while true do
                if panelCtrl.sent or not STATE.alive() or not cfg.autoFishing or not isCurrentReel() then
                    dbg("REEL: loop exit sent=" .. tostring(panelCtrl.sent) .. " phase=" .. tostring(STATE.fish.phase))
                    break
                end
                -- sim terkunci; keluar jika panel berhenti men-step (ditutup/diganti)
                if simState.n ~= lastN then
                    lastN, lastNAt = simState.n, os.clock()
                elseif os.clock() - lastNAt > 1.0 then
                    dbg("REEL: sim stopped advancing >1s -> exit")
                    break
                end

                -- Kontrol berbasis kecepatan: bar punya inersia (push 2.4 / pull ~2.1),
                -- jadi hold ditentukan dari kecepatan bar vs kecepatan yang dibutuhkan
                -- untuk menempatkan tengah zona di posisi ikan.
                local width = simState.width
                local center = simState.x + width * 0.5
                local fishPos = simState.fish
                local target = simState.target
                if type(target) == "number" then
                    fishPos = fishPos + (target - fishPos) * 0.08
                end
                local err = fishPos - center
                local desiredV = math.clamp(err * 9, -1.6, 1.6)
                local holdingNow = (simState.v or 0) < desiredV
                -- di tepi track jangan melawan dinding
                if simState.x <= 0.001 and err < 0 then
                    holdingNow = false
                elseif simState.x >= 1 - width - 0.001 and err > 0 then
                    holdingNow = true
                end
                panelCtrl.holding = holdingNow

                tick = tick + 1
                if tick % 60 == 0 then
                    dbg(string.format("REEL: n=%s fish=%.3f zone=[%.3f,%.3f] v=%.2f prog=%.3f hold=%s t=%.1f",
                        tostring(simState.n), simState.fish, simState.x, simState.x + width,
                        simState.v or 0, tonumber(simState.progress) or -1, tostring(holdingNow),
                        os.clock() - startAt))
                end
                if os.clock() - startAt > 60 then
                    dbg("REEL: timeout 60s -> exit")
                    break
                end
                RunService.RenderStepped:Wait()
            end
            panelCtrl.holding = false
            dbg("REEL: holding loop done sent=" .. tostring(panelCtrl.sent))
            if not panelCtrl.sent and isCurrentReel() and STATE.fish.phase == "reel" then
                task.wait(1.0)
                if isCurrentReel() and STATE.fish.phase == "reel" then
                    STATE.fish.active = false
                    STATE.fish.phase = "done"
                    STATE.fish.phaseChangedAt = os.clock()
                    setFishStatus("Reel stopped. Restarting Auto Fishing…")
                end
            end
            return
        end

        if panelCtrl then
            -- panel ada tapi sim tidak terdeteksi: jangan kirim hasil terpisah
            -- (akan bentrok dengan panel). Biarkan pemain/ronde berikutnya.
            dbg("REEL: panel found but sim not detected -> skip fallback")
            setFishStatus("Reel panel found; waiting for its result…")
            return
        end
        dbg("REEL: panel not found in 4s -> fallback sim")
    end

    -- Fallback: simulasi manual jika filtergc tidak tersedia
    local seed = payload.seed or math.random(1, 2147483646)
    local sim = FishReel.new(payload, seed)
    local toggles = {}
    local boltSteps = {}
    local prevHolding = false
    local acc = 0
    local stepDt = FishReel.STEP or (1 / 60)

    while STATE.alive() and STATE.fish.phase == "reel" and cfg.autoFishing and isCurrentReel() do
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
            setFishStatus("Caught! (" .. (sim.perfect and "Perfect" or "OK") .. ")")
            break
        elseif finished == "lose" then
            net:FireServer("fishReel", payload.heavy and "snap" or "lose")
            setFishStatus("Fish escaped…")
            break
        end
    end
end

-- ============================================================
-- Auto "Reel In"
-- Saat umpan dimakan, FishingPanel menampilkan chip "Reel In"
-- yang hanya mengirim ("fishReel", "reelin"). Server baru mengirim
-- phase "reel" (yang memicu bar minigame) setelah menerima "reelin".
-- Script ini sebelumnya tidak pernah mengirimnya, sehingga ikan selalu
-- lepas karena bar reel tidak pernah dimulai.
-- ============================================================
local startAutoReelin

local function startAutoCharge(payload)
    if not netOk or not net or not cfg.autoFishing or STATE.fish.chargeTaskActive then
        return
    end
    chargeToken = chargeToken + 1
    local token = chargeToken
    STATE.fish.chargeTaskActive = true
    payload = type(payload) == "table" and payload or {}

    task.spawn(function()
        local function isCurrentCharge()
            return token == chargeToken and STATE.alive() and cfg.autoFishing and STATE.fish.phase == "charge"
        end
        task.wait(0.06)
        if not isCurrentCharge() then
            if token == chargeToken then STATE.fish.chargeTaskActive = false end
            return
        end

        local ok = pcall(function()
            net:FireServer("fishReel", "charge")
        end)
        if not ok then
            STATE.fish.active = false
            STATE.fish.phase = "done"
            STATE.fish.phaseChangedAt = os.clock()
            setFishStatus("Charge failed. Retrying…")
            if token == chargeToken then STATE.fish.chargeTaskActive = false end
            return
        end

        local chargeCtrl = findActiveCtrl({ "t", "held", "sent", "blocker" })
        if chargeCtrl then
            STATE.fish.chargeCtrl = chargeCtrl
            chargeCtrl.t = 0
            chargeCtrl.held = true
        end

        local sweet = type(payload.sweet) == "table" and payload.sweet or { 0.78, 0.92 }
        local low = math.clamp(tonumber(sweet[1]) or 0.78, 0.05, 0.99)
        local high = math.clamp(tonumber(sweet[2]) or 0.92, low, 0.99)
        local ratio = cfg.perfectCast and ((low + high) * 0.5) or math.max(0.1, low * 0.35)
        local period = math.clamp(tonumber(payload.period) or 1.2, 0.1, 10)
        task.wait(period * ratio)

        if chargeCtrl then
            chargeCtrl.held = false
            if token == chargeToken then
                chargeCtrl.sent = true
            end
        end
        if token == chargeToken then
            STATE.fish.chargeCtrl = nil
        end
        if isCurrentCharge() then
            local castOk = pcall(function()
                net:FireServer("fishReel", "cast")
            end)
            if castOk then
                dbg("CHARGE: cast sent")
                task.wait(0.2)
                if isCurrentCharge() then
                    STATE.fish.phase = "wait"
                    STATE.fish.phaseChangedAt = os.clock()
                end
            else
                STATE.fish.active = false
                STATE.fish.phase = "done"
                STATE.fish.phaseChangedAt = os.clock()
                setFishStatus("Cast release failed. Retrying…")
            end
        end
        if token == chargeToken then STATE.fish.chargeTaskActive = false end
    end)
end

startAutoReelin = function()
    if not netOk or not net or not cfg.autoFishing or STATE.fish.reelinTaskActive then
        return
    end
    reelinToken = reelinToken + 1
    local token = reelinToken
    STATE.fish.reelinTaskActive = true
    task.spawn(function()
        for attempt = 1, 6 do
            if token ~= reelinToken or not STATE.alive() or STATE.fish.phase ~= "wait" or not cfg.autoFishing then
                break
            end
            local ok = pcall(function()
                if not QBX_TEST_NO_SEND then
                    net:FireServer("fishReel", "reelin")
                end
            end)
            if not ok then
                dbg("REELIN: send failed")
            elseif attempt == 1 or attempt % 10 == 0 then
                dbg("REELIN: attempt " .. attempt)
            end
            task.wait(0.75)
        end
        if token == reelinToken then
            STATE.fish.reelinTaskActive = false
            if STATE.fish.phase == "wait" and cfg.autoFishing then
                setFishStatus("Bite detected; waiting for the reel panel…")
            end
        end
    end)
end

local function startAutoReel(payload)
    if not cfg.autoFishing or STATE.fish.reelTaskActive then
        return
    end
    if not FishReel or not net then
        setFishStatus("Auto Reel unavailable. Check the game client and try again.")
        return
    end
    reelToken = reelToken + 1
    local token = reelToken
    STATE.fish.reelTaskActive = true
    task.spawn(function()
        local ok, err = pcall(runAutoReel, payload, token)
        if not ok then
            dbg("REEL: error " .. tostring(err))
            setFishStatus("Auto Reel error — waiting for next phase…")
            if STATE.fish.phase == "reel" then
                STATE.fish.active = false
                STATE.fish.phase = "done"
                STATE.fish.phaseChangedAt = os.clock()
            end
        end
        if token == reelToken then STATE.fish.reelTaskActive = false end
    end)
end

autoFishResume = function()
    if not cfg.autoFishing then return end
    local phase = STATE.fish.phase
    local payload = STATE.fish.payload or {}
    if phase == "charge" then
        startAutoCharge(payload)
    elseif phase == "wait" then
        startAutoReelin()
    elseif phase == "reel" then
        startAutoReel(payload)
    end
end

if netOk and net then
    STATE.connect(net.OnClientEvent, function(cmd, a1, a2, a3)
        if cmd ~= "inv" and cmd ~= "worldInit" then
            local s
            if type(a1) == "table" then
                local ks = {}
                for k, v in pairs(a1) do
                    table.insert(ks, tostring(k) .. "=" .. (type(v) == "table" and "<tbl>" or tostring(v)))
                end
                table.sort(ks)
                s = table.concat(ks, " ")
            else
                s = tostring(a1)
            end
            dbg("NET: cmd=" .. tostring(cmd) .. " a2=" .. tostring(a2) .. " | " .. tostring(s):sub(1, 300))
        end
        if cmd == "inv" and type(a1) == "table" then
            if a1.gems then
                STATE.data.gems = a1.gems
            end
            task.defer(function()
                local newList, newMap = getOwnedBaits()
                if table.concat(newList, "|") ~= table.concat(baitValues, "|") then
                    baitValues, baitMap = newList, newMap
                    if not table.find(baitValues, cfg.bait) then
                        cfg.bait = baitValues[1]
                    end
                    pcall(function()
                        if BaitDropdown and BaitDropdown.Refresh then
                            BaitDropdown:Refresh(baitValues)
                        end
                    end)
                end
            end)
        elseif cmd == "worldInit" and type(a1) == "table" and a1.name then
            STATE.data.world = tostring(a1.name)
        elseif cmd == "fishBolt" then
            table.insert(STATE.fish.boltQueue, { seed = a1, idx = a2, val = a3 })
        elseif cmd == "fishResult" then
            local encodedOk, encodedResult = pcall(function()
                return HttpService:JSONEncode(a1)
            end)
            dbg("RESULT: " .. (encodedOk and encodedResult or tostring(a1)))
            local resultAt = os.clock()
            local isNewResult = not STATE.fish.lastResultAt or resultAt - STATE.fish.lastResultAt > 2
            if isNewResult then
                STATE.fish.lastResultAt = resultAt
                STATE.fish.caughtCount = (STATE.fish.caughtCount or 0) + 1
            end
            STATE.fish.stopPending = false
            STATE.fish.stopStage = "done"
            STATE.fish.stopAction = nil
            STATE.fish.active = false
            STATE.fish.phase = "done"
            STATE.fish.phaseChangedAt = os.clock()
            chargeToken, reelinToken, reelToken = chargeToken + 1, reelinToken + 1, reelToken + 1
            STATE.fish.chargeTaskActive = false
            STATE.fish.reelinTaskActive = false
            STATE.fish.reelTaskActive = false
            if cfg.autoFishing then
                setFishStatus("Caught! Waiting for next cast…")
            end
            if isNewResult and cfg.webhookEnabled and tostring(cfg.webhookUrl or "") ~= "" then
                local info = type(a1) == "table" and a1 or {}
                local fishName = tostring(info.name or info.fishName or info.fish or info.id or "Fish")
                local weight = info.weight or info.kg
                local rarity = info.rarity or info.tier
                local fields = {
                    { name = "Fish", value = fishName, inline = true },
                    { name = "Bait", value = tostring(cfg.bait or "Unknown"), inline = true },
                    { name = "World", value = tostring(STATE.data.world or "Unknown"), inline = true },
                }
                if weight then
                    table.insert(fields, { name = "Weight", value = string.format("%.2f kg", tonumber(weight) or 0), inline = true })
                end
                if rarity then
                    table.insert(fields, { name = "Rarity", value = tostring(rarity), inline = true })
                end
                table.insert(fields, { name = "Session Catches", value = tostring(STATE.fish.caughtCount), inline = true })
                sendWebhook("Fish Caught!", "**" .. LocalPlayer.Name .. "** reeled in a catch.", fields, 2450411)
            end
        elseif cmd == "fishState" and type(a1) == "table" then
            local phase = a1.phase or "done"
            if (STATE.fish.stopPending or not cfg.autoFishing) and phase ~= "done" then
                advanceServerFishStop(phase, a1)
                chargeToken, reelinToken, reelToken = chargeToken + 1, reelinToken + 1, reelToken + 1
                STATE.fish.active = false
                STATE.fish.phase = "done"
                STATE.fish.phaseChangedAt = os.clock()
                STATE.fish.payload = nil
                STATE.fish.chargeTaskActive = false
                STATE.fish.reelinTaskActive = false
                STATE.fish.reelTaskActive = false
                table.clear(STATE.fish.boltQueue)
                resetGameFishingUi()
                setFishStatus("Auto Fishing is off. Fishing controls released.")
                return
            end
            local previousPhase = STATE.fish.phase
            STATE.fish.payload = a1
            STATE.fish.phase = phase
            STATE.fish.active = (phase ~= "done")
            STATE.fish.phaseChangedAt = os.clock()

            if phase == "charge" and cfg.autoFishing then
                local isPerfect = cfg.perfectCast == true
                dbg("CHARGE: start perfect=" .. tostring(isPerfect) .. " sweet=" .. tostring(a1.sweet) .. " period=" .. tostring(a1.period))
                setFishStatus(isPerfect and "Charging (Perfect Cast)…" or "Charging (Standard Cast)…")
                startAutoCharge(a1)
            elseif phase == "wait" and cfg.autoFishing then
                setFishStatus("Bite! Starting reel…")
                dbg("WAIT: phase received -> startAutoReelin")
                startAutoReelin()
            elseif phase == "reel" and cfg.autoFishing then
                setFishStatus("Reeling in…")
                if previousPhase ~= "reel" then
                    table.clear(STATE.fish.boltQueue)
                end
                startAutoReel(a1)
            elseif phase == "done" then
                STATE.fish.active = false
                STATE.fish.stopPending = false
                STATE.fish.stopStage = "done"
                STATE.fish.stopAction = nil
                chargeToken, reelinToken, reelToken = chargeToken + 1, reelinToken + 1, reelToken + 1
                STATE.fish.chargeTaskActive = false
                STATE.fish.reelinTaskActive = false
                STATE.fish.reelTaskActive = false
                setFishStatus(cfg.autoFishing and "Ready for next cast…" or "Idle — enable Auto Fishing to begin.")
            end
        end
    end)
end

if LocalPlayer.CharacterAdded then
    STATE.connect(LocalPlayer.CharacterAdded, function()
        task.defer(function()
            if STATE.alive() and STATE.fish and (STATE.fish.active or STATE.fish.stopPending) and stopAutoFishing then
                stopAutoFishing()
            end
        end)
    end)
end

-- Loop Auto Cast
task.spawn(function()
    local nextCastAt = 0
    local diagTick = 0
    local phaseTimeouts = { charge = 20, wait = 90, reel = 70 }
    while STATE.alive() do
        if STATE.fish.stopPending and STATE.fish.stopAction
            and (STATE.fish.stopRetries or 0) < 3
            and os.clock() - (STATE.fish.stopLastAt or 0) >= 1.5
        then
            sendFishStopAction(STATE.fish.stopAction)
            STATE.fish.stopRetries = (STATE.fish.stopRetries or 0) + 1
            STATE.fish.stopLastAt = os.clock()
            if STATE.fish.stopRetries == 3 then
                setFishStatus("Server did not confirm fishing stop. Rejoin if controls remain blocked.")
            end
        end

        -- Wait dapat berlangsung selama umpan menunggu ikan; jangan memakai timeout 30s untuk semua fase.
        if STATE.fish.active and STATE.fish.phaseChangedAt then
            local elapsed = os.clock() - STATE.fish.phaseChangedAt
            local timeout = phaseTimeouts[STATE.fish.phase]
            if timeout and elapsed > timeout then
                dbg("STUCK: reset phase from " .. tostring(STATE.fish.phase) .. " elapsed=" .. string.format("%.1f", elapsed))
                if requestServerFishCancel then
                    requestServerFishCancel(STATE.fish.phase, STATE.fish.payload)
                end
                STATE.fish.active = false
                STATE.fish.phase = "done"
                STATE.fish.phaseChangedAt = os.clock()
                chargeToken, reelinToken, reelToken = chargeToken + 1, reelinToken + 1, reelToken + 1
                STATE.fish.chargeTaskActive = false
                STATE.fish.reelinTaskActive = false
                STATE.fish.reelTaskActive = false
                nextCastAt = os.clock() + 0.5
                setFishStatus(STATE.fish.stopPending and "Ending the stuck fishing round…" or "Fishing timed out. Retrying…")
            end
        end

        diagTick = (diagTick or 0) + 1
        if diagTick % 20 == 0 then
            dbg(string.format("LOOP phase=%s active=%s changedAt=%s nextCastAt=%.1f now=%.1f",
                tostring(STATE.fish.phase), tostring(STATE.fish.active),
                tostring(STATE.fish.phaseChangedAt), nextCastAt, os.clock()))
        end

        if cfg.autoFishing and not STATE.fish.stopPending and not STATE.fish.active and STATE.fish.phase == "done" and os.clock() >= nextCastAt then
            local targetTile = STATE.fish.spotTile or findNearestWaterTile() or STATE.fish.lastTile
            if targetTile and netOk and net then
                if STATE.fish.spotTile and STATE.fish.spotPos then
                    local avatar = getClientRefs().avatar
                    if avatar then
                        local dx = avatar.x - STATE.fish.spotPos.x
                        local dy = avatar.y - STATE.fish.spotPos.y
                        if (dx * dx + dy * dy) > 36 then
                            avatar.x = STATE.fish.spotPos.x
                            avatar.y = STATE.fish.spotPos.y
                            avatar.vx = 0
                            avatar.vy = 0
                            task.wait(0.15)
                        end
                    end
                end
                local baitId = baitMap[cfg.bait]
                if not baitId and baitValues[1] and baitMap[baitValues[1]] then
                    cfg.bait = baitValues[1]
                    baitId = baitMap[cfg.bait]
                end
                if not baitId then
                    dbg("CAST: no baitId cfg.bait=" .. tostring(cfg.bait) .. " baitValues=" .. table.concat(baitValues, "|"))
                    setFishStatus("No bait in inventory.")
                    nextCastAt = os.clock() + 1.5
                else
                    setFishStatus("Casting (" .. tostring(cfg.bait) .. ")…")
                    STATE.fish.phaseChangedAt = os.clock()
                    dbg("CAST: fire use tile=(" .. tostring(targetTile.x) .. "," .. tostring(targetTile.y) .. ") bait=" .. tostring(baitId))
                    -- sinkronkan phase lokal segera setelah fire "use" agar loop tidak menembak "use" dobel
                    STATE.fish.phase = "charge"
                    STATE.fish.active = true
                    local sent = pcall(function()
                        net:FireServer("use", targetTile.x, targetTile.y, baitId)
                    end)
                    if not sent then
                        STATE.fish.active = false
                        STATE.fish.phase = "done"
                        setFishStatus("Cast failed. Retrying…")
                    end
                    nextCastAt = os.clock() + (cfg.castDelay or 1.5)
                end
            else
                local castNearby = getClientRefs().net and getClientRefs().net.castNearby
                dbg("CAST: no targetTile targetTile=" .. tostring(targetTile) .. " netOk=" .. tostring(netOk) .. " castNearby=" .. type(castNearby))
                if type(castNearby) == "function" then
                    setFishStatus("Searching for nearest water…")
                    local ok = pcall(castNearby)
                    if ok then
                        STATE.fish.phase = "charge"
                        STATE.fish.active = true
                        STATE.fish.phaseChangedAt = os.clock()
                    end
                    nextCastAt = os.clock() + (cfg.castDelay or 1.5)
                elseif type(isrbxactive) == "function" and isrbxactive() and type(keypress) == "function" and type(keyrelease) == "function" then
                    setFishStatus("Searching for water (tap F)…")
                    keypress(0x46)
                    task.wait(0.05)
                    keyrelease(0x46)
                    STATE.fish.phase = "charge"
                    STATE.fish.active = true
                    STATE.fish.phaseChangedAt = os.clock()
                    nextCastAt = os.clock() + (cfg.castDelay or 1.5)
                else
                    setFishStatus("Cast manually once (F) near water first.")
                    nextCastAt = os.clock() + 1.5
                end
            end
        elseif not cfg.autoFishing and not STATE.fish.active then
            setFishStatus("Idle — enable Auto Fishing to begin.")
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
            local n = tonumber(num)
            if n then
                return math.floor(n + 0.5)
            end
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
        local gemsStr = tostring(d.gems):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
        local fpsLabel = d.fps >= 50 and "Smooth" or (d.fps >= 30 and "Stable" or "Low")
        local pingLabel = d.ping <= 90 and "Optimal" or (d.ping <= 160 and "Moderate" or "High")
        Stat.gems:SetDesc(gemsStr .. " Gems")
        Stat.fps:SetDesc(string.format("%d FPS  •  %s", d.fps, fpsLabel))
        Stat.ping:SetDesc(string.format("%d ms  •  %s", d.ping, pingLabel))
        Stat.players:SetDesc(string.format("%d %s in server", d.players, d.players == 1 and "player" or "players"))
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
    if stopAutoFishing then
        stopAutoFishing()
    end
    if STATE.fish and STATE.fish.chargeCtrl then
        pcall(function() STATE.fish.chargeCtrl.held = false end)
        STATE.fish.chargeCtrl = nil
    end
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

-- QBX_DEBUG_TEMP: diagnostik sementara
print(string.format("[QBX] DIAG autoFishing=%s phase=%s alive=%s",
    tostring(cfg.autoFishing),
    tostring(STATE.fish.phase), tostring(STATE.alive())))
