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

-- Safe Parent & Single Instance Cleanup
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
-- TEMA
------------------------------------------------------------------
local THEME = {
	Bg = Color3.fromRGB(10, 14, 26),
	Panel = Color3.fromRGB(18, 26, 45),
	Card = Color3.fromRGB(22, 32, 56),
	Input = Color3.fromRGB(14, 20, 36),
	Stroke = Color3.fromRGB(42, 53, 80),
	Text = Color3.fromRGB(230, 235, 245),
	Muted = Color3.fromRGB(152, 163, 186),
	Accent = Color3.fromRGB(122, 162, 247),
	Active = Color3.fromRGB(34, 48, 79),

	-- Alias kompatibilitas modul lama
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
-- API: TAB, SECTION, ROW & KOMPONEN UI STANDAR
------------------------------------------------------------------
local Hub = {
	Theme = THEME,
	Conns = Conns,
}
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

-- Card auto-height dengan UIListLayout bawaan (direkomendasikan untuk semua modul)
function Hub.CreateCard(parent, titleText, width)
	local section = new("Frame", {
		Size = width and UDim2.new(width.X.Scale, width.X.Offset, 0, 44) or UDim2.new(1, 0, 0, 44),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = THEME.Card,
		BorderSizePixel = 0,
	}, parent)
	round(section, 12)
	outline(section)

	local head = new("Frame", {
		Size = UDim2.new(1, 0, 0, 42),
		BackgroundTransparency = 1,
	}, section)

	local t = label(head, titleText, 13, THEME.Text, FONT_BOLD)
	t.Position = UDim2.fromOffset(14, 0)
	t.Size = UDim2.new(1, -48, 1, 0)

	local toggle = new("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(24, 24),
		BackgroundTransparency = 1,
		Text = "^",
		TextSize = 14,
		TextColor3 = THEME.Muted,
		Font = FONT_BOLD,
	}, head)

	local divider = new("Frame", {
		Position = UDim2.fromOffset(0, 41),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = THEME.Stroke,
		BorderSizePixel = 0,
	}, section)

	local body = new("Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(0, 42),
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
	}, section)

	new("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 12),
		PaddingLeft = UDim.new(0, 14),
		PaddingRight = UDim.new(0, 14),
	}, body)

	new("UIListLayout", {
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, body)

	local open = true
	table.insert(Conns, toggle.MouseButton1Click:Connect(function()
		open = not open
		toggle.Text = open and "^" or "v"
		body.Visible = open
		divider.Visible = open
		section.AutomaticSize = open and Enum.AutomaticSize.Y or Enum.AutomaticSize.None
		section.Size = UDim2.new(section.Size.X.Scale, section.Size.X.Offset, 0, 42)
	end))

	table.insert(allSections, {
		section = section,
		body = body,
		title = titleText,
	})

	return body, section
end

function Hub.AddSection(parent, titleText, height, width)
	if height == nil then
		return Hub.CreateCard(parent, titleText, width)
	end

	local section = new("Frame", {
		Size = width and UDim2.new(width.X.Scale, width.X.Offset, 0, height + 44)
			or UDim2.new(1, 0, 0, height + 44),
		BackgroundColor3 = THEME.Card,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, parent)
	round(section, 12)
	outline(section)

	local head = new("Frame", { Size = UDim2.new(1, 0, 0, 44), BackgroundTransparency = 1 }, section)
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
		Size = UDim2.new(1, 0, 1, -44),
		BackgroundTransparency = 1,
	}, section)

	local open = true
	table.insert(Conns, toggle.MouseButton1Click:Connect(function()
		open = not open
		toggle.Text = open and "^" or "v"
		body.Visible = open
		divider.Visible = open
		section.Size = UDim2.new(section.Size.X.Scale, section.Size.X.Offset, 0, open and (height + 44) or 44)
	end))

	table.insert(allSections, {
		section = section,
		body = body,
		title = titleText,
	})

	return body, section
end

