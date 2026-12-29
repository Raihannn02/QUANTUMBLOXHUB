--[[
    QUANTUMBLOXHUB — Wrong Loader window
    Shown when a loader is started in a different game than the one it was made for.
]]

local Players = game:GetService("Players")
local TweenService = nil
local UserInputService = nil
local CoreGui = nil
pcall(function() TweenService = game:GetService("TweenService") end)
pcall(function() UserInputService = game:GetService("UserInputService") end)
pcall(function() CoreGui = game:GetService("CoreGui") end)

local COLORS = {
    Bg = Color3.fromHex("#121015"),
    Surface = Color3.fromHex("#17141C"),
    Inset = Color3.fromHex("#1D1923"),
    Border = Color3.fromHex("#38313F"),
    AccentCyan = Color3.fromHex("#FF9A56"),
    PrimaryBlue = Color3.fromHex("#FF9A56"),
    PrimaryHover = Color3.fromHex("#FFB27F"),
    SecondaryBtn = Color3.fromHex("#282330"),
    SecondaryHover = Color3.fromHex("#38313F"),
    TextPrimary = Color3.fromHex("#F6F2F8"),
    TextMuted = Color3.fromHex("#A89FB3"),
    TextDim = Color3.fromHex("#7B7287"),
    Success = Color3.fromHex("#5BD6A2"),
    SuccessBg = Color3.fromHex("#1B3A2E"),
    Warn = Color3.fromHex("#FFCE5A"),
    WarnBg = Color3.fromHex("#3D3115"),
    Danger = Color3.fromHex("#FF6F85"),
    DangerBg = Color3.fromHex("#3A1C25"),
    Ink = Color3.fromHex("#24120A"),
}
local FONT_FAMILY = "rbxasset://fonts/families/BuilderSans.json"
local FONTS = {
    Bold = Font.new(FONT_FAMILY, Enum.FontWeight.Bold),
    SemiBold = Font.new(FONT_FAMILY, Enum.FontWeight.SemiBold),
    Medium = Font.new(FONT_FAMILY, Enum.FontWeight.Medium),
}

local WrongLoader = {}

local function getGuiParent()
    if type(gethui) == "function" then
        local ok, hui = pcall(gethui)
        if ok and hui then
            return hui
        end
    end
    return CoreGui
end

-- ============================================================================
-- Window in the shared HUD look (colors and font of core/hud.lua)
-- ============================================================================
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

local function styleButton(btn, bg, hoverBg, textColor)
    btn.BackgroundColor3 = bg
    btn.TextColor3 = textColor or COLORS.TextPrimary
    btn.AutoButtonColor = false
    btn.FontFace = FONTS.SemiBold
    btn.TextSize = 15
    addCorner(btn, 8)
    btn.MouseEnter:Connect(function()
        TweenService:Create(btn, TweenInfo.new(0.14), { BackgroundColor3 = hoverBg }):Play()
    end)
    btn.MouseLeave:Connect(function()
        TweenService:Create(btn, TweenInfo.new(0.14), { BackgroundColor3 = bg }):Play()
    end)
end

