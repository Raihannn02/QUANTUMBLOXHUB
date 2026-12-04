-- QUANTUMBLOXHUB Module: Auto Fishing v6.3 (Android Edition)
local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local UIS = game:GetService("UserInputService")

local function GetSafeParent()
	local ok, hui = pcall(function() return type(gethui) == "function" and gethui() or nil end)
	if ok and hui then return hui, "gethui" end
	if pcall(function() local f = Instance.new("Folder", CoreGui) f:Destroy() end) then
		return CoreGui, "CoreGui"
	end
	local lp = Players.LocalPlayer or Players:GetPropertyChangedSignal("LocalPlayer"):Wait() and Players.LocalPlayer
	return lp:WaitForChild("PlayerGui", 10), "PlayerGui"
end

local GuiParent, ParentType = GetSafeParent()
if GuiParent and GuiParent:FindFirstChild("QBH_AutoFishing_UI") then
	GuiParent.QBH_AutoFishing_UI:Destroy()
end

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "QBH_AutoFishing_UI"
ScreenGui.ResetOnSpawn = false
ScreenGui.DisplayOrder = 999999
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.Parent = GuiParent

local Conns = {}
local Threads = {}

-- Konfigurasi Timing & Rasio v6.3
local Config = {
	BiteMs = 25000,
	PostMs = 3100,
	ResumeMs = 300,
	MaxMiniMs = 60000,
	ChargeMax = 4200,
	PlateauMs = 90,
	TopHoldMs = 30,
	LatMs = 40,
	FindMs = 1500,
	WatchdogBeatTimeout = 20,
	WatchdogProgTimeout = 150,
	PerfectCast = true,
	CompactOnRun = true,
	SpotX = 0.50,
	SpotY = 0.50
}

-- State Management
local State = {
	Aktif = false,
	Gen = 0,
	HoldOn = false,
	CastHeld = false,
	Picking = false,
	Phase = "IDLE"
}

-- Statistics Manager
local Stats = {
	Rounds = 0,
	Casts = 0,
	Perf = 0,
	Acc = 0,
	T0 = 0,
	Running = false
}

-- Input & Detection Adapter
local vim = nil
pcall(function() vim = game:GetService("VirtualInputManager") end)
local simChargeT0 = 0

local Adapter = {
	HasInputHook = (vim ~= nil) or (type(mouse1press) == "function"),
	CustomProvider = nil
}

function Adapter:RegisterProvider(tbl)
	self.CustomProvider = tbl
end

function Adapter:TapSpot(normX, normY)
	if self.CustomProvider and self.CustomProvider.TapSpot then
		return self.CustomProvider.TapSpot(normX, normY)
	end
	if vim then
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		pcall(function()
			vim:SendMouseButtonEvent(normX * vp.X, normY * vp.Y, 0, true, game, 1)
			task.wait(0.03)
			vim:SendMouseButtonEvent(normX * vp.X, normY * vp.Y, 0, false, game, 1)
		end)
		return true
	end
	return false
end

function Adapter:SetCastHold(isHeld)
	if isHeld then simChargeT0 = os.clock() end
	if self.CustomProvider and self.CustomProvider.SetCastHold then
		return self.CustomProvider.SetCastHold(isHeld)
	end
	if type(mouse1press) == "function" and type(mouse1release) == "function" then
		pcall(function()
			if isHeld then mouse1press() else mouse1release() end
		end)
		return true
	elseif vim then
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		pcall(function()
			vim:SendMouseButtonEvent(Config.SpotX * vp.X, Config.SpotY * vp.Y, 0, isHeld, game, 1)
		end)
		return true
	end
	return false
end

function Adapter:ReadCastMeter()
	if self.CustomProvider and self.CustomProvider.ReadCastMeter then
		return self.CustomProvider.ReadCastMeter()
	end
	local dt = os.clock() - simChargeT0
	local cycle = (dt % 1.6) / 0.8
	local ratio = (cycle <= 1) and cycle or (2 - cycle)
	return { found = true, fillRatio = math.clamp(ratio, 0, 1) }
end

function Adapter:IsReelVisible()
	if self.CustomProvider and self.CustomProvider.IsReelVisible then
		return self.CustomProvider.IsReelVisible()
	end
	return true
end

function Adapter:IsPerfectTextVisible()
	if self.CustomProvider and self.CustomProvider.IsPerfectTextVisible then
		return self.CustomProvider.IsPerfectTextVisible()
	end
	return true