function Hub.AddRow(parent, height)
	local isAuto = (height == nil)
	local row = new("Frame", {
		Size = UDim2.new(1, 0, 0, isAuto and 0 or (height + 44)),
		AutomaticSize = isAuto and Enum.AutomaticSize.Y or Enum.AutomaticSize.None,
		BackgroundTransparency = 1,
	}, parent)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, row)
	return row
end

-- Komponen 1: Status Telemetry Grid
function Hub.AddStatusGrid(body, statsList)
	local grid = new("Frame", {
		Size = UDim2.new(1, 0, 0, 48),
		BackgroundTransparency = 1,
	}, body)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, grid)

	local count = #statsList
	local valueLabels = {}

	for i, item in ipairs(statsList) do
		local box = new("Frame", {
			Size = UDim2.new(1 / count, -math.floor((8 * (count - 1)) / count), 1, 0),
			BackgroundColor3 = THEME.Input,
			BorderSizePixel = 0,
			LayoutOrder = i,
		}, grid)
		round(box, 8)
		outline(box, THEME.Stroke)

		local kLbl = label(box, item.label, 10, THEME.Muted, FONT)
		kLbl.Position = UDim2.fromOffset(10, 6)
		kLbl.Size = UDim2.new(1, -20, 0, 14)

		local vLbl = label(box, item.value or "-", 13, item.color or THEME.Text, FONT_BOLD)
		vLbl.Position = UDim2.fromOffset(10, 22)
		vLbl.Size = UDim2.new(1, -20, 0, 20)
		vLbl.TextTruncate = Enum.TextTruncate.AtEnd

		valueLabels[i] = vLbl
	end

	return {
		Set = function(_, idx, text, color)
			local lbl = valueLabels[idx]
			if lbl then
				lbl.Text = tostring(text)
				if color then
					lbl.TextColor3 = color
				end
			end
		end,
	}
end

-- Komponen 2: Toggle Switch
function Hub.AddToggle(body, text, desc, default, callback)
	local hasDesc = (desc ~= nil and desc ~= "")
	local row = new("TextButton", {
		Size = UDim2.new(1, 0, 0, hasDesc and 46 or 34),
		BackgroundColor3 = THEME.Input,
		AutoButtonColor = false,
		Text = "",
	}, body)
	round(row, 8)
	outline(row, THEME.Stroke)

	local tLbl = label(row, text, 12, THEME.Text, FONT_BOLD)
	tLbl.Position = UDim2.fromOffset(12, hasDesc and 6 or 0)
	tLbl.Size = UDim2.new(1, -66, 0, hasDesc and 18 or 34)

	if hasDesc then
		local dLbl = label(row, desc, 10, THEME.Muted, FONT)
		dLbl.Position = UDim2.fromOffset(12, 24)
		dLbl.Size = UDim2.new(1, -66, 0, 16)
		dLbl.TextTruncate = Enum.TextTruncate.AtEnd
	end

	local track = new("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(38, 20),
		BackgroundColor3 = THEME.Stroke,
		BorderSizePixel = 0,
	}, row)
	round(track, 10)

	local knob = new("Frame", {
		Position = UDim2.fromOffset(3, 3),
		Size = UDim2.fromOffset(14, 14),
		BackgroundColor3 = THEME.Text,
		BorderSizePixel = 0,
	}, track)
	round(knob, 7)

	local state = (default == true)
	local function render(instant)
		local goalTrack = { BackgroundColor3 = state and THEME.Accent or THEME.Stroke }
		local goalKnob = { Position = state and UDim2.fromOffset(21, 3) or UDim2.fromOffset(3, 3) }
		if instant then
			track.BackgroundColor3 = goalTrack.BackgroundColor3
			knob.Position = goalKnob.Position
		else
			TweenService:Create(track, TweenInfo.new(0.16), goalTrack):Play()
			TweenService:Create(knob, TweenInfo.new(0.16), goalKnob):Play()
		end
	end
	render(true)

	local function setState(val, silent)
		state = (val == true)
		render(false)
		if not silent and type(callback) == "function" then
			task.spawn(callback, state)
		end
	end

	table.insert(Conns, row.MouseButton1Click:Connect(function()
		setState(not state, false)
	end))

	return {
		Set = function(_, v) setState(v, false) end,
		Get = function() return state end,
	}