local function createModalShell(STATE, UI, opts)
    opts = opts or {}
    local parent = getGuiParent()

    -- Remove any previous QUANTUMBLOXHUB modal cleanly
    local old = parent:FindFirstChild("QBX_AuthModal")
    if old then
        pcall(function() old:Destroy() end)
    end

    local gui = Instance.new("ScreenGui")
    gui.Name = "QBX_AuthModal"
    gui.IgnoreGuiInset = true
    gui.ResetOnSpawn = false
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.DisplayOrder = 999
    gui.Parent = parent

    local backdrop = Instance.new("Frame")
    backdrop.Name = "Backdrop"
    backdrop.Size = UDim2.fromScale(1, 1)
    backdrop.BackgroundColor3 = COLORS.Bg
    backdrop.BackgroundTransparency = 1
    backdrop.BorderSizePixel = 0
    backdrop.Parent = gui

    local width = opts.width or 480
    local height = opts.height or 360

    local card = Instance.new("Frame")
    card.Name = "Card"
    card.AnchorPoint = Vector2.new(0.5, 0.5)
    card.Position = UDim2.fromScale(0.5, 0.5)
    card.Size = UDim2.fromOffset(width, height)
    card.BackgroundColor3 = COLORS.Bg
    card.BorderSizePixel = 0
    card.ClipsDescendants = true
    card.Parent = gui
    addCorner(card, 16)
    addStroke(card, COLORS.Border, 1, 0)

    local scale = Instance.new("UIScale")
    scale.Scale = 0.92
    scale.Parent = card

    -- Header (draggable)
    local header = Instance.new("Frame")
    header.Name = "Header"
    header.Position = UDim2.fromOffset(0, 0)
    header.Size = UDim2.new(1, 0, 0, 54)
    header.BackgroundTransparency = 1
    header.BorderSizePixel = 0
    header.Parent = card

    local headerDivider = Instance.new("Frame")
    headerDivider.Position = UDim2.new(0, 0, 1, -1)
    headerDivider.Size = UDim2.new(1, 0, 0, 1)
    headerDivider.BackgroundColor3 = COLORS.Border
    headerDivider.BorderSizePixel = 0
    headerDivider.Parent = header

    -- QB Logo
    local logoAsset, isCustomLogo = UI.loadHubLogo()
    local logoImg = Instance.new("ImageLabel")
    logoImg.Position = UDim2.fromOffset(16, 13)
    logoImg.Size = UDim2.fromOffset(28, 28)
    logoImg.BackgroundTransparency = 1
    logoImg.ScaleType = Enum.ScaleType.Fit
    logoImg.Image = isCustomLogo and logoAsset or ""
    logoImg.Parent = header

    local titleLabel = Instance.new("TextLabel")
    titleLabel.Position = UDim2.fromOffset(isCustomLogo and 52 or 18, 10)
    titleLabel.Size = UDim2.new(0, 210, 0, 20)
    titleLabel.BackgroundTransparency = 1
    titleLabel.FontFace = FONTS.SemiBold
    titleLabel.Text = "QuantumBlox"
    titleLabel.TextColor3 = COLORS.TextPrimary
    titleLabel.TextSize = 16
    titleLabel.TextXAlignment = Enum.TextXAlignment.Left
    titleLabel.Parent = header

    local subLabel = Instance.new("TextLabel")
    subLabel.Position = UDim2.fromOffset(isCustomLogo and 52 or 18, 30)
    subLabel.Size = UDim2.new(0, 250, 0, 16)
    subLabel.BackgroundTransparency = 1
    subLabel.FontFace = FONTS.Medium
    subLabel.Text = tostring(opts.subtitle or "Secure Access Portal")
    subLabel.TextColor3 = COLORS.TextMuted
    subLabel.TextSize = 13
    subLabel.TextXAlignment = Enum.TextXAlignment.Left
    subLabel.Parent = header

    -- Status Pill Badge
    local badge = Instance.new("TextLabel")
    badge.AnchorPoint = Vector2.new(1, 0.5)
    badge.Position = UDim2.new(1, -48, 0.5, 0)
    badge.Size = UDim2.fromOffset(opts.badgeWidth or 126, 24)
    badge.BackgroundColor3 = opts.badgeBg or COLORS.SecondaryBtn
    badge.FontFace = FONTS.SemiBold
    badge.Text = tostring(opts.badgeText or "REQUIRED")
    badge.TextColor3 = opts.badgeColor or COLORS.AccentCyan
    badge.TextSize = 13
    badge.Parent = header
    addCorner(badge, 6)
    addStroke(badge, opts.badgeColor or COLORS.AccentCyan, 1, 0.55)

    -- Close Button
    local closeBtn = Instance.new("TextButton")
    closeBtn.AnchorPoint = Vector2.new(1, 0.5)
    closeBtn.Position = UDim2.new(1, -12, 0.5, 0)
    closeBtn.Size = UDim2.fromOffset(28, 28)
    closeBtn.BackgroundColor3 = COLORS.Inset
    closeBtn.FontFace = FONTS.SemiBold
    closeBtn.Text = ""
    closeBtn.TextColor3 = COLORS.TextMuted
    closeBtn.TextSize = 15
    closeBtn.AutoButtonColor = false
    closeBtn.Parent = header
    addCorner(closeBtn, 9)
    local closeIcon = Instance.new("ImageLabel")
    closeIcon.AnchorPoint = Vector2.new(0.5, 0.5)
    closeIcon.Position = UDim2.fromScale(0.5, 0.5)
    closeIcon.Size = UDim2.fromOffset(16, 16)
    closeIcon.BackgroundTransparency = 1
    closeIcon.Image = "rbxassetid://110786993356448"
    closeIcon.ImageColor3 = COLORS.TextMuted
    closeIcon.Parent = closeBtn

    local closed = false
    local function closeModal()
        if closed then
            return
        end
        closed = true
        pcall(function()
            TweenService:Create(backdrop, TweenInfo.new(0.16), { BackgroundTransparency = 1 }):Play()
            local tw = TweenService:Create(scale, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.94 })
            tw:Play()
            tw.Completed:Wait()
        end)
        if gui and gui.Parent then
            pcall(function() gui:Destroy() end)
        end
    end

    closeBtn.MouseEnter:Connect(function()
        TweenService:Create(closeBtn, TweenInfo.new(0.12), { BackgroundColor3 = COLORS.SecondaryBtn }):Play()
    end)
    closeBtn.MouseLeave:Connect(function()
        TweenService:Create(closeBtn, TweenInfo.new(0.12), { BackgroundColor3 = COLORS.Inset }):Play()
    end)
    closeBtn.Activated:Connect(function()
        task.spawn(closeModal)
    end)

    -- Drag support on header
    local dragging = false
    local dragStart, startPos
    STATE.connect(header.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = card.Position
        end
    end)
    STATE.connect(UserInputService.InputChanged, function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            card.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
    STATE.connect(UserInputService.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)

    -- Content container
    local body = Instance.new("Frame")
    body.Name = "Body"
    body.Position = UDim2.fromOffset(18, 68)
    body.Size = UDim2.new(1, -36, 1, -82)
    body.BackgroundTransparency = 1
    body.Parent = card

    -- Entrance animation
    TweenService:Create(backdrop, TweenInfo.new(0.2), { BackgroundTransparency = 0.42 }):Play()
    TweenService:Create(scale, TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = 1 }):Play()

    STATE.onCleanup(function()
        if gui and gui.Parent then
            pcall(function() gui:Destroy() end)
        end
    end)

    return {
        gui = gui,
        card = card,
        body = body,
        badge = badge,
        close = closeModal,
    }
