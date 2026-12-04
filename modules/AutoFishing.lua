-- QUANTUMBLOXHUB Module: Auto Fishing v6.3 (Embedded Pro UI)
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local Module = {}

function Module.Mount(container, Theme, rootGui)
	local Conns = {}
	local Threads = {}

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
		SpotX = 0.50,
		SpotY = 0.50
	}

	local State = {
		Aktif = false,
		Gen = 0,
		HoldOn = false,
		CastHeld = false,
		Picking = false
	}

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

	function Adapter:TapSpot(nx, ny)
		if self.CustomProvider and self.CustomProvider.TapSpot then
			return self.CustomProvider.TapSpot(nx, ny)
		end
		if vim then
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			pcall(function()
				vim:SendMouseButtonEvent(nx * vp.X, ny * vp.Y, 0, true, game, 1)
				task.wait(0.03)
				vim:SendMouseButtonEvent(nx * vp.X, ny * vp.Y, 0, false, game, 1)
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
			pcall(function() if isHeld then mouse1press() else mouse1release() end end)
			return true
		elseif vim then
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			pcall(function() vim:SendMouseButtonEvent(Config.SpotX * vp.X, Config.SpotY * vp.Y, 0, isHeld, game, 1) end)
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

	-- UI Layout List di dalam Tab Fishing
	local ListLayout = Instance.new("UIListLayout", container)
	ListLayout.Padding = UDim.new(0, 7)
	ListLayout.SortOrder = Enum.SortOrder.LayoutOrder

	local Pad = Instance.new("UIPadding", container)
	Pad.PaddingTop = UDim.new(0, 6)
	Pad.PaddingLeft = UDim.new(0, 6)
	Pad.PaddingRight = UDim.new(0, 8)
	Pad.PaddingBottom = UDim.new(0, 8)

	local function MakeCard(order, height)
		local card = Instance.new("Frame", container)
		card.LayoutOrder = order
		card.Size = UDim2.new(1, 0, 0, height)
		card.BackgroundColor3 = Theme.Bg
		card.BorderSizePixel = 0
		Instance.new("UICorner", card).CornerRadius = UDim.new(0, 8)
		local st = Instance.new("UIStroke", card)
		st.Color = Theme.Border
		return card
	end

	-- 1. Status Card dengan Accent Stripe
	local StatusCard = MakeCard(1, 46)
	local Stripe = Instance.new("Frame", StatusCard)
	Stripe.Size = UDim2.new(0, 4, 1, -12)
	Stripe.Position = UDim2.fromOffset(6, 6)
	Stripe.BackgroundColor3 = Theme.SubText
	Instance.new("UICorner", Stripe).CornerRadius = UDim.new(1, 0)

	local PhaseLbl = Instance.new("TextLabel", StatusCard)
	PhaseLbl.Size = UDim2.new(1, -24, 0, 18)
	PhaseLbl.Position = UDim2.fromOffset(18, 6)
	PhaseLbl.BackgroundTransparency = 1
	PhaseLbl.Text = "IDLE  ·  Ready to fish"
	PhaseLbl.TextColor3 = Theme.Text
	PhaseLbl.Font = Enum.Font.GothamBold
	PhaseLbl.TextSize = 11
	PhaseLbl.TextXAlignment = Enum.TextXAlignment.Left

	local DiagLbl = Instance.new("TextLabel", StatusCard)
	DiagLbl.Size = UDim2.new(1, -24, 0, 14)
	DiagLbl.Position = UDim2.fromOffset(18, 25)
	DiagLbl.BackgroundTransparency = 1
	DiagLbl.Text = "Engine v6.3  ·  " .. (Adapter.HasInputHook and "VIM Input Connected" or "UI Simulation Mode")
	DiagLbl.TextColor3 = Theme.Accent
	DiagLbl.Font = Enum.Font.Gotham
	DiagLbl.TextSize = 10
	DiagLbl.TextXAlignment = Enum.TextXAlignment.Left

	-- 2. Progress Bar
	local ProgWrap = Instance.new("Frame", container)
	ProgWrap.LayoutOrder = 2
	ProgWrap.Size = UDim2.new(1, 0, 0, 6)
	ProgWrap.BackgroundColor3 = Theme.Bg
	Instance.new("UICorner", ProgWrap).CornerRadius = UDim.new(1, 0)

	local ProgFill = Instance.new("Frame", ProgWrap)
	ProgFill.Size = UDim2.new(0, 0, 1, 0)
	ProgFill.BackgroundColor3 = Theme.Accent
	Instance.new("UICorner", ProgFill).CornerRadius = UDim.new(1, 0)

	-- 3. 3-Column Stat Tiles
	local StatRow = Instance.new("Frame", container)
	StatRow.LayoutOrder = 3
	StatRow.Size = UDim2.new(1, 0, 0, 44)
	StatRow.BackgroundTransparency = 1

	local function CreateStatTile(xScale, label)
		local tile = Instance.new("Frame", StatRow)
		tile.Size = UDim2.new(0.318, 0, 1, 0)
		tile.Position = UDim2.new(xScale, 0, 0, 0)
		tile.BackgroundColor3 = Theme.Bg
		Instance.new("UICorner", tile).CornerRadius = UDim.new(0, 7)
		Instance.new("UIStroke", tile).Color = Theme.Border

		local val = Instance.new("TextLabel", tile)
		val.Size = UDim2.new(1, 0, 0, 22)
		val.Position = UDim2.fromOffset(0, 3)
		val.BackgroundTransparency = 1
		val.Text = "0"
		val.TextColor3 = Theme.Text
		val.Font = Enum.Font.GothamBold
		val.TextSize = 12

		local cap = Instance.new("TextLabel", tile)
		cap.Size = UDim2.new(1, 0, 0, 14)
		cap.Position = UDim2.fromOffset(0, 25)
		cap.BackgroundTransparency = 1
		cap.Text = label
		cap.TextColor3 = Theme.SubText
		cap.Font = Enum.Font.GothamBold
		cap.TextSize = 9
		return val
	end

	local TileRph = CreateStatTile(0, "ROUNDS/H")
	local TilePerf = CreateStatTile(0.341, "PERFECT")
	local TileTime = CreateStatTile(0.682, "SESSION")
	TileTime.Text = "00:00:00"

	-- 4. Primary Action Button (START / STOP)
	local StartBtn = Instance.new("TextButton", container)
	StartBtn.LayoutOrder = 4
	StartBtn.Size = UDim2.new(1, 0, 0, 34)
	StartBtn.BackgroundColor3 = Theme.Success
	StartBtn.Text = "▶   START AUTO FISHING"
	StartBtn.TextColor3 = Color3.new(1, 1, 1)
	StartBtn.Font = Enum.Font.GothamBold
	StartBtn.TextSize = 12
	Instance.new("UICorner", StartBtn).CornerRadius = UDim.new(0, 8)

	-- 5. Toggle Card: Perfect Cast
	local PerfCard = MakeCard(5, 34)
	local PerfLbl = Instance.new("TextLabel", PerfCard)
	PerfLbl.Size = UDim2.new(1, -60, 1, 0)
	PerfLbl.Position = UDim2.fromOffset(10, 0)
	PerfLbl.BackgroundTransparency = 1
	PerfLbl.Text = "Perfect Cast (Ping-Pong v6.3)"
	PerfLbl.TextColor3 = Theme.Text
	PerfLbl.Font = Enum.Font.GothamSemibold
	PerfLbl.TextSize = 11
	PerfLbl.TextXAlignment = Enum.TextXAlignment.Left

	local SwitchBg = Instance.new("TextButton", PerfCard)
	SwitchBg.Size = UDim2.fromOffset(40, 20)
	SwitchBg.Position = UDim2.new(1, -48, 0.5, -10)
	SwitchBg.BackgroundColor3 = Theme.Success
	SwitchBg.Text = ""
	Instance.new("UICorner", SwitchBg).CornerRadius = UDim.new(1, 0)

	local SwitchKnob = Instance.new("Frame", SwitchBg)
	SwitchKnob.Size = UDim2.fromOffset(16, 16)
	SwitchKnob.Position = UDim2.fromOffset(22, 2)
	SwitchKnob.BackgroundColor3 = Color3.new(1, 1, 1)
	Instance.new("UICorner", SwitchKnob).CornerRadius = UDim.new(1, 0)

	-- 6. Spot Cast Card
	local SpotCard = MakeCard(6, 34)
	local SpotLbl = Instance.new("TextLabel", SpotCard)
	SpotLbl.Size = UDim2.new(1, -85, 1, 0)
	SpotLbl.Position = UDim2.fromOffset(10, 0)
	SpotLbl.BackgroundTransparency = 1
	SpotLbl.Text = "Spot: 0.50, 0.50"
	SpotLbl.TextColor3 = Theme.Text
	SpotLbl.Font = Enum.Font.GothamSemibold
	SpotLbl.TextSize = 11
	SpotLbl.TextXAlignment = Enum.TextXAlignment.Left

	local PickBtn = Instance.new("TextButton", SpotCard)
	PickBtn.Size = UDim2.fromOffset(68, 22)
	PickBtn.Position = UDim2.new(1, -74, 0.5, -11)
	PickBtn.BackgroundColor3 = Theme.AccentDark
	PickBtn.Text = "◎ Set Spot"
	PickBtn.TextColor3 = Theme.Accent
	PickBtn.Font = Enum.Font.GothamBold
	PickBtn.TextSize = 10
	Instance.new("UICorner", PickBtn).CornerRadius = UDim.new(0, 6)

	-- 7. Terminal Log Card
	local LogCard = MakeCard(7, 42)
	local LogLbl = Instance.new("TextLabel", LogCard)
	LogLbl.Size = UDim2.new(1, -16, 1, -8)
	LogLbl.Position = UDim2.fromOffset(8, 4)
	LogLbl.BackgroundTransparency = 1
	LogLbl.Text = "[SYSTEM] Auto Fishing v6.3 siap dijalankan."
	LogLbl.TextColor3 = Theme.SubText
	LogLbl.Font = Enum.Font.Code
	LogLbl.TextSize = 10
	LogLbl.TextWrapped = true
	LogLbl.TextXAlignment = Enum.TextXAlignment.Left
	LogLbl.TextYAlignment = Enum.TextYAlignment.Top

	local function Log(msg, isErr)
		LogLbl.Text = (isErr and "[ERR] " or "[LOG] ") .. tostring(msg)
		LogLbl.TextColor3 = isErr and Theme.Danger or Theme.SubText
	end

	-- Visual Ring saat memilih Spot Cast
	local function ShowSpotRing(px, py)
		if not rootGui then return end
		local ring = Instance.new("Frame", rootGui)
		ring.Size = UDim2.fromOffset(26, 26)
		ring.Position = UDim2.fromOffset(px - 13, py - 13)
		ring.BackgroundTransparency = 1
		Instance.new("UICorner", ring).CornerRadius = UDim.new(1, 0)
		local st = Instance.new("UIStroke", ring)
		st.Color = Theme.Accent
		st.Thickness = 2.5
		task.delay(1.8, function()
			if ring and ring.Parent then ring:Destroy() end
		end)
	end

	-- Core Engine Logic
	local lastBeat, lastProg = os.clock(), os.clock()

	local function WaitMs(ms, g)
		local t = os.clock() + (ms / 1000)
		while os.clock() < t do
			if not State.Aktif or State.Gen ~= g then return false end
			task.wait(0.016)
		end
		return true
	end

	local function ReleaseAll()
		if State.CastHeld then Adapter:SetCastHold(false) State.CastHeld = false end
		if State.HoldOn then Adapter:SetCastHold(false) State.HoldOn = false end
		ProgFill.Size = UDim2.new(0, 0, 1, 0)
	end

	local function RunCycle(g)
		while State.Aktif and State.Gen == g do
			local ok, err = pcall(function()
				PhaseLbl.Text = "AIMING  ·  Tapping Spot Cast"
				Stripe.BackgroundColor3 = Theme.Accent
				lastBeat = os.clock()
				Adapter:TapSpot(Config.SpotX, Config.SpotY)
				if not WaitMs(Config.ResumeMs, g) then return end

				PhaseLbl.Text = "CASTING  ·  Charging Power"
				Stripe.BackgroundColor3 = Color3.fromRGB(251, 191, 36)
				Adapter:SetCastHold(true)
				State.CastHeld = true

				local t0 = os.clock()
				local prevFt, prevT, peakFt, peakT, platT = 0, t0, 0, 0, 0
				while (os.clock() - t0) < (Config.ChargeMax / 1000) do
					if not State.Aktif or State.Gen ~= g then ReleaseAll() return end
					lastBeat = os.clock()
					local meter = Adapter:ReadCastMeter()
					local now = os.clock()
					if meter and meter.found then
						local ft = meter.fillRatio
						ProgFill.Size = UDim2.new(math.clamp(ft, 0, 1), 0, 1, 0)
						if not Config.PerfectCast and ft >= 0.5 then break end
						local vel = (ft - prevFt) / math.max(now - prevT, 0.001)
						if ft > peakFt then peakFt, peakT = ft, now end
						if math.abs(ft - prevFt) < 0.005 and ft >= 0.86 then
							if platT == 0 then platT = now end
						else platT = 0 end

						if (ft >= 0.96 and (now - peakT) >= Config.TopHoldMs / 1000)
							or (vel > 0.05 and (ft + vel * (Config.LatMs / 1000)) >= 0.86 and ft >= 0.78)
							or (peakFt >= 0.86 and ft < peakFt - 0.02)
							or (platT > 0 and (now - platT) >= Config.PlateauMs / 1000) then
							break
						end
						prevFt, prevT = ft, now
					end
					task.wait(0.016)
				end

				ReleaseAll()
				if not WaitMs(200, g) then return end
				Stats.Casts = Stats.Casts + 1
				if Adapter:IsPerfectTextVisible() then Stats.Perf = Stats.Perf + 1 end

				PhaseLbl.Text = "WAITING  ·  Watching Reel"
				Stripe.BackgroundColor3 = Theme.Accent
				local rt0 = os.clock()
				while (os.clock() - rt0) < (Config.FindMs / 1000) do
					if not State.Aktif or State.Gen ~= g then return end
					lastBeat = os.clock()
					if Adapter:IsReelVisible() then break end
					task.wait(0.05)
				end

				PhaseLbl.Text = "MINIGAME  ·  Reeling Fish"
				Stripe.BackgroundColor3 = Theme.Success
				local mt0 = os.clock()
				while (os.clock() - mt0) < (Config.MaxMiniMs / 1000) do
					if not State.Aktif or State.Gen ~= g then ReleaseAll() return end
					lastBeat = os.clock()
					local bar = Adapter:ScanMinigameBar()
					if not bar.active then break end
					local want = bar.zonePos < bar.markerPos
					if want ~= State.HoldOn then
						Adapter:SetCastHold(want)
						State.HoldOn = want
					end
					task.wait(0.016)
				end
				ReleaseAll()

				PhaseLbl.Text = "CAUGHT  ·  Resetting Rod"
				ProgFill.Size = UDim2.new(1, 0, 1, 0)
				Stats.Rounds = Stats.Rounds + 1
				lastProg, lastBeat = os.clock(), os.clock()
				WaitMs(Config.PostMs, g)
				ProgFill.Size = UDim2.new(0, 0, 1, 0)
			end)
			if not ok then
				ReleaseAll()
				Log(err, true)
				WaitMs(1000, g)
			end
		end
		ReleaseAll()
		PhaseLbl.Text = "IDLE  ·  Ready to fish"
		Stripe.BackgroundColor3 = Theme.SubText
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
		StartBtn.Text = "▶   START AUTO FISHING"
		TweenService:Create(StartBtn, TweenInfo.new(0.18), { BackgroundColor3 = Theme.Success }):Play()
		Log("Siklus dihentikan.")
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
		StartBtn.Text = "■   STOP AUTO FISHING"
		TweenService:Create(StartBtn, TweenInfo.new(0.18), { BackgroundColor3 = Theme.Danger }):Play()
		Log("Auto Fishing berjalan (Gen " .. g .. ")")
		table.insert(Threads, task.spawn(function() RunCycle(g) end))
	end

	table.insert(Conns, StartBtn.MouseButton1Click:Connect(function()
		if State.Aktif then Stop() else Start() end
	end))

	table.insert(Conns, SwitchBg.MouseButton1Click:Connect(function()
		Config.PerfectCast = not Config.PerfectCast
		TweenService:Create(SwitchBg, TweenInfo.new(0.18), {
			BackgroundColor3 = Config.PerfectCast and Theme.Success or Theme.Border
		}):Play()
		TweenService:Create(SwitchKnob, TweenInfo.new(0.18), {
			Position = Config.PerfectCast and UDim2.fromOffset(22, 2) or UDim2.fromOffset(2, 2)
		}):Play()
	end))

	table.insert(Conns, PickBtn.MouseButton1Click:Connect(function()
		State.Picking = true
		PickBtn.Text = "Tap Air..."
		Log("Sentuh area air pada layar untuk mengatur Spot Cast.")
	end))

	table.insert(Conns, UIS.InputBegan:Connect(function(i, gp)
		if gp or not State.Picking then return end
		if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			Config.SpotX = math.clamp(i.Position.X / math.max(vp.X, 1), 0, 1)
			Config.SpotY = math.clamp(i.Position.Y / math.max(vp.Y, 1), 0, 1)
			State.Picking = false
			PickBtn.Text = "◎ Set Spot"
			SpotLbl.Text = string.format("Spot: %.2f, %.2f", Config.SpotX, Config.SpotY)
			ShowSpotRing(i.Position.X, i.Position.Y)
			Log(string.format("Spot disimpan (%.2f, %.2f)", Config.SpotX, Config.SpotY))
		end
	end))

	table.insert(Threads, task.spawn(function()
		while container and container.Parent do
			local el = Stats.Acc + (Stats.Running and (os.clock() - Stats.T0) or 0)
			local rph = el > 5 and math.floor((Stats.Rounds / el) * 3600 + 0.5) or 0
			local pp = Stats.Casts > 0 and math.floor((Stats.Perf / Stats.Casts) * 100 + 0.5) or 0
			TileRph.Text = tostring(rph)
			TilePerf.Text = tostring(pp) .. "%"
			TileTime.Text = string.format("%02d:%02d:%02d", math.floor(el / 3600), math.floor((el % 3600) / 60), math.floor(el % 60))

			if State.Aktif and ((os.clock() - lastBeat) > Config.WatchdogBeatTimeout or (os.clock() - lastProg) > Config.WatchdogProgTimeout) then
				Log("Watchdog restart siklus!", true)
				lastBeat, lastProg = os.clock(), os.clock()
				State.Gen = State.Gen + 1
				local ng = State.Gen
				table.insert(Threads, task.spawn(function() RunCycle(ng) end))
			end
			task.wait(1)
		end
	end))

	return function()
		Stop()
		for _, c in ipairs(Conns) do pcall(function() c:Disconnect() end) end
		for _, t in ipairs(Threads) do pcall(task.cancel, t) end
	end
end

return Module
