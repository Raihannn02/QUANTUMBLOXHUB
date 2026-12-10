--[[
    QUANTUMBLOXHUB — Mandatory License Gate & Wrong Loader UI (v2.0.0)
    Custom Midnight Navy + Sky Cyan / Royal Blue modal UI (zero wasted sidebar space,
    smooth TweenService animations, QB topbar logo, draggable, full STATE.onCleanup teardown).

    Features:
      - License.showWrongLoaderUI(...): modern English PlaceId mismatch modal with Copy Info & Close.
      - License.requireLicense(...): verifies license against /api/licenses/verify; if missing/invalid/revoked,
        opens an interactive License Gate modal with How to Get License & Enter License Key -> Verify & Continue.
      - Zero hardcoded secrets; supports clean 1-line loaders without _G.qbh_key.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local TweenService = nil
local UserInputService = nil
local CoreGui = nil
pcall(function() TweenService = game:GetService("TweenService") end)
pcall(function() UserInputService = game:GetService("UserInputService") end)
pcall(function() CoreGui = game:GetService("CoreGui") end)

local DASHBOARD_URL = "https://quantumbloxhub-dashboard.vercel.app"
local VERIFY_ENDPOINT = DASHBOARD_URL .. "/api/licenses/verify"
local TELEMETRY_ENDPOINT = DASHBOARD_URL .. "/api/telemetry/push"
local SAVED_KEY_FILE = "qbh_license.key"
local SAVED_PROOF_FILE = "qbh_license_proof.json"

local COLORS = {
    Bg = Color3.fromHex("#090E1A"),
    Surface = Color3.fromHex("#0F172A"),
    Inset = Color3.fromHex("#0B1324"),
    Border = Color3.fromHex("#1E293B"),
    AccentCyan = Color3.fromHex("#38BDF8"),
    PrimaryBlue = Color3.fromHex("#2563EB"),
    PrimaryHover = Color3.fromHex("#1D4ED8"),
    SecondaryBtn = Color3.fromHex("#172554"),
    SecondaryHover = Color3.fromHex("#1E3A8A"),
    TextPrimary = Color3.fromHex("#F8FAFC"),
    TextMuted = Color3.fromHex("#94A3B8"),
    TextDim = Color3.fromHex("#64748B"),
    Success = Color3.fromHex("#34D399"),
    SuccessBg = Color3.fromHex("#064E3B"),
    Warn = Color3.fromHex("#FBBF24"),
    WarnBg = Color3.fromHex("#451A03"),
    Danger = Color3.fromHex("#FB7185"),
    DangerBg = Color3.fromHex("#4C0519"),
}

local License = {}

local function getRequestFn()
    return request
        or http_request
        or (syn and syn.request)
        or (fluxus and fluxus.request)
end

local function trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function isPlaceholderKey(k)
    return k == "" or k == "QBH-YOUR-LICENSE-KEY" or k == "YOUR-LICENSE-KEY"
end

local function isHeadlessEnv()
    local g = type(getgenv) == "function" and getgenv() or _G
    if g.QBH_HEADLESS == true or _G.QBH_HEADLESS == true then
        return true
    end
    if type(g.QBH_CONFIG) == "table" and g.QBH_CONFIG.Headless == true then
        return true
    end
    local hasGui = (type(gethui) == "function" and pcall(gethui))
        or pcall(function() return CoreGui and CoreGui.Name end)
    if not hasGui then
        return true
    end
    local cam = workspace.CurrentCamera
    local smallVp = (not cam) or (cam.ViewportSize.X <= 1 and cam.ViewportSize.Y <= 1)
    if smallVp and (not UserInputService or (not UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled and not UserInputService.MouseEnabled)) then
        return true
    end
    return false
end

local function getGuiParent()
    if type(gethui) == "function" then
        local ok, hui = pcall(gethui)
        if ok and hui then
            return hui
        end
    end
    return CoreGui
end

local function readSavedKey()
    if type(isfile) == "function" and type(readfile) == "function" then
        local ok, exists = pcall(isfile, SAVED_KEY_FILE)
        if ok and exists then
            local okR, content = pcall(readfile, SAVED_KEY_FILE)
            if okR and type(content) == "string" then
                local clean = trim(content)
                if not isPlaceholderKey(clean) then
                    return clean
                end
            end
        end
    end
    return ""
end

local function saveVerifiedKey(key)
    if type(writefile) == "function" and not isPlaceholderKey(key) then
        pcall(writefile, SAVED_KEY_FILE, key)
    end
end

local function clearSavedKey()
    if type(delfile) == "function" and type(isfile) == "function" then
        local ok, exists = pcall(isfile, SAVED_KEY_FILE)
        if ok and exists then
            pcall(delfile, SAVED_KEY_FILE)
        end
        local okP, existsP = pcall(isfile, SAVED_PROOF_FILE)
        if okP and existsP then
            pcall(delfile, SAVED_PROOF_FILE)
        end
    end
end

local function readSavedProof(forKey)
    if type(isfile) == "function" and type(readfile) == "function" then
        local ok, exists = pcall(isfile, SAVED_PROOF_FILE)
        if ok and exists then
            local okR, raw = pcall(readfile, SAVED_PROOF_FILE)
            if okR and type(raw) == "string" and #raw > 2 then
                local okDec, data = pcall(HttpService.JSONDecode, HttpService, raw)
                if okDec and type(data) == "table" and type(data.proof) == "string" and data.proof ~= "" then
                    if not forKey or tostring(data.key or "") == tostring(forKey) then
                        return data.proof
                    end
                end
            end
        end
    end
    return ""
end

local function saveVerifiedProof(key, proof)
    if type(writefile) == "function" and type(proof) == "string" and proof ~= "" and not isPlaceholderKey(key) then
        local okEnc, jsonStr = pcall(HttpService.JSONEncode, HttpService, {
            key = key,
            proof = proof,
            savedAt = os.time(),
        })
        if okEnc and type(jsonStr) == "string" then
            pcall(writefile, SAVED_PROOF_FILE, jsonStr)
        end
    end
end

local function normalizeKey(s)
    local clean = trim(s)
    if clean:sub(1, 4):lower() == "qbh-" then
        clean = clean:upper()
    end
    return clean
end

function License.readProvidedKey()
    local genv = type(getgenv) == "function" and getgenv() or _G
    local globalCandidates = {
        _G.qbh_key,
        genv.qbh_key,
        _G.QBH_KEY,
        genv.QBH_KEY,
        type(genv.QBH_CONFIG) == "table" and genv.QBH_CONFIG.LicenseKey or nil,
        type(genv.QBH_CONFIG) == "table" and genv.QBH_CONFIG.ApiKey or nil,
        type(_G.QBH_CONFIG) == "table" and _G.QBH_CONFIG.LicenseKey or nil,
        type(_G.QBH_CONFIG) == "table" and _G.QBH_CONFIG.ApiKey or nil,
    }
    for _, c in ipairs(globalCandidates) do
        local clean = normalizeKey(c)
        if not isPlaceholderKey(clean) then
            return clean, "global"
        end
    end
    local saved = normalizeKey(readSavedKey())
    if not isPlaceholderKey(saved) then
        return saved, "saved"
    end
    return "", "none"
end

function License.applyVerifiedKey(validKey, gameId, meta)
    local genv = type(getgenv) == "function" and getgenv() or _G
    _G.qbh_key = validKey
    genv.qbh_key = validKey
    saveVerifiedKey(validKey)
    local proof = (type(meta) == "table" and type(meta.offlineProof) == "string" and meta.offlineProof ~= "")
        and meta.offlineProof
        or readSavedProof(validKey)
    if proof ~= "" then
        saveVerifiedProof(validKey, proof)
    end
    local headless = isHeadlessEnv()
    local defActive = headless and 60 or 45
    local defIdle = headless and 120 or 90
    local existing = type(genv.QBH_CONFIG) == "table" and genv.QBH_CONFIG or {}
    existing.ApiKey = validKey
    existing.OfflineProof = (proof ~= "" and proof) or existing.OfflineProof
    existing.Endpoint = existing.Endpoint or TELEMETRY_ENDPOINT
    existing.GameId = gameId or existing.GameId
    existing.HeartbeatInterval = math.max(30, tonumber(existing.HeartbeatInterval) or defActive)
    existing.IdleInterval = math.max(existing.HeartbeatInterval, tonumber(existing.IdleInterval) or defIdle)
    genv.QBH_CONFIG = existing
end

function License.verify(rawKey)
    local key = normalizeKey(rawKey)
    if isPlaceholderKey(key) then
        return false, "MISSING_KEY", "No license key provided. Enter your license key below to continue."
    end

    local requestFn = getRequestFn()
    if not requestFn then
        return false, "NO_HTTP", "Your executor does not support HTTP requests required for license verification."
    end

    local lpName = Players.LocalPlayer and Players.LocalPlayer.Name or nil
    local cachedProof = readSavedProof(key)
    local okEncode, body = pcall(HttpService.JSONEncode, HttpService, {
        key = key,
        username = lpName,
        proof = cachedProof ~= "" and cachedProof or nil,
        clientType = "executor",
    })
    if not okEncode then
        return false, "ENCODE_ERROR", "Failed to encode verification request."
    end

    local okReq, res = false, nil
    local statusCode = 0
    local rawBody = ""
    local parsed = nil
    local okDec = false
    local maxAttempts = 4

    local reqHeaders = {
        ["Content-Type"] = "application/json",
        ["Accept"] = "application/json",
        ["Connection"] = "close",
        ["x-license-key"] = key,
        ["x-qbh-client"] = "executor",
    }
    if cachedProof ~= "" then
        reqHeaders["x-qbh-proof"] = cachedProof
    end

    for attempt = 1, maxAttempts do
        okReq, res = pcall(requestFn, {
            Url = VERIFY_ENDPOINT,
            Method = "POST",
            Headers = reqHeaders,
            Body = body,
        })
        statusCode = (okReq and type(res) == "table") and (tonumber(res.StatusCode) or tonumber(res.status_code) or 200) or 0
        rawBody = (okReq and type(res) == "table") and (res.Body or res.body or "") or ""
        okDec, parsed = pcall(HttpService.JSONDecode, HttpService, rawBody)

        local isTransient = (not okReq)
            or type(res) ~= "table"
            or statusCode == 0
            or statusCode == 429
            or statusCode >= 500
            or (not okDec and type(rawBody) == "string" and rawBody:lower():find("<html", 1, true) ~= nil)

        if not isTransient then
            break
        end
        if attempt < maxAttempts then
            task.wait((0.9 * attempt) + (math.random(15, 75) / 100))
        end
    end

    if not okReq or type(res) ~= "table" then
        return false, "NETWORK_ERROR", "Unable to reach the license server. Check your internet connection and retry."
    end

    local data = (okDec and type(parsed) == "table") and parsed or {}

    if statusCode >= 500 or statusCode == 429 or statusCode == 0 or (not okDec) then
        local srvReason = tostring(data.reason or "SERVER_ERROR")
        return false, srvReason == "SERVICE_DEGRADED" and "SERVICE_DEGRADED" or "SERVER_ERROR", string.format("License server temporarily unavailable (HTTP %d). Please retry.", statusCode)
    end

    if data.valid == true then
        if type(data.offlineProof) == "string" and data.offlineProof ~= "" then
            saveVerifiedProof(key, data.offlineProof)
        end
        return true, "OK", data
    end

    local reason = tostring(data.reason or "INVALID_KEY")
    local message = tostring(data.message or "Invalid or unregistered license key. Please contact the owner.")
    return false, reason, message
end

-- ============================================================================
-- Modern Custom Modal Shell (Midnight Navy + Sky Cyan / Royal Blue + QB Logo)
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
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 13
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
    backdrop.BackgroundColor3 = Color3.fromHex("#020617")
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
    addCorner(card, 14)
    addStroke(card, opts.borderColor or COLORS.AccentCyan, 1.2, 0.45)

    local scale = Instance.new("UIScale")
    scale.Scale = 0.92
    scale.Parent = card

    -- Top accent strip
    local accentBar = Instance.new("Frame")
    accentBar.Size = UDim2.new(1, 0, 0, 3)
    accentBar.BackgroundColor3 = opts.accentColor or COLORS.AccentCyan
    accentBar.BorderSizePixel = 0
    accentBar.Parent = card

    -- Header (draggable)
    local header = Instance.new("Frame")
    header.Name = "Header"
    header.Position = UDim2.fromOffset(0, 3)
    header.Size = UDim2.new(1, 0, 0, 54)
    header.BackgroundColor3 = COLORS.Surface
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
    titleLabel.Font = Enum.Font.GothamBold
    titleLabel.Text = "QUANTUMBLOXHUB"
    titleLabel.TextColor3 = COLORS.TextPrimary
    titleLabel.TextSize = 15
    titleLabel.TextXAlignment = Enum.TextXAlignment.Left
    titleLabel.Parent = header

    local subLabel = Instance.new("TextLabel")
    subLabel.Position = UDim2.fromOffset(isCustomLogo and 52 or 18, 30)
    subLabel.Size = UDim2.new(0, 250, 0, 16)
    subLabel.BackgroundTransparency = 1
    subLabel.Font = Enum.Font.Gotham
    subLabel.Text = tostring(opts.subtitle or "Secure Access Portal")
    subLabel.TextColor3 = COLORS.TextMuted
    subLabel.TextSize = 11
    subLabel.TextXAlignment = Enum.TextXAlignment.Left
    subLabel.Parent = header

    -- Status Pill Badge
    local badge = Instance.new("TextLabel")
    badge.AnchorPoint = Vector2.new(1, 0.5)
    badge.Position = UDim2.new(1, -48, 0.5, 0)
    badge.Size = UDim2.fromOffset(opts.badgeWidth or 126, 24)
    badge.BackgroundColor3 = opts.badgeBg or COLORS.SecondaryBtn
    badge.Font = Enum.Font.GothamBold
    badge.Text = tostring(opts.badgeText or "REQUIRED")
    badge.TextColor3 = opts.badgeColor or COLORS.AccentCyan
    badge.TextSize = 10
    badge.Parent = header
    addCorner(badge, 6)
    addStroke(badge, opts.badgeColor or COLORS.AccentCyan, 1, 0.55)

    -- Close Button
    local closeBtn = Instance.new("TextButton")
    closeBtn.AnchorPoint = Vector2.new(1, 0.5)
    closeBtn.Position = UDim2.new(1, -12, 0.5, 0)
    closeBtn.Size = UDim2.fromOffset(28, 28)
    closeBtn.BackgroundColor3 = COLORS.Inset
    closeBtn.Font = Enum.Font.GothamBold
    closeBtn.Text = "✕"
    closeBtn.TextColor3 = COLORS.TextMuted
    closeBtn.TextSize = 13
    closeBtn.AutoButtonColor = false
    closeBtn.Parent = header
    addCorner(closeBtn, 7)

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
        TweenService:Create(closeBtn, TweenInfo.new(0.12), { BackgroundColor3 = COLORS.DangerBg, TextColor3 = COLORS.Danger }):Play()
    end)
    closeBtn.MouseLeave:Connect(function()
        TweenService:Create(closeBtn, TweenInfo.new(0.12), { BackgroundColor3 = COLORS.Inset, TextColor3 = COLORS.TextMuted }):Play()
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
-- 1. Modern Wrong Loader Modal (English, Proportional, Copy Info + Close)
-- ============================================================================
function License.showWrongLoaderUI(STATE, UI, info)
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
        subtitle = "Map / PlaceId Validation Failed",
        badgeText = "WRONG LOADER",
        badgeWidth = 114,
        badgeBg = COLORS.DangerBg,
        badgeColor = COLORS.Danger,
        borderColor = COLORS.Danger,
        accentColor = COLORS.Danger,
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
    alertText.Font = Enum.Font.GothamMedium
    alertText.Text = "Wrong loader used for this game/map. Please check and use the correct loader for your current map."
    alertText.TextColor3 = Color3.fromHex("#FECDD3")
    alertText.TextSize = 12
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
        { label = "EXPECTED MAP", value = string.format("%s  (PlaceId: %s)", expectedName, expectedPlaceId), color = COLORS.AccentCyan },
        { label = "CURRENT MAP", value = string.format("%s  (PlaceId: %s)", currentName, currentPlaceId), color = COLORS.TextPrimary },
        { label = "VALIDATION", value = string.format("BLOCKED • PlaceId Mismatch  •  %s", userTag), color = COLORS.Warn },
    }
    for i, r in ipairs(rows) do
        local y = 10 + (i - 1) * 32
        local lbl = Instance.new("TextLabel")
        lbl.Position = UDim2.fromOffset(14, y)
        lbl.Size = UDim2.fromOffset(106, 24)
        lbl.BackgroundTransparency = 1
        lbl.Font = Enum.Font.GothamBold
        lbl.Text = r.label
        lbl.TextColor3 = COLORS.TextDim
        lbl.TextSize = 10
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.Parent = details

        local val = Instance.new("TextLabel")
        val.Position = UDim2.fromOffset(124, y)
        val.Size = UDim2.new(1, -138, 0, 24)
        val.BackgroundTransparency = 1
        val.Font = Enum.Font.GothamMedium
        val.Text = r.value
        val.TextColor3 = r.color
        val.TextSize = 12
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
    styleButton(copyBtn, COLORS.SecondaryBtn, COLORS.SecondaryHover, COLORS.AccentCyan)
    addStroke(copyBtn, COLORS.AccentCyan, 1, 0.55)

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
    styleButton(closeBtn, COLORS.PrimaryBlue, COLORS.PrimaryHover, COLORS.TextPrimary)

    closeBtn.Activated:Connect(function()
        task.spawn(modal.close)
    end)
end

-- ============================================================================
-- 2. Modern License Gate Modal (Get License + Enter License Key -> Verify)
-- ============================================================================
function License.showGateUI(STATE, UI, WindUI, gameEntry, initialMsg, initialKey, onSuccess)
    local gameName = tostring(gameEntry and gameEntry.name or "QUANTUMBLOXHUB")
    local gameVer = tostring(gameEntry and gameEntry.version or "v1.0.0")
    local lp = Players.LocalPlayer
    local userTag = lp and ("@" .. lp.Name) or "Player"

    local modal = createModalShell(STATE, UI, {
        width = 492,
        height = 398,
        subtitle = string.format("%s (%s)  •  %s", gameName, gameVer, userTag),
        badgeText = "LICENSE REQUIRED",
        badgeWidth = 128,
        badgeBg = COLORS.SecondaryBtn,
        badgeColor = COLORS.AccentCyan,
        borderColor = COLORS.AccentCyan,
        accentColor = COLORS.AccentCyan,
    })

    -- Section 1: Enter License Key Card
    local authCard = Instance.new("Frame")
    authCard.Size = UDim2.new(1, 0, 0, 174)
    authCard.BackgroundColor3 = COLORS.Inset
    authCard.Parent = modal.body
    addCorner(authCard, 10)
    addStroke(authCard, COLORS.Border, 1, 0.1)

    local authHeading = Instance.new("TextLabel")
    authHeading.Position = UDim2.fromOffset(14, 12)
    authHeading.Size = UDim2.new(1, -28, 0, 18)
    authHeading.BackgroundTransparency = 1
    authHeading.Font = Enum.Font.GothamBold
    authHeading.Text = "ENTER LICENSE KEY"
    authHeading.TextColor3 = COLORS.AccentCyan
    authHeading.TextSize = 11
    authHeading.TextXAlignment = Enum.TextXAlignment.Left
    authHeading.Parent = authCard

    local inputWrap = Instance.new("Frame")
    inputWrap.Position = UDim2.fromOffset(14, 36)
    inputWrap.Size = UDim2.new(1, -28, 0, 40)
    inputWrap.BackgroundColor3 = COLORS.Bg
    inputWrap.Parent = authCard
    addCorner(inputWrap, 8)
    local inputStroke = addStroke(inputWrap, COLORS.Border, 1.2, 0)

    local keyBox = Instance.new("TextBox")
    keyBox.Position = UDim2.fromOffset(12, 0)
    keyBox.Size = UDim2.new(1, -24, 1, 0)
    keyBox.BackgroundTransparency = 1
    keyBox.ClearTextOnFocus = false
    keyBox.Font = Enum.Font.Code
    keyBox.PlaceholderText = "QBH-XXXX-XXXX-XXXX"
    keyBox.PlaceholderColor3 = COLORS.TextDim
    keyBox.Text = tostring(initialKey or "")
    keyBox.TextColor3 = COLORS.TextPrimary
    keyBox.TextSize = 14
    keyBox.TextXAlignment = Enum.TextXAlignment.Left
    keyBox.Parent = inputWrap

    keyBox.Focused:Connect(function()
        TweenService:Create(inputStroke, TweenInfo.new(0.14), { Color = COLORS.AccentCyan }):Play()
    end)
    keyBox.FocusLost:Connect(function()
        TweenService:Create(inputStroke, TweenInfo.new(0.14), { Color = COLORS.Border }):Play()
    end)

    local statusText = Instance.new("TextLabel")
    statusText.Position = UDim2.fromOffset(14, 82)
    statusText.Size = UDim2.new(1, -28, 0, 32)
    statusText.BackgroundTransparency = 1
    statusText.Font = Enum.Font.Gotham
    statusText.Text = tostring(initialMsg or "Enter your active license key to unlock QUANTUMBLOXHUB.")
    statusText.TextColor3 = COLORS.TextMuted
    statusText.TextSize = 11
    statusText.TextWrapped = true
    statusText.TextXAlignment = Enum.TextXAlignment.Left
    statusText.Parent = authCard

    local verifyBtn = Instance.new("TextButton")
    verifyBtn.Position = UDim2.fromOffset(14, 122)
    verifyBtn.Size = UDim2.new(1, -28, 0, 38)
    verifyBtn.Text = "Verify & Continue"
    verifyBtn.Parent = authCard
    styleButton(verifyBtn, COLORS.PrimaryBlue, COLORS.PrimaryHover, COLORS.TextPrimary)

    -- Section 2: How to Get a License Card
    local helpCard = Instance.new("Frame")
    helpCard.Position = UDim2.fromOffset(0, 186)
    helpCard.Size = UDim2.new(1, 0, 0, 128)
    helpCard.BackgroundColor3 = COLORS.Inset
    helpCard.Parent = modal.body
    addCorner(helpCard, 10)
    addStroke(helpCard, COLORS.Border, 1, 0.1)

    local helpHeading = Instance.new("TextLabel")
    helpHeading.Position = UDim2.fromOffset(14, 12)
    helpHeading.Size = UDim2.new(1, -28, 0, 18)
    helpHeading.BackgroundTransparency = 1
    helpHeading.Font = Enum.Font.GothamBold
    helpHeading.Text = "DON'T HAVE A LICENSE YET?"
    helpHeading.TextColor3 = COLORS.TextPrimary
    helpHeading.TextSize = 11
    helpHeading.TextXAlignment = Enum.TextXAlignment.Left
    helpHeading.Parent = helpCard

    local helpDesc = Instance.new("TextLabel")
    helpDesc.Position = UDim2.fromOffset(14, 34)
    helpDesc.Size = UDim2.new(1, -28, 0, 40)
    helpDesc.BackgroundTransparency = 1
    helpDesc.Font = Enum.Font.Gotham
    helpDesc.Text = "Licenses are issued exclusively by the QUANTUMBLOXHUB Owner / Developer. Contact the owner or visit the dashboard to request your key."
    helpDesc.TextColor3 = COLORS.TextMuted
    helpDesc.TextSize = 11
    helpDesc.TextWrapped = true
    helpDesc.TextXAlignment = Enum.TextXAlignment.Left
    helpDesc.Parent = helpCard

    local getBtn = Instance.new("TextButton")
    getBtn.Position = UDim2.fromOffset(14, 80)
    getBtn.Size = UDim2.new(0.62, -18, 0, 34)
    getBtn.Text = "Copy Get License Link"
    getBtn.Parent = helpCard
    styleButton(getBtn, COLORS.SecondaryBtn, COLORS.SecondaryHover, COLORS.AccentCyan)
    addStroke(getBtn, COLORS.AccentCyan, 1, 0.55)

    getBtn.Activated:Connect(function()
        if type(setclipboard) == "function" then
            pcall(setclipboard, DASHBOARD_URL)
            getBtn.Text = "Link Copied!"
            task.delay(1.8, function()
                if getBtn and getBtn.Parent then
                    getBtn.Text = "Copy Get License Link"
                end
            end)
        end
        if STATE.notify then
            STATE.notify("Get License", "Dashboard link: " .. DASHBOARD_URL, 3.5)
        end
    end)

    local clearBtn = Instance.new("TextButton")
    clearBtn.Position = UDim2.new(0.62, 4, 0, 80)
    clearBtn.Size = UDim2.new(0.38, -18, 0, 34)
    clearBtn.Text = "Reset Saved Key"
    clearBtn.Parent = helpCard
    styleButton(clearBtn, COLORS.Surface, COLORS.Border, COLORS.TextMuted)
    addStroke(clearBtn, COLORS.Border, 1, 0.2)

    clearBtn.Activated:Connect(function()
        clearSavedKey()
        keyBox.Text = ""
        statusText.Text = "Saved key cleared. Enter a new license key above."
        statusText.TextColor3 = COLORS.TextMuted
    end)

    -- Verification handler
    local verifying = false
    local function doVerify()
        if verifying then
            return
        end
        local candidate = trim(keyBox.Text)
        if isPlaceholderKey(candidate) then
            statusText.Text = "Please enter your license key first (format: QBH-XXXX-XXXX-XXXX)."
            statusText.TextColor3 = COLORS.Warn
            return
        end
        verifying = true
        verifyBtn.Text = "Verifying..."
        statusText.Text = "Connecting to QUANTUMBLOXHUB license server..."
        statusText.TextColor3 = COLORS.AccentCyan

        task.spawn(function()
            local ok, reason, metaOrMsg = License.verify(candidate)
            verifying = false
            if not STATE.alive() then
                return
            end
            if ok then
                License.applyVerifiedKey(candidate, gameEntry and gameEntry.id or nil, metaOrMsg)
                statusText.Text = "License verified! Launching " .. gameName .. "..."
                statusText.TextColor3 = COLORS.Success
                verifyBtn.Text = "Access Granted ✓"
                modal.badge.Text = "VERIFIED"
                modal.badge.TextColor3 = COLORS.Success
                modal.badge.BackgroundColor3 = COLORS.SuccessBg
                task.wait(0.35)
                modal.close()
                onSuccess(candidate, metaOrMsg)
            else
                if reason == "REVOKED" or reason == "INVALID_KEY" or reason == "UNREDEEMED" then
                    clearSavedKey()
                end
                local errText = tostring(metaOrMsg or "Invalid or unregistered license key.")
                statusText.Text = errText
                statusText.TextColor3 = COLORS.Danger
                verifyBtn.Text = "Verify & Continue"
            end
        end)
    end

    verifyBtn.Activated:Connect(doVerify)
    keyBox.FocusLost:Connect(function(enterPressed)
        if enterPressed then
            doVerify()
        end
    end)
end

-- ============================================================================
-- 3. Mandatory Verification Entrypoint
-- ============================================================================
function License.requireLicense(STATE, UI, WindUI, gameEntry, onSuccess)
    local initialKey, keySource = License.readProvidedKey()
    local headless = isHeadlessEnv()

    if initialKey ~= "" then
        local ok, reason, metaOrMsg = License.verify(initialKey)
        if not ok and (reason == "SERVER_ERROR" or reason == "SERVICE_DEGRADED" or reason == "NETWORK_ERROR") then
            if headless then
                task.wait(2.5 + (math.random(10, 80) / 100))
                ok, reason, metaOrMsg = License.verify(initialKey)
            end
            if not ok and (reason == "SERVER_ERROR" or reason == "SERVICE_DEGRADED" or reason == "NETWORK_ERROR") then
                local fallbackProof = readSavedProof(initialKey)
                if fallbackProof ~= "" then
                    warn("[QBX] License server busy/degraded (" .. tostring(reason) .. ") — continuing with cached verified license & local config fallback.")
                    License.applyVerifiedKey(initialKey, gameEntry and gameEntry.id or nil, { offlineProof = fallbackProof })
                    onSuccess(initialKey, { valid = true, degraded = true, offlineProof = fallbackProof })
                    return
                end
            end
        end
        if ok then
            License.applyVerifiedKey(initialKey, gameEntry and gameEntry.id or nil, metaOrMsg)
            onSuccess(initialKey, metaOrMsg)
            return
        end
        if reason == "REVOKED" or reason == "INVALID_KEY" or reason == "UNREDEEMED" then
            clearSavedKey()
        end
        if headless then
            warn("[QBX] Headless license verification failed (" .. tostring(reason) .. "): " .. tostring(metaOrMsg))
            return
        end
        local prefill = (keySource == "global") and initialKey or ""
        License.showGateUI(STATE, UI, WindUI, gameEntry, tostring(metaOrMsg), prefill, onSuccess)
        return
    end

    if headless then
        warn('[QBX] Headless mode: no active license key detected. Set _G.qbh_key = "QBH-XXXX-XXXX-XXXX" (redeemed at https://quantumbloxhub-dashboard.vercel.app) before running the loader.')
        return
    end

    License.showGateUI(
        STATE,
        UI,
        WindUI,
        gameEntry,
        "No active license detected. Enter your license key below or request one from the Owner / Developer.",
        "",
        onSuccess
    )
end

return License