end

-- ============================================================================
-- Wrong Loader Modal (English, Proportional, Copy Info + Close)
-- ============================================================================
function WrongLoader.show(STATE, UI, info)
    info = info or {}
    local expectedName = tostring(info.expectedName or info.expectedGameId or "Unknown Map")
    local expectedPlaceId = tostring(info.expectedPlaceId or "N/A")
    local currentName = tostring(info.currentName or "Unmatched Map")
    local currentPlaceId = tostring(info.currentPlaceId or game.PlaceId)
    local currentGameId = tostring(info.currentGameId or game.GameId)
    local lp = Players.LocalPlayer
    local userTag = lp and ("@" .. lp.Name) or "Player"

    local modal = createModalShell(STATE, UI, {
        width = 480,
        height = 326,
        subtitle = "This loader is for another game",
        badgeText = "Wrong loader",
        badgeWidth = 104,
        badgeBg = COLORS.DangerBg,
        badgeColor = COLORS.Danger,
    })

    -- Alert description
    local alertBox = Instance.new("Frame")
    alertBox.Size = UDim2.new(1, 0, 0, 56)
    alertBox.BackgroundColor3 = COLORS.DangerBg
    alertBox.BackgroundTransparency = 0.55
    alertBox.Parent = modal.body
    addCorner(alertBox, 9)
    addStroke(alertBox, COLORS.Danger, 1, 0.55)

    local alertText = Instance.new("TextLabel")
    alertText.Position = UDim2.fromOffset(14, 8)
    alertText.Size = UDim2.new(1, -28, 1, -16)
    alertText.BackgroundTransparency = 1
    alertText.FontFace = FONTS.Medium
    alertText.Text = "Wrong loader used for this game/map. Please check and use the correct loader for your current map."
    alertText.TextColor3 = COLORS.TextPrimary
    alertText.TextSize = 14
    alertText.TextWrapped = true
    alertText.TextXAlignment = Enum.TextXAlignment.Left
    alertText.Parent = alertBox

    -- Diagnostic detail panel
    local details = Instance.new("Frame")
    details.Position = UDim2.fromOffset(0, 68)
    details.Size = UDim2.new(1, 0, 0, 114)
    details.BackgroundColor3 = COLORS.Inset
    details.Parent = modal.body
    addCorner(details, 10)
    addStroke(details, COLORS.Border, 1, 0.15)

    local rows = {
        { label = "Made for", value = string.format("%s (PlaceId %s)", expectedName, expectedPlaceId), color = COLORS.AccentCyan },
        { label = "You are in", value = string.format("%s (PlaceId %s)", currentName, currentPlaceId), color = COLORS.TextPrimary },
        { label = "Status", value = string.format("Not started for %s", userTag), color = COLORS.Warn },
    }
    for i, r in ipairs(rows) do
        local y = 10 + (i - 1) * 32
        local lbl = Instance.new("TextLabel")
        lbl.Position = UDim2.fromOffset(14, y)
        lbl.Size = UDim2.fromOffset(106, 24)
        lbl.BackgroundTransparency = 1
        lbl.FontFace = FONTS.SemiBold
        lbl.Text = r.label
        lbl.TextColor3 = COLORS.TextDim
        lbl.TextSize = 13
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.Parent = details

        local val = Instance.new("TextLabel")
        val.Position = UDim2.fromOffset(124, y)
        val.Size = UDim2.new(1, -138, 0, 24)
        val.BackgroundTransparency = 1
        val.FontFace = FONTS.Medium
        val.Text = r.value
        val.TextColor3 = r.color
        val.TextSize = 14
        val.TextTruncate = Enum.TextTruncate.AtEnd
        val.TextXAlignment = Enum.TextXAlignment.Left
        val.Parent = details
    end

    -- Footer action buttons
    local copyBtn = Instance.new("TextButton")
    copyBtn.Position = UDim2.new(0, 0, 1, -40)
    copyBtn.Size = UDim2.new(0.58, -6, 0, 38)
    copyBtn.Text = "Copy PlaceId / Info"
    copyBtn.Parent = modal.body
    styleButton(copyBtn, COLORS.SecondaryBtn, COLORS.SecondaryHover, COLORS.TextPrimary)

    copyBtn.Activated:Connect(function()
        local payload = string.format(
            "QUANTUMBLOXHUB Wrong Loader | Expected: %s (PlaceId: %s) | Current: %s (PlaceId: %s, GameId: %s)",
            expectedName, expectedPlaceId, currentName, currentPlaceId, currentGameId
        )
        if type(setclipboard) == "function" then
            pcall(setclipboard, payload)
            copyBtn.Text = "Copied to Clipboard!"
            task.delay(1.8, function()
                if copyBtn and copyBtn.Parent then
                    copyBtn.Text = "Copy PlaceId / Info"
                end
            end)
        end
    end)

    local closeBtn = Instance.new("TextButton")
    closeBtn.Position = UDim2.new(0.58, 6, 1, -40)
    closeBtn.Size = UDim2.new(0.42, -6, 0, 38)
    closeBtn.Text = "Close"
    closeBtn.Parent = modal.body
    styleButton(closeBtn, COLORS.PrimaryBlue, COLORS.PrimaryHover, COLORS.Ink)

    closeBtn.Activated:Connect(function()
        task.spawn(modal.close)
    end)
end

return WrongLoader
