--[[
	QUANTUMBLOXHUB v2.0 - Unified Professional Hub
	Kompatibel dengan Executor (Android / PC) & LocalScript
	RightShift / Floating Pill = Sembunyikan / Tampilkan Hub
]]

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local MarketplaceService = game:GetService("MarketplaceService")

local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/"

local player = Players.LocalPlayer

-- Safe Parent (gethui -> CoreGui -> PlayerGui) & Single Instance Cleanup
local okHui, hui = pcall(function()
	return type(gethui) == "function" and gethui() or nil
end)
local GuiParent = (okHui and hui)
	or (pcall(function()
		local f = Instance.new("Folder", CoreGui)
		f:Destroy()
	end) and CoreGui)
	or player:WaitForChild("PlayerGui")

if GuiParent:FindFirstChild("QuantumBloxHub") then
	GuiParent.QuantumBloxHub:Destroy()
end

local Conns = {}
local ModuleCleanups = {}

------------------------------------------------------------------
-- TEMA (Termasuk alias kompatibilitas untuk modul eksternal)
------------------------------------------------------------------
local THEME = {
	-- Palet UI Baru
	Bg = Color3.fromRGB(10, 14, 26),
	Panel = Color3.fromRGB(18, 26, 45),
	Card = Color3.fromRGB(22, 32, 56),
	Stroke = Color3.fromRGB(42, 53, 80),
	Text = Color3.fromRGB(230, 235, 245),
	Muted = Color3.fromRGB(152, 163, 186),
	Accent = Color3.fromRGB(122, 162, 247),
	Active = Color3.fromRGB(34, 48, 79),

	-- Alias kompatibilitas modul v2.0 (AutoFishing, dll.)
	Surface = Color3.fromRGB(18, 26, 45),
	SurfaceHover = Color3.fromRGB(34, 48, 79),
	Border = Color3.fromRGB(42, 53, 80),
	AccentDark = Color3.fromRGB(24, 42, 76),
	SubText = Color3.fromRGB(152, 163, 186),
	Success = Color3.fromRGB(46, 160, 67),
	Danger = Color3.fromRGB(218, 54, 51),
}

local FONT = Enum.Font.GothamMedium
local FONT_BOLD = Enum.Font.GothamBold

local function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do
		o[k] = v
	end
	o.Parent = parent
	return o
end

local function round(o, r)
	return new("UICorner", { CornerRadius = UDim.new(0, r) }, o)
end

local function outline(o, color, thickness)
	return new("UIStroke", {
		Color = color or THEME.Stroke,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, o)
end

local function label(parent, text, size, color, font)
	return new("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		TextSize = size,
		TextColor3 = color or THEME.Text,
		Font = font or FONT,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, parent)
end

------------------------------------------------------------------
-- WINDOW & FLOATING PILL
------------------------------------------------------------------
local gui = new("ScreenGui", {
	Name = "QuantumBloxHub",
	ResetOnSpawn = false,
	DisplayOrder = 999999,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	IgnoreGuiInset = true,
}, GuiParent)

-- Floating Pill (untuk restore cepat di Android & PC saat di-minimize)
local pillBtn = new("TextButton", {
	Name = "FloatingPill",
	Position = UDim2.new(0, 16, 0.22, 0),
	Size = UDim2.fromOffset(124, 36),
	BackgroundColor3 = THEME.Panel,
	AutoButtonColor = false,
	Text = "QBH  ·  Open",
	TextColor3 = THEME.Accent,
	Font = FONT_BOLD,
	TextSize = 12,
	Visible = false,
	Active = true,
}, gui)
round(pillBtn, 18)
outline(pillBtn, THEME.Accent, 1.2)

local main = new("Frame", {
	Name = "Main",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(800, 468),
	BackgroundColor3 = THEME.Bg,
	BorderSizePixel = 0,
	Active = true,
}, gui)
round(main, 18)
outline(main)

-- Auto-scale responsif agar tetap muat rapi di layar Android maupun PC
local uiScale = new("UIScale", { Scale = 1 }, main)
local function updateScale()
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local vp = cam.ViewportSize
	if vp.X > 0 and vp.Y > 0 then
		local sx = (vp.X - 24) / 800
		local sy = (vp.Y - 24) / 468
		uiScale.Scale = math.clamp(math.min(1, sx, sy), 0.45, 1)
	end
end
updateScale()
if workspace.CurrentCamera then
	table.insert(Conns, workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale))
