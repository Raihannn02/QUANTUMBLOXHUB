--[[
    QUANTUMBLOXHUB — Toilet Tower Defense Module
    Terisolasi penuh untuk Toilet Tower Defense (PlaceId: 13775256536 / GameId: 4778845442).
    Mendukung pemanggilan via router main.lua (M.init(ctx)) maupun standalone loadstring.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")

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

    local HUB_VERSION = ctx.version or "v1.0.0"

    -- State & konfigurasi terisolasi khusus Toilet Tower Defense
    STATE.ttd = STATE.ttd or {
        fps = 0,
        ping = 0,
        players = 0,
        antiAfk = false,
        autoSkip = false,
        autoReplay = false,
    }
    local ttd = STATE.ttd

    local cfg = STATE.cfg or {}
    STATE.cfg = cfg
    cfg.hidePlayers = cfg.hidePlayers == true
    cfg.potato = cfg.potato == true
    cfg.boostFps = cfg.boostFps == true

    local Window = UI.createWindow(STATE, WindUI, {
        title = "QUANTUMBLOXHUB",
        author = "Toilet Tower Defense",
        version = HUB_VERSION,
        icon = "shield",
    })

    -- ============================================================
    -- Tab 1: Dashboard
    -- ============================================================
    local TabDashboard = Window:Tab({
        Title = "Dashboard",
        Icon = "layout-dashboard",
    })

    TabDashboard:Section({ Title = "Live Telemetry", Icon = "activity" })

    local Stat = {}
    local statOrder = { "mode", "fps", "ping", "players", "identity" }
    local statTitles = {
        mode = "Game Mode",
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
        Desc = "Press RightShift to toggle the UI. This module is isolated for Toilet Tower Defense (Lobby & Match places under Universe 4778845442).",
    })

    -- ============================================================
    -- Tab 2: Match & Automation
    -- ============================================================
    local TabMatch = Window:Tab({
        Title = "Match & Farm",
        Icon = "swords",
    })

    TabMatch:Section({ Title = "Utility", Icon = "shield-check" })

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

    TabMatch:Section({ Title = "Match Automation (Roadmap)", Icon = "hammer" })

    TabMatch:Paragraph({
        Title = "Coming Soon",
        Desc = "Auto Skip Wave, Auto Replay, and Macro/Unit Placement are being built for this isolated TTD module. Own A World remains completely unaffected.",
        Image = "clock",
        ImageSize = 32,
    })

    -- ============================================================
    -- Tab 3: Changelogs
    -- ============================================================
    local TabChangelog = Window:Tab({
        Title = "Changelogs",
        Icon = "scroll-text",
    })

    TabChangelog:Section({
        Title = HUB_VERSION .. "  •  2026-12-06  (Latest)",
        Icon = "sparkles",
    })
    TabChangelog:Paragraph({
        Title = "What's New",
        Desc = table.concat({
            "• Initial isolated Toilet Tower Defense module",
            "• Auto-detection for Lobby (13775256536) & Match sub-places (Universe 4778845442)",
            "• Live Telemetry Dashboard + Anti-AFK + Common Performance Settings",
        }, "\n"),
    })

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

        local modeText = (game.PlaceId == LOBBY_PLACE_ID)
            and ("Lobby (PlaceId " .. tostring(game.PlaceId) .. ")")
            or ("Match / Sub-Place (PlaceId " .. tostring(game.PlaceId) .. ")")

        local identity = LocalPlayer.Name
        if LocalPlayer.DisplayName and LocalPlayer.DisplayName ~= LocalPlayer.Name then
            identity = string.format("%s (%s)", LocalPlayer.DisplayName, LocalPlayer.Name)
        end

        if Stat.mode then
            local fpsLabel = ttd.fps >= 50 and "Smooth" or (ttd.fps >= 30 and "Stable" or "Low")
            local pingLabel = ttd.ping <= 90 and "Optimal" or (ttd.ping <= 160 and "Moderate" or "High")
            Stat.mode:SetDesc(modeText)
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
        if afkConn then
            pcall(function() afkConn:Disconnect() end)
            afkConn = nil
        end
    end)

    TabDashboard:Select()
    print(string.format("[QBX] TTD initialized PlaceId=%s GameId=%s", tostring(game.PlaceId), tostring(game.GameId)))
end

-- Standalone compatibility: jika dieksekusi langsung tanpa router main.lua
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
