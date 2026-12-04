-- QUANTUMBLOXHUB v2.0 - Unified Professional Hub (Android Edition)
local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/"

-- 1. Safe Parent & Single Instance Cleanup
local okHui, hui = pcall(function() return type(gethui) == "function" and gethui() or nil end)
local GuiParent = (okHui and hui) or (pcall(function() local f = Instance.new("Folder", CoreGui) f:Destroy() end) and CoreGui) or Players.LocalPlayer:WaitForChild("PlayerGui")

if GuiParent:FindFirstChild("QuantumBloxHub_UI") then
	GuiParent.QuantumBloxHub_UI:Destroy()
end

local Conns = {}
local ModuleCleanups = {}

-- Palet Warna Obsidian Slate
local Theme = {
	Bg = Color3.fromRGB(13, 17, 23),
	Surface = Color3.fromRGB(22, 27, 34),
	SurfaceHover = Color3.fromRGB(30, 37, 46),
	Border = Color3.fromRGB(48, 54, 61),
	Accent = Color3.fromRGB(56, 189, 248),
	AccentDark = Color3.fromRGB(18, 45, 66),
	Text = Color3.fromRGB(240, 246, 252),
	SubText = Color3.fromRGB(139, 148, 158),
	Success = Color3.fromRGB(46, 160, 67),
	Danger = Color3.fromRGB(218, 54, 51)
}

-- 2. ScreenGui Utama
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "QuantumBloxHub_UI"
ScreenGui.ResetOnSpawn = false
ScreenGui.DisplayOrder = 999999
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.Parent = GuiParent

-- Floating Pill (Muncul saat Hub di-minimize)
local PillBtn = Instance.new("TextButton", ScreenGui)
PillBtn.Name = "FloatingPill"
PillBtn.Size = UDim2.fromOffset(115, 34)
PillBtn.Position = UDim2.new(0, 14, 0.25, 0)
PillBtn.BackgroundColor3 = Theme.Surface
PillBtn.Text = "  QBH  ·  Open"
PillBtn.TextColor3 = Theme.Accent
PillBtn.Font = Enum.Font.GothamBold
PillBtn.TextSize = 12
PillBtn.Visible = false
PillBtn.Active = true
Instance.new("UICorner", PillBtn).CornerRadius = UDim.new(1, 0)
local PillStroke = Instance.new("UIStroke", PillBtn)
PillStroke.Color = Theme.Accent
PillStroke.Thickness = 1.2

-- Main Window
local Main = Instance.new("Frame", ScreenGui)
Main.Name = "MainWindow"
Main.Size = UDim2.fromOffset(420, 275)
Main.Position = UDim2.new(0.5, -210, 0.5, -137)
Main.BackgroundColor3 = Theme.Bg
Main.BorderSizePixel = 0
Main.Active = true
Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 12)
local MainStroke = Instance.new("UIStroke", Main)
MainStroke.Color = Theme.Border
MainStroke.Thickness = 1.5

-- Header Bar
local Header = Instance.new("Frame", Main)
Header.Size = UDim2.new(1, 0, 0, 38)
Header.BackgroundColor3 = Theme.Surface
Header.BorderSizePixel = 0
Instance.new("UICorner", Header).CornerRadius = UDim.new(0, 12)

local HeaderFix = Instance.new("Frame", Header)
HeaderFix.Size = UDim2.new(1, 0, 0, 10)
HeaderFix.Position = UDim2.new(0, 0, 1, -10)
HeaderFix.BackgroundColor3 = Theme.Surface
HeaderFix.BorderSizePixel = 0

local HeaderLine = Instance.new("Frame", Header)
HeaderLine.Size = UDim2.new(1, 0, 0, 1)
HeaderLine.Position = UDim2.new(0, 0, 1, -1)
HeaderLine.BackgroundColor3 = Theme.Border
HeaderLine.BorderSizePixel = 0