end

------------------------------------------------------------------
-- SIDEBAR
------------------------------------------------------------------
local SIDEBAR_OPEN, SIDEBAR_CLOSED = 172, 56

local sidebar = new("Frame", {
	Name = "Sidebar",
	Position = UDim2.fromOffset(10, 10),
	Size = UDim2.new(0, SIDEBAR_OPEN, 1, -20),
	BackgroundColor3 = THEME.Panel,
	ClipsDescendants = true,
	BorderSizePixel = 0,
}, main)
round(sidebar, 14)
outline(sidebar)

local logo = new("Frame", {
	Position = UDim2.fromOffset(8, 12),
	Size = UDim2.fromOffset(40, 40),
	BackgroundColor3 = THEME.Card,
	BorderSizePixel = 0,
}, sidebar)
round(logo, 10)
outline(logo, THEME.Accent)
local logoText = label(logo, "Q", 22, THEME.Accent, FONT_BOLD)
logoText.Size = UDim2.fromScale(1, 1)
logoText.TextXAlignment = Enum.TextXAlignment.Center

local brand = label(sidebar, "QUANTUM\nBLOXHUB", 12, THEME.Text, FONT_BOLD)
brand.Position = UDim2.fromOffset(56, 12)
brand.Size = UDim2.fromOffset(110, 28)

local version = label(sidebar, "v2.0", 11, THEME.Accent, FONT_BOLD)
version.Position = UDim2.fromOffset(56, 42)
version.Size = UDim2.fromOffset(110, 14)

local tabList = new("Frame", {
	Position = UDim2.fromOffset(8, 72),
	Size = UDim2.new(1, -16, 1, -140),
	BackgroundTransparency = 1,
}, sidebar)
new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, tabList)

-- Profil Pengguna di Bawah Sidebar
local profile = new("Frame", {
	Position = UDim2.new(0, 8, 1, -56),
	Size = UDim2.new(1, -16, 0, 48),
	BackgroundTransparency = 1,
}, sidebar)

local avatar = new("ImageLabel", {
	Position = UDim2.fromOffset(1, 5),
	Size = UDim2.fromOffset(38, 38),
	BackgroundColor3 = THEME.Stroke,
	BorderSizePixel = 0,
}, profile)
round(avatar, 19)
outline(avatar, THEME.Stroke)

task.spawn(function()
	local ok, img = pcall(function()
		return Players:GetUserThumbnailAsync(
			player.UserId,
			Enum.ThumbnailType.HeadShot,
			Enum.ThumbnailSize.Size100x100
		)
	end)
	if ok and avatar and avatar.Parent then
		avatar.Image = img
	end
end)

local welcome = label(profile, "Welcome,\n" .. player.DisplayName, 12, THEME.Text, FONT_BOLD)
welcome.Position = UDim2.fromOffset(46, 5)
welcome.Size = UDim2.fromOffset(110, 38)
welcome.TextTruncate = Enum.TextTruncate.AtEnd

------------------------------------------------------------------
-- AREA KANAN (Header, Konten, Footer)
------------------------------------------------------------------
local right = new("Frame", {
	Name = "Right",
	Position = UDim2.fromOffset(10 + SIDEBAR_OPEN + 10, 10),
	Size = UDim2.new(1, -(10 + SIDEBAR_OPEN + 20), 1, -20),
	BackgroundTransparency = 1,
}, main)