end

function Adapter:ScanMinigameBar()
	if self.CustomProvider and self.CustomProvider.ScanMinigameBar then
		return self.CustomProvider.ScanMinigameBar()
	end
	return { active = false, markerPos = 0.5, zonePos = 0.5 }
end

function Adapter:SetMinigameHold(isHeld)
	if self.CustomProvider and self.CustomProvider.SetMinigameHold then
		return self.CustomProvider.SetMinigameHold(isHeld)
	end
	return self:SetCastHold(isHeld)
end

-- ============================================================================
-- GUI ANDROID (Dark-Slate, Draggable, Compact Mode)
-- ============================================================================
local MainFrame = Instance.new("Frame", ScreenGui)
MainFrame.Name = "AutoFishingPanel"
MainFrame.Size = UDim2.fromOffset(255, 325)
MainFrame.Position = UDim2.new(1, -270, 0.5, -162)
MainFrame.BackgroundColor3 = Color3.fromRGB(22, 26, 35)
MainFrame.BorderSizePixel = 0
MainFrame.Active = true
Instance.new("UICorner", MainFrame).CornerRadius = UDim.new(0, 10)

local Stroke = Instance.new("UIStroke", MainFrame)
Stroke.Color = Color3.fromRGB(60, 72, 95)
Stroke.Thickness = 1.5

local TopBar = Instance.new("Frame", MainFrame)
TopBar.Size = UDim2.new(1, 0, 0, 32)
TopBar.BackgroundColor3 = Color3.fromRGB(32, 39, 52)
TopBar.BorderSizePixel = 0
Instance.new("UICorner", TopBar).CornerRadius = UDim.new(0, 10)

local TitleLbl = Instance.new("TextLabel", TopBar)
TitleLbl.Size = UDim2.new(1, -40, 1, 0)
TitleLbl.Position = UDim2.fromOffset(10, 0)
TitleLbl.BackgroundTransparency = 1
TitleLbl.Text = "QBH · Auto Fishing v6.3"
TitleLbl.TextColor3 = Color3.fromRGB(240, 244, 255)
TitleLbl.Font = Enum.Font.GothamBold
TitleLbl.TextSize = 12
TitleLbl.TextXAlignment = Enum.TextXAlignment.Left

local CloseBtn = Instance.new("TextButton", TopBar)
CloseBtn.Size = UDim2.fromOffset(24, 24)
CloseBtn.Position = UDim2.new(1, -28, 0, 4)
CloseBtn.BackgroundColor3 = Color3.fromRGB(190, 55, 55)
CloseBtn.Text = "X"
CloseBtn.TextColor3 = Color3.new(1, 1, 1)
CloseBtn.Font = Enum.Font.GothamBold
CloseBtn.TextSize = 12
Instance.new("UICorner", CloseBtn).CornerRadius = UDim.new(0, 6)

-- Drag Support
local drag, dragStart, startPos = false, nil, nil
table.insert(Conns, TopBar.InputBegan:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
		drag, dragStart, startPos = true, i.Position, MainFrame.Position
	end
end))
table.insert(Conns, UIS.InputChanged:Connect(function(i)
	if drag and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
		local d = i.Position - dragStart
		MainFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
	end
end))
table.insert(Conns, UIS.InputEnded:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then drag = false end
end))

local function MakeLabel(y, h, text, bg, col, sz)
	local l = Instance.new("TextLabel", MainFrame)
	l.Size = UDim2.new(1, -20, 0, h)
	l.Position = UDim2.fromOffset(10, y)
	l.BackgroundColor3 = bg
	l.Text = text
	l.TextColor3 = col
	l.Font = Enum.Font.GothamBold
	l.TextSize = sz
	Instance.new("UICorner", l).CornerRadius = UDim.new(0, 6)
	return l
end

local inputTag = Adapter.HasInputHook and "VIM/Input OK" or "UI/Sim Mode"
local DiagLbl = MakeLabel(38, 22, "DIAG: READY (" .. ParentType .. " · " .. inputTag .. ")", Color3.fromRGB(32, 85, 55), Color3.fromRGB(120, 255, 175), 10)
local PhaseLbl = MakeLabel(65, 22, "PHASE: IDLE", Color3.fromRGB(30, 36, 48), Color3.fromRGB(200, 210, 230), 11)