local LogoDot = Instance.new("Frame", Header)
LogoDot.Size = UDim2.fromOffset(10, 10)
LogoDot.Position = UDim2.fromOffset(14, 14)
LogoDot.BackgroundColor3 = Theme.Accent
Instance.new("UICorner", LogoDot).CornerRadius = UDim.new(1, 0)

local TitleLbl = Instance.new("TextLabel", Header)
TitleLbl.Size = UDim2.new(0, 165, 1, 0)
TitleLbl.Position = UDim2.fromOffset(32, 0)
TitleLbl.BackgroundTransparency = 1
TitleLbl.Text = "QUANTUMBLOXHUB"
TitleLbl.TextColor3 = Theme.Text
TitleLbl.Font = Enum.Font.GothamBold
TitleLbl.TextSize = 13
TitleLbl.TextXAlignment = Enum.TextXAlignment.Left

local VerBadge = Instance.new("TextLabel", Header)
VerBadge.Size = UDim2.fromOffset(42, 18)
VerBadge.Position = UDim2.fromOffset(175, 10)
VerBadge.BackgroundColor3 = Theme.AccentDark
VerBadge.Text = "v2.0"
VerBadge.TextColor3 = Theme.Accent
VerBadge.Font = Enum.Font.GothamBold
VerBadge.TextSize = 10
Instance.new("UICorner", VerBadge).CornerRadius = UDim.new(0, 5)

local MinBtn = Instance.new("TextButton", Header)
MinBtn.Size = UDim2.fromOffset(26, 24)
MinBtn.Position = UDim2.new(1, -62, 0, 7)
MinBtn.BackgroundColor3 = Theme.SurfaceHover
MinBtn.Text = "—"
MinBtn.TextColor3 = Theme.SubText
MinBtn.Font = Enum.Font.GothamBold
MinBtn.TextSize = 12
Instance.new("UICorner", MinBtn).CornerRadius = UDim.new(0, 6)

local CloseBtn = Instance.new("TextButton", Header)
CloseBtn.Size = UDim2.fromOffset(26, 24)
CloseBtn.Position = UDim2.new(1, -32, 0, 7)
CloseBtn.BackgroundColor3 = Theme.Danger
CloseBtn.Text = "✕"
CloseBtn.TextColor3 = Color3.new(1, 1, 1)
CloseBtn.Font = Enum.Font.GothamBold
CloseBtn.TextSize = 11
Instance.new("UICorner", CloseBtn).CornerRadius = UDim.new(0, 6)

-- Fungsi Drag Universal (Header & Pill)
local function MakeDraggable(handle, target)
	local dragging, dStart, pStart = false, nil, nil
	table.insert(Conns, handle.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging, dStart, pStart = true, i.Position, target.Position
		end
	end))
	table.insert(Conns, UIS.InputChanged:Connect(function(i)
		if dragging and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
			local d = i.Position - dStart
			target.Position = UDim2.new(pStart.X.Scale, pStart.X.Offset + d.X, pStart.Y.Scale, pStart.Y.Offset + d.Y)
		end
	end))
	table.insert(Conns, UIS.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = false
		end
	end))
end

MakeDraggable(Header, Main)
MakeDraggable(PillBtn, PillBtn)

-- Minimize / Restore Logic
table.insert(Conns, MinBtn.MouseButton1Click:Connect(function()
	Main.Visible = false
	PillBtn.Visible = true
end))

table.insert(Conns, PillBtn.MouseButton1Click:Connect(function()
	PillBtn.Visible = false
	Main.Visible = true
end))

-- 3. Sidebar Navigation
local Sidebar = Instance.new("Frame", Main)
Sidebar.Size = UDim2.new(0, 108, 1, -48)
Sidebar.Position = UDim2.fromOffset(8, 43)
Sidebar.BackgroundColor3 = Theme.Surface
Sidebar.BorderSizePixel = 0
Instance.new("UICorner", Sidebar).CornerRadius = UDim.new(0, 8)
local SideStroke = Instance.new("UIStroke", Sidebar)
SideStroke.Color = Theme.Border