local header = new("Frame", {
	Name = "Header",
	Size = UDim2.new(1, 0, 0, 52),
	BackgroundColor3 = THEME.Panel,
	BorderSizePixel = 0,
}, right)
round(header, 14)
outline(header)

local collapseBtn = new("TextButton", {
	Position = UDim2.fromOffset(14, 14),
	Size = UDim2.fromOffset(24, 24),
	BackgroundTransparency = 1,
	Text = "☰",
	TextSize = 18,
	TextColor3 = THEME.Muted,
	Font = FONT,
}, header)

local title = label(header, "Fishing", 20, THEME.Text, FONT_BOLD)
title.Position = UDim2.fromOffset(48, 0)
title.Size = UDim2.new(1, -334, 1, 0)
title.TextTruncate = Enum.TextTruncate.AtEnd

local search = new("TextBox", {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -76, 0.5, 0),
	Size = UDim2.fromOffset(200, 32),
	BackgroundColor3 = THEME.Bg,
	PlaceholderText = "Search features...",
	PlaceholderColor3 = THEME.Muted,
	Text = "",
	TextColor3 = THEME.Text,
	TextSize = 12,
	Font = FONT,
	ClearTextOnFocus = false,
}, header)
round(search, 10)
outline(search, Color3.fromRGB(58, 72, 104))
new("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 10) }, search)

local minimizeBtn = new("TextButton", {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -42, 0.5, 0),
	Size = UDim2.fromOffset(26, 26),
	BackgroundColor3 = THEME.Card,
	AutoButtonColor = false,
	Text = "—",
	TextSize = 13,
	TextColor3 = THEME.Muted,
	Font = FONT_BOLD,
}, header)
round(minimizeBtn, 7)

local closeBtn = new("TextButton", {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -12, 0.5, 0),
	Size = UDim2.fromOffset(26, 26),
	BackgroundColor3 = THEME.Danger,
	AutoButtonColor = false,
	Text = "✕",
	TextSize = 12,
	TextColor3 = Color3.new(1, 1, 1),
	Font = FONT_BOLD,
}, header)
round(closeBtn, 7)

local content = new("Frame", {
	Name = "Content",
	Position = UDim2.fromOffset(0, 62),
	Size = UDim2.new(1, 0, 1, -62 - 28),
	BackgroundColor3 = THEME.Panel,
	BorderSizePixel = 0,
	ClipsDescendants = true,
}, right)
round(content, 14)
outline(content)

local gameName = "QuantumBloxHub"
task.spawn(function()
	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfo(game.PlaceId)
	end)
	if ok and type(info) == "table" and info.Name then
		gameName = info.Name
	end
end)

local footer = label(right, gameName .. "  |  Status: Active  |  60 FPS", 11, THEME.Muted)
footer.Position = UDim2.new(0, 0, 1, -24)
footer.Size = UDim2.new(1, 0, 0, 24)
footer.TextXAlignment = Enum.TextXAlignment.Center

do
	local acc, frames = 0, 0
	table.insert(Conns, RunService.Heartbeat:Connect(function(dt)
		acc += dt
		frames += 1
		if acc >= 0.5 then
			footer.Text = ("%s  |  Status: Active  |  %d FPS"):format(gameName, math.floor(frames / acc))
			acc, frames = 0, 0
		end
	end))
end

------------------------------------------------------------------
-- API: TAB, SECTION & ROW
------------------------------------------------------------------
local Hub = {}
local tabs = {}
local allSections = {}

local function selectTab(tab)
	for _, t in ipairs(tabs) do
		local active = (t == tab)
		t.page.Visible = active
		t.button.BackgroundTransparency = active and 0 or 1
		t.button.TextColor3 = active and THEME.Text or THEME.Muted
		t.stroke.Enabled = active
		t.iconStroke.Color = active and THEME.Accent or THEME.Muted
		t.iconLabel.TextColor3 = active and THEME.Accent or THEME.Muted
	end
	title.Text = tab.name
