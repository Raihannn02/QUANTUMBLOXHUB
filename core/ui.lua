--[[
    QUANTUMBLOXHUB — Shared UI Core (WindUI, Theme, Logo, Common Settings)
    Digunakan bersama oleh router dan semua modul game agar tampilan konsisten
    tanpa duplikasi kode.
]]

local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")

local UI = {}

UI.LOGO_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/assets/logo.png"
UI.WINDUI_URL = "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"

function UI.loadWindUI()
    local WindUI = loadstring(game:HttpGet(UI.WINDUI_URL))()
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
    return WindUI
end

function UI.loadHubLogo()
    if UI._cachedLogo ~= nil then
        return UI._cachedLogo, UI._cachedLogoIsCustom == true
    end
    if type(getcustomasset) ~= "function" then
        UI._cachedLogo, UI._cachedLogoIsCustom = "fish", false
        return "fish", false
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
    if type(isfile) == "function" and not isfile(filename) and type(writefile) == "function" and not UI._logoFetchTried then
        UI._logoFetchTried = true
        local ok, data = pcall(function()
            return game:HttpGet(UI.LOGO_URL)
        end)
        if ok and type(data) == "string" and #data > 100 and data:sub(1, 4) == "\137PNG" then
            pcall(writefile, filename, data)
        end
    end
    if type(isfile) == "function" and isfile(filename) then
        local ok, asset = pcall(getcustomasset, filename)
        if ok and type(asset) == "string" and asset ~= "" then
            UI._cachedLogo, UI._cachedLogoIsCustom = asset, true
            return asset, true
        end
    end
    UI._cachedLogo, UI._cachedLogoIsCustom = "fish", false
    return "fish", false
end

-- WindUI hanya menerima rbxassetid:// / nama Lucide di opsi Icon dan mewarnai icon
-- dengan Theme.Icon (biru muda). Fungsi ini menempelkan logo asli user (getcustomasset)
-- langsung ke ImageLabel di sebelah judul QUANTUMBLOXHUB tanpa tint warna.
function UI.applyTopbarLogo(STATE, titleText, logoAsset)
    if type(logoAsset) ~= "string" or logoAsset == "" or logoAsset == "fish" then
        return
    end
    titleText = titleText or "QUANTUMBLOXHUB"

    local function patchAll()
        local roots = { game:GetService("CoreGui") }
        if type(gethui) == "function" then
            local ok, hui = pcall(gethui)
            if ok and hui then
                table.insert(roots, hui)
            end
        end

        local imgs = {}
        for _, root in ipairs(roots) do
            for _, v in ipairs(root:GetDescendants()) do
                if v:IsA("TextLabel") and v.Text == titleText then
                    local left = v.Parent and v.Parent.Parent
                    if left then
                        for _, c in ipairs(left:GetDescendants()) do
                            if c:IsA("ImageLabel") then
                                c.Image = logoAsset
                                c.ImageColor3 = Color3.new(1, 1, 1)
                                c.ImageTransparency = 0
                                c.ScaleType = Enum.ScaleType.Fit
                                if c.Parent and c.Parent:IsA("Frame") then
                                    c.Parent.Size = UDim2.fromOffset(26, 26)
                                    if c.Parent.Parent and c.Parent.Parent:IsA("Frame") and c.Parent.Parent ~= left then
                                        c.Parent.Parent.Size = UDim2.fromOffset(26, 26)
                                    end
                                end
                                table.insert(imgs, c)
                            end
                        end
                    end
                end
            end
        end
        return imgs
    end

    task.defer(function()
        local imgs = {}
        for _ = 1, 20 do
            if not STATE.alive() then
                return
            end
            imgs = patchAll()
            if #imgs > 0 then
                break
            end
            task.wait(0.05)
        end
        if STATE.alive() then
            for _, img in ipairs(imgs) do
                STATE.connect(img:GetPropertyChangedSignal("ImageColor3"), function()
                    if STATE.alive() and img.Image == logoAsset and img.ImageColor3 ~= Color3.new(1, 1, 1) then
                        img.ImageColor3 = Color3.new(1, 1, 1)
                    end
                end)
                STATE.connect(img:GetPropertyChangedSignal("Image"), function()
                    if STATE.alive() and img.Image ~= logoAsset then
                        img.Image = logoAsset
                        img.ImageColor3 = Color3.new(1, 1, 1)
                    end
                end)
            end
        end
    end)
end

function UI.attachNotify(STATE, WindUI)
    STATE.notify = function(title, content, duration)
        pcall(function()
            if WindUI then
                WindUI:Notify({
                    Title = title,
                    Content = content,
                    Duration = duration or 2,
                })
            end
        end)
    end
end

function UI.createWindow(STATE, WindUI, opts)
    opts = opts or {}
    if STATE.window and STATE.window.Destroy then
        pcall(function() STATE.window:Destroy() end)
        STATE.window = nil
    end

    local author = opts.author or "QUANTUMBLOXHUB"
    if opts.version and not author:find(opts.version, 1, true) then
        author = author .. "  •  " .. opts.version
    end

    local logoAsset, isCustomLogo = UI.loadHubLogo()
    local titleText = opts.title or "QUANTUMBLOXHUB"

    local Window = WindUI:CreateWindow({
        Title = titleText,
        Icon = opts.icon or (isCustomLogo and "fish" or logoAsset),
        Author = author,
        Folder = "QUANTUMBLOXHUB",
        Size = opts.size or UDim2.fromOffset(620, 480),
        Theme = "QuantumBlue",
        ToggleKey = opts.toggleKey or Enum.KeyCode.RightShift,
        Topbar = { Height = 52, ButtonsType = "Default" },
        User = { Enabled = true, Anonymous = false },
    })

    if isCustomLogo and not opts.icon then
        UI.applyTopbarLogo(STATE, titleText, logoAsset)
    end

    STATE.window = Window
    return Window
end

-- Menambahkan kontrol Settings umum (Hide Players, Potato Mode, FPS Boost, Theme, Keybind)
function UI.attachCommonSettings(TabSettings, Window, STATE, cfg)
    local LocalPlayer = Players.LocalPlayer
    cfg.hidePlayers = cfg.hidePlayers == true
    cfg.potato = cfg.potato == true
    cfg.boostFps = cfg.boostFps == true

    TabSettings:Section({ Title = "Performance & Visuals", Icon = "cpu" })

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
            pcall(function() conn:Disconnect() end)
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
                local conn = STATE.connect(player.CharacterAdded, function()
                    task.defer(applyHide, player)
                end)
                table.insert(hiddenConnections, conn)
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

    local savedQuality = nil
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

    STATE.onCleanup(function()
        for _, conn in ipairs(hiddenConnections) do
            pcall(function() conn:Disconnect() end)
        end
        hiddenConnections = {}
    end)
end

return UI