end

-- Komponen 3: Slider (Support Touch Android & Mouse PC)
function Hub.AddSlider(body, text, minVal, maxVal, defaultVal, suffix, callback)
	local box = new("Frame", {
		Size = UDim2.new(1, 0, 0, 48),
		BackgroundColor3 = THEME.Input,
		BorderSizePixel = 0,
	}, body)
	round(box, 8)
	outline(box, THEME.Stroke)

	local tLbl = label(box, text, 12, THEME.Text, FONT_BOLD)
	tLbl.Position = UDim2.fromOffset(12, 6)
	tLbl.Size = UDim2.new(1, -80, 0, 18)

	local valLbl = label(box, "", 12, THEME.Accent, FONT_BOLD)
	valLbl.Position = UDim2.new(1, -76, 0, 6)
	valLbl.Size = UDim2.fromOffset(64, 18)
	valLbl.TextXAlignment = Enum.TextXAlignment.Right

	local hitArea = new("TextButton", {
		Position = UDim2.fromOffset(12, 26),
		Size = UDim2.new(1, -24, 0, 16),
		BackgroundTransparency = 1,
		Text = "",
	}, box)

	local track = new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.new(1, 0, 0, 5),
		BackgroundColor3 = THEME.Stroke,
		BorderSizePixel = 0,
	}, hitArea)
	round(track, 3)

	local fill = new("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = THEME.Accent,
		BorderSizePixel = 0,
	}, track)
	round(fill, 3)

	local knob = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(12, 12),
		BackgroundColor3 = THEME.Text,
		BorderSizePixel = 0,
	}, track)
	round(knob, 6)

	local current = math.clamp(defaultVal or minVal, minVal, maxVal)
	local isFloat = (minVal % 1 ~= 0) or (maxVal % 1 ~= 0) or ((defaultVal or 0) % 1 ~= 0)

	local function updateVisual(val, fireCb)
		if isFloat then
			current = math.floor(val * 100 + 0.5) / 100
		else
			current = math.floor(val + 0.5)
		end
		current = math.clamp(current, minVal, maxVal)
		local alpha = (maxVal > minVal) and ((current - minVal) / (maxVal - minVal)) or 0
		fill.Size = UDim2.fromScale(alpha, 1)
		knob.Position = UDim2.fromScale(alpha, 0.5)
		valLbl.Text = tostring(current) .. (suffix or "")
		if fireCb and type(callback) == "function" then
			task.spawn(callback, current)
		end
	end
	updateVisual(current, false)

	local dragging = false
	local function applyInput(posX)
		local absX = track.AbsolutePosition.X
		local absW = track.AbsoluteSize.X
		if absW > 0 then
			local alpha = math.clamp((posX - absX) / absW, 0, 1)
			updateVisual(minVal + (maxVal - minVal) * alpha, true)
		end
	end

	table.insert(Conns, hitArea.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			applyInput(i.Position.X)
		end
	end))
	table.insert(Conns, UIS.InputChanged:Connect(function(i)
		if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
			applyInput(i.Position.X)
		end
	end))
	table.insert(Conns, UIS.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))

	return {
		Set = function(_, v) updateVisual(v, true) end,
		Get = function() return current end,
	}
end

