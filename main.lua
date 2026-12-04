-- QUANTUMBLOXHUB - Core Hub Controller (Android Edition)
local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local UIS = game:GetService("UserInputService")

local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/"

-- 1. Single Instance & Safe Parent
local okHui, hui = pcall(function() return type(gethui) == "function" and gethui() or nil end)
local GuiParent = (okHui and hui) or (pcall(function() local f = Instance.new("Folder", CoreGui) f:Destroy() end) and CoreGui) or Players.LocalPlayer:WaitForChild("PlayerGui")

if GuiParent:FindFirstChild("QuantumBloxHub_UI") then
	GuiParent.QuantumBloxHub_UI:Destroy()
end

local Conns = {}
local LoadedModules = {}

-- 2. Main ScreenGui & Frame
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "QuantumBloxHub_UI"
ScreenGui.ResetOnSpawn = false
ScreenGui.DisplayOrder = 999999
ScreenGui.Parent = GuiParent

local Main = Instance.new("Frame", ScreenGui)
Main.Size = UDim2.fromOffset(340, 230)
Main.Position = UDim2.new(0.5, -170, 0.3, 0)
Main.BackgroundColor3 = Color3.fromRGB(18, 22, 30)
Main.Active = true
Instance.new("UICorner", Main).CornerRadius = UDim.new(0, 10)
local Stroke = Instance.new("UIStroke", Main)
Stroke.Color = Color3.fromRGB(55, 70, 95)

-- Header & Drag Support
local TopBar = Instance.new("Frame", Main)
TopBar.Size = UDim2.new(1, 0, 0, 32)
TopBar.BackgroundColor3 = Color3.fromRGB(26, 32, 44)
Instance.new("UICorner", TopBar).CornerRadius = UDim.new(0, 10)

local Title = Instance.new("TextLabel", TopBar)
Title.Size = UDim2.new(1, -45, 1, 0)
Title.Position = UDim2.fromOffset(12, 0)
Title.BackgroundTransparency = 1
Title.Text = "QUANTUMBLOXHUB  v1.0"
Title.TextColor3 = Color3.fromRGB(110, 220, 255)
Title.Font = Enum.Font.GothamBold
Title.TextSize = 13
Title.TextXAlignment = Enum.TextXAlignment.Left

local CloseBtn = Instance.new("TextButton", TopBar)
CloseBtn.Size = UDim2.fromOffset(24, 24)
CloseBtn.Position = UDim2.new(1, -28, 0, 4)
CloseBtn.BackgroundColor3 = Color3.fromRGB(190, 55, 55)
CloseBtn.Text = "X"
CloseBtn.TextColor3 = Color3.new(1, 1, 1)
CloseBtn.Font = Enum.Font.GothamBold
CloseBtn.TextSize = 12
Instance.new("UICorner", CloseBtn).CornerRadius = UDim.new(0, 6)

local drag, dStart, pStart = false, nil, nil
table.insert(Conns, TopBar.InputBegan:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
		drag, dStart, pStart = true, i.Position, Main.Position
	end
end))
table.insert(Conns, UIS.InputChanged:Connect(function(i)
	if drag and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
		local d = i.Position - dStart
		Main.Position = UDim2.new(pStart.X.Scale, pStart.X.Offset + d.X, pStart.Y.Scale, pStart.Y.Offset + d.Y)
	end
end))
table.insert(Conns, UIS.InputEnded:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then drag = false end
end))

-- 3. Sidebar Tab & Content Container
local Sidebar = Instance.new("Frame", Main)
Sidebar.Size = UDim2.new(0, 90, 1, -42)
Sidebar.Position = UDim2.fromOffset(8, 36)
Sidebar.BackgroundColor3 = Color3.fromRGB(24, 29, 40)
Instance.new("UICorner", Sidebar).CornerRadius = UDim.new(0, 8)

local ContentArea = Instance.new("Frame", Main)
ContentArea.Size = UDim2.new(1, -112, 1, -42)
ContentArea.Position = UDim2.fromOffset(104, 36)
ContentArea.BackgroundColor3 = Color3.fromRGB(24, 29, 40)
Instance.new("UICorner", ContentArea).CornerRadius = UDim.new(0, 8)

local Tabs = {}
local ActiveTab = nil

local function CreateTab(name, orderY)
	local btn = Instance.new("TextButton", Sidebar)
	btn.Size = UDim2.new(1, -10, 0, 30)
	btn.Position = UDim2.fromOffset(5, 6 + (orderY * 35))
	btn.BackgroundColor3 = Color3.fromRGB(34, 42, 56)
	btn.Text = name
	btn.TextColor3 = Color3.fromRGB(180, 195, 215)
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 11
	Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)

	local page = Instance.new("Frame", ContentArea)
	page.Size = UDim2.new(1, -12, 1, -12)
	page.Position = UDim2.fromOffset(6, 6)
	page.BackgroundTransparency = 1
	page.Visible = false

	Tabs[name] = { Btn = btn, Page = page }

	table.insert(Conns, btn.MouseButton1Click:Connect(function()
		for tName, tObj in pairs(Tabs) do
			local isSel = (tName == name)
			tObj.Page.Visible = isSel
			tObj.Btn.BackgroundColor3 = isSel and Color3.fromRGB(45, 130, 210) or Color3.fromRGB(34, 42, 56)
			tObj.Btn.TextColor3 = isSel and Color3.new(1, 1, 1) or Color3.fromRGB(180, 195, 215)
		end
		ActiveTab = name
	end))

	return page