end

function Hub.AddTab(name, iconBadge)
	local button = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 40),
		BackgroundColor3 = THEME.Active,
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = name,
		TextSize = 13,
		TextColor3 = THEME.Muted,
		Font = FONT_BOLD,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = #tabs + 1,
	}, tabList)
	round(button, 10)
	new("UIPadding", { PaddingLeft = UDim.new(0, 40) }, button)
	local st = outline(button, Color3.fromRGB(74, 108, 176), 1)
	st.Enabled = false

	local icon = new("Frame", {
		Position = UDim2.new(0, -30, 0.5, -10),
		Size = UDim2.fromOffset(20, 20),
		BackgroundColor3 = THEME.Card,
		BorderSizePixel = 0,
	}, button)
	round(icon, 6)
	local iconSt = outline(icon, THEME.Muted, 1)
	local iconLbl = label(icon, iconBadge or string.sub(name, 1, 1), 11, THEME.Muted, FONT_BOLD)
	iconLbl.Size = UDim2.fromScale(1, 1)
	iconLbl.TextXAlignment = Enum.TextXAlignment.Center

	local page = new("ScrollingFrame", {
		Name = name,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = THEME.Stroke,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Visible = false,
	}, content)
	new("UIPadding", {
		PaddingTop = UDim.new(0, 12),
		PaddingBottom = UDim.new(0, 12),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
	}, page)
	new("UIListLayout", { Padding = UDim.new(0, 12), SortOrder = Enum.SortOrder.LayoutOrder }, page)

	local tab = {
		name = name,
		button = button,
		page = page,
		stroke = st,
		iconStroke = iconSt,
		iconLabel = iconLbl,
	}
	table.insert(tabs, tab)
	table.insert(Conns, button.MouseButton1Click:Connect(function()
		selectTab(tab)
	end))
	if #tabs == 1 then
		selectTab(tab)
	end
	return page
end

-- height = nil -> AutomaticSize.Y (cocok untuk modul eksternal dinamis)
function Hub.AddSection(parent, titleText, height, width)
	local isAuto = (height == nil)
	local section = new("Frame", {
		Size = width and UDim2.new(width.X.Scale, width.X.Offset, 0, isAuto and 44 or (height + 44))
			or UDim2.new(1, 0, 0, isAuto and 44 or (height + 44)),
		AutomaticSize = isAuto and Enum.AutomaticSize.Y or Enum.AutomaticSize.None,
		BackgroundColor3 = THEME.Card,
		BorderSizePixel = 0,
		ClipsDescendants = not isAuto,
	}, parent)
	round(section, 12)
	outline(section)

	local head = new("Frame", {
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundTransparency = 1,
	}, section)

	local t = label(head, titleText, 14, THEME.Text, FONT_BOLD)
	t.Position = UDim2.fromOffset(16, 0)
	t.Size = UDim2.new(1, -56, 1, 0)

	local toggle = new("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(24, 24),
		BackgroundTransparency = 1,
		Text = "^",
		TextSize = 14,
		TextColor3 = THEME.Muted,
		Font = FONT_BOLD,
	}, head)

	local divider = new("Frame", {
		Position = UDim2.fromOffset(0, 43),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = THEME.Stroke,
		BorderSizePixel = 0,
	}, section)

	local body = new("Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(0, 44),
		Size = isAuto and UDim2.new(1, 0, 0, 0) or UDim2.new(1, 0, 1, -44),
		AutomaticSize = isAuto and Enum.AutomaticSize.Y or Enum.AutomaticSize.None,
		BackgroundTransparency = 1,
	}, section)

	local open = true
	table.insert(Conns, toggle.MouseButton1Click:Connect(function()
		open = not open
		toggle.Text = open and "^" or "v"
		body.Visible = open
		divider.Visible = open
		if isAuto then
			section.AutomaticSize = open and Enum.AutomaticSize.Y or Enum.AutomaticSize.None
			section.Size = UDim2.new(section.Size.X.Scale, section.Size.X.Offset, 0, 44)
		else
			section.Size = UDim2.new(section.Size.X.Scale, section.Size.X.Offset, 0, open and (height + 44) or 44)
		end
	end))

	table.insert(allSections, {
		section = section,
		body = body,
		title = titleText,
	})

	return body