local ContentArea = Instance.new("Frame", Main)
ContentArea.Size = UDim2.new(1, -130, 1, -48)
ContentArea.Position = UDim2.fromOffset(122, 43)
ContentArea.BackgroundColor3 = Theme.Surface
ContentArea.BorderSizePixel = 0
Instance.new("UICorner", ContentArea).CornerRadius = UDim.new(0, 8)
local ContentStroke = Instance.new("UIStroke", ContentArea)
ContentStroke.Color = Theme.Border

local Tabs = {}
local function SelectTab(name)
	for tName, tObj in pairs(Tabs) do
		local active = (tName == name)
		tObj.Page.Visible = active
		tObj.Indicator.Visible = active
		TweenService:Create(tObj.Btn, TweenInfo.new(0.18), {
			BackgroundColor3 = active and Theme.SurfaceHover or Theme.Surface,
			TextColor3 = active and Theme.Text or Theme.SubText
		}):Play()
	end
end

local function CreateTab(name, orderIdx)
	local btn = Instance.new("TextButton", Sidebar)
	btn.Size = UDim2.new(1, -12, 0, 32)
	btn.Position = UDim2.fromOffset(6, 8 + (orderIdx * 38))
	btn.BackgroundColor3 = Theme.Surface
	btn.Text = "   " .. name
	btn.TextColor3 = Theme.SubText
	btn.Font = Enum.Font.GothamSemibold
	btn.TextSize = 11
	btn.TextXAlignment = Enum.TextXAlignment.Left
	Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)

	local indicator = Instance.new("Frame", btn)
	indicator.Size = UDim2.new(0, 3, 0, 18)
	indicator.Position = UDim2.fromOffset(2, 7)
	indicator.BackgroundColor3 = Theme.Accent
	indicator.Visible = false
	Instance.new("UICorner", indicator).CornerRadius = UDim.new(1, 0)

	local page = Instance.new("ScrollingFrame", ContentArea)
	page.Size = UDim2.new(1, -8, 1, -8)
	page.Position = UDim2.fromOffset(4, 4)
	page.BackgroundTransparency = 1
	page.BorderSizePixel = 0
	page.ScrollBarThickness = 3
	page.ScrollBarImageColor3 = Theme.Border
	page.CanvasSize = UDim2.new(0, 0, 0, 0)
	page.AutomaticCanvasSize = Enum.AutomaticSize.Y
	page.Visible = false

	Tabs[name] = { Btn = btn, Page = page, Indicator = indicator }
	table.insert(Conns, btn.MouseButton1Click:Connect(function()
		SelectTab(name)
	end))
	return page
end

local PageFishing = CreateTab("Fishing", 0)
local PageBFG     = CreateTab("Auto BFG", 1)
local PageSystem  = CreateTab("System", 2)

-- Helper Loader Modul Eksternal
local function LoadModuleIntoPage(relPath, targetPage)
	local statusLbl = Instance.new("TextLabel", targetPage)
	statusLbl.Size = UDim2.new(1, -12, 0, 30)
	statusLbl.Position = UDim2.fromOffset(6, 6)
	statusLbl.BackgroundTransparency = 1
	statusLbl.Text = "Memuat " .. relPath .. "..."
	statusLbl.TextColor3 = Theme.Accent
	statusLbl.Font = Enum.Font.GothamSemibold
	statusLbl.TextSize = 11

	task.spawn(function()
		local url = BASE_URL .. relPath .. "?t=" .. tostring(os.time())
		local ok, code = pcall(function() return game:HttpGet(url) end)
		if not ok or type(code) ~= "string" or #code == 0 then
			statusLbl.Text = "Gagal mengunduh: " .. relPath
			statusLbl.TextColor3 = Theme.Danger
			return
		end
		local fn, err = loadstring(code, "@" .. relPath)
		if not fn then
			statusLbl.Text = "Syntax error: " .. tostring(err)
			statusLbl.TextColor3 = Theme.Danger
			return
		end
		local okMod, mod = pcall(fn)
		if okMod and type(mod) == "table" and type(mod.Mount) == "function" then
			statusLbl:Destroy()
			local cleanupFn = mod.Mount(targetPage, Theme, ScreenGui)
			if type(cleanupFn) == "function" then
				table.insert(ModuleCleanups, cleanupFn)
			end
		else
			statusLbl.Text = "Modul dimuat (format lama)."
		end
	end)