-- Komponen 4: Dropdown Selector
function Hub.AddDropdown(body, text, options, defaultVal, callback)
	local wrap = new("Frame", {
		Size = UDim2.new(1, 0, 0, 34),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = THEME.Input,
		BorderSizePixel = 0,
	}, body)
	round(wrap, 8)
	outline(wrap, THEME.Stroke)

	local btn = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		Text = "",
	}, wrap)

	local tLbl = label(btn, text, 12, THEME.Text, FONT_BOLD)
	tLbl.Position = UDim2.fromOffset(12, 0)
	tLbl.Size = UDim2.new(0.55, 0, 1, 0)

	local selected = defaultVal or options[1] or "-"
	local selLbl = label(btn, selected .. "  v", 11, THEME.Accent, FONT_BOLD)
	selLbl.Position = UDim2.new(0.55, 0, 0, 0)
	selLbl.Size = UDim2.new(0.45, -12, 1, 0)
	selLbl.TextXAlignment = Enum.TextXAlignment.Right

	local listFrame = new("Frame", {
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Visible = false,
	}, wrap)
	new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }, listFrame)
	new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, listFrame)

	local expanded = false
	for idx, opt in ipairs(options) do
		local optBtn = new("TextButton", {
			Size = UDim2.new(1, 0, 0, 26),
			BackgroundColor3 = THEME.Card,
			AutoButtonColor = false,
			Text = "  " .. tostring(opt),
			TextColor3 = THEME.Text,
			Font = FONT,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			LayoutOrder = idx,
		}, listFrame)
		round(optBtn, 6)

		table.insert(Conns, optBtn.MouseButton1Click:Connect(function()
			selected = opt
			expanded = false
			listFrame.Visible = false
			selLbl.Text = tostring(selected) .. "  v"
			if type(callback) == "function" then
				task.spawn(callback, selected)
			end
		end))
	end

	table.insert(Conns, btn.MouseButton1Click:Connect(function()
		expanded = not expanded
		listFrame.Visible = expanded
		selLbl.Text = tostring(selected) .. (expanded and "  ^" or "  v")
	end))

	return {
		Get = function() return selected end,
		Set = function(_, v)
			selected = v
			selLbl.Text = tostring(selected) .. (expanded and "  ^" or "  v")
		end,
	}
end

-- Komponen 5: Action Button
function Hub.AddButton(body, text, style, callback)
	local isDanger = (style == "danger")
	local btn = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundColor3 = isDanger and THEME.Danger or THEME.Active,
		AutoButtonColor = false,
		Text = text,
		TextColor3 = isDanger and Color3.new(1, 1, 1) or THEME.Accent,
		Font = FONT_BOLD,
		TextSize = 12,
	}, body)
	round(btn, 8)
	if not isDanger then
		outline(btn, THEME.Accent)
	end

	table.insert(Conns, btn.MouseButton1Click:Connect(function()
		if type(callback) == "function" then
			task.spawn(callback)
		end
	end))
	return btn
end

------------------------------------------------------------------
-- LOADER MODUL EKSTERNAL
------------------------------------------------------------------
local activeFishingCleanup = nil

-- Muat modul Lua tambahan dari repo (database/maps.lua, modules/MapInspector.lua)
local function FetchLuaModule(relPath)
	local ok, code = pcall(function()
		return game:HttpGet(BASE_URL .. relPath .. "?t=" .. tostring(os.time()))
	end)
	if not ok or type(code) ~= "string" or #code == 0 then
		return nil
	end
	local fn, err = loadstring(code, "@" .. relPath)
	if not fn then
		warn("[QUANTUMBLOXHUB] Syntax error on " .. relPath .. ": " .. tostring(err))
		return nil
	end
	local okMod, mod = pcall(fn)
	if okMod and type(mod) == "table" then
		return mod
	end
	return nil
end

local function LoadModuleIntoPage(relPath, targetPage, isFishing, deps)
	-- Bersihkan isi halaman lama kecuali UIPadding & UIListLayout
	for _, child in ipairs(targetPage:GetChildren()) do
		if not child:IsA("UIPadding") and not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	for i = #allSections, 1, -1 do
		if not allSections[i].section or not allSections[i].section.Parent then
			table.remove(allSections, i)
		end
	end

	local statusCard = Hub.CreateCard(targetPage, "Loading Module")
	local statusLbl = label(statusCard, "Mengunduh " .. relPath .. "...", 12, THEME.Accent, FONT_BOLD)
	statusLbl.Size = UDim2.new(1, 0, 0, 24)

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
			statusCard.Parent:Destroy()
			for i = #allSections, 1, -1 do
				if not allSections[i].section or not allSections[i].section.Parent then
					table.remove(allSections, i)
				end
			end

			-- Kirim targetPage penuh & objek Hub agar modul bisa membuat banyak card terpisah
			local cleanupFn = mod.Mount(targetPage, THEME, gui, Hub, deps)
			if type(cleanupFn) == "function" then
				table.insert(ModuleCleanups, cleanupFn)
				if isFishing then
					activeFishingCleanup = cleanupFn
				end
			end
		else
			statusLbl.Text = "Modul dimuat (format tidak dikenali)."
			statusLbl.TextColor3 = THEME.Muted
		end
	end)
