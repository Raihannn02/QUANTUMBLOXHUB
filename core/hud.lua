--[[
    QUANTUMBLOXHUB — Wide Workspace HUD & Top-Center Runtime Pill (v4.0.0)
    Modern, spacious, responsive Midnight Navy + Sky Cyan overlay using assets/logo.png.

    Features:
      - Wide Proportional Default Workspace (base 860x520, auto-scaled via UIScale
        to fit both Fullscreen and Windowed / Non-Fullscreen Roblox viewports cleanly).
      - Left Sidebar (196px): assets/logo.png brand header, clean view switcher
        (Home, Player Stats, Web Sync), and live Roblox Avatar + Username profile card.
      - Main Workspace:
          * Official Game Banner (rbxthumb GameIcon + Game Name + live server player count)
          * 3-Column Hero Metric Row: FRAME RATE (FPS), LATENCY (ms), SESSION (real-time runtime)
          * 6-Tile Structured Player Statistics Grid + Web Control Status Bar
      - Pure-Executor HUD Bridge: all stats/status queued in plain Lua variables and
        flushed strictly on pure executor RenderStepped thread (immune to identity drop).
      - Minimize to Top-Center Pill with Live Runtime & Quick-Peek Dropdown:
          * Horizontally centered at top of screen with assets/logo.png + live runtime.
          * Clicking the pill toggles a sleek Quick Telemetry Dropdown (FPS, Latency,
            RUNNING status, and "Back to workspace ↗" restore button).
      - Full STATE.connect & STATE.onCleanup teardown (0 zombie threads, 0 console errors).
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
    Sidebar = Color3.fromHex("#0A1020"),
    Surface = Color3.fromHex("#0F172A"),
    Card = Color3.fromHex("#0D1528"),
    CardHover = Color3.fromHex("#13203B"),
    Inset = Color3.fromHex("#0B1324"),
    Border = Color3.fromHex("#1E293B"),
    BorderSoft = Color3.fromHex("#17233B"),
    AccentCyan = Color3.fromHex("#38BDF8"),
    PrimaryBlue = Color3.fromHex("#2563EB"),
    TextPrimary = Color3.fromHex("#F8FAFC"),
    TextSecondary = Color3.fromHex("#CBD5E1"),
    TextMuted = Color3.fromHex("#94A3B8"),
    TextDim = Color3.fromHex("#64748B"),
    Success = Color3.fromHex("#34D399"),
    SuccessBg = Color3.fromHex("#064E3B"),
    Warn = Color3.fromHex("#FBBF24"),
    Danger = Color3.fromHex("#FB7185"),
    Pink = Color3.fromHex("#F472B6"),
    Blue = Color3.fromHex("#60A5FA"),
}

local ACCENT_MAP = {
    cyan = COLORS.AccentCyan,
    success = COLORS.Success,
    warn = COLORS.Warn,
    danger = COLORS.Danger,
    pink = COLORS.Pink,
    blue = COLORS.Blue,
    default = COLORS.TextPrimary,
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
        qb.TextSize = math.max(10, math.floor(sizePx * 0.42))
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
    local gameName = tostring(opts.gameName or "Roblox")
    local versionStr = tostring(opts.version or "v2.0.0")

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
    -- 1. WIDE WORKSPACE WINDOW (Base 860 x 520, dynamically scaled to Viewport)
    -- =========================================================================
    local BASE_W, BASE_H = 860, 520
    local SIDEBAR_W = 200
    local TOPBAR_H = 48

    local card = Instance.new("Frame")
    card.Name = "HudCard"
    card.AnchorPoint = Vector2.new(0.5, 0.5)
    card.Size = UDim2.fromOffset(BASE_W, BASE_H)
    card.Position = UDim2.new(0.5, 0, 0.49, 0)
    card.BackgroundColor3 = COLORS.Bg
    card.BackgroundTransparency = 0.03
    card.BorderSizePixel = 0
    card.ClipsDescendants = true
    card.Parent = screenGui
    addCorner(card, 16)
    addStroke(card, COLORS.AccentCyan, 1.3, 0.55)

    local cardScale = Instance.new("UIScale")
    cardScale.Scale = 1
    cardScale.Parent = card

    -- Top cyan accent strip
    local accentBar = Instance.new("Frame")
    accentBar.Size = UDim2.new(1, 0, 0, 2)
    accentBar.BackgroundColor3 = COLORS.AccentCyan
    accentBar.BorderSizePixel = 0
    accentBar.Parent = card

    -- =========================================================================
    -- TOPBAR (Draggable, Game Pill, Live FPS, Minimize & Close)
    -- =========================================================================
    local header = Instance.new("Frame")
    header.Name = "Topbar"
    header.Size = UDim2.new(1, 0, 0, TOPBAR_H)
    header.Position = UDim2.fromOffset(0, 2)
    header.BackgroundColor3 = COLORS.Surface
    header.BorderSizePixel = 0
    header.Parent = card

    local headerDivider = Instance.new("Frame")
    headerDivider.Size = UDim2.new(1, 0, 0, 1)
    headerDivider.Position = UDim2.new(0, 0, 1, -1)
    headerDivider.BackgroundColor3 = COLORS.Border
    headerDivider.BorderSizePixel = 0
    headerDivider.Parent = header

    local topLogo = buildLogoBadge(header, 28, 8, logoAsset)
    topLogo.Position = UDim2.fromOffset(14, 10)

    local topBrand = Instance.new("TextLabel")
    topBrand.Size = UDim2.fromOffset(148, 28)
    topBrand.Position = UDim2.fromOffset(50, 10)
    topBrand.BackgroundTransparency = 1
    topBrand.Text = "QUANTUMBLOXHUB"
    topBrand.Font = Enum.Font.GothamBlack
    topBrand.TextSize = 13
    topBrand.TextColor3 = COLORS.TextPrimary
    topBrand.TextXAlignment = Enum.TextXAlignment.Left
    topBrand.Parent = header

    -- Game Name pill in Topbar
    local topGamePill = Instance.new("Frame")
    topGamePill.Size = UDim2.fromOffset(156, 26)
    topGamePill.Position = UDim2.fromOffset(SIDEBAR_W + 16, 11)
    topGamePill.BackgroundColor3 = COLORS.Inset
    topGamePill.BorderSizePixel = 0
    topGamePill.Parent = header
    addCorner(topGamePill, 8)
    addStroke(topGamePill, COLORS.Border, 1, 0.25)

    local topGameLbl = Instance.new("TextLabel")
    topGameLbl.Size = UDim2.new(1, -16, 1, 0)
    topGameLbl.Position = UDim2.fromOffset(8, 0)
    topGameLbl.BackgroundTransparency = 1
    topGameLbl.Text = gameName .. "  •  " .. versionStr
    topGameLbl.Font = Enum.Font.GothamSemibold
    topGameLbl.TextSize = 11
    topGameLbl.TextColor3 = COLORS.TextSecondary
    topGameLbl.TextXAlignment = Enum.TextXAlignment.Left
    topGameLbl.TextTruncate = Enum.TextTruncate.AtEnd
    topGameLbl.Parent = topGamePill

    -- Live Topbar FPS indicator
    local topFpsLbl = Instance.new("TextLabel")
    topFpsLbl.Size = UDim2.fromOffset(72, 26)
    topFpsLbl.Position = UDim2.new(1, -158, 0, 11)
    topFpsLbl.BackgroundTransparency = 1
    topFpsLbl.Text = "60 FPS"
    topFpsLbl.Font = Enum.Font.RobotoMono
    topFpsLbl.TextSize = 11
    topFpsLbl.TextColor3 = COLORS.TextMuted
    topFpsLbl.TextXAlignment = Enum.TextXAlignment.Right
    topFpsLbl.Parent = header

    -- Minimize Button (Collapses to Top-Center Pill)
    local minBtn = Instance.new("TextButton")
    minBtn.Size = UDim2.fromOffset(30, 28)
    minBtn.Position = UDim2.new(1, -76, 0, 10)
    minBtn.BackgroundColor3 = COLORS.Inset
    minBtn.Text = "–"
    minBtn.Font = Enum.Font.GothamBold
    minBtn.TextSize = 16
    minBtn.TextColor3 = COLORS.TextSecondary
    minBtn.AutoButtonColor = false
    minBtn.Parent = header
    addCorner(minBtn, 7)
    addStroke(minBtn, COLORS.Border, 1, 0.2)

    -- Close / Minimize-to-Pill Button (never loses access; collapses to Top-Center Pill)
    local closeBtn = Instance.new("TextButton")
    closeBtn.Size = UDim2.fromOffset(30, 28)
    closeBtn.Position = UDim2.new(1, -40, 0, 10)
    closeBtn.BackgroundColor3 = COLORS.Inset
    closeBtn.Text = "×"
    closeBtn.Font = Enum.Font.GothamBold
    closeBtn.TextSize = 16
    closeBtn.TextColor3 = COLORS.TextMuted
    closeBtn.AutoButtonColor = false
    closeBtn.Parent = header
    addCorner(closeBtn, 7)
    addStroke(closeBtn, COLORS.Border, 1, 0.2)

    -- =========================================================================
    -- LEFT SIDEBAR (Navigation + Bottom Roblox Player Profile Card)
    -- =========================================================================
    local sidebar = Instance.new("Frame")
    sidebar.Name = "Sidebar"
    sidebar.Size = UDim2.new(0, SIDEBAR_W, 1, -(TOPBAR_H + 2))
    sidebar.Position = UDim2.fromOffset(0, TOPBAR_H + 2)
    sidebar.BackgroundColor3 = COLORS.Sidebar
    sidebar.BorderSizePixel = 0
    sidebar.Parent = card

    local sidebarRightBorder = Instance.new("Frame")
    sidebarRightBorder.Size = UDim2.new(0, 1, 1, 0)
    sidebarRightBorder.Position = UDim2.new(1, -1, 0, 0)
    sidebarRightBorder.BackgroundColor3 = COLORS.Border
    sidebarRightBorder.BorderSizePixel = 0
    sidebarRightBorder.Parent = sidebar

    local navHeading = Instance.new("TextLabel")
    navHeading.Size = UDim2.new(1, -24, 0, 16)
    navHeading.Position = UDim2.fromOffset(14, 16)
    navHeading.BackgroundTransparency = 1
    navHeading.Text = "WORKSPACE"
    navHeading.Font = Enum.Font.GothamBold
    navHeading.TextSize = 10
    navHeading.TextColor3 = COLORS.TextDim
    navHeading.TextXAlignment = Enum.TextXAlignment.Left
    navHeading.Parent = sidebar

    local navItems = {
        { id = "home", label = "Home", sub = "Live Overview" },
        { id = "stats", label = "Player Stats", sub = "Map Metrics" },
        { id = "websync", label = "Web Control", sub = "Dashboard Sync" },
    }
    local navButtons = {}
    local activeNav = "home"

    for i, item in ipairs(navItems) do
        local btn = Instance.new("TextButton")
        btn.Size = UDim2.new(1, -24, 0, 42)
        btn.Position = UDim2.fromOffset(12, 38 + (i - 1) * 48)
        btn.BackgroundColor3 = (item.id == activeNav) and COLORS.CardHover or COLORS.Sidebar
        btn.BorderSizePixel = 0
        btn.Text = ""
        btn.AutoButtonColor = false
        btn.Parent = sidebar
        addCorner(btn, 9)
        local stroke = addStroke(btn, COLORS.AccentCyan, 1, (item.id == activeNav) and 0.45 or 1)

        local indicator = Instance.new("Frame")
        indicator.Size = UDim2.new(0, 3, 0, 20)
        indicator.Position = UDim2.fromOffset(0, 11)
        indicator.BackgroundColor3 = COLORS.AccentCyan
        indicator.BorderSizePixel = 0
        indicator.Visible = (item.id == activeNav)
        indicator.Parent = btn
        addCorner(indicator, 2)

        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -22, 0, 17)
        lbl.Position = UDim2.fromOffset(14, 5)
        lbl.BackgroundTransparency = 1
        lbl.Text = item.label
        lbl.Font = Enum.Font.GothamBold
        lbl.TextSize = 12
        lbl.TextColor3 = (item.id == activeNav) and COLORS.TextPrimary or COLORS.TextMuted
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.Parent = btn

        local sub = Instance.new("TextLabel")
        sub.Size = UDim2.new(1, -22, 0, 13)
        sub.Position = UDim2.fromOffset(14, 23)
        sub.BackgroundTransparency = 1
        sub.Text = item.sub
        sub.Font = Enum.Font.GothamMedium
        sub.TextSize = 10
        sub.TextColor3 = COLORS.TextDim
        sub.TextXAlignment = Enum.TextXAlignment.Left
        sub.Parent = btn

        navButtons[item.id] = { btn = btn, stroke = stroke, indicator = indicator, lbl = lbl }
    end

    -- Sidebar Bottom User Profile Card (Real Roblox Headshot + Username)
    local profileCard = Instance.new("Frame")
    profileCard.Size = UDim2.new(1, -20, 0, 58)
    profileCard.Position = UDim2.new(0, 10, 1, -68)
    profileCard.BackgroundColor3 = COLORS.Inset
    profileCard.BorderSizePixel = 0
    profileCard.Parent = sidebar
    addCorner(profileCard, 10)
    addStroke(profileCard, COLORS.Border, 1, 0.25)

    local avatarImg = Instance.new("ImageLabel")
    avatarImg.Size = UDim2.fromOffset(38, 38)
    avatarImg.Position = UDim2.fromOffset(10, 10)
    avatarImg.BackgroundColor3 = COLORS.Surface
    avatarImg.BorderSizePixel = 0
    avatarImg.Image = ""
    avatarImg.Parent = profileCard
    addCorner(avatarImg, 19)
    addStroke(avatarImg, COLORS.AccentCyan, 1, 0.5)

    -- Fetch official Roblox player headshot asynchronously
    if LocalPlayer then
        STATE.spawn(function()
            local okThumb, content = pcall(function()
                return Players:GetUserThumbnailAsync(
                    LocalPlayer.UserId,
                    Enum.ThumbnailType.HeadShot,
                    Enum.ThumbnailSize.Size100x100
                )
            end)
            if okThumb and type(content) == "string" and content ~= "" and STATE.alive() then
                avatarImg.Image = content
            end
        end)
    end

    local profDisp = Instance.new("TextLabel")
    profDisp.Size = UDim2.new(1, -62, 0, 17)
    profDisp.Position = UDim2.fromOffset(56, 11)
    profDisp.BackgroundTransparency = 1
    profDisp.Text = LocalPlayer and LocalPlayer.DisplayName or "Player"
    profDisp.Font = Enum.Font.GothamBold
    profDisp.TextSize = 12
    profDisp.TextColor3 = COLORS.TextPrimary
    profDisp.TextXAlignment = Enum.TextXAlignment.Left
    profDisp.TextTruncate = Enum.TextTruncate.AtEnd
    profDisp.Parent = profileCard

    local profUser = Instance.new("TextLabel")
    profUser.Size = UDim2.new(1, -62, 0, 14)
    profUser.Position = UDim2.fromOffset(56, 29)
    profUser.BackgroundTransparency = 1
    profUser.Text = LocalPlayer and ("@" .. LocalPlayer.Name) or "@Player"
    profUser.Font = Enum.Font.RobotoMono
    profUser.TextSize = 10
    profUser.TextColor3 = COLORS.AccentCyan
    profUser.TextXAlignment = Enum.TextXAlignment.Left
    profUser.TextTruncate = Enum.TextTruncate.AtEnd
    profUser.Parent = profileCard

    -- =========================================================================
    -- MAIN CONTENT WORKSPACE (Right Pane)
    -- =========================================================================
    local content = Instance.new("Frame")
    content.Name = "MainContent"
    content.Size = UDim2.new(1, -(SIDEBAR_W + 32), 1, -(TOPBAR_H + 34))
    content.Position = UDim2.fromOffset(SIDEBAR_W + 16, TOPBAR_H + 16)
    content.BackgroundTransparency = 1
    content.Parent = card

    -- Section Heading
    local pageTitle = Instance.new("TextLabel")
    pageTitle.Size = UDim2.new(1, -150, 0, 24)
    pageTitle.Position = UDim2.fromOffset(0, 0)
    pageTitle.BackgroundTransparency = 1
    pageTitle.Text = "Home"
    pageTitle.Font = Enum.Font.GothamBlack
    pageTitle.TextSize = 20
    pageTitle.TextColor3 = COLORS.TextPrimary
    pageTitle.TextXAlignment = Enum.TextXAlignment.Left
    pageTitle.Parent = content

    local pageSub = Instance.new("TextLabel")
    pageSub.Size = UDim2.new(1, -150, 0, 16)
    pageSub.Position = UDim2.fromOffset(0, 25)
    pageSub.BackgroundTransparency = 1
    pageSub.Text = "Session activity, live performance, and map telemetry"
    pageSub.Font = Enum.Font.GothamMedium
    pageSub.TextSize = 11
    pageSub.TextColor3 = COLORS.TextMuted
    pageSub.TextXAlignment = Enum.TextXAlignment.Left
    pageSub.Parent = content

    -- Mode Badge Top-Right of Content
    local modeBadge = Instance.new("TextLabel")
    modeBadge.Size = UDim2.fromOffset(132, 26)
    modeBadge.Position = UDim2.new(1, -132, 0, 8)
    modeBadge.BackgroundColor3 = COLORS.Card
    modeBadge.Text = "IDLE"
    modeBadge.Font = Enum.Font.GothamBold
    modeBadge.TextSize = 10
    modeBadge.TextColor3 = COLORS.TextMuted
    modeBadge.Parent = content
    addCorner(modeBadge, 7)
    addStroke(modeBadge, COLORS.Border, 1, 0.25)

    -- GAME HERO BANNER CARD (Official Game Icon + Game Name + Player Count)
    local gameBanner = Instance.new("Frame")
    gameBanner.Size = UDim2.new(1, 0, 0, 74)
    gameBanner.Position = UDim2.fromOffset(0, 52)
    gameBanner.BackgroundColor3 = COLORS.Card
    gameBanner.BorderSizePixel = 0
    gameBanner.Parent = content
    addCorner(gameBanner, 12)
    addStroke(gameBanner, COLORS.Border, 1, 0.25)

    local gameIconImg = Instance.new("ImageLabel")
    gameIconImg.Size = UDim2.fromOffset(50, 50)
    gameIconImg.Position = UDim2.fromOffset(12, 12)
    gameIconImg.BackgroundColor3 = COLORS.Surface
    gameIconImg.BorderSizePixel = 0
    gameIconImg.Image = "rbxthumb://type=GameIcon&id=" .. tostring(game.GameId) .. "&w=150&h=150"
    gameIconImg.ScaleType = Enum.ScaleType.Crop
    gameIconImg.Parent = gameBanner
    addCorner(gameIconImg, 10)
    addStroke(gameIconImg, COLORS.AccentCyan, 1, 0.55)

    local bannerTitle = Instance.new("TextLabel")
    bannerTitle.Size = UDim2.new(1, -210, 0, 22)
    bannerTitle.Position = UDim2.fromOffset(74, 14)
    bannerTitle.BackgroundTransparency = 1
    bannerTitle.Text = gameName
    bannerTitle.Font = Enum.Font.GothamBlack
    bannerTitle.TextSize = 16
    bannerTitle.TextColor3 = COLORS.TextPrimary
    bannerTitle.TextXAlignment = Enum.TextXAlignment.Left
    bannerTitle.Parent = gameBanner

    local bannerMeta = Instance.new("TextLabel")
    bannerMeta.Size = UDim2.new(1, -210, 0, 16)
    bannerMeta.Position = UDim2.fromOffset(74, 38)
    bannerMeta.BackgroundTransparency = 1
    bannerMeta.Text = string.format("%d / %d players  •  PlaceId %s", #Players:GetPlayers(), Players.MaxPlayers or 12, tostring(game.PlaceId))
    bannerMeta.Font = Enum.Font.GothamMedium
    bannerMeta.TextSize = 11
    bannerMeta.TextColor3 = COLORS.TextMuted
    bannerMeta.TextXAlignment = Enum.TextXAlignment.Left
    bannerMeta.Parent = gameBanner

    local webPill = Instance.new("Frame")
    webPill.Size = UDim2.fromOffset(122, 26)
    webPill.Position = UDim2.new(1, -136, 0, 24)
    webPill.BackgroundColor3 = COLORS.Inset
    webPill.BorderSizePixel = 0
    webPill.Parent = gameBanner
    addCorner(webPill, 13)
    addStroke(webPill, COLORS.AccentCyan, 1, 0.5)

    local webDot = Instance.new("Frame")
    webDot.Size = UDim2.fromOffset(7, 7)
    webDot.Position = UDim2.fromOffset(10, 9)
    webDot.BackgroundColor3 = COLORS.AccentCyan
    webDot.BorderSizePixel = 0
    webDot.Parent = webPill
    addCorner(webDot, 99)

    local webPillLbl = Instance.new("TextLabel")
    webPillLbl.Size = UDim2.new(1, -24, 1, 0)
    webPillLbl.Position = UDim2.fromOffset(22, 0)
    webPillLbl.BackgroundTransparency = 1
    webPillLbl.Text = "WEB SYNCING"
    webPillLbl.Font = Enum.Font.GothamBold
    webPillLbl.TextSize = 10
    webPillLbl.TextColor3 = COLORS.AccentCyan
    webPillLbl.TextXAlignment = Enum.TextXAlignment.Left
    webPillLbl.Parent = webPill

    -- 3-COLUMN HERO METRIC CARDS (FRAME RATE | LATENCY | SESSION)
    local metricsRow = Instance.new("Frame")
    metricsRow.Size = UDim2.new(1, 0, 0, 82)
    metricsRow.Position = UDim2.fromOffset(0, 136)
    metricsRow.BackgroundTransparency = 1
    metricsRow.Parent = content

    local function createMetricCard(colIndex, labelText, initialValue, initialSub, accentColor)
        local c = Instance.new("Frame")
        c.Size = UDim2.new(1 / 3, -7, 1, 0)
        c.Position = UDim2.new(colIndex / 3, colIndex == 0 and 0 or (colIndex == 1 and 3 or 7), 0, 0)
        c.BackgroundColor3 = COLORS.Card
        c.BorderSizePixel = 0
        c.Parent = metricsRow
        addCorner(c, 12)
        addStroke(c, COLORS.Border, 1, 0.25)

        local tag = Instance.new("TextLabel")
        tag.Size = UDim2.new(1, -24, 0, 14)
        tag.Position = UDim2.fromOffset(14, 11)
        tag.BackgroundTransparency = 1
        tag.Text = labelText
        tag.Font = Enum.Font.GothamBold
        tag.TextSize = 10
        tag.TextColor3 = COLORS.TextDim
        tag.TextXAlignment = Enum.TextXAlignment.Left
        tag.Parent = c

        local val = Instance.new("TextLabel")
        val.Size = UDim2.new(1, -24, 0, 28)
        val.Position = UDim2.fromOffset(14, 27)
        val.BackgroundTransparency = 1
        val.Text = initialValue
        val.Font = Enum.Font.GothamBlack
        val.TextSize = 22
        val.TextColor3 = accentColor
        val.TextXAlignment = Enum.TextXAlignment.Left
        val.Parent = c

        local sub = Instance.new("TextLabel")
        sub.Size = UDim2.new(1, -24, 0, 14)
        sub.Position = UDim2.fromOffset(14, 58)
        sub.BackgroundTransparency = 1
        sub.Text = initialSub
        sub.Font = Enum.Font.GothamMedium
        sub.TextSize = 10
        sub.TextColor3 = COLORS.TextMuted
        sub.TextXAlignment = Enum.TextXAlignment.Left
        sub.Parent = c

        return val, sub
    end

    local fpsVal, fpsSub = createMetricCard(0, "FRAME RATE", "60 FPS", "Smooth", COLORS.Success)
    local pingVal, pingSub = createMetricCard(1, "LATENCY", "0 ms", "Optimal", COLORS.AccentCyan)
    local sessionVal, _ = createMetricCard(2, "SESSION", "00:00", "Active Runtime", COLORS.TextPrimary)

    -- PLAYER STATISTICS 3x2 GRID PANEL
    local statsHeading = Instance.new("TextLabel")
    statsHeading.Size = UDim2.new(1, 0, 0, 18)
    statsHeading.Position = UDim2.fromOffset(0, 230)
    statsHeading.BackgroundTransparency = 1
    statsHeading.Text = "Player Statistics"
    statsHeading.Font = Enum.Font.GothamBold
    statsHeading.TextSize = 13
    statsHeading.TextColor3 = COLORS.TextPrimary
    statsHeading.TextXAlignment = Enum.TextXAlignment.Left
    statsHeading.Parent = content

    local tileGrid = Instance.new("Frame")
    tileGrid.Size = UDim2.new(1, 0, 0, 126)
    tileGrid.Position = UDim2.fromOffset(0, 254)
    tileGrid.BackgroundTransparency = 1
    tileGrid.Parent = content

    local tileRefs = {}
    for idx = 1, 6 do
        local row = math.floor((idx - 1) / 3)
        local col = (idx - 1) % 3
        local tile = Instance.new("Frame")
        tile.Size = UDim2.new(1 / 3, -7, 0, 58)
        tile.Position = UDim2.new(col / 3, col == 0 and 0 or (col == 1 and 3 or 7), 0, row * 66)
        tile.BackgroundColor3 = COLORS.Card
        tile.BorderSizePixel = 0
        tile.Parent = tileGrid
        addCorner(tile, 10)
        addStroke(tile, COLORS.Border, 1, 0.25)

        local tLabel = Instance.new("TextLabel")
        tLabel.Size = UDim2.new(1, -20, 0, 14)
        tLabel.Position = UDim2.fromOffset(12, 9)
        tLabel.BackgroundTransparency = 1
        tLabel.Text = "METRIC " .. tostring(idx)
        tLabel.Font = Enum.Font.GothamBold
        tLabel.TextSize = 9
        tLabel.TextColor3 = COLORS.TextDim
        tLabel.TextXAlignment = Enum.TextXAlignment.Left
        tLabel.TextTruncate = Enum.TextTruncate.AtEnd
        tLabel.Parent = tile

        local tValue = Instance.new("TextLabel")
        tValue.Size = UDim2.new(1, -20, 0, 24)
        tValue.Position = UDim2.fromOffset(12, 26)
        tValue.BackgroundTransparency = 1
        tValue.Text = "Syncing..."
        tValue.Font = Enum.Font.GothamBlack
        tValue.TextSize = 16
        tValue.TextColor3 = COLORS.TextPrimary
        tValue.TextXAlignment = Enum.TextXAlignment.Left
        tValue.TextTruncate = Enum.TextTruncate.AtEnd
        tValue.Parent = tile

        tileRefs[idx] = { frame = tile, label = tLabel, value = tValue }
    end

    -- Fallback multi-line label for legacy api.setStats
    local statsFallbackVal = Instance.new("TextLabel")
    statsFallbackVal.Size = UDim2.new(1, 0, 0, 126)
    statsFallbackVal.Position = UDim2.fromOffset(0, 254)
    statsFallbackVal.BackgroundColor3 = COLORS.Card
    statsFallbackVal.Text = ""
    statsFallbackVal.Font = Enum.Font.GothamMedium
    statsFallbackVal.TextSize = 13
    statsFallbackVal.TextColor3 = COLORS.TextPrimary
    statsFallbackVal.TextXAlignment = Enum.TextXAlignment.Left
    statsFallbackVal.TextYAlignment = Enum.TextYAlignment.Top
    statsFallbackVal.TextWrapped = true
    statsFallbackVal.Visible = false
    statsFallbackVal.Parent = content
    addCorner(statsFallbackVal, 10)

    -- Bottom Automation & Web Sync Bar
    local bottomBar = Instance.new("Frame")
    bottomBar.Size = UDim2.new(1, 0, 0, 44)
    bottomBar.Position = UDim2.new(0, 0, 1, -44)
    bottomBar.BackgroundColor3 = COLORS.Inset
    bottomBar.BorderSizePixel = 0
    bottomBar.Parent = content
    addCorner(bottomBar, 10)
    addStroke(bottomBar, COLORS.Border, 1, 0.25)

    local subStatsLbl = Instance.new("TextLabel")
    subStatsLbl.Size = UDim2.new(1, -24, 0, 18)
    subStatsLbl.Position = UDim2.fromOffset(12, 5)
    subStatsLbl.BackgroundTransparency = 1
    subStatsLbl.Text = "Target: Not selected  •  Auto Accept: OFF  •  Auto Ready: ON"
    subStatsLbl.Font = Enum.Font.GothamSemibold
    subStatsLbl.TextSize = 11
    subStatsLbl.TextColor3 = COLORS.TextSecondary
    subStatsLbl.TextXAlignment = Enum.TextXAlignment.Left
    subStatsLbl.TextTruncate = Enum.TextTruncate.AtEnd
    subStatsLbl.Parent = bottomBar

    local footerLbl = Instance.new("TextLabel")
    footerLbl.Size = UDim2.new(1, -24, 0, 14)
    footerLbl.Position = UDim2.fromOffset(12, 24)
    footerLbl.BackgroundTransparency = 1
    footerLbl.Text = "Web Control: Syncing with quantumbloxhub-dashboard.vercel.app"
    footerLbl.Font = Enum.Font.RobotoMono
    footerLbl.TextSize = 10
    footerLbl.TextColor3 = COLORS.TextDim
    footerLbl.TextXAlignment = Enum.TextXAlignment.Left
    footerLbl.TextTruncate = Enum.TextTruncate.AtEnd
    footerLbl.Parent = bottomBar

    -- Sidebar Navigation Switching (changes emphasis / view cleanly)
    local function setNav(id)
        activeNav = id
        for k, entry in pairs(navButtons) do
            local on = (k == id)
            entry.btn.BackgroundColor3 = on and COLORS.CardHover or COLORS.Sidebar
            entry.stroke.Transparency = on and 0.45 or 1
            entry.indicator.Visible = on
            entry.lbl.TextColor3 = on and COLORS.TextPrimary or COLORS.TextMuted
        end
        if id == "home" then
            pageTitle.Text = "Home"
            pageSub.Text = "Session activity, live performance, and map telemetry"
        elseif id == "stats" then
            pageTitle.Text = "Player Statistics"
            pageSub.Text = "Real-time inventory, currencies, and progression for " .. gameName
        else
            pageTitle.Text = "Web Remote Control"
            pageSub.Text = "Live bidirectional sync with quantumbloxhub-dashboard.vercel.app"
        end
    end

    for k, entry in pairs(navButtons) do
        STATE.connect(entry.btn.MouseButton1Click, function()
            setNav(k)
        end)
    end

    -- =========================================================================
    -- 2. TOP-CENTER MINIMIZED PILL + QUICK-PEEK TELEMETRY DROPDOWN
    -- =========================================================================
    local miniContainer = Instance.new("Frame")
    miniContainer.Name = "TopCenterRuntimePill"
    miniContainer.AnchorPoint = Vector2.new(0.5, 0)
    miniContainer.Position = UDim2.new(0.5, 0, 0, 8)
    miniContainer.Size = UDim2.fromOffset(296, 42)
    miniContainer.BackgroundTransparency = 1
    miniContainer.Visible = false
    miniContainer.Parent = screenGui

    local miniPill = Instance.new("TextButton")
    miniPill.Name = "PillBar"
    miniPill.Size = UDim2.fromOffset(296, 42)
    miniPill.Position = UDim2.fromOffset(0, 0)
    miniPill.BackgroundColor3 = COLORS.Bg
    miniPill.BackgroundTransparency = 0.04
    miniPill.BorderSizePixel = 0
    miniPill.Text = ""
    miniPill.AutoButtonColor = false
    miniPill.Parent = miniContainer
    addCorner(miniPill, 14)
    addStroke(miniPill, COLORS.AccentCyan, 1.3, 0.45)

    local miniLogo = buildLogoBadge(miniPill, 26, 7, logoAsset)
    miniLogo.Position = UDim2.fromOffset(10, 8)

    local miniTitle = Instance.new("TextLabel")
    miniTitle.Size = UDim2.fromOffset(136, 16)
    miniTitle.Position = UDim2.fromOffset(44, 6)
    miniTitle.BackgroundTransparency = 1
    miniTitle.Text = "QUANTUMBLOXHUB"
    miniTitle.Font = Enum.Font.GothamBlack
    miniTitle.TextSize = 11
    miniTitle.TextColor3 = COLORS.TextPrimary
    miniTitle.TextXAlignment = Enum.TextXAlignment.Left
    miniTitle.Parent = miniPill

    local miniSub = Instance.new("TextLabel")
    miniSub.Size = UDim2.fromOffset(136, 13)
    miniSub.Position = UDim2.fromOffset(44, 22)
    miniSub.BackgroundTransparency = 1
    miniSub.Text = gameName
    miniSub.Font = Enum.Font.GothamMedium
    miniSub.TextSize = 9
    miniSub.TextColor3 = COLORS.TextMuted
    miniSub.TextXAlignment = Enum.TextXAlignment.Left
    miniSub.TextTruncate = Enum.TextTruncate.AtEnd
    miniSub.Parent = miniPill

    local miniRuntime = Instance.new("TextLabel")
    miniRuntime.Size = UDim2.fromOffset(70, 42)
    miniRuntime.Position = UDim2.new(1, -104, 0, 0)
    miniRuntime.BackgroundTransparency = 1
    miniRuntime.Text = "00:00"
    miniRuntime.Font = Enum.Font.RobotoMono
    miniRuntime.TextSize = 13
    miniRuntime.TextColor3 = COLORS.AccentCyan
    miniRuntime.TextXAlignment = Enum.TextXAlignment.Right
    miniRuntime.Parent = miniPill

    local miniChevron = Instance.new("TextLabel")
    miniChevron.Size = UDim2.fromOffset(26, 42)
    miniChevron.Position = UDim2.new(1, -30, 0, 0)
    miniChevron.BackgroundTransparency = 1
    miniChevron.Text = "▾"
    miniChevron.Font = Enum.Font.GothamBold
    miniChevron.TextSize = 15
    miniChevron.TextColor3 = COLORS.TextMuted
    miniChevron.Parent = miniPill

    -- Expandable Quick-Peek Dropdown below the Top-Center Pill
    local peekCard = Instance.new("Frame")
    peekCard.Name = "QuickPeekCard"
    peekCard.Size = UDim2.fromOffset(296, 146)
    peekCard.Position = UDim2.fromOffset(0, 48)
    peekCard.BackgroundColor3 = COLORS.Bg
    peekCard.BackgroundTransparency = 0.03
    peekCard.BorderSizePixel = 0
    peekCard.Visible = false
    peekCard.Parent = miniContainer
    addCorner(peekCard, 14)
    addStroke(peekCard, COLORS.Border, 1.2, 0.15)

    -- 2 Mini Metric Tiles inside Peek Dropdown (FPS + LATENCY)
    local peekFpsBox = Instance.new("Frame")
    peekFpsBox.Size = UDim2.new(0.5, -15, 0, 56)
    peekFpsBox.Position = UDim2.fromOffset(10, 10)
    peekFpsBox.BackgroundColor3 = COLORS.Card
    peekFpsBox.BorderSizePixel = 0
    peekFpsBox.Parent = peekCard
    addCorner(peekFpsBox, 10)
    addStroke(peekFpsBox, COLORS.Border, 1, 0.3)

    local peekFpsTag = Instance.new("TextLabel")
    peekFpsTag.Size = UDim2.new(1, -16, 0, 14)
    peekFpsTag.Position = UDim2.fromOffset(10, 8)
    peekFpsTag.BackgroundTransparency = 1
    peekFpsTag.Text = "FRAME RATE"
    peekFpsTag.Font = Enum.Font.GothamBold
    peekFpsTag.TextSize = 9
    peekFpsTag.TextColor3 = COLORS.TextDim
    peekFpsTag.TextXAlignment = Enum.TextXAlignment.Left
    peekFpsTag.Parent = peekFpsBox

    local peekFpsVal = Instance.new("TextLabel")
    peekFpsVal.Size = UDim2.new(1, -16, 0, 24)
    peekFpsVal.Position = UDim2.fromOffset(10, 24)
    peekFpsVal.BackgroundTransparency = 1
    peekFpsVal.Text = "60"
    peekFpsVal.Font = Enum.Font.GothamBlack
    peekFpsVal.TextSize = 18
    peekFpsVal.TextColor3 = COLORS.Success
    peekFpsVal.TextXAlignment = Enum.TextXAlignment.Left
    peekFpsVal.Parent = peekFpsBox

    local peekPingBox = Instance.new("Frame")
    peekPingBox.Size = UDim2.new(0.5, -15, 0, 56)
    peekPingBox.Position = UDim2.new(0.5, 5, 0, 10)
    peekPingBox.BackgroundColor3 = COLORS.Card
    peekPingBox.BorderSizePixel = 0
    peekPingBox.Parent = peekCard
    addCorner(peekPingBox, 10)
    addStroke(peekPingBox, COLORS.Border, 1, 0.3)

    local peekPingTag = Instance.new("TextLabel")
    peekPingTag.Size = UDim2.new(1, -16, 0, 14)
    peekPingTag.Position = UDim2.fromOffset(10, 8)
    peekPingTag.BackgroundTransparency = 1
    peekPingTag.Text = "LATENCY"
    peekPingTag.Font = Enum.Font.GothamBold
    peekPingTag.TextSize = 9
    peekPingTag.TextColor3 = COLORS.TextDim
    peekPingTag.TextXAlignment = Enum.TextXAlignment.Left
    peekPingTag.Parent = peekPingBox

    local peekPingVal = Instance.new("TextLabel")
    peekPingVal.Size = UDim2.new(1, -16, 0, 24)
    peekPingVal.Position = UDim2.fromOffset(10, 24)
    peekPingVal.BackgroundTransparency = 1
    peekPingVal.Text = "0ms"
    peekPingVal.Font = Enum.Font.GothamBlack
    peekPingVal.TextSize = 18
    peekPingVal.TextColor3 = COLORS.AccentCyan
    peekPingVal.TextXAlignment = Enum.TextXAlignment.Left
    peekPingVal.Parent = peekPingBox

    -- RUNNING status pill row inside Peek Dropdown
    local peekStatusRow = Instance.new("Frame")
    peekStatusRow.Size = UDim2.new(1, -20, 0, 26)
    peekStatusRow.Position = UDim2.fromOffset(10, 74)
    peekStatusRow.BackgroundColor3 = COLORS.Inset
    peekStatusRow.BorderSizePixel = 0
    peekStatusRow.Parent = peekCard
    addCorner(peekStatusRow, 7)

    local peekBadge = Instance.new("TextLabel")
    peekBadge.Size = UDim2.fromOffset(64, 18)
    peekBadge.Position = UDim2.fromOffset(5, 4)
    peekBadge.BackgroundColor3 = COLORS.SuccessBg
    peekBadge.Text = "RUNNING"
    peekBadge.Font = Enum.Font.GothamBold
    peekBadge.TextSize = 9
    peekBadge.TextColor3 = COLORS.Success
    peekBadge.Parent = peekStatusRow
    addCorner(peekBadge, 5)

    local peekStatusTxt = Instance.new("TextLabel")
    peekStatusTxt.Size = UDim2.new(1, -80, 1, 0)
    peekStatusTxt.Position = UDim2.fromOffset(75, 0)
    peekStatusTxt.BackgroundTransparency = 1
    peekStatusTxt.Text = "Web Control Connected"
    peekStatusTxt.Font = Enum.Font.GothamMedium
    peekStatusTxt.TextSize = 10
    peekStatusTxt.TextColor3 = COLORS.TextSecondary
    peekStatusTxt.TextXAlignment = Enum.TextXAlignment.Left
    peekStatusTxt.TextTruncate = Enum.TextTruncate.AtEnd
    peekStatusTxt.Parent = peekStatusRow

    -- "Back to workspace ↗" restore button
    local restoreBtn = Instance.new("TextButton")
    restoreBtn.Size = UDim2.new(1, -20, 0, 32)
    restoreBtn.Position = UDim2.fromOffset(10, 106)
    restoreBtn.BackgroundColor3 = COLORS.Surface
    restoreBtn.Text = "Back to workspace   ↗"
    restoreBtn.Font = Enum.Font.GothamBold
    restoreBtn.TextSize = 11
    restoreBtn.TextColor3 = COLORS.AccentCyan
    restoreBtn.AutoButtonColor = false
    restoreBtn.Parent = peekCard
    addCorner(restoreBtn, 8)
    addStroke(restoreBtn, COLORS.AccentCyan, 1, 0.55)

    -- =========================================================================
    -- 3. DYNAMIC FULLSCREEN / WINDOWED RESPONSIVE SCALING
    -- =========================================================================
    local function applyResponsiveScale()
        local cam = workspace.CurrentCamera
        if not cam then
            return
        end
        local vp = cam.ViewportSize
        if vp.X <= 0 or vp.Y <= 0 then
            return
        end
        -- Targets ~68% viewport width and ~70% viewport height across Fullscreen & Windowed
        local maxScaleW = (vp.X * 0.74) / BASE_W
        local maxScaleH = (vp.Y * 0.72) / BASE_H
        local targetScale = math.clamp(math.min(maxScaleW, maxScaleH), 0.58, 1.25)
        cardScale.Scale = targetScale
    end

    applyResponsiveScale()
    local camConn = nil
    local function bindCameraViewport()
        if camConn then
            pcall(function() camConn:Disconnect() end)
            camConn = nil
        end
        local cam = workspace.CurrentCamera
        if cam then
            camConn = STATE.connect(cam:GetPropertyChangedSignal("ViewportSize"), applyResponsiveScale)
        end
    end
    bindCameraViewport()
    STATE.connect(workspace:GetPropertyChangedSignal("CurrentCamera"), function()
        bindCameraViewport()
        applyResponsiveScale()
    end)

    -- Smooth Minimize / Expand + Peek Dropdown State
    local minimized = false
    local peekOpen = false
    local savedWidePos = card.Position

    local function setPeekOpen(flag)
        peekOpen = flag == true
        peekCard.Visible = peekOpen
        miniChevron.Text = peekOpen and "▴" or "▾"
        miniContainer.Size = peekOpen and UDim2.fromOffset(296, 198) or UDim2.fromOffset(296, 42)
    end

    local function setMinimized(nextMin)
        minimized = nextMin == true
        if minimized then
            savedWidePos = card.Position
            setPeekOpen(false)
            TweenService:Create(
                card,
                TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                { Size = UDim2.fromOffset(BASE_W, TOPBAR_H), BackgroundTransparency = 0.4 }
            ):Play()
            task.delay(0.16, function()
                if STATE.alive() and minimized then
                    card.Visible = false
                    miniContainer.Position = UDim2.new(0.5, 0, 0, -48)
                    miniContainer.Visible = true
                    TweenService:Create(
                        miniContainer,
                        TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
                        { Position = UDim2.new(0.5, 0, 0, 8) }
                    ):Play()
                end
            end)
        else
            setPeekOpen(false)
            miniContainer.Visible = false
            card.Position = savedWidePos
            card.Size = UDim2.fromOffset(BASE_W, TOPBAR_H)
            card.BackgroundTransparency = 0.25
            card.Visible = true
            applyResponsiveScale()
            TweenService:Create(
                card,
                TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                { Size = UDim2.fromOffset(BASE_W, BASE_H), BackgroundTransparency = 0.03 }
            ):Play()
        end
    end

    STATE.connect(minBtn.MouseButton1Click, function()
        setMinimized(true)
    end)
    STATE.connect(closeBtn.MouseButton1Click, function()
        setMinimized(true)
    end)
    STATE.connect(miniPill.MouseButton1Click, function()
        setPeekOpen(not peekOpen)
    end)
    STATE.connect(restoreBtn.MouseButton1Click, function()
        setMinimized(false)
    end)

    -- Draggable Workspace Topbar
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

    -- Pure-Executor HUD Bridge State (flushed strictly on pure executor RenderStepped)
    local pendingTiles = nil
    local tilesDirty = false
    local pendingSubBar = nil
    local appliedSubBar = nil
    local pendingStatsText = nil
    local appliedStatsText = nil
    local pendingModeLabel = nil
    local appliedModeLabel = nil
    local pendingWebText = nil
    local pendingWebActive = false
    local appliedWebText = nil

    -- Real-time FPS, Ping, Runtime, Player Count & Pure-Executor Flush Loop
    local frames = 0
    local lastPerfCheck = os.clock()
    local lastRuntimeCheck = 0

    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() then
            return
        end
        frames = frames + 1
        local now = os.clock()

        if tilesDirty and type(pendingTiles) == "table" then
            tilesDirty = false
            tileGrid.Visible = true
            statsFallbackVal.Visible = false
            for idx = 1, 6 do
                local t = pendingTiles[idx]
                local ref = tileRefs[idx]
                if t and ref then
                    ref.frame.Visible = true
                    ref.label.Text = string.upper(tostring(t.label or ""))
                    ref.value.Text = tostring(t.value or "—")
                    ref.value.TextColor3 = ACCENT_MAP[tostring(t.accent or "default")] or COLORS.TextPrimary
                elseif ref then
                    ref.frame.Visible = false
                end
            end
        elseif pendingStatsText ~= nil and pendingStatsText ~= appliedStatsText then
            appliedStatsText = pendingStatsText
            tileGrid.Visible = false
            statsFallbackVal.Visible = true
            statsFallbackVal.Text = appliedStatsText
        end

        if pendingSubBar ~= nil and pendingSubBar ~= appliedSubBar then
            appliedSubBar = pendingSubBar
            subStatsLbl.Text = appliedSubBar
        end

        if pendingModeLabel ~= nil and pendingModeLabel ~= appliedModeLabel then
            appliedModeLabel = pendingModeLabel
            modeBadge.Text = appliedModeLabel
            modeBadge.TextColor3 = (appliedModeLabel == "IDLE") and COLORS.TextMuted or COLORS.Success
        end

        if pendingWebText ~= nil and pendingWebText ~= appliedWebText then
            appliedWebText = pendingWebText
            footerLbl.Text = appliedWebText .. "  •  quantumbloxhub-dashboard.vercel.app"
            footerLbl.TextColor3 = pendingWebActive and COLORS.Success or COLORS.TextDim
            webDot.BackgroundColor3 = pendingWebActive and COLORS.Success or COLORS.AccentCyan
            webPillLbl.Text = pendingWebActive and "WEB ACTIVE" or "WEB SYNCED"
            webPillLbl.TextColor3 = pendingWebActive and COLORS.Success or COLORS.AccentCyan
            peekStatusTxt.Text = appliedWebText
        end

        -- Update Runtime & Player Count every 1s
        if now - lastRuntimeCheck >= 1 then
            lastRuntimeCheck = now
            local rt = formatRuntime(now - startClock)
            sessionVal.Text = rt
            miniRuntime.Text = rt
            bannerMeta.Text = string.format(
                "%d / %d players  •  PlaceId %s",
                #Players:GetPlayers(),
                Players.MaxPlayers or 12,
                tostring(game.PlaceId)
            )
        end

        -- Update FPS & Ping every 0.75s
        if now - lastPerfCheck >= 0.75 then
            local liveFps = math.clamp(math.floor(frames / (now - lastPerfCheck) + 0.5), 1, 240)
            frames = 0
            lastPerfCheck = now

            local fpsStr = tostring(liveFps) .. " FPS"
            fpsVal.Text = fpsStr
            topFpsLbl.Text = fpsStr
            peekFpsVal.Text = tostring(liveFps)
            if liveFps >= 45 then
                fpsVal.TextColor3 = COLORS.Success
                peekFpsVal.TextColor3 = COLORS.Success
                fpsSub.Text = "Smooth"
            elseif liveFps >= 25 then
                fpsVal.TextColor3 = COLORS.Warn
                peekFpsVal.TextColor3 = COLORS.Warn
                fpsSub.Text = "Stable"
            else
                fpsVal.TextColor3 = COLORS.Danger
                peekFpsVal.TextColor3 = COLORS.Danger
                fpsSub.Text = "Low"
            end

            local ping = readPingMs(LocalPlayer)
            pingVal.Text = tostring(ping) .. " ms"
            peekPingVal.Text = tostring(ping) .. "ms"
            if ping <= 120 then
                pingVal.TextColor3 = COLORS.AccentCyan
                peekPingVal.TextColor3 = COLORS.AccentCyan
                pingSub.Text = "Optimal"
            elseif ping <= 250 then
                pingVal.TextColor3 = COLORS.Warn
                peekPingVal.TextColor3 = COLORS.Warn
                pingSub.Text = "Moderate"
            else
                pingVal.TextColor3 = COLORS.Danger
                peekPingVal.TextColor3 = COLORS.Danger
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

    function api.setStatTiles(tiles, modeLabel, subBarText)
        if type(tiles) == "table" then
            pendingTiles = tiles
            tilesDirty = true
        end
        if type(modeLabel) == "string" and modeLabel ~= "" then
            pendingModeLabel = string.upper(modeLabel)
        end
        if type(subBarText) == "string" then
            pendingSubBar = subBarText
        end
    end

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
        pendingWebText = tostring(text or "Web Control: Connected")
        pendingWebActive = isActive == true
    end

    function api.setMinimized(flag)
        setMinimized(flag)
    end

    return api
end

return HUD