end

-- Muat Auto Fishing langsung ke dalam Tab Fishing
LoadModuleIntoPage("modules/AutoFishing.lua", PageFishing)

-- Isi Tab Auto BFG
local bfgCard = Instance.new("Frame", PageBFG)
bfgCard.Size = UDim2.new(1, -12, 0, 90)
bfgCard.Position = UDim2.fromOffset(6, 6)
bfgCard.BackgroundColor3 = Theme.Bg
Instance.new("UICorner", bfgCard).CornerRadius = UDim.new(0, 8)
Instance.new("UIStroke", bfgCard).Color = Theme.Border

local bfgTitle = Instance.new("TextLabel", bfgCard)
bfgTitle.Size = UDim2.new(1, -20, 0, 24)
bfgTitle.Position = UDim2.fromOffset(10, 8)
bfgTitle.BackgroundTransparency = 1
bfgTitle.Text = "Auto BFG Module"
bfgTitle.TextColor3 = Theme.Text
bfgTitle.Font = Enum.Font.GothamBold
bfgTitle.TextSize = 12
bfgTitle.TextXAlignment = Enum.TextXAlignment.Left

local bfgDesc = Instance.new("TextLabel", bfgCard)
bfgDesc.Size = UDim2.new(1, -20, 0, 44)
bfgDesc.Position = UDim2.fromOffset(10, 34)
bfgDesc.BackgroundTransparency = 1
bfgDesc.Text = "Slot modul siap digunakan. Tambahkan file modules/AutoBFG.lua di repository untuk mengaktifkan fitur ini."
bfgDesc.TextColor3 = Theme.SubText
bfgDesc.Font = Enum.Font.Gotham
bfgDesc.TextSize = 11
bfgDesc.TextWrapped = true
bfgDesc.TextXAlignment = Enum.TextXAlignment.Left

-- Isi Tab System
local sysCard = Instance.new("Frame", PageSystem)
sysCard.Size = UDim2.new(1, -12, 0, 120)
sysCard.Position = UDim2.fromOffset(6, 6)
sysCard.BackgroundColor3 = Theme.Bg
Instance.new("UICorner", sysCard).CornerRadius = UDim.new(0, 8)
Instance.new("UIStroke", sysCard).Color = Theme.Border

local sysText = Instance.new("TextLabel", sysCard)
sysText.Size = UDim2.new(1, -20, 1, -16)
sysText.Position = UDim2.fromOffset(10, 8)
sysText.BackgroundTransparency = 1
sysText.Text = "QUANTUMBLOXHUB v2.0\nAuthor: Raihannn02\nPlatform: Android Luau\nStatus: Connected & Active\n\nTips: Tekan tombol [—] di pojok kanan atas untuk mengecilkan Hub menjadi tombol melayang."
sysText.TextColor3 = Theme.SubText
sysText.Font = Enum.Font.Gotham
sysText.TextSize = 11
sysText.TextWrapped = true
sysText.TextXAlignment = Enum.TextXAlignment.Left
sysText.TextYAlignment = Enum.TextYAlignment.Top

SelectTab("Fishing")

-- Cleanup Total saat Tombol X ditekan
table.insert(Conns, CloseBtn.MouseButton1Click:Connect(function()
	for _, fn in ipairs(ModuleCleanups) do pcall(fn) end
	for _, c in ipairs(Conns) do pcall(function() c:Disconnect() end) end
	ScreenGui:Destroy()
end))