end

-- Buat Daftar Tab Fitur
local PageFishing = CreateTab("Fishing", 0)
local PageBFG     = CreateTab("Auto BFG", 1)
local PageSystem  = CreateTab("System", 2)

-- Helper Pembuat Tombol di dalam Tab
local function AddActionBtn(parent, yPos, text, color, callback)
	local b = Instance.new("TextButton", parent)
	b.Size = UDim2.new(1, 0, 0, 34)
	b.Position = UDim2.fromOffset(0, yPos)
	b.BackgroundColor3 = color
	b.Text = text
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 12
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
	table.insert(Conns, b.MouseButton1Click:Connect(callback))
	return b
end

-- Helper Remote Module Loader dari GitHub
local function LoadGitHubModule(relPath)
	if LoadedModules[relPath] then return LoadedModules[relPath] end
	local url = BASE_URL .. relPath .. "?t=" .. tostring(os.time())
	local ok, code = pcall(function() return game:HttpGet(url) end)
	if not ok or type(code) ~= "string" or #code == 0 then
		warn("[QUANTUMBLOXHUB] Gagal memuat modul:", relPath)
		return nil
	end
	local fn, err = loadstring(code, "@" .. relPath)
	if not fn then
		warn("[QUANTUMBLOXHUB] Syntax error di", relPath, ":", err)
		return nil
	end
	local mod = fn()
	LoadedModules[relPath] = mod
	return mod
end

-- Isi Tab 1: Fishing
local statusFish = Instance.new("TextLabel", PageFishing)
statusFish.Size = UDim2.new(1, 0, 0, 24)
statusFish.BackgroundTransparency = 1
statusFish.Text = "Module: Auto Fishing v6.3"
statusFish.TextColor3 = Color3.fromRGB(140, 230, 180)
statusFish.Font = Enum.Font.GothamSemibold
statusFish.TextSize = 11

AddActionBtn(PageFishing, 30, "Launch Auto Fishing UI", Color3.fromRGB(45, 165, 100), function()
	statusFish.Text = "Loading modules/AutoFishing.lua..."
	local mod = LoadGitHubModule("modules/AutoFishing.lua")
	statusFish.Text = mod and "Auto Fishing Loaded!" or "Gagal memuat (cek Repo/Public)"
end)

-- Isi Tab 2: Auto BFG (Placeholder Siap Pakai)
local statusBfg = Instance.new("TextLabel", PageBFG)
statusBfg.Size = UDim2.new(1, 0, 0, 24)
statusBfg.BackgroundTransparency = 1
statusBfg.Text = "Module: Auto BFG (Ready to Hook)"
statusBfg.TextColor3 = Color3.fromRGB(255, 200, 110)
statusBfg.Font = Enum.Font.GothamSemibold
statusBfg.TextSize = 11

AddActionBtn(PageBFG, 30, "Launch Auto BFG", Color3.fromRGB(210, 130, 40), function()
	statusBfg.Text = "Loading modules/AutoBFG.lua..."
	local mod = LoadGitHubModule("modules/AutoBFG.lua")
	statusBfg.Text = mod and "Auto BFG Loaded!" or "File modules/AutoBFG.lua belum ada"
end)

-- Isi Tab 3: System Info
local infoLbl = Instance.new("TextLabel", PageSystem)
infoLbl.Size = UDim2.new(1, 0, 1, 0)
infoLbl.BackgroundTransparency = 1
infoLbl.Text = "QUANTUMBLOXHUB\nRepo: Raihannn02/QUANTUMBLOXHUB\nStatus: Connected"
infoLbl.TextColor3 = Color3.fromRGB(200, 210, 225)
infoLbl.Font = Enum.Font.Gotham
infoLbl.TextSize = 11
infoLbl.TextWrapped = true

-- Aktifkan Tab pertama secara default
Tabs["Fishing"].Page.Visible = true
Tabs["Fishing"].Btn.BackgroundColor3 = Color3.fromRGB(45, 130, 210)
Tabs["Fishing"].Btn.TextColor3 = Color3.new(1, 1, 1)

-- Cleanup saat ditutup
table.insert(Conns, CloseBtn.MouseButton1Click:Connect(function()
	for _, c in ipairs(Conns) do pcall(function() c:Disconnect() end) end
	ScreenGui:Destroy()
end))