end

function Hub.AddRow(parent, height)
	local row = new("Frame", {
		Size = UDim2.new(1, 0, 0, height + 44),
		BackgroundTransparency = 1,
	}, parent)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, row)
	return row
end

------------------------------------------------------------------
-- LOADER MODUL EKSTERNAL
------------------------------------------------------------------
local activeFishingCleanup = nil

local function LoadModuleIntoContainer(relPath, targetContainer, isFishing)
	for _, child in ipairs(targetContainer:GetChildren()) do
		child:Destroy()
	end

	new("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 12),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
	}, targetContainer)

	local statusLbl = label(targetContainer, "Memuat " .. relPath .. "...", 12, THEME.Accent, FONT_BOLD)
	statusLbl.Size = UDim2.new(1, 0, 0, 28)

	task.spawn(function()
		local url = BASE_URL .. relPath .. "?t=" .. tostring(os.time())
		local ok, code = pcall(function()
			return game:HttpGet(url)
		end)
		if not ok or type(code) ~= "string" or #code == 0 then
			statusLbl.Text = "Gagal mengunduh: " .. relPath
			statusLbl.TextColor3 = THEME.Danger
			return
		end

		local fn, err = loadstring(code, "@" .. relPath)
		if not fn then
			statusLbl.Text = "Syntax error: " .. tostring(err)
			statusLbl.TextColor3 = THEME.Danger
			return
		end

		local okMod, mod = pcall(fn)
		if okMod and type(mod) == "table" and type(mod.Mount) == "function" then
			statusLbl:Destroy()
			local cleanupFn = mod.Mount(targetContainer, THEME, gui)
			if type(cleanupFn) == "function" then
				table.insert(ModuleCleanups, cleanupFn)
				if isFishing then
					activeFishingCleanup = cleanupFn
				end
			end
		else
			statusLbl.Text = "Modul dimuat (format lama)."
			statusLbl.TextColor3 = THEME.Muted
		end
	end)
end

------------------------------------------------------------------
-- PEMBUATAN TAB & PENEMPATAN FITUR
------------------------------------------------------------------
local PageFishing = Hub.AddTab("Fishing", "F")
local PageBFG = Hub.AddTab("Auto BFG", "B")
local PageSystem = Hub.AddTab("System", "S")

-- 1. TAB FISHING (Memuat modules/AutoFishing.lua)
local fishingBody = Hub.AddSection(PageFishing, "Auto Fishing", nil)
LoadModuleIntoContainer("modules/AutoFishing.lua", fishingBody, true)

-- 2. TAB AUTO BFG (Slot Modul Siap Pakai)
local bfgBody = Hub.AddSection(PageBFG, "Auto BFG Module", 124)
new("UIPadding", {
	PaddingTop = UDim.new(0, 12),
	PaddingBottom = UDim.new(0, 12),
	PaddingLeft = UDim.new(0, 16),
	PaddingRight = UDim.new(0, 16),
}, bfgBody)

local bfgBadge = new("TextLabel", {
	Size = UDim2.fromOffset(105, 22),
	BackgroundColor3 = THEME.AccentDark,
	Text = "SLOT READY",
	TextColor3 = THEME.Accent,
	Font = FONT_BOLD,
	TextSize = 10,
}, bfgBody)
round(bfgBadge, 6)