end

------------------------------------------------------------------
-- TAB & PENEMPATAN FITUR
------------------------------------------------------------------
local PageFishing = Hub.AddTab("Fishing", "F")
local PageBFG = Hub.AddTab("Auto BFG", "B")
local PageSystem = Hub.AddTab("System", "S")

-- 1. TAB FISHING (Memuat database/maps.lua + modules/MapInspector.lua sebagai
--    dependensi, lalu modules/AutoFishing.lua ke PageFishing)
local function LoadFishing()
	local deps = {}
	local mapsLib = FetchLuaModule("database/maps.lua")
	if mapsLib then
		deps.MapsLib = mapsLib
	end
	local inspector = FetchLuaModule("modules/MapInspector.lua")
	if inspector then
		deps.MapInspector = inspector
	end
	LoadModuleIntoPage("modules/AutoFishing.lua", PageFishing, true, deps)
end

LoadFishing()

-- 2. TAB AUTO BFG
local bfgBody = Hub.CreateCard(PageBFG, "Auto BFG Module")
local bfgDesc = label(
	bfgBody,
	"Slot modul siap digunakan. Tambahkan file modules/AutoBFG.lua di repository untuk mengaktifkan fitur ini.",
	12,
	THEME.Muted,
	FONT
)
bfgDesc.Size = UDim2.new(1, 0, 0, 34)
bfgDesc.TextWrapped = true

Hub.AddButton(bfgBody, "Muat modules/AutoBFG.lua", "primary", function()
	LoadModuleIntoPage("modules/AutoBFG.lua", PageBFG, false)
end)

-- 3. TAB SYSTEM
local sysInfoBody = Hub.CreateCard(PageSystem, "QUANTUMBLOXHUB v2.0 — Informasi Sistem")
local sysDetails = label(
	sysInfoBody,
	"Author    : Raihannn02\nPlatform  : Android & PC Luau\nStatus     : Connected & Active\nRepo       : Raihannn02/QUANTUMBLOXHUB",
	12,
	THEME.Text,
	FONT
)
sysDetails.Size = UDim2.new(1, 0, 0, 68)

local sysRow = Hub.AddRow(PageSystem)

local tipsBody = Hub.CreateCard(sysRow, "Panduan Kontrol", UDim2.new(0.5, -6, 0, 0))
local tipsLbl = label(
	tipsBody,
	"• Tekan [—] untuk mengecilkan Hub menjadi tombol melayang.\n• Tekan [☰] untuk melipat sidebar.\n• Tekan [RightShift] di PC untuk buka/tutup cepat.",
	11,
	THEME.Muted,
	FONT
)
tipsLbl.Size = UDim2.new(1, 0, 0, 72)
tipsLbl.TextWrapped = true

local actionBody = Hub.CreateCard(sysRow, "Aksi Cepat", UDim2.new(0.5, -6, 0, 0))
Hub.AddButton(actionBody, "Reload Auto Fishing", "primary", function()
	if type(activeFishingCleanup) == "function" then
		pcall(activeFishingCleanup)
		activeFishingCleanup = nil
	end
	LoadFishing()
	selectTab(tabs[1])
end)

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

Hub.AddButton(actionBody, "Tutup & Unload Hub", "danger", DestroyHub)

------------------------------------------------------------------
-- SEARCH BAR & KONTROL WINDOW
------------------------------------------------------------------
table.insert(Conns, search:GetPropertyChangedSignal("Text"):Connect(function()
	local q = string.lower(search.Text)
	for _, item in ipairs(allSections) do
		if item.section and item.section.Parent then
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
	end
end))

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

table.insert(Conns, closeBtn.MouseButton1Click:Connect(DestroyHub))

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