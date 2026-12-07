--[[
    QUANTUMBLOXHUB — Minimalist 4-Metric In-Game Telemetry HUD (v1.0.0)
    Lightweight, modern, draggable Midnight Navy + Sky Cyan overlay.
    Displays strictly 4 core metrics:
      1. Username (DisplayName / @Username)
      2. FPS (real-time)
      3. Ping (ms real-time)
      4. Player Statistics (game-specific live metrics)

    Controlled remotely from https://quantumbloxhub-dashboard.vercel.app
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")

local COLORS = {
    Bg = Color3.fromHex("#090E1A"),
    Surface = Color3.fromHex("#0F172A"),
    Inset = Color3.fromHex("#0B1324"),
    Border = Color3.fromHex("#1E293B"),
    AccentCyan = Color3.fromHex("#38BDF8"),
    PrimaryBlue = Color3.fromHex("#2563EB"),
    TextPrimary = Color3.fromHex("#F8FAFC"),
    TextMuted = Color3.fromHex("#94A3B8"),
    TextDim = Color3.fromHex("#64748B"),
    Success = Color3.fromHex("#34D399"),
    Warn = Color3.fromHex("#FBBF24"),
    Danger = Color3.fromHex("#FB7185"),
}

local HUD = {}

local function getGuiParent()
    if type(gethui) == "function" then
        local ok, hui = pcall(gethui)
        if ok and hui then
            return hui
        end
    end
    return CoreGui
end

local function addCorner(inst, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius or 10)
    c.Parent = inst
    return c
end

local function addStroke(inst, color, thickness, transparency)
    local s = Instance.new("UIStroke")
    s.Color = color or COLORS.Border
    s.Thickness = thickness or 1
    s.Transparency = transparency or 0
    s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    s.Parent = inst
    return s
end

local function readPingMs(lp)
    local okLP, lpPing = pcall(function()
        return lp:GetNetworkPing()
    end)
    if okLP and type(lpPing) == "number" and lpPing > 0 then
        return math.floor(lpPing * 1000 + 0.5)
    end
    local okSt, stPing = pcall(function()
        local item = Stats.Network.ServerStatsItem["Data Ping"]
        return item and tonumber(item:GetValue()) or 0
    end)
    if okSt and type(stPing) == "number" and stPing > 0 then
        return math.floor(stPing + 0.5)
    end
    return 0
end

function HUD.create(STATE, UI, opts)
    opts = opts or {}
    local LocalPlayer = Players.LocalPlayer
    local parent = getGuiParent()

    local old = parent:FindFirstChild("QBX_MinimalHUD")
    if old then
        pcall(function() old:Destroy() end)
    end

    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = "QBX_MinimalHUD"
    screenGui.ResetOnSpawn = false
    screenGui.IgnoreGuiInset = true
    screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    screenGui.DisplayOrder = 950
    screenGui.Parent = parent

    local card = Instance.new("Frame")
    card.Name = "HudCard"
    card.Size = UDim2.fromOffset(296, 224)
    card.Position = UDim2.new(0, 18, 0, 84)
    card.BackgroundColor3 = COLORS.Bg
    card.BackgroundTransparency = 0.06
    card.BorderSizePixel = 0
    card.ClipsDescendants = true
    card.Parent = screenGui
    addCorner(card, 12)
    addStroke(card, COLORS.AccentCyan, 1.1, 0.55)

    -- Top cyan accent strip
    local accentBar = Instance.new("Frame")
    accentBar.Size = UDim2.new(1, 0, 0, 2)
    accentBar.BackgroundColor3 = COLORS.AccentCyan
    accentBar.BorderSizePixel = 0
    accentBar.Parent = card

    -- Header (Draggable)
    local header = Instance.new("Frame")
    header.Size = UDim2.new(1, 0, 0, 40)
    header.Position = UDim2.fromOffset(0, 2)
    header.BackgroundColor3 = COLORS.Surface
    header.BorderSizePixel = 0
    header.Parent = card

    local logoFrame = Instance.new("Frame")
    logoFrame.Size = UDim2.fromOffset(26, 26)
    logoFrame.Position = UDim2.fromOffset(10, 7)
    logoFrame.BackgroundColor3 = COLORS.PrimaryBlue
    logoFrame.BorderSizePixel = 0
    logoFrame.Parent = header
    addCorner(logoFrame, 7)

    local logoAsset = UI and type(UI.getLogoAsset) == "function" and UI.getLogoAsset() or nil
    if logoAsset then
        local img = Instance.new("ImageLabel")
        img.Size = UDim2.fromScale(1, 1)
        img.BackgroundTransparency = 1
        img.Image = logoAsset
        img.ScaleType = Enum.ScaleType.Fit
        img.Parent = logoFrame
        addCorner(img, 7)
    else
        local qb = Instance.new("TextLabel")
        qb.Size = UDim2.fromScale(1, 1)
        qb.BackgroundTransparency = 1
        qb.Text = "QB"
        qb.Font = Enum.Font.GothamBlack
        qb.TextSize = 11
        qb.TextColor3 = COLORS.TextPrimary
        qb.Parent = logoFrame
    end

    local titleLbl = Instance.new("TextLabel")
    titleLbl.Size = UDim2.new(1, -110, 0, 16)
    titleLbl.Position = UDim2.fromOffset(44, 5)
    titleLbl.BackgroundTransparency = 1
    titleLbl.Text = "QUANTUMBLOXHUB"
    titleLbl.Font = Enum.Font.GothamBold
    titleLbl.TextSize = 11
    titleLbl.TextColor3 = COLORS.TextPrimary
    titleLbl.TextXAlignment = Enum.TextXAlignment.Left
    titleLbl.Parent = header

    local gameLbl = Instance.new("TextLabel")
    gameLbl.Size = UDim2.new(1, -110, 0, 13)
    gameLbl.Position = UDim2.fromOffset(44, 21)
    gameLbl.BackgroundTransparency = 1
    gameLbl.Text = tostring(opts.gameName or "Roblox") .. "  •  " .. tostring(opts.version or "v2.0")
    gameLbl.Font = Enum.Font.GothamMedium
    gameLbl.TextSize = 10
    gameLbl.TextColor3 = COLORS.AccentCyan
    gameLbl.TextXAlignment = Enum.TextXAlignment.Left
    gameLbl.TextTruncate = Enum.TextTruncate.AtEnd
    gameLbl.Parent = header

    -- Minimize / Expand button
    local minBtn = Instance.new("TextButton")
    minBtn.Size = UDim2.fromOffset(24, 24)
    minBtn.Position = UDim2.new(1, -34, 0, 8)
    minBtn.BackgroundColor3 = COLORS.Inset
    minBtn.Text = "–"
    minBtn.Font = Enum.Font.GothamBold
    minBtn.TextSize = 14
    minBtn.TextColor3 = COLORS.TextMuted
    minBtn.AutoButtonColor = false
    minBtn.Parent = header
    addCorner(minBtn, 6)
    addStroke(minBtn, COLORS.Border, 1, 0.2)

    -- Body Container
    local body = Instance.new("Frame")
    body.Size = UDim2.new(1, -20, 1, -50)
    body.Position = UDim2.fromOffset(10, 46)
    body.BackgroundTransparency = 1
    body.Parent = card

    -- 1. USERNAME ROW
    local userRow = Instance.new("Frame")
    userRow.Size = UDim2.new(1, 0, 0, 32)
    userRow.BackgroundColor3 = COLORS.Inset
    userRow.BorderSizePixel = 0
    userRow.Parent = body
    addCorner(userRow, 8)
    addStroke(userRow, COLORS.Border, 1, 0.35)

    local userTag = Instance.new("TextLabel")
    userTag.Size = UDim2.fromOffset(68, 32)
    userTag.Position = UDim2.fromOffset(10, 0)
    userTag.BackgroundTransparency = 1
    userTag.Text = "USERNAME"
    userTag.Font = Enum.Font.GothamBold
    userTag.TextSize = 9
    userTag.TextColor3 = COLORS.TextDim
    userTag.TextXAlignment = Enum.TextXAlignment.Left
    userTag.Parent = userRow

    local displayUser = LocalPlayer and (
        LocalPlayer.DisplayName ~= LocalPlayer.Name
            and (LocalPlayer.DisplayName .. " (@" .. LocalPlayer.Name .. ")")
            or ("@" .. LocalPlayer.Name)
    ) or "Player"

    local userVal = Instance.new("TextLabel")
    userVal.Size = UDim2.new(1, -86, 0, 32)
    userVal.Position = UDim2.fromOffset(78, 0)
    userVal.BackgroundTransparency = 1
    userVal.Text = displayUser
    userVal.Font = Enum.Font.GothamSemibold
    userVal.TextSize = 11
    userVal.TextColor3 = COLORS.TextPrimary
    userVal.TextXAlignment = Enum.TextXAlignment.Right
    userVal.TextTruncate = Enum.TextTruncate.AtEnd
    userVal.Parent = userRow

    -- 2 & 3. FPS + PING ROW
    local perfRow = Instance.new("Frame")
    perfRow.Size = UDim2.new(1, 0, 0, 36)
    perfRow.Position = UDim2.fromOffset(0, 38)
    perfRow.BackgroundTransparency = 1
    perfRow.Parent = body

    local fpsBox = Instance.new("Frame")
    fpsBox.Size = UDim2.new(0.485, 0, 1, 0)
    fpsBox.BackgroundColor3 = COLORS.Inset
    fpsBox.BorderSizePixel = 0
    fpsBox.Parent = perfRow
    addCorner(fpsBox, 8)
    addStroke(fpsBox, COLORS.Border, 1, 0.35)

    local fpsTag = Instance.new("TextLabel")
    fpsTag.Size = UDim2.fromOffset(40, 36)
    fpsTag.Position = UDim2.fromOffset(10, 0)
    fpsTag.BackgroundTransparency = 1
    fpsTag.Text = "FPS"
    fpsTag.Font = Enum.Font.GothamBold
    fpsTag.TextSize = 9
    fpsTag.TextColor3 = COLORS.TextDim
    fpsTag.TextXAlignment = Enum.TextXAlignment.Left
    fpsTag.Parent = fpsBox

    local fpsVal = Instance.new("TextLabel")
    fpsVal.Size = UDim2.new(1, -56, 0, 36)
    fpsVal.Position = UDim2.fromOffset(48, 0)
    fpsVal.BackgroundTransparency = 1
    fpsVal.Text = "60"
    fpsVal.Font = Enum.Font.GothamBold
    fpsVal.TextSize = 13
    fpsVal.TextColor3 = COLORS.Success
    fpsVal.TextXAlignment = Enum.TextXAlignment.Right
    fpsVal.Parent = fpsBox

    local pingBox = Instance.new("Frame")
    pingBox.Size = UDim2.new(0.485, 0, 1, 0)
    pingBox.Position = UDim2.new(0.515, 0, 0, 0)
    pingBox.BackgroundColor3 = COLORS.Inset
    pingBox.BorderSizePixel = 0
    pingBox.Parent = perfRow
    addCorner(pingBox, 8)
    addStroke(pingBox, COLORS.Border, 1, 0.35)

    local pingTag = Instance.new("TextLabel")
    pingTag.Size = UDim2.fromOffset(42, 36)
    pingTag.Position = UDim2.fromOffset(10, 0)
    pingTag.BackgroundTransparency = 1
    pingTag.Text = "PING"
    pingTag.Font = Enum.Font.GothamBold
    pingTag.TextSize = 9
    pingTag.TextColor3 = COLORS.TextDim
    pingTag.TextXAlignment = Enum.TextXAlignment.Left
    pingTag.Parent = pingBox

    local pingVal = Instance.new("TextLabel")
    pingVal.Size = UDim2.new(1, -56, 0, 36)
    pingVal.Position = UDim2.fromOffset(48, 0)
    pingVal.BackgroundTransparency = 1
    pingVal.Text = "0 ms"
    pingVal.Font = Enum.Font.GothamBold
    pingVal.TextSize = 13
    pingVal.TextColor3 = COLORS.AccentCyan
    pingVal.TextXAlignment = Enum.TextXAlignment.Right
    pingVal.Parent = pingBox

    -- 4. PLAYER STATISTICS BOX
    local statsBox = Instance.new("Frame")
    statsBox.Size = UDim2.new(1, 0, 0, 74)
    statsBox.Position = UDim2.fromOffset(0, 80)
    statsBox.BackgroundColor3 = COLORS.Inset
    statsBox.BorderSizePixel = 0
    statsBox.Parent = body
    addCorner(statsBox, 8)
    addStroke(statsBox, COLORS.Border, 1, 0.35)

    local statsHeader = Instance.new("TextLabel")
    statsHeader.Size = UDim2.new(1, -16, 0, 16)
    statsHeader.Position = UDim2.fromOffset(10, 5)
    statsHeader.BackgroundTransparency = 1
    statsHeader.Text = "PLAYER STATISTICS"
    statsHeader.Font = Enum.Font.GothamBold
    statsHeader.TextSize = 9
    statsHeader.TextColor3 = COLORS.AccentCyan
    statsHeader.TextXAlignment = Enum.TextXAlignment.Left
    statsHeader.Parent = statsBox

    local statsVal = Instance.new("TextLabel")
    statsVal.Size = UDim2.new(1, -20, 1, -24)
    statsVal.Position = UDim2.fromOffset(10, 21)
    statsVal.BackgroundTransparency = 1
    statsVal.Text = "Loading game statistics..."
    statsVal.Font = Enum.Font.GothamMedium
    statsVal.TextSize = 11
    statsVal.TextColor3 = COLORS.TextPrimary
    statsVal.TextXAlignment = Enum.TextXAlignment.Left
    statsVal.TextYAlignment = Enum.TextYAlignment.Top
    statsVal.TextWrapped = true
    statsVal.Parent = statsBox

    -- Web Control Footer Status
    local footerLbl = Instance.new("TextLabel")
    footerLbl.Size = UDim2.new(1, 0, 0, 16)
    footerLbl.Position = UDim2.fromOffset(0, 158)
    footerLbl.BackgroundTransparency = 1
    footerLbl.Text = "Web Control: Syncing with dashboard..."
    footerLbl.Font = Enum.Font.GothamMedium
    footerLbl.TextSize = 10
    footerLbl.TextColor3 = COLORS.TextMuted
    footerLbl.TextXAlignment = Enum.TextXAlignment.Left
    footerLbl.TextTruncate = Enum.TextTruncate.AtEnd
    footerLbl.Parent = body

    -- Collapse / Expand toggle
    local minimized = false
    minBtn.MouseButton1Click:Connect(function()
        minimized = not minimized
        minBtn.Text = minimized and "+" or "–"
        body.Visible = not minimized
        TweenService:Create(
            card,
            TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
            { Size = minimized and UDim2.fromOffset(296, 44) or UDim2.fromOffset(296, 224) }
        ):Play()
    end)

    -- Draggable header
    local dragging = false
    local dragStart, startPos
    STATE.connect(header.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = card.Position
        end
    end)
    STATE.connect(UserInputService.InputChanged, function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            card.Position = UDim2.new(
                startPos.X.Scale,
                startPos.X.Offset + delta.X,
                startPos.Y.Scale,
                startPos.Y.Offset + delta.Y
            )
        end
    end)
    STATE.connect(UserInputService.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)

    -- Real-time FPS & Ping updater
    local frames = 0
    local lastCheck = os.clock()
    local liveFps = 60

    STATE.connect(RunService.RenderStepped, function()
        frames = frames + 1
        local now = os.clock()
        if now - lastCheck >= 0.75 then
            liveFps = math.clamp(math.floor(frames / (now - lastCheck) + 0.5), 1, 240)
            frames = 0
            lastCheck = now
            fpsVal.Text = tostring(liveFps)
            if liveFps >= 45 then
                fpsVal.TextColor3 = COLORS.Success
            elseif liveFps >= 25 then
                fpsVal.TextColor3 = COLORS.Warn
            else
                fpsVal.TextColor3 = COLORS.Danger
            end

            local ping = readPingMs(LocalPlayer)
            pingVal.Text = tostring(ping) .. " ms"
            if ping <= 120 then
                pingVal.TextColor3 = COLORS.AccentCyan
            elseif ping <= 250 then
                pingVal.TextColor3 = COLORS.Warn
            else
                pingVal.TextColor3 = COLORS.Danger
            end
        end
    end)

    STATE.onCleanup(function()
        pcall(function()
            if screenGui and screenGui.Parent then
                screenGui:Destroy()
            end
        end)
    end)

    local api = {}

    function api.setStats(lines)
        if type(lines) == "table" then
            statsVal.Text = table.concat(lines, "\n")
        elseif type(lines) == "string" then
            statsVal.Text = lines
        end
    end

    function api.setWebStatus(text, isActive)
        footerLbl.Text = tostring(text or "Web Control: Standby")
        footerLbl.TextColor3 = isActive and COLORS.Success or COLORS.TextMuted
    end

    return api
end

return HUD