local bfgDesc = label(
	bfgBody,
	"Slot modul siap digunakan. Tambahkan file modules/AutoBFG.lua di repository untuk mengaktifkan fitur ini.",
	12,
	THEME.Muted,
	FONT
)
bfgDesc.Position = UDim2.fromOffset(0, 30)
bfgDesc.Size = UDim2.new(1, 0, 0, 36)
bfgDesc.TextWrapped = true
bfgDesc.TextYAlignment = Enum.TextYAlignment.Top

local loadBfgBtn = new("TextButton", {
	Position = UDim2.fromOffset(0, 72),
	Size = UDim2.fromOffset(165, 30),
	BackgroundColor3 = THEME.Active,
	AutoButtonColor = false,
	Text = "Muat modules/AutoBFG.lua",
	TextColor3 = THEME.Text,
	Font = FONT_BOLD,
	TextSize = 11,
}, bfgBody)
round(loadBfgBtn, 8)
outline(loadBfgBtn, THEME.Accent)

table.insert(Conns, loadBfgBtn.MouseButton1Click:Connect(function()
	bfgBody.Parent.AutomaticSize = Enum.AutomaticSize.Y
	bfgBody.AutomaticSize = Enum.AutomaticSize.Y
	bfgBody.Size = UDim2.new(1, 0, 0, 0)
	LoadModuleIntoContainer("modules/AutoBFG.lua", bfgBody, false)
end))

-- 3. TAB SYSTEM (Info Hub, Tips Kontrol, & Aksi Cepat)
local sysInfoBody = Hub.AddSection(PageSystem, "QUANTUMBLOXHUB v2.0 — Informasi Sistem", 112)
new("UIPadding", {
	PaddingTop = UDim.new(0, 12),
	PaddingBottom = UDim.new(0, 12),
	PaddingLeft = UDim.new(0, 16),
	PaddingRight = UDim.new(0, 16),
}, sysInfoBody)

local sysDetails = label(
	sysInfoBody,
	"Author    : Raihannn02\nPlatform  : Android & PC Luau\nStatus     : Connected & Active\nRepo       : Raihannn02/QUANTUMBLOXHUB",
	12,
	THEME.Text,
	FONT
)
sysDetails.Size = UDim2.fromScale(1, 1)
sysDetails.TextYAlignment = Enum.TextYAlignment.Top

local sysRow = Hub.AddRow(PageSystem, 110)

local tipsBody = Hub.AddSection(sysRow, "Panduan Kontrol", 110, UDim2.new(0.5, -6, 0, 0))
new("UIPadding", {
	PaddingTop = UDim.new(0, 10),
	PaddingBottom = UDim.new(0, 10),
	PaddingLeft = UDim.new(0, 14),
	PaddingRight = UDim.new(0, 14),
}, tipsBody)
local tipsLbl = label(
	tipsBody,
	"• Tekan [—] untuk mengecilkan Hub menjadi tombol melayang.\n• Tekan [☰] untuk melipat sidebar.\n• Tekan [RightShift] di PC untuk buka/tutup cepat.",
	11,
	THEME.Muted,
	FONT
)
tipsLbl.Size = UDim2.fromScale(1, 1)
tipsLbl.TextWrapped = true
tipsLbl.TextYAlignment = Enum.TextYAlignment.Top

local actionBody = Hub.AddSection(sysRow, "Aksi Cepat", 110, UDim2.new(0.5, -6, 0, 0))
new("UIPadding", {
	PaddingTop = UDim.new(0, 12),
	PaddingBottom = UDim.new(0, 12),
	PaddingLeft = UDim.new(0, 14),
	PaddingRight = UDim.new(0, 14),
}, actionBody)

local reloadFishBtn = new("TextButton", {
	Size = UDim2.new(1, 0, 0, 34),
	BackgroundColor3 = THEME.Active,
	AutoButtonColor = false,
	Text = "Reload Auto Fishing",
	TextColor3 = THEME.Accent,
	Font = FONT_BOLD,
	TextSize = 12,
}, actionBody)
round(reloadFishBtn, 8)
outline(reloadFishBtn, THEME.Accent)