local BarBg = Instance.new("Frame", MainFrame)
BarBg.Size = UDim2.new(1, -20, 0, 8)
BarBg.Position = UDim2.fromOffset(10, 92)
BarBg.BackgroundColor3 = Color3.fromRGB(38, 44, 58)
Instance.new("UICorner", BarBg).CornerRadius = UDim.new(0, 4)

local BarFill = Instance.new("Frame", BarBg)
BarFill.Size = UDim2.new(0, 0, 1, 0)
BarFill.BackgroundColor3 = Color3.fromRGB(72, 205, 145)
Instance.new("UICorner", BarFill).CornerRadius = UDim.new(0, 4)

local StatLbl = MakeLabel(105, 28, "0/h   |   Perf: 0%   |   00:00:00", Color3.fromRGB(30, 36, 48), Color3.new(1, 1, 1), 11)

local StartStopBtn = Instance.new("TextButton", MainFrame)
StartStopBtn.Size = UDim2.new(1, -20, 0, 36)
StartStopBtn.Position = UDim2.fromOffset(10, 140)
StartStopBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 100)
StartStopBtn.Text = "START AUTO FISHING"
StartStopBtn.TextColor3 = Color3.new(1, 1, 1)
StartStopBtn.Font = Enum.Font.GothamBold
StartStopBtn.TextSize = 13
Instance.new("UICorner", StartStopBtn).CornerRadius = UDim.new(0, 8)

local SettingsBox = Instance.new("Frame", MainFrame)
SettingsBox.Size = UDim2.new(1, -20, 0, 132)
SettingsBox.Position = UDim2.fromOffset(10, 184)
SettingsBox.BackgroundTransparency = 1

local PerfectBtn = Instance.new("TextButton", SettingsBox)
PerfectBtn.Size = UDim2.new(1, 0, 0, 30)
PerfectBtn.BackgroundColor3 = Color3.fromRGB(38, 46, 62)
PerfectBtn.Text = "Perfect Cast: ON"
PerfectBtn.TextColor3 = Color3.fromRGB(120, 235, 170)
PerfectBtn.Font = Enum.Font.GothamSemibold
PerfectBtn.TextSize = 11
Instance.new("UICorner", PerfectBtn).CornerRadius = UDim.new(0, 6)

local SpotBtn = Instance.new("TextButton", SettingsBox)
SpotBtn.Size = UDim2.new(1, 0, 0, 30)
SpotBtn.Position = UDim2.fromOffset(0, 36)
SpotBtn.BackgroundColor3 = Color3.fromRGB(38, 46, 62)
SpotBtn.Text = "Spot Cast: (0.50, 0.50)"
SpotBtn.TextColor3 = Color3.fromRGB(225, 232, 245)
SpotBtn.Font = Enum.Font.GothamSemibold
SpotBtn.TextSize = 11
Instance.new("UICorner", SpotBtn).CornerRadius = UDim.new(0, 6)

local LogBox = Instance.new("TextLabel", SettingsBox)
LogBox.Size = UDim2.new(1, 0, 0, 56)
LogBox.Position = UDim2.fromOffset(0, 72)
LogBox.BackgroundColor3 = Color3.fromRGB(15, 18, 25)
LogBox.Text = "[LOG] Modul Auto Fishing v6.3 aktif."
LogBox.TextColor3 = Color3.fromRGB(170, 185, 205)
LogBox.Font = Enum.Font.Code
LogBox.TextSize = 10
LogBox.TextWrapped = true
LogBox.TextXAlignment = Enum.TextXAlignment.Left
LogBox.TextYAlignment = Enum.TextYAlignment.Top
Instance.new("UICorner", LogBox).CornerRadius = UDim.new(0, 6)

local function PushLog(msg, isErr)
	LogBox.Text = (isErr and "[ERR] " or "[LOG] ") .. tostring(msg)
	LogBox.TextColor3 = isErr and Color3.fromRGB(255, 110, 110) or Color3.fromRGB(170, 185, 205)
end

-- ============================================================================
-- LOGIC CONTROLLER (Cycle, Charge Ping-Pong v6.3, Watchdog, Cleanup)
-- ============================================================================
local lastBeat = os.clock()
local lastProg = os.clock()

