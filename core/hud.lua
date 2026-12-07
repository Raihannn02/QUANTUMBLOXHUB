--[[
    QUANTUMBLOXHUB — Wide Minimalist In-Game Telemetry HUD (v2.0.0)
    Modern, wide-by-default Midnight Navy + Sky Cyan overlay using assets/logo.png.
    Features:
      - Wide proportional default layout (520x278) displaying:
          1. Username (DisplayName / @Username)
          2. FPS (real-time + quality tag)
          3. Ping (ms real-time + quality tag)
          4. Player Statistics (detailed game-specific live stats)
      - Pure-Executor HUD Bridge: stats & status queued in plain Lua state and flushed
        on the pure executor RenderStepped thread (immune to ModuleScript identity drop).
      - Minimize to Top-Center Pill: collapses smoothly into a sleek horizontally-centered
        top bar displaying assets/logo.png + real-time Total Runtime (MM:SS / HH:MM:SS)
        with 1-click Expand back to full width.
      - Full STATE.connect & STATE.onCleanup lifecycle teardown (0 zombie threads).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")

local LOGO_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/assets/logo.png"

local COLORS = {
    Bg = Color3.fromHex("#080D1A"),
    Surface = Color3.fromHex("#0F172A"),
    Inset = Color3.fromHex("#0B1324"),
    Border = Color3.fromHex("#1E293B"),
    BorderGlow = Color3.fromHex("#38BDF8"),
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

local function formatRuntime(seconds)
    local total = math.max(0, math.floor(tonumber(seconds) or 0))
    local hrs = math.floor(total / 3600)
    local mins = math.floor((total % 3600) / 60)
    local secs = total % 60
    if hrs > 0 then
        return string.format("%02d:%02d:%02d", hrs, mins, secs)
    end
    return string.format("%02d:%02d", mins, secs)
end

local function resolveLogoAsset(UI)
    if UI and type(UI.loadHubLogo) == "function" then
        local ok, asset, isCustom = pcall(UI.loadHubLogo)
        if ok and isCustom and type(asset) == "string" and asset ~= "" and asset ~= "fish" then
            return asset
        end
    end
    if type(getcustomasset) ~= "function" then
        return nil
    end
    local filename = "qbx_logo.png"
    if type(isfile) == "function" and not isfile(filename) and type(writefile) == "function" then
        local okFetch, data = pcall(function()
            return game:HttpGet(LOGO_URL)
        end)
        if okFetch and type(data) == "string" and #data > 100 then
            pcall(writefile, filename, data)
        end
    end
    if type(isfile) == "function" and isfile(filename) then
        local okAsset, asset = pcall(getcustomasset, filename)
        if okAsset and type(asset) == "string" and asset ~= "" then
            return asset
        end
    end
    return nil
end

local function buildLogoBadge(parent, sizePx, cornerRadius, logoAsset)
    local holder = Instance.new("Frame")
    holder.Size = UDim2.fromOffset(sizePx, sizePx)
    holder.BackgroundColor3 = COLORS.PrimaryBlue
    holder.BackgroundTransparency = logoAsset and 1 or 0
    holder.BorderSizePixel = 0
    holder.Parent = parent
    addCorner(holder, cornerRadius)

    if logoAsset then
        local img = Instance.new("ImageLabel")
        img.Size = UDim2.fromScale(1, 1)
        img.BackgroundTransparency = 1
        img.Image = logoAsset
        img.ScaleType = Enum.ScaleType.Fit
        img.Parent = holder
        addCorner(img, cornerRadius)
    else
        local qb = Instance.new("TextLabel")
        qb.Size = UDim2.fromScale(1, 1)
        qb.BackgroundTransparency = 1
        qb.Text = "QB"
        qb.Font = Enum.Font.GothamBlack
        qb.TextSize = math.max(9, math.floor(sizePx * 0.42))
        qb.TextColor3 = COLORS.TextPrimary
        qb.Parent = holder
    end
    return holder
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
    local startClock = os.clock()
    local logoAsset = resolveLogoAsset(UI)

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

    -- =========================================================================
    -- 1. WIDE DEFAULT MAIN HUD PANEL (520 x 278)
    -- =========================================================================
    local WIDE_W, WIDE_H = 520, 278

    local card = Instance.new("Frame")
    card.Name = "HudCard"
    card.Size = UDim2.fromOffset(WIDE_W, WIDE_H)
    card.Position = UDim2.new(0.5, -math.floor(WIDE_W / 2), 0, 66)
    card.BackgroundColor3 = COLORS.Bg
    card.BackgroundTransparency = 0.04
    card.BorderSizePixel = 0
    card.ClipsDescendants = true
    card.Parent = screenGui
    addCorner(card, 14)
    addStroke(card, COLORS.AccentCyan, 1.2, 0.55)

    -- Top cyan accent strip
    local accentBar = Instance.new("Frame")
    accentBar.Size = UDim2.new(1, 0, 0, 2)
    accentBar.BackgroundColor3 = COLORS.AccentCyan
    accentBar.BorderSizePixel = 0
    accentBar.Parent = card

    -- Header Bar (Draggable)
    local header = Instance.new("Frame")
    header.Size = UDim2.new(1, 0, 0, 48)
    header.Position = UDim2.fromOffset(0, 2)
    header.BackgroundColor3 = COLORS.Surface
    header.BorderSizePixel = 0
    header.Parent = card

    local headerLogo = buildLogoBadge(header, 32, 8, logoAsset)
    headerLogo.Position = UDim2.fromOffset(12, 8)

    local titleLbl = Instance.new("TextLabel")
    titleLbl.Size = UDim2.new(1, -210, 0, 18)
    titleLbl.Position = UDim2.fromOffset(54, 7)
    titleLbl.BackgroundTransparency = 1
    titleLbl.Text = "QUANTUMBLOXHUB"
    titleLbl.Font = Enum.Font.GothamBlack
    titleLbl.TextSize = 13
    titleLbl.TextColor3 = COLORS.TextPrimary
    titleLbl.TextXAlignment = Enum.TextXAlignment.Left
    titleLbl.Parent = header

    local gameLbl = Instance.new("TextLabel")
    gameLbl.Size = UDim2.new(1, -210, 0, 14)
    gameLbl.Position = UDim2.fromOffset(54, 25)
    gameLbl.BackgroundTransparency = 1
    gameLbl.Text = tostring(opts.gameName or "Roblox") .. "  •  " .. tostring(opts.version or "v2.0.0")
    gameLbl.Font = Enum.Font.GothamSemibold
    gameLbl.TextSize = 10
    gameLbl.TextColor3 = COLORS.AccentCyan
    gameLbl.TextXAlignment = Enum.TextXAlignment.Left
    gameLbl.TextTruncate = Enum.TextTruncate.AtEnd
    gameLbl.Parent = header

    -- Live Runtime Pill inside Header
    local headerRuntimePill = Instance.new("Frame")
    headerRuntimePill.Size = UDim2.fromOffset(92, 26)
    headerRuntimePill.Position = UDim2.new(1, -138, 0, 11)
    headerRuntimePill.BackgroundColor3 = COLORS.Inset
    headerRuntimePill.BorderSizePixel = 0
    headerRuntimePill.Parent = header
    addCorner(headerRuntimePill, 8)
    addStroke(headerRuntimePill, COLORS.Border, 1, 0.25)

    local headerRtDot = Instance.new("Frame")
    headerRtDot.Size = UDim2.fromOffset(6, 6)
    headerRtDot.Position = UDim2.fromOffset(9, 10)
    headerRtDot.BackgroundColor3 = COLORS.Success
    headerRtDot.BorderSizePixel = 0
    headerRtDot.Parent = headerRuntimePill
    addCorner(headerRtDot, 99)

    local headerRtLbl = Instance.new("TextLabel")
    headerRtLbl.Size = UDim2.new(1, -22, 1, 0)
    headerRtLbl.Position = UDim2.fromOffset(20, 0)
    headerRtLbl.BackgroundTransparency = 1
    headerRtLbl.Text = "00:00"
    headerRtLbl.Font = Enum.Font.RobotoMono
    headerRtLbl.TextSize = 11
    headerRtLbl.TextColor3 = COLORS.TextPrimary
    headerRtLbl.TextXAlignment = Enum.TextXAlignment.Left
    headerRtLbl.Parent = headerRuntimePill

    -- Minimize button (collapses to Top-Center Pill)
    local minBtn = Instance.new("TextButton")
    minBtn.Size = UDim2.fromOffset(28, 26)
    minBtn.Position = UDim2.new(1, -38, 0, 11)
    minBtn.BackgroundColor3 = COLORS.Inset
    minBtn.Text = "–"
    minBtn.Font = Enum.Font.GothamBold
    minBtn.TextSize = 15
    minBtn.TextColor3 = COLORS.TextMuted
    minBtn.AutoButtonColor = false
    minBtn.Parent = header
    addCorner(minBtn, 7)
    addStroke(minBtn, COLORS.Border, 1, 0.2)

    -- Body Container
    local body = Instance.new("Frame")
    body.Size = UDim2.new(1, -24, 1, -60)
    body.Position = UDim2.fromOffset(12, 56)
    body.BackgroundTransparency = 1
    body.Parent = card

    -- ROW 1: 3-Column Core Metrics (USERNAME | FPS | PING)
    local metricsRow = Instance.new("Frame")
    metricsRow.Size = UDim2.new(1, 0, 0, 62)
    metricsRow.BackgroundTransparency = 1
    metricsRow.Parent = body

    -- Col 1: USERNAME (48% width)
    local userCard = Instance.new("Frame")
    userCard.Size = UDim2.new(0.48, -4, 1, 0)
    userCard.BackgroundColor3 = COLORS.Inset
    userCard.BorderSizePixel = 0
    userCard.Parent = metricsRow
    addCorner(userCard, 10)
    addStroke(userCard, COLORS.Border, 1, 0.3)

    local userTag = Instance.new("TextLabel")
    userTag.Size = UDim2.new(1, -20, 0, 14)
    userTag.Position = UDim2.fromOffset(12, 8)
    userTag.BackgroundTransparency = 1
    userTag.Text = "USERNAME"
    userTag.Font = Enum.Font.GothamBold
    userTag.TextSize = 9
    userTag.TextColor3 = COLORS.TextDim
    userTag.TextXAlignment = Enum.TextXAlignment.Left
    userTag.Parent = userCard

    local dispName = LocalPlayer and LocalPlayer.DisplayName or "Player"
    local acctName = LocalPlayer and ("@" .. LocalPlayer.Name) or "@Player"

    local userMain = Instance.new("TextLabel")
    userMain.Size = UDim2.new(1, -20, 0, 18)
    userMain.Position = UDim2.fromOffset(12, 23)
    userMain.BackgroundTransparency = 1
    userMain.Text = dispName
    userMain.Font = Enum.Font.GothamBold
    userMain.TextSize = 13
    userMain.TextColor3 = COLORS.TextPrimary
    userMain.TextXAlignment = Enum.TextXAlignment.Left
    userMain.TextTruncate = Enum.TextTruncate.AtEnd
    userMain.Parent = userCard

    local userSub = Instance.new("TextLabel")
    userSub.Size = UDim2.new(1, -20, 0, 14)
    userSub.Position = UDim2.fromOffset(12, 42)
    userSub.BackgroundTransparency = 1
    userSub.Text = acctName
    userSub.Font = Enum.Font.GothamMedium
    userSub.TextSize = 10
    userSub.TextColor3 = COLORS.AccentCyan
    userSub.TextXAlignment = Enum.TextXAlignment.Left
    userSub.TextTruncate = Enum.TextTruncate.AtEnd
    userSub.Parent = userCard

    -- Col 2: FPS (26% width)
    local fpsCard = Instance.new("Frame")
    fpsCard.Size = UDim2.new(0.26, -4, 1, 0)
    fpsCard.Position = UDim2.new(0.48, 4, 0, 0)
    fpsCard.BackgroundColor3 = COLORS.Inset
    fpsCard.BorderSizePixel = 0
    fpsCard.Parent = metricsRow
    addCorner(fpsCard, 10)
    addStroke(fpsCard, COLORS.Border, 1, 0.3)

    local fpsTag = Instance.new("TextLabel")
    fpsTag.Size = UDim2.new(1, -18, 0, 14)
    fpsTag.Position = UDim2.fromOffset(10, 8)
    fpsTag.BackgroundTransparency = 1
    fpsTag.Text = "FPS"
    fpsTag.Font = Enum.Font.GothamBold
    fpsTag.TextSize = 9
    fpsTag.TextColor3 = COLORS.TextDim
    fpsTag.TextXAlignment = Enum.TextXAlignment.Left
    fpsTag.Parent = fpsCard

    local fpsVal = Instance.new("TextLabel")
    fpsVal.Size = UDim2.new(1, -18, 0, 22)
    fpsVal.Position = UDim2.fromOffset(10, 21)
    fpsVal.BackgroundTransparency = 1
    fpsVal.Text = "60"
    fpsVal.Font = Enum.Font.GothamBlack
    fpsVal.TextSize = 18
    fpsVal.TextColor3 = COLORS.Success
    fpsVal.TextXAlignment = Enum.TextXAlignment.Left
    fpsVal.Parent = fpsCard

    local fpsSub = Instance.new("TextLabel")
    fpsSub.Size = UDim2.new(1, -18, 0, 13)
    fpsSub.Position = UDim2.fromOffset(10, 44)
    fpsSub.BackgroundTransparency = 1
    fpsSub.Text = "Smooth"
    fpsSub.Font = Enum.Font.GothamMedium
    fpsSub.TextSize = 10
    fpsSub.TextColor3 = COLORS.TextMuted
    fpsSub.TextXAlignment = Enum.TextXAlignment.Left
    fpsSub.Parent = fpsCard

    -- Col 3: PING (26% width)
    local pingCard = Instance.new("Frame")
    pingCard.Size = UDim2.new(0.26, -4, 1, 0)
    pingCard.Position = UDim2.new(0.74, 4, 0, 0)
    pingCard.BackgroundColor3 = COLORS.Inset
    pingCard.BorderSizePixel = 0
    pingCard.Parent = metricsRow
    addCorner(pingCard, 10)
    addStroke(pingCard, COLORS.Border, 1, 0.3)

    local pingTag = Instance.new("TextLabel")
    pingTag.Size = UDim2.new(1, -18, 0, 14)
    pingTag.Position = UDim2.fromOffset(10, 8)
    pingTag.BackgroundTransparency = 1
    pingTag.Text = "PING"
    pingTag.Font = Enum.Font.GothamBold
    pingTag.TextSize = 9
    pingTag.TextColor3 = COLORS.TextDim
    pingTag.TextXAlignment = Enum.TextXAlignment.Left
    pingTag.Parent = pingCard

    local pingVal = Instance.new("TextLabel")
    pingVal.Size = UDim2.new(1, -18, 0, 22)
    pingVal.Position = UDim2.fromOffset(10, 21)
    pingVal.BackgroundTransparency = 1
    pingVal.Text = "0 ms"
    pingVal.Font = Enum.Font.GothamBlack
    pingVal.TextSize = 18
    pingVal.TextColor3 = COLORS.AccentCyan
    pingVal.TextXAlignment = Enum.TextXAlignment.Left
    pingVal.Parent = pingCard

    local pingSub = Instance.new("TextLabel")
    pingSub.Size = UDim2.new(1, -18, 0, 13)
    pingSub.Position = UDim2.fromOffset(10, 44)
    pingSub.BackgroundTransparency = 1
    pingSub.Text = "Optimal"
    pingSub.Font = Enum.Font.GothamMedium
    pingSub.TextSize = 10
    pingSub.TextColor3 = COLORS.TextMuted
    pingSub.TextXAlignment = Enum.TextXAlignment.Left
    pingSub.Parent = pingCard

    -- ROW 2: DETAILED PLAYER STATISTICS CARD
    local statsBox = Instance.new("Frame")
    statsBox.Size = UDim2.new(1, 0, 0, 114)
    statsBox.Position = UDim2.fromOffset(0, 70)
    statsBox.BackgroundColor3 = COLORS.Inset
    statsBox.BorderSizePixel = 0
    statsBox.Parent = body
    addCorner(statsBox, 10)
    addStroke(statsBox, COLORS.Border, 1, 0.3)

    local statsHeader = Instance.new("TextLabel")
    statsHeader.Size = UDim2.new(1, -130, 0, 18)
    statsHeader.Position = UDim2.fromOffset(12, 8)
    statsHeader.BackgroundTransparency = 1
    statsHeader.Text = "PLAYER STATISTICS"
    statsHeader.Font = Enum.Font.GothamBold
    statsHeader.TextSize = 10
    statsHeader.TextColor3 = COLORS.AccentCyan
    statsHeader.TextXAlignment = Enum.TextXAlignment.Left
    statsHeader.Parent = statsBox

    local modeBadge = Instance.new("TextLabel")
    modeBadge.Size = UDim2.fromOffset(108, 18)
    modeBadge.Position = UDim2.new(1, -118, 0, 8)
    modeBadge.BackgroundColor3 = COLORS.Surface
    modeBadge.Text = "ACTIVE"
    modeBadge.Font = Enum.Font.GothamBold
    modeBadge.TextSize = 9
    modeBadge.TextColor3 = COLORS.Success
    modeBadge.Parent = statsBox
    addCorner(modeBadge, 5)
    addStroke(modeBadge, COLORS.Border, 1, 0.25)

    local statsVal = Instance.new("TextLabel")
    statsVal.Size = UDim2.new(1, -24, 1, -34)
    statsVal.Position = UDim2.fromOffset(12, 30)
    statsVal.BackgroundTransparency = 1
    statsVal.Text = "Syncing live game statistics..."
    statsVal.Font = Enum.Font.GothamMedium
    statsVal.TextSize = 12
    statsVal.LineHeight = 1.32
    statsVal.TextColor3 = COLORS.TextPrimary
    statsVal.TextXAlignment = Enum.TextXAlignment.Left
    statsVal.TextYAlignment = Enum.TextYAlignment.Top
    statsVal.TextWrapped = true
    statsVal.Parent = statsBox

    -- ROW 3: BOTTOM WEB CONTROL STATUS BAR
    local footerBar = Instance.new("Frame")
    footerBar.Size = UDim2.new(1, 0, 0, 26)
    footerBar.Position = UDim2.fromOffset(0, 190)
    footerBar.BackgroundColor3 = COLORS.Surface
    footerBar.BorderSizePixel = 0
    footerBar.Parent = body
    addCorner(footerBar, 7)
    addStroke(footerBar, COLORS.Border, 1, 0.35)

    local webDot = Instance.new("Frame")
    webDot.Size = UDim2.fromOffset(7, 7)
    webDot.Position = UDim2.fromOffset(10, 10)
    webDot.BackgroundColor3 = COLORS.AccentCyan
    webDot.BorderSizePixel = 0
    webDot.Parent = footerBar
    addCorner(webDot, 99)

    local footerLbl = Instance.new("TextLabel")
    footerLbl.Size = UDim2.new(0.62, -16, 1, 0)
    footerLbl.Position = UDim2.fromOffset(23, 0)
    footerLbl.BackgroundTransparency = 1
    footerLbl.Text = "Web Control: Syncing with dashboard..."
    footerLbl.Font = Enum.Font.GothamSemibold
    footerLbl.TextSize = 10
    footerLbl.TextColor3 = COLORS.TextMuted
    footerLbl.TextXAlignment = Enum.TextXAlignment.Left
    footerLbl.TextTruncate = Enum.TextTruncate.AtEnd
    footerLbl.Parent = footerBar

    local domainLbl = Instance.new("TextLabel")
    domainLbl.Size = UDim2.new(0.38, -10, 1, 0)
    domainLbl.Position = UDim2.new(0.62, 0, 0, 0)
    domainLbl.BackgroundTransparency = 1
    domainLbl.Text = "quantumbloxhub-dashboard.vercel.app"
    domainLbl.Font = Enum.Font.RobotoMono
    domainLbl.TextSize = 9
    domainLbl.TextColor3 = COLORS.TextDim
    domainLbl.TextXAlignment = Enum.TextXAlignment.Right
    domainLbl.TextTruncate = Enum.TextTruncate.AtEnd
    domainLbl.Parent = footerBar

    -- =========================================================================
    -- 2. MINIMIZED TOP-CENTER RUNTIME PILL (Horizontally Centered at Top)
    -- =========================================================================
    local miniPill = Instance.new("TextButton")
    miniPill.Name = "TopCenterRuntimePill"
    miniPill.AnchorPoint = Vector2.new(0.5, 0)
    miniPill.Position = UDim2.new(0.5, 0, 0, 10)
    miniPill.Size = UDim2.fromOffset(264, 36)
    miniPill.BackgroundColor3 = COLORS.Bg
    miniPill.BackgroundTransparency = 0.04
    miniPill.BorderSizePixel = 0
    miniPill.Text = ""
    miniPill.AutoButtonColor = false
    miniPill.Visible = false
    miniPill.Parent = screenGui
    addCorner(miniPill, 18)
    addStroke(miniPill, COLORS.AccentCyan, 1.2, 0.45)

    local miniLogo = buildLogoBadge(miniPill, 22, 6, logoAsset)
    miniLogo.Position = UDim2.fromOffset(9, 7)

    local miniDot = Instance.new("Frame")
    miniDot.Size = UDim2.fromOffset(6, 6)
    miniDot.Position = UDim2.fromOffset(38, 15)
    miniDot.BackgroundColor3 = COLORS.Success
    miniDot.BorderSizePixel = 0
    miniDot.Parent = miniPill
    addCorner(miniDot, 99)

    local miniTitle = Instance.new("TextLabel")
    miniTitle.Size = UDim2.fromOffset(102, 36)
    miniTitle.Position = UDim2.fromOffset(50, 0)
    miniTitle.BackgroundTransparency = 1
    miniTitle.Text = "QUANTUMBLOX"
    miniTitle.Font = Enum.Font.GothamBlack
    miniTitle.TextSize = 10
    miniTitle.TextColor3 = COLORS.TextPrimary
    miniTitle.TextXAlignment = Enum.TextXAlignment.Left
    miniTitle.Parent = miniPill

    local miniRuntime = Instance.new("TextLabel")
    miniRuntime.Size = UDim2.fromOffset(72, 36)
    miniRuntime.Position = UDim2.fromOffset(154, 0)
    miniRuntime.BackgroundTransparency = 1
    miniRuntime.Text = "00:00"
    miniRuntime.Font = Enum.Font.RobotoMono
    miniRuntime.TextSize = 12
    miniRuntime.TextColor3 = COLORS.AccentCyan
    miniRuntime.TextXAlignment = Enum.TextXAlignment.Right
    miniRuntime.Parent = miniPill

    local miniExpand = Instance.new("TextLabel")
    miniExpand.Size = UDim2.fromOffset(24, 36)
    miniExpand.Position = UDim2.new(1, -28, 0, 0)
    miniExpand.BackgroundTransparency = 1
    miniExpand.Text = "▾"
    miniExpand.Font = Enum.Font.GothamBold
    miniExpand.TextSize = 14
    miniExpand.TextColor3 = COLORS.TextMuted
    miniExpand.Parent = miniPill

    -- Smooth Minimize / Expand Toggle
    local minimized = false
    local savedWidePos = card.Position

    local function setMinimized(nextMin)
        minimized = nextMin == true
        if minimized then
            savedWidePos = card.Position
            TweenService:Create(
                card,
                TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                { Size = UDim2.fromOffset(WIDE_W, 48), BackgroundTransparency = 0.35 }
            ):Play()
            task.delay(0.16, function()
                if STATE.alive() and minimized then
                    card.Visible = false
                    miniPill.Position = UDim2.new(0.5, 0, 0, -40)
                    miniPill.Visible = true
                    TweenService:Create(
                        miniPill,
                        TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
                        { Position = UDim2.new(0.5, 0, 0, 10) }
                    ):Play()
                end
            end)
        else
            miniPill.Visible = false
            card.Position = savedWidePos
            card.Size = UDim2.fromOffset(WIDE_W, 48)
            card.BackgroundTransparency = 0.25
            card.Visible = true
            TweenService:Create(
                card,
                TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                { Size = UDim2.fromOffset(WIDE_W, WIDE_H), BackgroundTransparency = 0.04 }
            ):Play()
        end
    end

    STATE.connect(minBtn.MouseButton1Click, function()
        setMinimized(true)
    end)

    STATE.connect(miniPill.MouseButton1Click, function()
        setMinimized(false)
    end)

    -- Draggable Wide Header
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

    -- Pure-Executor HUD Bridge State (written from any thread, flushed ONLY on pure executor RenderStepped)
    local pendingStatsText = nil
    local appliedStatsText = nil
    local pendingModeLabel = nil
    local appliedModeLabel = nil
    local pendingWebText = nil
    local pendingWebActive = false
    local appliedWebText = nil

    -- Real-time FPS, Ping, Runtime & Pure-Executor UI Flush Loop
    local frames = 0
    local lastPerfCheck = os.clock()
    local lastRuntimeCheck = 0

    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() then
            return
        end
        frames = frames + 1
        local now = os.clock()

        -- Flush queued stats & web status immediately on pure executor thread (identity 8)
        if pendingStatsText ~= nil and pendingStatsText ~= appliedStatsText then
            appliedStatsText = pendingStatsText
            statsVal.Text = appliedStatsText
        end
        if pendingModeLabel ~= nil and pendingModeLabel ~= appliedModeLabel then
            appliedModeLabel = pendingModeLabel
            modeBadge.Text = appliedModeLabel
            modeBadge.TextColor3 = (appliedModeLabel == "IDLE") and COLORS.TextMuted or COLORS.Success
        end
        if pendingWebText ~= nil and pendingWebText ~= appliedWebText then
            appliedWebText = pendingWebText
            footerLbl.Text = appliedWebText
            footerLbl.TextColor3 = pendingWebActive and COLORS.Success or COLORS.TextMuted
            webDot.BackgroundColor3 = pendingWebActive and COLORS.Success or COLORS.AccentCyan
        end

        -- Update Runtime every 1s (both header pill and Top-Center minimized pill)
        if now - lastRuntimeCheck >= 1 then
            lastRuntimeCheck = now
            local rt = formatRuntime(now - startClock)
            headerRtLbl.Text = rt
            miniRuntime.Text = rt
        end

        -- Update FPS & Ping every 0.75s
        if now - lastPerfCheck >= 0.75 then
            local liveFps = math.clamp(math.floor(frames / (now - lastPerfCheck) + 0.5), 1, 240)
            frames = 0
            lastPerfCheck = now

            fpsVal.Text = tostring(liveFps)
            if liveFps >= 45 then
                fpsVal.TextColor3 = COLORS.Success
                fpsSub.Text = "Smooth"
            elseif liveFps >= 25 then
                fpsVal.TextColor3 = COLORS.Warn
                fpsSub.Text = "Stable"
            else
                fpsVal.TextColor3 = COLORS.Danger
                fpsSub.Text = "Low"
            end

            local ping = readPingMs(LocalPlayer)
            pingVal.Text = tostring(ping) .. " ms"
            if ping <= 120 then
                pingVal.TextColor3 = COLORS.AccentCyan
                pingSub.Text = "Optimal"
            elseif ping <= 250 then
                pingVal.TextColor3 = COLORS.Warn
                pingSub.Text = "Moderate"
            else
                pingVal.TextColor3 = COLORS.Danger
                pingSub.Text = "High"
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

    function api.setStats(lines, modeLabel)
        if type(lines) == "table" then
            pendingStatsText = table.concat(lines, "\n")
        elseif type(lines) == "string" then
            pendingStatsText = lines
        end
        if type(modeLabel) == "string" and modeLabel ~= "" then
            pendingModeLabel = string.upper(modeLabel)
        end
    end

    function api.setWebStatus(text, isActive)
        pendingWebText = tostring(text or "Web Control: Standby")
        pendingWebActive = isActive == true
    end

    function api.setMinimized(flag)
        setMinimized(flag)
    end

    return api
end

return HUD