local unloadBtn = new("TextButton", {
	Position = UDim2.fromOffset(0, 44),
	Size = UDim2.new(1, 0, 0, 34),
	BackgroundColor3 = THEME.Danger,
	AutoButtonColor = false,
	Text = "Tutup & Unload Hub",
	TextColor3 = Color3.new(1, 1, 1),
	Font = FONT_BOLD,
	TextSize = 12,
}, actionBody)
round(unloadBtn, 8)

table.insert(Conns, reloadFishBtn.MouseButton1Click:Connect(function()
	if type(activeFishingCleanup) == "function" then
		pcall(activeFishingCleanup)
		activeFishingCleanup = nil
	end
	LoadModuleIntoContainer("modules/AutoFishing.lua", fishingBody, true)
	selectTab(tabs[1])
end))

------------------------------------------------------------------
-- FITUR PENCARIAN (SEARCH BAR)
------------------------------------------------------------------
table.insert(Conns, search:GetPropertyChangedSignal("Text"):Connect(function()
	local q = string.lower(search.Text)
	for _, item in ipairs(allSections) do
		if q == "" then
			item.section.Visible = true
		else
			local match = string.find(string.lower(item.title), q, 1, true) ~= nil
			if not match then
				for _, desc in ipairs(item.body:GetDescendants()) do
					if (desc:IsA("TextLabel") or desc:IsA("TextButton")) and desc.Text then
						if string.find(string.lower(desc.Text), q, 1, true) then
							match = true
							break
						end
					end
				end
			end
			item.section.Visible = match
		end
	end
end))

------------------------------------------------------------------
-- KONTROL WINDOW: Collapse Sidebar, Minimize/Pill, Close, Drag
------------------------------------------------------------------
local collapsed = false
table.insert(Conns, collapseBtn.MouseButton1Click:Connect(function()
	collapsed = not collapsed
	local w = collapsed and SIDEBAR_CLOSED or SIDEBAR_OPEN
	local info = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(sidebar, info, { Size = UDim2.new(0, w, 1, -20) }):Play()
	TweenService:Create(right, info, {
		Position = UDim2.fromOffset(10 + w + 10, 10),
		Size = UDim2.new(1, -(10 + w + 20), 1, -20),
	}):Play()
end))

local function setMinimized(minimized)
	main.Visible = not minimized
	pillBtn.Visible = minimized
end

table.insert(Conns, minimizeBtn.MouseButton1Click:Connect(function()
	setMinimized(true)
end))

table.insert(Conns, pillBtn.MouseButton1Click:Connect(function()
	setMinimized(false)
end))

table.insert(Conns, UIS.InputBegan:Connect(function(input, processed)
	if not processed and input.KeyCode == Enum.KeyCode.RightShift then
		setMinimized(main.Visible)
	end
end))

local function DestroyHub()
	for _, fn in ipairs(ModuleCleanups) do
		pcall(fn)
	end
	for _, c in ipairs(Conns) do
		pcall(function()
			c:Disconnect()
		end)
	end
	gui:Destroy()
end

table.insert(Conns, closeBtn.MouseButton1Click:Connect(DestroyHub))
table.insert(Conns, unloadBtn.MouseButton1Click:Connect(DestroyHub))

local function MakeDraggable(handle, target)
	local dragging, dragStart, startPos = false, nil, nil
	table.insert(Conns, handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = target.Position
		end
	end))
	table.insert(Conns, UIS.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local d = input.Position - dragStart
			target.Position = UDim2.new(
				startPos.X.Scale, startPos.X.Offset + d.X,
				startPos.Y.Scale, startPos.Y.Offset + d.Y
			)
		end
	end))
	table.insert(Conns, UIS.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))
end

MakeDraggable(header, main)
MakeDraggable(pillBtn, pillBtn)

return Hub