local function WaitMs(ms, g)
	local t = os.clock() + (ms / 1000)
	while os.clock() < t do
		if not State.Aktif or State.Gen ~= g then return false end
		task.wait(0.016)
	end
	return true
end

local function ReleaseAll()
	if State.CastHeld then
		Adapter:SetCastHold(false)
		State.CastHeld = false
	end
	if State.HoldOn then
		Adapter:SetMinigameHold(false)
		State.HoldOn = false
	end
	BarFill.Size = UDim2.new(0, 0, 1, 0)
end

local function RunCycle(g)
	PushLog("Siklus berjalan (Gen " .. tostring(g) .. ")")
	while State.Aktif and State.Gen == g do
		local ok, err = pcall(function()
			-- 1. Tap Spot Cast
			PhaseLbl.Text = "PHASE: TAP SPOT"
			lastBeat = os.clock()
			Adapter:TapSpot(Config.SpotX, Config.SpotY)
			if not WaitMs(Config.ResumeMs, g) then return end

			-- 2. Charge & Ping-Pong Release
			PhaseLbl.Text = "PHASE: CHARGING"
			Adapter:SetCastHold(true)
			State.CastHeld = true

			local t0 = os.clock()
			local prevFt, prevT = 0, t0
			local peakFt, peakT = 0, 0
			local platT = 0

			while (os.clock() - t0) < (Config.ChargeMax / 1000) do
				if not State.Aktif or State.Gen ~= g then
					ReleaseAll()
					return
				end
				lastBeat = os.clock()
				local meter = Adapter:ReadCastMeter()
				local now = os.clock()

				if meter and meter.found then
					local ft = meter.fillRatio
					BarFill.Size = UDim2.new(math.clamp(ft, 0, 1), 0, 1, 0)

					if not Config.PerfectCast and ft >= 0.5 then break end

					local vel = (ft - prevFt) / math.max(now - prevT, 0.001)
					if ft > peakFt then peakFt, peakT = ft, now end

					if math.abs(ft - prevFt) < 0.005 and ft >= 0.86 then
						if platT == 0 then platT = now end
					else
						platT = 0
					end

					local hitPeak = (ft >= 0.96) and ((now - peakT) >= (Config.TopHoldMs / 1000))
					local hitAntic = (vel > 0.05) and (ft + vel * (Config.LatMs / 1000) >= 0.86) and (ft >= 0.78)
					local hitDrop = (peakFt >= 0.86) and (ft < peakFt - 0.02)
					local hitPlat = (platT > 0) and ((now - platT) >= (Config.PlateauMs / 1000))

					if hitPeak or hitAntic or hitDrop or hitPlat then break end
					prevFt, prevT = ft, now
				end
				task.wait(0.016)
			end

			ReleaseAll()
			if not WaitMs(200, g) then return end

			Stats.Casts = Stats.Casts + 1
			if Adapter:IsPerfectTextVisible() then
				Stats.Perf = Stats.Perf + 1
			end

			-- 3. Wait Reel
			PhaseLbl.Text = "PHASE: WAIT REEL"
			local rt0 = os.clock()
			while (os.clock() - rt0) < (Config.FindMs / 1000) do
				if not State.Aktif or State.Gen ~= g then return end
				lastBeat = os.clock()
				if Adapter:IsReelVisible() then break end
				task.wait(0.05)
			end

			-- 4. Minigame Loop
			PhaseLbl.Text = "PHASE: MINIGAME"
			local mt0 = os.clock()
			while (os.clock() - mt0) < (Config.MaxMiniMs / 1000) do
				if not State.Aktif or State.Gen ~= g then
					ReleaseAll()
					return
				end
				lastBeat = os.clock()
				local bar = Adapter:ScanMinigameBar()
				if not bar.active then break end
				local want = bar.zonePos < bar.markerPos
				if want ~= State.HoldOn then
					Adapter:SetMinigameHold(want)
					State.HoldOn = want
				end
				task.wait(0.016)
			end
			ReleaseAll()

			-- 5. Post Delay
			PhaseLbl.Text = "PHASE: POST DELAY"
			Stats.Rounds = Stats.Rounds + 1
			lastProg, lastBeat = os.clock(), os.clock()
			WaitMs(Config.PostMs, g)
		end)

		if not ok then
			ReleaseAll()
			PushLog(err, true)
			WaitMs(1000, g)
		end
	end
	ReleaseAll()
	PhaseLbl.Text = "PHASE: IDLE"
