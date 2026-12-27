--[[
    QUANTUMBLOXHUB — Clean Workspace HUD & Top-Center Runtime Pill (v4.3.0)
    Modern, clean, responsive Midnight Navy + Sky Cyan overlay using assets/logo.png.

    Features:
      - Unified GothamSSm Typography across all headings, labels, metrics, and stats.
      - Pure Geometric Vector Icons (zero Unicode box/missing-glyph artifacts).
      - Mobile & Multi-Tab Friendly:
          * Auto-starts minimized to compact floating Pill on Touch/narrow/split-screen viewports
          * Compact Pill chip + adaptive UIScale on narrow split screens (0 HUD obstruction)
          * Compact single-column full Dashboard (< 640px) with 0.30 min UIScale & viewport drag-clamp
          * Ghost Mode transparency toggle in Quick-Peek for 6+ multi-tab cloud phones
      - Sidebar: "Dashboard" + optional settings pages (api.addPages) + live Roblox Headshot Avatar card (Desktop).
        Compact layout shows the same pages as a swipeable tab strip.
      - Toast messages (api.toast) for one-shot actions and warnings.
      - Pure-Executor HUD Bridge: stats flushed strictly on executor RenderStepped thread.
      - Full STATE.connect & STATE.onCleanup teardown (0 zombie threads, 0 console errors).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = nil
local TweenService = nil
local UserInputService = nil
local CoreGui = nil
pcall(function() Stats = game:GetService("Stats") end)
pcall(function() TweenService = game:GetService("TweenService") end)
pcall(function() UserInputService = game:GetService("UserInputService") end)
pcall(function() CoreGui = game:GetService("CoreGui") end)

local LOGO_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/assets/logo.png"

local COLORS = {
    Bg = Color3.fromHex("#080D1A"),
    Sidebar = Color3.fromHex("#0A1020"),
    Surface = Color3.fromHex("#0F172A"),
    Card = Color3.fromHex("#0D1528"),
    CardHover = Color3.fromHex("#13203B"),
    Inset = Color3.fromHex("#0B1324"),
    Border = Color3.fromHex("#1E293B"),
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

-- Unified modern typography (GothamSSm family with clean weight hierarchy)
local FONT_FAMILY = "rbxasset://fonts/families/GothamSSm.json"
local FONTS = {
    Bold = Font.new(FONT_FAMILY, Enum.FontWeight.Bold),
    SemiBold = Font.new(FONT_FAMILY, Enum.FontWeight.SemiBold),
    Medium = Font.new(FONT_FAMILY, Enum.FontWeight.Medium),
    Regular = Font.new(FONT_FAMILY, Enum.FontWeight.Regular),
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

local function applyFont(lbl, weightFont, size, color)
    lbl.FontFace = weightFont or FONTS.Medium
    lbl.TextSize = size or 12
    lbl.TextColor3 = color or COLORS.TextPrimary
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
    if type(isfile) == "function" and isfile(filename) and type(readfile) == "function" then
        local okRead, existing = pcall(readfile, filename)
        if not okRead or type(existing) ~= "string" or existing:sub(1, 4) ~= "\137PNG" then
            if type(delfile) == "function" then
                pcall(delfile, filename)
            end
        end
    end
    if type(isfile) == "function" and not isfile(filename) and type(writefile) == "function" then
        local okFetch, data = pcall(function()
            return game:HttpGet(LOGO_URL)
        end)
        if okFetch and type(data) == "string" and #data > 100 and data:sub(1, 4) == "\137PNG" then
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
        applyFont(qb, FONTS.Bold, math.max(10, math.floor(sizePx * 0.42)), COLORS.TextPrimary)
        qb.Parent = holder
    end
    return holder
end

-- ============================================================================
-- Pure Geometric Vector Icons (zero Unicode missing-glyph box artifacts)
-- ============================================================================
local function buildMinimizeIcon(parent, color)
    local bar = Instance.new("Frame")
    bar.AnchorPoint = Vector2.new(0.5, 0.5)
    bar.Position = UDim2.fromScale(0.5, 0.52)
    bar.Size = UDim2.fromOffset(10, 2)
    bar.BackgroundColor3 = color or COLORS.TextSecondary
    bar.BorderSizePixel = 0
    bar.Parent = parent
    addCorner(bar, 1)
    return bar
end

local function buildCloseIcon(parent, color)
    local holder = Instance.new("Frame")
    holder.AnchorPoint = Vector2.new(0.5, 0.5)
    holder.Position = UDim2.fromScale(0.5, 0.5)
    holder.Size = UDim2.fromOffset(12, 12)
    holder.BackgroundTransparency = 1
    holder.Parent = parent

    for _, rot in ipairs({ 45, -45 }) do
        local line = Instance.new("Frame")
        line.AnchorPoint = Vector2.new(0.5, 0.5)
        line.Position = UDim2.fromScale(0.5, 0.5)
        line.Size = UDim2.fromOffset(12, 2)
        line.Rotation = rot
        line.BackgroundColor3 = color or COLORS.TextMuted
        line.BorderSizePixel = 0
        line.Parent = holder
        addCorner(line, 1)
    end
    return holder
end

local function buildChevronIcon(parent, color)
    local holder = Instance.new("Frame")
    holder.AnchorPoint = Vector2.new(0.5, 0.5)
    holder.Position = UDim2.fromScale(0.5, 0.5)
    holder.Size = UDim2.fromOffset(12, 12)
    holder.BackgroundTransparency = 1
    holder.Parent = parent

    local left = Instance.new("Frame")
    left.AnchorPoint = Vector2.new(0.5, 0.5)
    left.Position = UDim2.new(0.5, -2, 0.5, 0)
    left.Size = UDim2.fromOffset(7, 2)
    left.Rotation = 45
    left.BackgroundColor3 = color or COLORS.TextMuted
    left.BorderSizePixel = 0
    left.Parent = holder
    addCorner(left, 1)

    local right = Instance.new("Frame")
    right.AnchorPoint = Vector2.new(0.5, 0.5)
    right.Position = UDim2.new(0.5, 2, 0.5, 0)
    right.Size = UDim2.fromOffset(7, 2)
    right.Rotation = -45
    right.BackgroundColor3 = color or COLORS.TextMuted
    right.BorderSizePixel = 0
    right.Parent = holder
    addCorner(right, 1)

    return holder
end

local function buildDashboardGridIcon(parent, color)
    local holder = Instance.new("Frame")
    holder.Size = UDim2.fromOffset(14, 14)
    holder.BackgroundTransparency = 1
    holder.Parent = parent

    local coords = {
        { 0, 0 },
        { 8, 0 },
        { 0, 8 },
        { 8, 8 },
    }
    for _, c in ipairs(coords) do
        local sq = Instance.new("Frame")
        sq.Size = UDim2.fromOffset(6, 6)
        sq.Position = UDim2.fromOffset(c[1], c[2])
        sq.BackgroundColor3 = color or COLORS.AccentCyan
        sq.BorderSizePixel = 0
        sq.Parent = holder
        addCorner(sq, 2)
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

local function createHeadlessHudStub()
    local noop = function() end
    return {
        setStatTiles = noop,
        setStats = noop,
        setWebStatus = noop,
        setVersion = noop,
        setMinimized = noop,
        isMinimized = function() return true end,
        isExpanded = function() return false end,
        onExpand = noop,
        toast = noop,
    }
end

-- Settings pages: adds nav items below "Dashboard" (wide) or a tab strip (compact) and one
-- scrolling page area. `render(view, pageId)` fills view.frame; it runs again on layout change.
local function attachPages(d, pageList, render)
    local STATE, card, sidebar, content = d.STATE, d.card, d.sidebar, d.content
    local SCROLLBAR = 6
    local current = "dashboard"
    local renderedFor = nil
    local items = {}

    local navScroll = Instance.new("ScrollingFrame")
    navScroll.Name = "SettingsNav"
    navScroll.Size = UDim2.new(1, -18, 1, -(88 + 74))
    navScroll.Position = UDim2.fromOffset(12, 88)
    navScroll.BackgroundTransparency = 1
    navScroll.BorderSizePixel = 0
    navScroll.ScrollBarThickness = 2
    navScroll.ScrollBarImageColor3 = COLORS.Border
    navScroll.ScrollingDirection = Enum.ScrollingDirection.Y
    navScroll.CanvasSize = UDim2.fromOffset(0, #pageList * 33)
    navScroll.Parent = sidebar

    local strip = Instance.new("ScrollingFrame")
    strip.Name = "SettingsTabs"
    strip.Size = UDim2.new(1, -28, 0, 32)
    strip.Position = UDim2.fromOffset(14, d.TOPBAR_H + 6)
    strip.BackgroundTransparency = 1
    strip.BorderSizePixel = 0
    strip.ScrollBarThickness = 0
    strip.ScrollingDirection = Enum.ScrollingDirection.X
    strip.Visible = false
    strip.Parent = card

    local page = Instance.new("Frame")
    page.Name = "SettingsPage"
    page.BackgroundTransparency = 1
    page.Visible = false
    page.Parent = card

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, 0, 0, 24)
    title.BackgroundTransparency = 1
    applyFont(title, FONTS.Bold, 20, COLORS.TextPrimary)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Parent = page

    local sub = Instance.new("TextLabel")
    sub.Size = UDim2.new(1, 0, 0, 16)
    sub.Position = UDim2.fromOffset(0, 26)
    sub.BackgroundTransparency = 1
    applyFont(sub, FONTS.Medium, 11, COLORS.TextMuted)
    sub.TextXAlignment = Enum.TextXAlignment.Left
    sub.TextTruncate = Enum.TextTruncate.AtEnd
    sub.Parent = page

    local scroll = Instance.new("ScrollingFrame")
    scroll.Name = "SettingsScroll"
    scroll.BackgroundTransparency = 1
    scroll.BorderSizePixel = 0
    scroll.ScrollBarThickness = SCROLLBAR
    scroll.ScrollBarImageColor3 = COLORS.AccentCyan
    scroll.ScrollingDirection = Enum.ScrollingDirection.Y
    scroll.Parent = page

    local function paintNav()
        local compact = d.isCompact()
        for id, it in pairs(items) do
            local on = id == current
            for _, b in ipairs({ it.nav, it.tab }) do
                b.button.BackgroundTransparency = on and 0 or 1
                b.button.TextColor3 = on and COLORS.TextPrimary or COLORS.TextMuted
                b.stroke.Transparency = on and 0.45 or 1
            end
        end
        d.dashNavBtn.BackgroundTransparency = current == "dashboard" and 0 or 1
        d.dashStroke.Transparency = current == "dashboard" and 0.45 or 1
        d.navAccent.Visible = current == "dashboard"
        strip.Visible = compact
        d.pageTitle.Visible = not compact
    end

    local function show(id)
        current = id
        local isDash = id == "dashboard"
        content.Visible = isDash
        page.Visible = not isDash
        paintNav()
        if isDash then
            return
        end
        local compact = d.isCompact()
        local width
        if compact then
            width = d.COMPACT_W - 28
            page.Size = UDim2.new(1, -28, 1, -(d.TOPBAR_H + 54))
            page.Position = UDim2.fromOffset(14, d.TOPBAR_H + 44)
            scroll.Size = UDim2.fromScale(1, 1)
            scroll.Position = UDim2.fromOffset(0, 0)
        else
            width = d.WIDE_W - (d.SIDEBAR_W + 36)
            page.Size = UDim2.new(1, -(d.SIDEBAR_W + 36), 1, -(d.TOPBAR_H + 26))
            page.Position = UDim2.fromOffset(d.SIDEBAR_W + 18, d.TOPBAR_H + 16)
            scroll.Size = UDim2.new(1, 0, 1, -52)
            scroll.Position = UDim2.fromOffset(0, 52)
        end
        title.Visible = not compact
        sub.Visible = not compact
        for _, p in ipairs(pageList) do
            if p.id == id then
                title.Text = p.title
                sub.Text = p.sub or ""
            end
        end
        local key = id .. (compact and ":c" or ":w")
        if renderedFor ~= key then
            renderedFor = key
            render({ frame = scroll, width = width - SCROLLBAR - 6, compact = compact }, id)
        end
    end

    local function navButton(parent, text, x, y, w, h, align)
        local b = Instance.new("TextButton")
        b.Size = UDim2.fromOffset(w, h)
        b.Position = UDim2.fromOffset(x, y)
        b.BackgroundColor3 = COLORS.CardHover
        b.BackgroundTransparency = 1
        b.BorderSizePixel = 0
        b.AutoButtonColor = false
        b.Text = text
        applyFont(b, FONTS.SemiBold, 12, COLORS.TextMuted)
        b.TextXAlignment = align
        b.Parent = parent
        addCorner(b, 8)
        return { button = b, stroke = addStroke(b, COLORS.AccentCyan, 1, 1) }
    end

    local tabX = 0
    local function addItem(id, text, index)
        local it = {}
        if index then
            it.nav = navButton(navScroll, "    " .. text, 1, (index - 1) * 33 + 1, d.SIDEBAR_W - 28, 30, Enum.TextXAlignment.Left)
            it.badge = Instance.new("TextLabel")
            it.badge.Size = UDim2.fromOffset(34, 30)
            it.badge.Position = UDim2.new(1, -42, 0, 0)
            it.badge.BackgroundTransparency = 1
            it.badge.Text = ""
            applyFont(it.badge, FONTS.Bold, 11, COLORS.Success)
            it.badge.TextXAlignment = Enum.TextXAlignment.Right
            it.badge.Parent = it.nav.button
        end
        local w = #text * 8 + 26
        it.tab = navButton(strip, text, tabX + 1, 1, w, 30, Enum.TextXAlignment.Center)
        it.nav = it.nav or it.tab
        tabX = tabX + w + 5
        items[id] = it
        STATE.connect(it.tab.button.MouseButton1Click, function() show(id) end)
        if index then
            STATE.connect(it.nav.button.MouseButton1Click, function() show(id) end)
        end
    end
    addItem("dashboard", "Dashboard", nil)
    for i, p in ipairs(pageList) do
        addItem(p.id, p.title, i)
    end
    strip.CanvasSize = UDim2.fromOffset(tabX, 0)

    local dashHit = Instance.new("TextButton")
    dashHit.Size = UDim2.fromScale(1, 1)
    dashHit.BackgroundTransparency = 1
    dashHit.Text = ""
    dashHit.Parent = d.dashNavBtn
    STATE.connect(dashHit.MouseButton1Click, function() show("dashboard") end)

    d.restoreBtn.Text = "Open Dashboard & Settings"
    d.setLayoutListener(function() show(current) end)
    show("dashboard")

    return {
        show = show,
        setBadge = function(id, count)
            local it = items[id]
            if it and it.badge then
                it.badge.Text = count > 0 and tostring(count) .. " on" or ""
            end
        end,
    }
end

-- Small message at the bottom of the screen. push() only queues, so it is safe from any thread;
-- flush() runs on the executor RenderStepped loop.
local function createToast(screenGui, getViewportSize)
    local queue, hideAt = {}, 0
    local box, titleLbl, bodyLbl

    local function build()
        box = Instance.new("Frame")
        box.Name = "Toast"
        box.AnchorPoint = Vector2.new(0.5, 1)
        box.Position = UDim2.new(0.5, 0, 1, -18)
        box.BackgroundColor3 = COLORS.Surface
        box.BorderSizePixel = 0
        box.ZIndex = 20
        box.Parent = screenGui
        addCorner(box, 10)
        addStroke(box, COLORS.AccentCyan, 1.2, 0.4)
        titleLbl = Instance.new("TextLabel")
        titleLbl.Size = UDim2.new(1, -24, 0, 16)
        titleLbl.Position = UDim2.fromOffset(12, 7)
        bodyLbl = Instance.new("TextLabel")
        bodyLbl.Size = UDim2.new(1, -24, 1, -28)
        bodyLbl.Position = UDim2.fromOffset(12, 23)
        applyFont(titleLbl, FONTS.Bold, 12, COLORS.AccentCyan)
        applyFont(bodyLbl, FONTS.Medium, 11, COLORS.TextSecondary)
        for _, l in ipairs({ titleLbl, bodyLbl }) do
            l.BackgroundTransparency = 1
            l.TextWrapped = true
            l.ZIndex = 21
            l.TextXAlignment = Enum.TextXAlignment.Left
            l.TextYAlignment = Enum.TextYAlignment.Top
            l.Parent = box
        end
    end

    return {
        push = function(titleText, bodyText, seconds)
            if #queue < 5 then
                table.insert(queue, {
                    title = tostring(titleText or ""),
                    body = tostring(bodyText or ""),
                    time = math.clamp(tonumber(seconds) or 3, 2, 8),
                })
            end
        end,
        flush = function(now)
            if now < hideAt then
                return
            end
            local item = table.remove(queue, 1)
            if not item then
                if box and box.Visible then
                    box.Visible = false
                end
                return
            end
            if not box then
                build()
            end
            local vp = getViewportSize()
            local w = math.clamp(vp.X - 20, 160, 340)
            local lines = math.clamp(math.ceil(#item.body * 6.4 / (w - 24)), 1, 4)
            box.Size = UDim2.fromOffset(w, 32 + lines * 14)
            titleLbl.Text = item.title
            bodyLbl.Text = item.body
            box.Visible = true
            hideAt = now + item.time
        end,
    }
end

local function isHeadlessEnvironment(opts)
    if opts and opts.headless == true then
        return true
    end
    local g = type(getgenv) == "function" and getgenv() or _G
    if g.QBH_HEADLESS == true or _G.QBH_HEADLESS == true then
        return true
    end
    if type(g.QBH_CONFIG) == "table" and g.QBH_CONFIG.Headless == true then
        return true
    end
    local hasGui = (type(gethui) == "function" and pcall(gethui))
        or pcall(function() return CoreGui and CoreGui.Name end)
    if not hasGui or not TweenService then
        return true
    end
    local cam = workspace.CurrentCamera
    local smallVp = (not cam) or (cam.ViewportSize.X <= 1 and cam.ViewportSize.Y <= 1)
    if smallVp and (not UserInputService or (not UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled and not UserInputService.MouseEnabled)) then
        return true
    end
    return false
end

function HUD.create(STATE, UI, opts)
    opts = opts or {}
    if isHeadlessEnvironment(opts) then
        return createHeadlessHudStub()
    end
    local LocalPlayer = Players.LocalPlayer
    local parent = getGuiParent()
    if not parent then
        return createHeadlessHudStub()
    end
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
    local okAttach = pcall(function()
        screenGui.Parent = parent
    end)
    if not okAttach or not screenGui.Parent then
        pcall(function() screenGui:Destroy() end)
        return createHeadlessHudStub()
    end

    -- =========================================================================
    -- 1. RESPONSIVE WORKSPACE WINDOW (Wide 860x476 Desktop / Compact 540x404 Split)
    -- =========================================================================
    local WIDE_W, WIDE_H = 860, 476
    local COMPACT_W, COMPACT_H = 540, 404
    local SIDEBAR_W = 200
    local TOPBAR_H = 48
    local activeCardW, activeCardH = WIDE_W, WIDE_H

    local card = Instance.new("Frame")
    card.Name = "HudCard"
    card.AnchorPoint = Vector2.new(0.5, 0.5)
    card.Size = UDim2.fromOffset(WIDE_W, WIDE_H)
    card.Position = UDim2.new(0.5, 0, 0.5, 0)
    card.BackgroundColor3 = COLORS.Bg
    card.BackgroundTransparency = 0.03
    card.BorderSizePixel = 0
    card.ClipsDescendants = true
    card.Visible = false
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
    -- TOPBAR (Draggable, Brand, Game Pill, Live FPS, Clean Vector Window Buttons)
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
    applyFont(topBrand, FONTS.Bold, 13, COLORS.TextPrimary)
    topBrand.TextXAlignment = Enum.TextXAlignment.Left
    topBrand.Parent = header

    -- Game Name pill in Topbar
    local topGamePill = Instance.new("Frame")
    topGamePill.Size = UDim2.fromOffset(168, 26)
    topGamePill.Position = UDim2.fromOffset(SIDEBAR_W + 18, 11)
    topGamePill.BackgroundColor3 = COLORS.Inset
    topGamePill.BorderSizePixel = 0
    topGamePill.Parent = header
    addCorner(topGamePill, 8)
    addStroke(topGamePill, COLORS.Border, 1, 0.25)

    local topGameLbl = Instance.new("TextLabel")
    topGameLbl.Size = UDim2.new(1, -18, 1, 0)
    topGameLbl.Position = UDim2.fromOffset(9, 0)
    topGameLbl.BackgroundTransparency = 1
    topGameLbl.Text = gameName .. "  |  " .. versionStr
    applyFont(topGameLbl, FONTS.SemiBold, 11, COLORS.TextSecondary)
    topGameLbl.TextXAlignment = Enum.TextXAlignment.Left
    topGameLbl.TextTruncate = Enum.TextTruncate.AtEnd
    topGameLbl.Parent = topGamePill

    -- Live Topbar FPS readout
    local topFpsLbl = Instance.new("TextLabel")
    topFpsLbl.Size = UDim2.fromOffset(72, 26)
    topFpsLbl.Position = UDim2.new(1, -162, 0, 11)
    topFpsLbl.BackgroundTransparency = 1
    topFpsLbl.Text = "60 FPS"
    applyFont(topFpsLbl, FONTS.SemiBold, 11, COLORS.TextMuted)
    topFpsLbl.TextXAlignment = Enum.TextXAlignment.Right
    topFpsLbl.Parent = header

    -- Minimize Button (Pure geometric minus bar)
    local minBtn = Instance.new("TextButton")
    minBtn.Size = UDim2.fromOffset(30, 28)
    minBtn.Position = UDim2.new(1, -78, 0, 10)
    minBtn.BackgroundColor3 = COLORS.Inset
    minBtn.Text = ""
    minBtn.AutoButtonColor = false
    minBtn.Parent = header
    addCorner(minBtn, 7)
    addStroke(minBtn, COLORS.Border, 1, 0.2)
    buildMinimizeIcon(minBtn, COLORS.TextSecondary)

    -- Close-to-Pill Button (Pure geometric X)
    local closeBtn = Instance.new("TextButton")
    closeBtn.Size = UDim2.fromOffset(30, 28)
    closeBtn.Position = UDim2.new(1, -42, 0, 10)
    closeBtn.BackgroundColor3 = COLORS.Inset
    closeBtn.Text = ""
    closeBtn.AutoButtonColor = false
    closeBtn.Parent = header
    addCorner(closeBtn, 7)
    addStroke(closeBtn, COLORS.Border, 1, 0.2)
    buildCloseIcon(closeBtn, COLORS.TextMuted)

    -- =========================================================================
    -- LEFT SIDEBAR (Single "Dashboard" Menu Item + Roblox Avatar Profile Card)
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
    navHeading.Text = "NAVIGATION"
    applyFont(navHeading, FONTS.Bold, 10, COLORS.TextDim)
    navHeading.TextXAlignment = Enum.TextXAlignment.Left
    navHeading.Parent = sidebar

    -- Menu Item: Dashboard (settings pages are added below it by attachPages)
    local dashNavBtn = Instance.new("Frame")
    dashNavBtn.Name = "DashboardNavItem"
    dashNavBtn.Size = UDim2.new(1, -24, 0, 44)
    dashNavBtn.Position = UDim2.fromOffset(12, 38)
    dashNavBtn.BackgroundColor3 = COLORS.CardHover
    dashNavBtn.BorderSizePixel = 0
    dashNavBtn.Parent = sidebar
    addCorner(dashNavBtn, 10)
    local dashStroke = addStroke(dashNavBtn, COLORS.AccentCyan, 1, 0.45)

    local navAccent = Instance.new("Frame")
    navAccent.Size = UDim2.new(0, 3, 0, 22)
    navAccent.Position = UDim2.fromOffset(0, 11)
    navAccent.BackgroundColor3 = COLORS.AccentCyan
    navAccent.BorderSizePixel = 0
    navAccent.Parent = dashNavBtn
    addCorner(navAccent, 2)

    local dashIcon = buildDashboardGridIcon(dashNavBtn, COLORS.AccentCyan)
    dashIcon.Position = UDim2.fromOffset(14, 15)

    local dashLbl = Instance.new("TextLabel")
    dashLbl.Size = UDim2.new(1, -44, 0, 18)
    dashLbl.Position = UDim2.fromOffset(36, 7)
    dashLbl.BackgroundTransparency = 1
    dashLbl.Text = "Dashboard"
    applyFont(dashLbl, FONTS.Bold, 13, COLORS.TextPrimary)
    dashLbl.TextXAlignment = Enum.TextXAlignment.Left
    dashLbl.Parent = dashNavBtn

    local dashSub = Instance.new("TextLabel")
    dashSub.Size = UDim2.new(1, -44, 0, 13)
    dashSub.Position = UDim2.fromOffset(36, 25)
    dashSub.BackgroundTransparency = 1
    dashSub.Text = "Live Overview"
    applyFont(dashSub, FONTS.Medium, 10, COLORS.TextMuted)
    dashSub.TextXAlignment = Enum.TextXAlignment.Left
    dashSub.Parent = dashNavBtn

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
    applyFont(profDisp, FONTS.Bold, 12, COLORS.TextPrimary)
    profDisp.TextXAlignment = Enum.TextXAlignment.Left
    profDisp.TextTruncate = Enum.TextTruncate.AtEnd
    profDisp.Parent = profileCard

    local profUser = Instance.new("TextLabel")
    profUser.Size = UDim2.new(1, -62, 0, 14)
    profUser.Position = UDim2.fromOffset(56, 30)
    profUser.BackgroundTransparency = 1
    profUser.Text = LocalPlayer and ("@" .. LocalPlayer.Name) or "@Player"
    applyFont(profUser, FONTS.Medium, 10, COLORS.AccentCyan)
    profUser.TextXAlignment = Enum.TextXAlignment.Left
    profUser.TextTruncate = Enum.TextTruncate.AtEnd
    profUser.Parent = profileCard

    -- =========================================================================
    -- MAIN CONTENT WORKSPACE (Clean, Focused, Zero Trade Clutter)
    -- =========================================================================
    local content = Instance.new("Frame")
    content.Name = "MainContent"
    content.Size = UDim2.new(1, -(SIDEBAR_W + 36), 1, -(TOPBAR_H + 34))
    content.Position = UDim2.fromOffset(SIDEBAR_W + 18, TOPBAR_H + 16)
    content.BackgroundTransparency = 1
    content.Parent = card

    local pageTitle = Instance.new("TextLabel")
    pageTitle.Size = UDim2.new(1, 0, 0, 24)
    pageTitle.Position = UDim2.fromOffset(0, 0)
    pageTitle.BackgroundTransparency = 1
    pageTitle.Text = "Dashboard"
    applyFont(pageTitle, FONTS.Bold, 20, COLORS.TextPrimary)
    pageTitle.TextXAlignment = Enum.TextXAlignment.Left
    pageTitle.Parent = content

    local pageSub = Instance.new("TextLabel")
    pageSub.Size = UDim2.new(1, 0, 0, 16)
    pageSub.Position = UDim2.fromOffset(0, 26)
    pageSub.BackgroundTransparency = 1
    pageSub.Text = "Live session metrics and player statistics"
    applyFont(pageSub, FONTS.Medium, 11, COLORS.TextMuted)
    pageSub.TextXAlignment = Enum.TextXAlignment.Left
    pageSub.Parent = content

    -- GAME HERO BANNER CARD (Official Game Icon + Game Name + Clean CONNECTED Badge)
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
    addStroke(gameIconImg, COLORS.AccentCyan, 1, 0.5)

    local bannerTitle = Instance.new("TextLabel")
    bannerTitle.Size = UDim2.new(1, -210, 0, 22)
    bannerTitle.Position = UDim2.fromOffset(74, 15)
    bannerTitle.BackgroundTransparency = 1
    bannerTitle.Text = gameName
    applyFont(bannerTitle, FONTS.Bold, 16, COLORS.TextPrimary)
    bannerTitle.TextXAlignment = Enum.TextXAlignment.Left
    bannerTitle.TextTruncate = Enum.TextTruncate.AtEnd
    bannerTitle.Parent = gameBanner

    local bannerMeta = Instance.new("TextLabel")
    bannerMeta.Size = UDim2.new(1, -210, 0, 16)
    bannerMeta.Position = UDim2.fromOffset(74, 39)
    bannerMeta.BackgroundTransparency = 1
    bannerMeta.Text = string.format("%d / %d players  |  PlaceId %s", #Players:GetPlayers(), Players.MaxPlayers or 12, tostring(game.PlaceId))
    applyFont(bannerMeta, FONTS.Medium, 11, COLORS.TextMuted)
    bannerMeta.TextXAlignment = Enum.TextXAlignment.Left
    bannerMeta.TextTruncate = Enum.TextTruncate.AtEnd
    bannerMeta.Parent = gameBanner

    -- Clean CONNECTED Badge (replaces WEB SYNCING)
    local connectedPill = Instance.new("Frame")
    connectedPill.Name = "ConnectedBadge"
    connectedPill.Size = UDim2.fromOffset(114, 28)
    connectedPill.Position = UDim2.new(1, -128, 0, 23)
    connectedPill.BackgroundColor3 = COLORS.SuccessBg
    connectedPill.BackgroundTransparency = 0.25
    connectedPill.BorderSizePixel = 0
    connectedPill.Parent = gameBanner
    addCorner(connectedPill, 14)
    addStroke(connectedPill, COLORS.Success, 1, 0.45)

    local connectedDot = Instance.new("Frame")
    connectedDot.Size = UDim2.fromOffset(7, 7)
    connectedDot.Position = UDim2.fromOffset(12, 10)
    connectedDot.BackgroundColor3 = COLORS.Success
    connectedDot.BorderSizePixel = 0
    connectedDot.Parent = connectedPill
    addCorner(connectedDot, 99)

    local connectedLbl = Instance.new("TextLabel")
    connectedLbl.Size = UDim2.new(1, -26, 1, 0)
    connectedLbl.Position = UDim2.fromOffset(24, 0)
    connectedLbl.BackgroundTransparency = 1
    connectedLbl.Text = "CONNECTED"
    applyFont(connectedLbl, FONTS.Bold, 10, COLORS.Success)
    connectedLbl.TextXAlignment = Enum.TextXAlignment.Left
    connectedLbl.Parent = connectedPill

    -- 3-COLUMN HERO METRIC CARDS (FRAME RATE | LATENCY | SESSION)
    local metricsRow = Instance.new("Frame")
    metricsRow.Size = UDim2.new(1, 0, 0, 86)
    metricsRow.Position = UDim2.fromOffset(0, 138)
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
        tag.Position = UDim2.fromOffset(14, 12)
        tag.BackgroundTransparency = 1
        tag.Text = labelText
        applyFont(tag, FONTS.Bold, 10, COLORS.TextDim)
        tag.TextXAlignment = Enum.TextXAlignment.Left
        tag.Parent = c

        local val = Instance.new("TextLabel")
        val.Size = UDim2.new(1, -24, 0, 28)
        val.Position = UDim2.fromOffset(14, 29)
        val.BackgroundTransparency = 1
        val.Text = initialValue
        applyFont(val, FONTS.Bold, 22, accentColor)
        val.TextXAlignment = Enum.TextXAlignment.Left
        val.Parent = c

        local sub = Instance.new("TextLabel")
        sub.Size = UDim2.new(1, -24, 0, 14)
        sub.Position = UDim2.fromOffset(14, 60)
        sub.BackgroundTransparency = 1
        sub.Text = initialSub
        applyFont(sub, FONTS.Medium, 10, COLORS.TextMuted)
        sub.TextXAlignment = Enum.TextXAlignment.Left
        sub.Parent = c

        return val, sub
    end

    local fpsVal, fpsSub = createMetricCard(0, "FRAME RATE", "60 FPS", "Smooth", COLORS.Success)
    local pingVal, pingSub = createMetricCard(1, "LATENCY", "0 ms", "Optimal", COLORS.AccentCyan)
    local sessionVal, _ = createMetricCard(2, "SESSION", "00:00", "Active Runtime", COLORS.TextPrimary)

    -- PLAYER STATISTICS 3x2 GRID PANEL (Spacious, Zero Trade/Target Clutter)
    local statsHeading = Instance.new("TextLabel")
    statsHeading.Size = UDim2.new(1, 0, 0, 18)
    statsHeading.Position = UDim2.fromOffset(0, 238)
    statsHeading.BackgroundTransparency = 1
    statsHeading.Text = "Player Statistics"
    applyFont(statsHeading, FONTS.Bold, 13, COLORS.TextPrimary)
    statsHeading.TextXAlignment = Enum.TextXAlignment.Left
    statsHeading.Parent = content

    local tileGrid = Instance.new("Frame")
    tileGrid.Size = UDim2.new(1, 0, 0, 138)
    tileGrid.Position = UDim2.fromOffset(0, 264)
    tileGrid.BackgroundTransparency = 1
    tileGrid.Parent = content

    local tileRefs = {}
    for idx = 1, 6 do
        local row = math.floor((idx - 1) / 3)
        local col = (idx - 1) % 3
        local tile = Instance.new("Frame")
        tile.Size = UDim2.new(1 / 3, -7, 0, 64)
        tile.Position = UDim2.new(col / 3, col == 0 and 0 or (col == 1 and 3 or 7), 0, row * 72)
        tile.BackgroundColor3 = COLORS.Card
        tile.BorderSizePixel = 0
        tile.Parent = tileGrid
        addCorner(tile, 10)
        addStroke(tile, COLORS.Border, 1, 0.25)

        local tLabel = Instance.new("TextLabel")
        tLabel.Size = UDim2.new(1, -24, 0, 14)
        tLabel.Position = UDim2.fromOffset(12, 10)
        tLabel.BackgroundTransparency = 1
        tLabel.Text = "STATISTIC " .. tostring(idx)
        applyFont(tLabel, FONTS.Bold, 9, COLORS.TextDim)
        tLabel.TextXAlignment = Enum.TextXAlignment.Left
        tLabel.TextTruncate = Enum.TextTruncate.AtEnd
        tLabel.Parent = tile

        local tValue = Instance.new("TextLabel")
        tValue.Size = UDim2.new(1, -24, 0, 26)
        tValue.Position = UDim2.fromOffset(12, 28)
        tValue.BackgroundTransparency = 1
        tValue.Text = "—"
        applyFont(tValue, FONTS.Bold, 16, COLORS.TextPrimary)
        tValue.TextXAlignment = Enum.TextXAlignment.Left
        tValue.TextTruncate = Enum.TextTruncate.AtEnd
        tValue.Parent = tile

        tileRefs[idx] = { frame = tile, label = tLabel, value = tValue }
    end

    -- Fallback multi-line label for legacy api.setStats
    local statsFallbackVal = Instance.new("TextLabel")
    statsFallbackVal.Size = UDim2.new(1, 0, 0, 138)
    statsFallbackVal.Position = UDim2.fromOffset(0, 264)
    statsFallbackVal.BackgroundColor3 = COLORS.Card
    statsFallbackVal.Text = ""
    applyFont(statsFallbackVal, FONTS.Medium, 13, COLORS.TextPrimary)
    statsFallbackVal.TextXAlignment = Enum.TextXAlignment.Left
    statsFallbackVal.TextYAlignment = Enum.TextYAlignment.Top
    statsFallbackVal.TextWrapped = true
    statsFallbackVal.Visible = false
    statsFallbackVal.Parent = content
    addCorner(statsFallbackVal, 10)

    -- =========================================================================
    -- 2. TOP-CENTER MINIMIZED PILL + QUICK-PEEK TELEMETRY DROPDOWN
    -- =========================================================================
    local PILL_WIDE_W, PILL_WIDE_H = 296, 42
    local PILL_COMPACT_W, PILL_COMPACT_H = 198, 34
    local PEEK_W, PEEK_H = 284, 178
    local activePillW, activePillH = PILL_WIDE_W, PILL_WIDE_H

    local miniContainer = Instance.new("Frame")
    miniContainer.Name = "TopCenterRuntimePill"
    miniContainer.AnchorPoint = Vector2.new(0.5, 0)
    miniContainer.Position = UDim2.new(0.5, 0, 0, 8)
    miniContainer.Size = UDim2.fromOffset(PILL_WIDE_W, PILL_WIDE_H)
    miniContainer.BackgroundTransparency = 1
    miniContainer.Visible = false
    miniContainer.Parent = screenGui

    local miniScale = Instance.new("UIScale")
    miniScale.Scale = 1
    miniScale.Parent = miniContainer

    local miniPill = Instance.new("TextButton")
    miniPill.Name = "PillBar"
    miniPill.AnchorPoint = Vector2.new(0.5, 0)
    miniPill.Size = UDim2.fromOffset(PILL_WIDE_W, PILL_WIDE_H)
    miniPill.Position = UDim2.new(0.5, 0, 0, 0)
    miniPill.BackgroundColor3 = COLORS.Bg
    miniPill.BackgroundTransparency = 0.04
    miniPill.BorderSizePixel = 0
    miniPill.Text = ""
    miniPill.AutoButtonColor = false
    miniPill.Parent = miniContainer
    addCorner(miniPill, 14)
    local miniPillStroke = addStroke(miniPill, COLORS.AccentCyan, 1.3, 0.45)

    local miniLogo = buildLogoBadge(miniPill, 26, 7, logoAsset)
    miniLogo.Position = UDim2.fromOffset(10, 8)

    local miniTitle = Instance.new("TextLabel")
    miniTitle.Size = UDim2.fromOffset(136, 16)
    miniTitle.Position = UDim2.fromOffset(44, 6)
    miniTitle.BackgroundTransparency = 1
    miniTitle.Text = "QUANTUMBLOXHUB"
    applyFont(miniTitle, FONTS.Bold, 11, COLORS.TextPrimary)
    miniTitle.TextXAlignment = Enum.TextXAlignment.Left
    miniTitle.Parent = miniPill

    local miniSub = Instance.new("TextLabel")
    miniSub.Size = UDim2.fromOffset(136, 13)
    miniSub.Position = UDim2.fromOffset(44, 23)
    miniSub.BackgroundTransparency = 1
    miniSub.Text = gameName
    applyFont(miniSub, FONTS.Medium, 9, COLORS.TextMuted)
    miniSub.TextXAlignment = Enum.TextXAlignment.Left
    miniSub.TextTruncate = Enum.TextTruncate.AtEnd
    miniSub.Parent = miniPill

    local miniRuntime = Instance.new("TextLabel")
    miniRuntime.Size = UDim2.fromOffset(68, 42)
    miniRuntime.Position = UDim2.new(1, -102, 0, 0)
    miniRuntime.BackgroundTransparency = 1
    miniRuntime.Text = "00:00"
    applyFont(miniRuntime, FONTS.Bold, 12, COLORS.AccentCyan)
    miniRuntime.TextXAlignment = Enum.TextXAlignment.Right
    miniRuntime.Parent = miniPill

    local miniChevronSlot = Instance.new("Frame")
    miniChevronSlot.Size = UDim2.fromOffset(26, 42)
    miniChevronSlot.Position = UDim2.new(1, -30, 0, 0)
    miniChevronSlot.BackgroundTransparency = 1
    miniChevronSlot.Parent = miniPill
    local miniChevron = buildChevronIcon(miniChevronSlot, COLORS.TextMuted)

    -- Expandable Quick-Peek Dropdown below the Top-Center Pill
    local peekCard = Instance.new("Frame")
    peekCard.Name = "QuickPeekCard"
    peekCard.AnchorPoint = Vector2.new(0.5, 0)
    peekCard.Size = UDim2.fromOffset(PEEK_W, PEEK_H)
    peekCard.Position = UDim2.new(0.5, 0, 0, PILL_WIDE_H + 6)
    peekCard.BackgroundColor3 = COLORS.Bg
    peekCard.BackgroundTransparency = 0.03
    peekCard.BorderSizePixel = 0
    peekCard.Visible = false
    peekCard.Parent = miniContainer
    addCorner(peekCard, 14)
    addStroke(peekCard, COLORS.Border, 1.2, 0.15)

    -- 2 Mini Metric Tiles inside Peek Dropdown (FPS + LATENCY)
    local peekFpsBox = Instance.new("Frame")
    peekFpsBox.Size = UDim2.new(0.5, -15, 0, 54)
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
    applyFont(peekFpsTag, FONTS.Bold, 9, COLORS.TextDim)
    peekFpsTag.TextXAlignment = Enum.TextXAlignment.Left
    peekFpsTag.Parent = peekFpsBox

    local peekFpsVal = Instance.new("TextLabel")
    peekFpsVal.Size = UDim2.new(1, -16, 0, 24)
    peekFpsVal.Position = UDim2.fromOffset(10, 22)
    peekFpsVal.BackgroundTransparency = 1
    peekFpsVal.Text = "60"
    applyFont(peekFpsVal, FONTS.Bold, 18, COLORS.Success)
    peekFpsVal.TextXAlignment = Enum.TextXAlignment.Left
    peekFpsVal.Parent = peekFpsBox

    local peekPingBox = Instance.new("Frame")
    peekPingBox.Size = UDim2.new(0.5, -15, 0, 54)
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
    applyFont(peekPingTag, FONTS.Bold, 9, COLORS.TextDim)
    peekPingTag.TextXAlignment = Enum.TextXAlignment.Left
    peekPingTag.Parent = peekPingBox

    local peekPingVal = Instance.new("TextLabel")
    peekPingVal.Size = UDim2.new(1, -16, 0, 24)
    peekPingVal.Position = UDim2.fromOffset(10, 22)
    peekPingVal.BackgroundTransparency = 1
    peekPingVal.Text = "0ms"
    applyFont(peekPingVal, FONTS.Bold, 18, COLORS.AccentCyan)
    peekPingVal.TextXAlignment = Enum.TextXAlignment.Left
    peekPingVal.Parent = peekPingBox

    -- CONNECTED status row inside Peek Dropdown
    local peekStatusRow = Instance.new("Frame")
    peekStatusRow.Size = UDim2.new(1, -20, 0, 24)
    peekStatusRow.Position = UDim2.fromOffset(10, 70)
    peekStatusRow.BackgroundColor3 = COLORS.Inset
    peekStatusRow.BorderSizePixel = 0
    peekStatusRow.Parent = peekCard
    addCorner(peekStatusRow, 7)

    local peekBadge = Instance.new("TextLabel")
    peekBadge.Size = UDim2.fromOffset(82, 16)
    peekBadge.Position = UDim2.fromOffset(4, 4)
    peekBadge.BackgroundColor3 = COLORS.SuccessBg
    peekBadge.Text = "CONNECTED"
    applyFont(peekBadge, FONTS.Bold, 9, COLORS.Success)
    peekBadge.Parent = peekStatusRow
    addCorner(peekBadge, 5)

    local peekStatusTxt = Instance.new("TextLabel")
    peekStatusTxt.Size = UDim2.new(1, -96, 1, 0)
    peekStatusTxt.Position = UDim2.fromOffset(92, 0)
    peekStatusTxt.BackgroundTransparency = 1
    peekStatusTxt.Text = "Dashboard Active"
    applyFont(peekStatusTxt, FONTS.Medium, 10, COLORS.TextSecondary)
    peekStatusTxt.TextXAlignment = Enum.TextXAlignment.Left
    peekStatusTxt.TextTruncate = Enum.TextTruncate.AtEnd
    peekStatusTxt.Parent = peekStatusRow

    -- Clean Restore Button (zero Unicode arrow boxes)
    local restoreBtn = Instance.new("TextButton")
    restoreBtn.Size = UDim2.new(1, -20, 0, 32)
    restoreBtn.Position = UDim2.fromOffset(10, 100)
    restoreBtn.BackgroundColor3 = COLORS.Surface
    restoreBtn.Text = "Back to Dashboard"
    applyFont(restoreBtn, FONTS.Bold, 11, COLORS.AccentCyan)
    restoreBtn.AutoButtonColor = false
    restoreBtn.Parent = peekCard
    addCorner(restoreBtn, 8)
    addStroke(restoreBtn, COLORS.AccentCyan, 1, 0.55)

    -- Ghost Mode Toggle (Ultra-subtle pill opacity for dense multi-tab views)
    local ghostBtn = Instance.new("TextButton")
    ghostBtn.Size = UDim2.new(1, -20, 0, 30)
    ghostBtn.Position = UDim2.fromOffset(10, 138)
    ghostBtn.BackgroundColor3 = COLORS.Inset
    ghostBtn.Text = "Ghost Mode: OFF"
    applyFont(ghostBtn, FONTS.SemiBold, 10, COLORS.TextMuted)
    ghostBtn.AutoButtonColor = false
    ghostBtn.Parent = peekCard
    addCorner(ghostBtn, 8)
    local ghostStroke = addStroke(ghostBtn, COLORS.Border, 1, 0.35)

    -- =========================================================================
    -- 3. DYNAMIC FULLSCREEN / MULTI-TAB RESPONSIVE LAYOUT & SCALING
    -- =========================================================================
    local function getViewportSize()
        local cam = workspace.CurrentCamera
        if not cam then
            return Vector2.new(0, 0)
        end
        return cam.ViewportSize
    end

    local function shouldStartMinimized()
        if opts.startMinimized ~= nil then
            return opts.startMinimized == true
        end
        if UserInputService.TouchEnabled then
            return true
        end
        local vp = getViewportSize()
        if vp.X > 0 and vp.Y > 0 and (vp.X < 900 or vp.Y < 560) then
            return true
        end
        return false
    end

    local minimized = shouldStartMinimized()
    local peekOpen = false
    local ghostMode = false
    local compactCardActive = nil
    local compactPillActive = nil
    local layoutListener = nil
    local expandListeners = {}
    local savedWidePos = card.Position
    local savedMiniPos = UDim2.new(0.5, 0, 0, 6)
    local miniHasCustomPos = false

    local function clampCardPosition(targetPos)
        local vp = getViewportSize()
        if vp.X <= 0 or vp.Y <= 0 then
            return targetPos
        end
        local halfW = (activeCardW * cardScale.Scale) * 0.5
        local halfH = (activeCardH * cardScale.Scale) * 0.5
        local minX = math.min(vp.X * 0.5, halfW + 4)
        local maxX = math.max(vp.X * 0.5, vp.X - halfW - 4)
        local minY = math.min(vp.Y * 0.5, halfH + 4)
        local maxY = math.max(vp.Y * 0.5, vp.Y - halfH - 4)
        local absX = targetPos.X.Scale * vp.X + targetPos.X.Offset
        local absY = targetPos.Y.Scale * vp.Y + targetPos.Y.Offset
        return UDim2.new(
            0,
            math.floor(math.clamp(absX, minX, maxX) + 0.5),
            0,
            math.floor(math.clamp(absY, minY, maxY) + 0.5)
        )
    end

    local function getMiniDimensions()
        local w = peekOpen and math.max(activePillW, PEEK_W) or activePillW
        local h = peekOpen and (activePillH + 6 + PEEK_H) or activePillH
        return w, h
    end

    local function clampMiniPosition(targetPos)
        local vp = getViewportSize()
        if vp.X <= 0 or vp.Y <= 0 then
            return targetPos
        end
        local w, h = getMiniDimensions()
        local halfW = (w * miniScale.Scale) * 0.5
        local scaledH = h * miniScale.Scale
        local minX = math.min(vp.X * 0.5, halfW + 4)
        local maxX = math.max(vp.X * 0.5, vp.X - halfW - 4)
        local maxY = math.max(4, vp.Y - scaledH - 6)
        local absX = targetPos.X.Scale * vp.X + targetPos.X.Offset
        local absY = targetPos.Y.Scale * vp.Y + targetPos.Y.Offset
        return UDim2.new(
            0,
            math.floor(math.clamp(absX, minX, maxX) + 0.5),
            0,
            math.floor(math.clamp(absY, 4, maxY) + 0.5)
        )
    end

    local function applyCardLayout(compact)
        if compactCardActive == compact then
            return
        end
        compactCardActive = compact
        activeCardW = compact and COMPACT_W or WIDE_W
        activeCardH = compact and COMPACT_H or WIDE_H
        sidebar.Visible = not compact
        if compact then
            topBrand.Size = UDim2.fromOffset(124, 28)
            topBrand.Position = UDim2.fromOffset(48, 10)
            topGamePill.Position = UDim2.fromOffset(176, 11)
            topGamePill.Size = UDim2.fromOffset(200, 26)
            topFpsLbl.Position = UDim2.new(1, -156, 0, 11)
            content.Size = UDim2.new(1, -28, 1, -(TOPBAR_H + 22))
            content.Position = UDim2.fromOffset(14, TOPBAR_H + 10)
            pageSub.Visible = false
            gameBanner.Position = UDim2.fromOffset(0, 32)
            gameBanner.Size = UDim2.new(1, 0, 0, 66)
            metricsRow.Position = UDim2.fromOffset(0, 108)
            metricsRow.Size = UDim2.new(1, 0, 0, 76)
            statsHeading.Position = UDim2.fromOffset(0, 194)
            tileGrid.Position = UDim2.fromOffset(0, 216)
            tileGrid.Size = UDim2.new(1, 0, 0, 124)
            statsFallbackVal.Position = UDim2.fromOffset(0, 216)
            statsFallbackVal.Size = UDim2.new(1, 0, 0, 124)
            for idx = 1, 6 do
                local row = math.floor((idx - 1) / 3)
                local col = (idx - 1) % 3
                local t = tileRefs[idx].frame
                t.Size = UDim2.new(1 / 3, -6, 0, 58)
                t.Position = UDim2.new(col / 3, col == 0 and 0 or (col == 1 and 3 or 6), 0, row * 64)
            end
        else
            topBrand.Size = UDim2.fromOffset(148, 28)
            topBrand.Position = UDim2.fromOffset(50, 10)
            topGamePill.Position = UDim2.fromOffset(SIDEBAR_W + 18, 11)
            topGamePill.Size = UDim2.fromOffset(168, 26)
            topFpsLbl.Position = UDim2.new(1, -162, 0, 11)
            content.Size = UDim2.new(1, -(SIDEBAR_W + 36), 1, -(TOPBAR_H + 34))
            content.Position = UDim2.fromOffset(SIDEBAR_W + 18, TOPBAR_H + 16)
            pageSub.Visible = true
            gameBanner.Position = UDim2.fromOffset(0, 52)
            gameBanner.Size = UDim2.new(1, 0, 0, 74)
            metricsRow.Position = UDim2.fromOffset(0, 138)
            metricsRow.Size = UDim2.new(1, 0, 0, 86)
            statsHeading.Position = UDim2.fromOffset(0, 238)
            tileGrid.Position = UDim2.fromOffset(0, 264)
            tileGrid.Size = UDim2.new(1, 0, 0, 138)
            statsFallbackVal.Position = UDim2.fromOffset(0, 264)
            statsFallbackVal.Size = UDim2.new(1, 0, 0, 138)
            for idx = 1, 6 do
                local row = math.floor((idx - 1) / 3)
                local col = (idx - 1) % 3
                local t = tileRefs[idx].frame
                t.Size = UDim2.new(1 / 3, -7, 0, 64)
                t.Position = UDim2.new(col / 3, col == 0 and 0 or (col == 1 and 3 or 7), 0, row * 72)
            end
        end
        if not minimized then
            card.Size = UDim2.fromOffset(activeCardW, activeCardH)
        end
        if layoutListener then
            layoutListener()
        end
    end

    local function applyPillLayout(compact)
        if compactPillActive == compact then
            return
        end
        compactPillActive = compact
        activePillW = compact and PILL_COMPACT_W or PILL_WIDE_W
        activePillH = compact and PILL_COMPACT_H or PILL_WIDE_H
        miniPill.Size = UDim2.fromOffset(activePillW, activePillH)
        peekCard.Position = UDim2.new(0.5, 0, 0, activePillH + 6)
        if compact then
            miniLogo.Size = UDim2.fromOffset(22, 22)
            miniLogo.Position = UDim2.fromOffset(8, 6)
            miniTitle.Text = "QB HUB"
            miniTitle.Size = UDim2.fromOffset(66, 18)
            miniTitle.Position = UDim2.fromOffset(36, 8)
            miniSub.Visible = false
            miniRuntime.Position = UDim2.new(1, -90, 0, 0)
            miniRuntime.Size = UDim2.fromOffset(58, 34)
            miniChevronSlot.Position = UDim2.new(1, -28, 0, 0)
            miniChevronSlot.Size = UDim2.fromOffset(24, 34)
        else
            miniLogo.Size = UDim2.fromOffset(26, 26)
            miniLogo.Position = UDim2.fromOffset(10, 8)
            miniTitle.Text = "QUANTUMBLOXHUB"
            miniTitle.Size = UDim2.fromOffset(136, 16)
            miniTitle.Position = UDim2.fromOffset(44, 6)
            miniSub.Visible = true
            miniRuntime.Position = UDim2.new(1, -102, 0, 0)
            miniRuntime.Size = UDim2.fromOffset(68, 42)
            miniChevronSlot.Position = UDim2.new(1, -30, 0, 0)
            miniChevronSlot.Size = UDim2.fromOffset(26, 42)
        end
    end

    local function applyGhostVisuals()
        if ghostMode then
            miniPill.BackgroundTransparency = 0.62
            miniPillStroke.Transparency = 0.78
            miniTitle.TextTransparency = 0.32
            miniSub.TextTransparency = 0.42
            miniRuntime.TextTransparency = 0.25
            ghostBtn.Text = "Ghost Mode: ON"
            ghostBtn.TextColor3 = COLORS.AccentCyan
            ghostStroke.Color = COLORS.AccentCyan
        else
            miniPill.BackgroundTransparency = 0.04
            miniPillStroke.Transparency = 0.45
            miniTitle.TextTransparency = 0
            miniSub.TextTransparency = 0
            miniRuntime.TextTransparency = 0
            ghostBtn.Text = "Ghost Mode: OFF"
            ghostBtn.TextColor3 = COLORS.TextMuted
            ghostStroke.Color = COLORS.Border
        end
    end

    local function applyResponsiveScale()
        local vp = getViewportSize()
        if vp.X <= 0 or vp.Y <= 0 then
            return
        end
        local wantCompactCard = (vp.X < 640 or vp.Y < 420)
        local wantCompactPill = (vp.X < 620)
        applyCardLayout(wantCompactCard)
        applyPillLayout(wantCompactPill)

        local maxScaleW = (vp.X * (wantCompactCard and 0.90 or 0.78)) / activeCardW
        local maxScaleH = (vp.Y * (wantCompactCard and 0.84 or 0.74)) / activeCardH
        cardScale.Scale = math.clamp(math.min(maxScaleW, maxScaleH), 0.30, 1.24)
        if not minimized then
            card.Position = clampCardPosition(card.Position)
            savedWidePos = card.Position
        end

        local miniW, miniH = getMiniDimensions()
        miniContainer.Size = UDim2.fromOffset(miniW, miniH)
        local pillMaxW = vp.X * (peekOpen and 0.88 or 0.62)
        local pillMaxH = vp.Y * (peekOpen and 0.84 or 0.22)
        miniScale.Scale = math.clamp(math.min(pillMaxW / miniW, pillMaxH / miniH, 1.0), 0.50, 1.0)
        if minimized then
            if miniHasCustomPos then
                savedMiniPos = clampMiniPosition(savedMiniPos)
                miniContainer.Position = savedMiniPos
            else
                miniContainer.Position = UDim2.new(0.5, 0, 0, 6)
            end
        end
    end

    applyResponsiveScale()
    applyGhostVisuals()
    if minimized then
        card.Visible = false
        miniContainer.Visible = true
    else
        card.Size = UDim2.fromOffset(activeCardW, activeCardH)
        card.Visible = true
        miniContainer.Visible = false
    end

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

    local function notifyExpandListeners()
        for _, fn in ipairs(expandListeners) do
            task.spawn(function()
                pcall(fn)
            end)
        end
    end

    local function setPeekOpen(flag)
        peekOpen = flag == true
        peekCard.Visible = peekOpen
        miniChevron.Rotation = peekOpen and 180 or 0
        applyResponsiveScale()
        if peekOpen then
            if miniHasCustomPos then
                savedMiniPos = clampMiniPosition(savedMiniPos)
                miniContainer.Position = savedMiniPos
            end
            notifyExpandListeners()
        end
    end

    local function setMinimized(nextMin)
        minimized = nextMin == true
        if minimized then
            savedWidePos = card.Position
            setPeekOpen(false)
            TweenService:Create(
                card,
                TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                { Size = UDim2.fromOffset(activeCardW, TOPBAR_H), BackgroundTransparency = 0.4 }
            ):Play()
            task.delay(0.16, function()
                if STATE.alive() and minimized then
                    card.Visible = false
                    applyResponsiveScale()
                    local destPos = miniHasCustomPos and clampMiniPosition(savedMiniPos) or UDim2.new(0.5, 0, 0, 6)
                    miniContainer.Position = UDim2.new(destPos.X.Scale, destPos.X.Offset, 0, -48)
                    miniContainer.Visible = true
                    TweenService:Create(
                        miniContainer,
                        TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
                        { Position = destPos }
                    ):Play()
                end
            end)
        else
            setPeekOpen(false)
            miniContainer.Visible = false
            applyResponsiveScale()
            card.Position = clampCardPosition(savedWidePos)
            card.Size = UDim2.fromOffset(activeCardW, TOPBAR_H)
            card.BackgroundTransparency = 0.25
            card.Visible = true
            TweenService:Create(
                card,
                TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                { Size = UDim2.fromOffset(activeCardW, activeCardH), BackgroundTransparency = 0.03 }
            ):Play()
            notifyExpandListeners()
        end
    end

    STATE.connect(minBtn.MouseButton1Click, function()
        setMinimized(true)
    end)
    STATE.connect(closeBtn.MouseButton1Click, function()
        setMinimized(true)
    end)

    -- Draggable Minimized Pill (Mouse & Touch) with 6px click-vs-drag threshold
    local miniPressing = false
    local miniDragging = false
    local miniDragStart = nil
    local miniStartPos = nil
    local miniSuppressClickUntil = 0

    STATE.connect(miniPill.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            miniPressing = true
            miniDragging = false
            miniDragStart = input.Position
            miniStartPos = miniContainer.Position
        end
    end)
    STATE.connect(UserInputService.InputChanged, function(input)
        if miniPressing and miniDragStart and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - miniDragStart
            if not miniDragging and (math.abs(delta.X) > 6 or math.abs(delta.Y) > 6) then
                miniDragging = true
            end
            if miniDragging then
                local nextPos = clampMiniPosition(UDim2.new(
                    miniStartPos.X.Scale,
                    miniStartPos.X.Offset + delta.X,
                    miniStartPos.Y.Scale,
                    miniStartPos.Y.Offset + delta.Y
                ))
                miniContainer.Position = nextPos
                savedMiniPos = nextPos
                miniHasCustomPos = true
            end
        end
    end)
    STATE.connect(UserInputService.InputEnded, function(input)
        if miniPressing and (input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch) then
            if miniDragging then
                miniSuppressClickUntil = os.clock() + 0.18
            end
            miniPressing = false
            miniDragging = false
        end
    end)

    STATE.connect(miniPill.MouseButton1Click, function()
        if os.clock() < miniSuppressClickUntil then
            return
        end
        setPeekOpen(not peekOpen)
    end)
    STATE.connect(restoreBtn.MouseButton1Click, function()
        setMinimized(false)
    end)
    STATE.connect(ghostBtn.MouseButton1Click, function()
        ghostMode = not ghostMode
        applyGhostVisuals()
    end)

    -- Draggable Workspace Topbar (Clamped inside Viewport so Minimize/Close remain reachable)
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
            card.Position = clampCardPosition(UDim2.new(
                startPos.X.Scale,
                startPos.X.Offset + delta.X,
                startPos.Y.Scale,
                startPos.Y.Offset + delta.Y
            ))
            savedWidePos = card.Position
        end
    end)
    STATE.connect(UserInputService.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)

    local toast = createToast(screenGui, getViewportSize)

    -- Pure-Executor HUD Bridge State (flushed strictly on executor RenderStepped)
    local pendingTiles = nil
    local tilesDirty = false
    local pendingStatsText = nil
    local appliedStatsText = nil
    local pendingVersion = nil
    local appliedVersion = versionStr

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

        toast.flush(now)

        if pendingVersion ~= nil and pendingVersion ~= appliedVersion then
            appliedVersion = pendingVersion
            topGameLbl.Text = gameName .. "  |  " .. appliedVersion
        end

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

        -- Update Runtime every 1s (skip hidden labels when minimized for ultra-low CPU/GC on cloud phones)
        if now - lastRuntimeCheck >= 1 then
            lastRuntimeCheck = now
            local rt = formatRuntime(now - startClock)
            miniRuntime.Text = rt
            if not minimized then
                sessionVal.Text = rt
                bannerMeta.Text = string.format(
                    "%d / %d players  |  PlaceId %s",
                    #Players:GetPlayers(),
                    Players.MaxPlayers or 12,
                    tostring(game.PlaceId)
                )
            end
        end

        -- Update FPS & Ping every 1.5s (skip hidden TextLabel updates when minimized & peek closed)
        if now - lastPerfCheck >= 1.5 then
            local liveFps = math.clamp(math.floor(frames / (now - lastPerfCheck) + 0.5), 1, 240)
            frames = 0
            lastPerfCheck = now

            if (not minimized) or peekOpen then
                local fpsStr = tostring(liveFps) .. " FPS"
                local fpsCol = (liveFps >= 45 and COLORS.Success) or (liveFps >= 25 and COLORS.Warn) or COLORS.Danger
                local fpsTxt = (liveFps >= 45 and "Smooth") or (liveFps >= 25 and "Stable") or "Low"
                if not minimized then
                    fpsVal.Text = fpsStr
                    topFpsLbl.Text = fpsStr
                    fpsVal.TextColor3 = fpsCol
                    fpsSub.Text = fpsTxt
                end
                if peekOpen then
                    peekFpsVal.Text = tostring(liveFps)
                    peekFpsVal.TextColor3 = fpsCol
                end

                local ping = readPingMs(LocalPlayer)
                local pingCol = (ping <= 120 and COLORS.AccentCyan) or (ping <= 250 and COLORS.Warn) or COLORS.Danger
                local pingTxt = (ping <= 120 and "Optimal") or (ping <= 250 and "Moderate") or "High"
                if not minimized then
                    pingVal.Text = tostring(ping) .. " ms"
                    pingVal.TextColor3 = pingCol
                    pingSub.Text = pingTxt
                end
                if peekOpen then
                    peekPingVal.Text = tostring(ping) .. "ms"
                    peekPingVal.TextColor3 = pingCol
                end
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

    function api.setStatTiles(tiles)
        if type(tiles) == "table" then
            pendingTiles = tiles
            tilesDirty = true
        end
    end

    function api.setStats(lines)
        if type(lines) == "table" then
            pendingStatsText = table.concat(lines, "\n")
        elseif type(lines) == "string" then
            pendingStatsText = lines
        end
    end

    -- Kept as clean no-op for module compatibility (HUD shows clean CONNECTED badge)
    function api.setWebStatus()
    end

    -- Auto-sync latest release version from Website Changelogs (Pure-Executor safe)
    function api.setVersion(ver)
        if type(ver) == "string" and ver ~= "" then
            local clean = ver:gsub("^%s+", ""):gsub("%s+$", "")
            if clean ~= "" then
                if not clean:match("^[vV]") then
                    clean = "v" .. clean
                end
                pendingVersion = clean
            end
        end
    end

    function api.setMinimized(flag)
        setMinimized(flag)
    end

    function api.isMinimized()
        return minimized
    end

    function api.isExpanded()
        return (not minimized) or peekOpen
    end

    function api.onExpand(fn)
        if type(fn) == "function" then
            table.insert(expandListeners, fn)
        end
    end

    -- Queued and shown from RenderStepped, so game-module threads may call it
    api.toast = toast.push

    api.theme = {
        COLORS = COLORS,
        FONTS = FONTS,
        addCorner = addCorner,
        addStroke = addStroke,
        applyFont = applyFont,
    }

    -- pageList: { { id =, title =, sub = } }; render(view, pageId) fills view.frame
    function api.addPages(pageList, render)
        return attachPages({
            STATE = STATE,
            card = card,
            sidebar = sidebar,
            content = content,
            pageTitle = pageTitle,
            dashNavBtn = dashNavBtn,
            dashStroke = dashStroke,
            navAccent = navAccent,
            restoreBtn = restoreBtn,
            WIDE_W = WIDE_W,
            COMPACT_W = COMPACT_W,
            SIDEBAR_W = SIDEBAR_W,
            TOPBAR_H = TOPBAR_H,
            isCompact = function()
                return compactCardActive == true
            end,
            setLayoutListener = function(fn)
                layoutListener = fn
            end,
        }, pageList, render)
    end

    return api
end

return HUD