end

local function Stop()
	if not State.Aktif then return end
	State.Aktif = false
	State.Gen = State.Gen + 1
	if Stats.Running then
		Stats.Acc = Stats.Acc + (os.clock() - Stats.T0)
		Stats.Running = false
	end
	ReleaseAll()
	StartStopBtn.Text = "START AUTO FISHING"
	StartStopBtn.BackgroundColor3 = Color3.fromRGB(45, 165, 100)
	SettingsBox.Visible = true
	MainFrame.Size = UDim2.fromOffset(255, 325)
	PhaseLbl.Text = "PHASE: IDLE"
	PushLog("Auto Fishing dihentikan.")
end

local function Start()
	if State.Aktif then return end
	State.Aktif = true
	State.Gen = State.Gen + 1
	local g = State.Gen
	if not Stats.Running then
		Stats.Running = true
		Stats.T0 = os.clock()
	end
	lastBeat, lastProg = os.clock(), os.clock()
	StartStopBtn.Text = "STOP AUTO FISHING"
	StartStopBtn.BackgroundColor3 = Color3.fromRGB(195, 65, 65)
	if Config.CompactOnRun then
		SettingsBox.Visible = false
		MainFrame.Size = UDim2.fromOffset(255, 185)
	end
	table.insert(Threads, task.spawn(function() RunCycle(g) end))
end

local function DestroyModule()
	Stop()
	for _, c in ipairs(Conns) do pcall(function() c:Disconnect() end) end
	for _, t in ipairs(Threads) do pcall(task.cancel, t) end
	if ScreenGui and ScreenGui.Parent then ScreenGui:Destroy() end
end

table.insert(Conns, StartStopBtn.MouseButton1Click:Connect(function()
	if State.Aktif then Stop() else Start() end
end))

table.insert(Conns, PerfectBtn.MouseButton1Click:Connect(function()
	Config.PerfectCast = not Config.PerfectCast
	PerfectBtn.Text = "Perfect Cast: " .. (Config.PerfectCast and "ON" or "OFF")
	PerfectBtn.TextColor3 = Config.PerfectCast and Color3.fromRGB(120, 235, 170) or Color3.fromRGB(220, 120, 120)
end))

table.insert(Conns, SpotBtn.MouseButton1Click:Connect(function()
	State.Picking = true
	SpotBtn.Text = "Sentuh layar mana saja..."
end))

table.insert(Conns, UIS.InputBegan:Connect(function(i, gp)
	if gp or not State.Picking then return end
	if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		Config.SpotX = math.clamp(i.Position.X / math.max(vp.X, 1), 0, 1)
		Config.SpotY = math.clamp(i.Position.Y / math.max(vp.Y, 1), 0, 1)
		State.Picking = false
		SpotBtn.Text = string.format("Spot Cast: (%.2f, %.2f)", Config.SpotX, Config.SpotY)
		PushLog("Koordinat Spot Cast diperbarui.")
	end
end))

table.insert(Conns, CloseBtn.MouseButton1Click:Connect(DestroyModule))

-- Background Watchdog & Clock
table.insert(Threads, task.spawn(function()
	while ScreenGui.Parent do
		local el = Stats.Acc + (Stats.Running and (os.clock() - Stats.T0) or 0)
		local rph = el > 5 and math.floor((Stats.Rounds / el) * 3600 + 0.5) or 0
		local pp = Stats.Casts > 0 and math.floor((Stats.Perf / Stats.Casts) * 100 + 0.5) or 0
		StatLbl.Text = string.format("%d/h   |   Perf: %d%%   |   %02d:%02d:%02d", rph, pp, math.floor(el / 3600), math.floor((el % 3600) / 60), math.floor(el % 60))

		if State.Aktif and ((os.clock() - lastBeat) > Config.WatchdogBeatTimeout or (os.clock() - lastProg) > Config.WatchdogProgTimeout) then
			PushLog("Watchdog restart siklus!", true)
			lastBeat, lastProg = os.clock(), os.clock()
			State.Gen = State.Gen + 1
			local ng = State.Gen
			table.insert(Threads, task.spawn(function() RunCycle(ng) end))
		end
		task.wait(1)
	end
end))

return {
	Start = Start,
	Stop = Stop,
	Destroy = DestroyModule,
	Adapter = Adapter,
	Config = Config
}
