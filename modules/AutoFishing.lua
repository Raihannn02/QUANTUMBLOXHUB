-- QUANTUMBLOXHUB Module: Auto Fishing v6.5 (True Executor Automation - Zero Mouse/Keyboard)
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local LocalPlayer = Players.LocalPlayer
local Module = {}

function Module.Mount(container, Theme, rootGui)
	local Conns = {}
	local Threads = {}

	local Config = {
		BiteMs = 25000,
		PostMs = 2600,
		ResumeMs = 200,
		MaxMiniMs = 60000,
		ChargeMax = 3800,
		PlateauMs = 75,
		TopHoldMs = 25,
		LatMs = 25,
		FindMs = 2500,
		WatchdogBeatTimeout = 20,
		WatchdogProgTimeout = 150,
		PerfectCast = true,
		SpotX = 0.54,
		SpotY = 0.48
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

	-- ========================================================================
	-- 1. EXECUTOR ENGINE BRIDGE (Tanpa Gerak Mouse / Tanpa Keyboard Fisik)
	-- ========================================================================
	local hasFireSignal = (type(firesignal) == "function")
	local hasGetConns = (type(getconnections) == "function")

	local function GetEquippedRod()
		local char = LocalPlayer and LocalPlayer.Character
		if not char then return nil end
		local tool = char:FindFirstChildOfClass("Tool")
		if tool then return tool end

		-- Jika joran belum dipegang, cari di Backpack dan pasang otomatis
		local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
		if bp then
			for _, item in ipairs(bp:GetChildren()) do
				if item:IsA("Tool") then
					local nm = string.lower(item.Name)
					if string.find(nm, "rod", 1, true) or string.find(nm, "fish", 1, true) or string.find(nm, "pancing", 1, true) then
						local hum = char:FindFirstChildOfClass("Humanoid")
						if hum then
							pcall(function() hum:EquipTool(item) end)
							return item
						end
					end
				end
			end
		end
		return nil
	end

	-- Konversi titik Spot (0..1) menjadi koordinat 3D dunia (Vector3) via Raycast
	local function GetSpotWorldPosition()
		local cam = workspace.CurrentCamera
		if not cam then return Vector3.new(0, 0, 0) end
		local vp = cam.ViewportSize
		local ray = cam:ViewportPointToRay(Config.SpotX * vp.X, Config.SpotY * vp.Y)

		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		if LocalPlayer and LocalPlayer.Character then
			params.FilterDescendantsInstances = { LocalPlayer.Character }
		end

		local result = workspace:Raycast(ray.Origin, ray.Direction * 500, params)
		if result then
			return result.Position
		end
		return ray.Origin + (ray.Direction * 35)
	end

	-- Arahkan karakter menghadap titik Spot Cast secara halus tanpa menggerakkan mouse
	local function FaceCharacterToSpot()
		local char = LocalPlayer and LocalPlayer.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not hrp then return end
		local targetPos = GetSpotWorldPosition()
		local lookPos = Vector3.new(targetPos.X, hrp.Position.Y, targetPos.Z)
		if (lookPos - hrp.Position).Magnitude > 0.5 then
			pcall(function()
				hrp.CFrame = CFrame.lookAt(hrp.Position, lookPos)
			end)
		end
	end

	-- Trigger sinyal koneksi Luau secara langsung
	local function TriggerSignal(signalObj, ...)
		if not signalObj then return end
		local args = { ... }
		if hasFireSignal then
			pcall(function() firesignal(signalObj, unpack(args)) end)
		elseif hasGetConns then
			pcall(function()
				for _, conn in ipairs(getconnections(signalObj)) do
					if conn.Enabled and conn.Function then
						task.spawn(conn.Function, unpack(args))
					elseif conn.Fire then
						conn:Fire(unpack(args))
					end
				end
			end)
		end
	end

	-- Simulasikan InputObject ke UserInputService & GuiButton tanpa menggerakkan kursor
	local function DispatchEngineHold(targetBtn, isHeld)
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		local pos2D = Vector2.new(Config.SpotX * vp.X, Config.SpotY * vp.Y)

		if targetBtn and targetBtn:IsA("GuiObject") then
			pos2D = targetBtn.AbsolutePosition + (targetBtn.AbsoluteSize * 0.5)
		end

		local fakeInput = {
			UserInputType = Enum.UserInputType.MouseButton1,
			UserInputState = isHeld and Enum.UserInputState.Begin or Enum.UserInputState.End,
			Position = Vector3.new(pos2D.X, pos2D.Y, 0),
			Delta = Vector3.zero,
			KeyCode = Enum.KeyCode.Unknown
		}

		-- 1. Trigger pada GuiButton spesifik (jika ada)
		if targetBtn then
			if isHeld then
				if targetBtn:IsA("GuiButton") then
					TriggerSignal(targetBtn.MouseButton1Down, pos2D.X, pos2D.Y)
				end
				TriggerSignal(targetBtn.InputBegan, fakeInput)
			else
				if targetBtn:IsA("GuiButton") then
					TriggerSignal(targetBtn.MouseButton1Up, pos2D.X, pos2D.Y)
					TriggerSignal(targetBtn.MouseButton1Click)
					TriggerSignal(targetBtn.Activated, fakeInput, 1)
				end
				TriggerSignal(targetBtn.InputEnded, fakeInput)
			end
		end

		-- 2. Trigger global UserInputService listeners (untuk "Click & Hold Anywhere!")
		if isHeld then
			TriggerSignal(UIS.InputBegan, fakeInput, false)
			TriggerSignal(UIS.TouchStarted, fakeInput, false)
		else
			TriggerSignal(UIS.InputEnded, fakeInput, false)
			TriggerSignal(UIS.TouchEnded, fakeInput, false)
		end

		-- 3. Trigger langsung pada Fishing Rod Tool
		local rod = GetEquippedRod()
		if rod then
			pcall(function()
				if isHeld then
					rod:Activate()
				else
					rod:Deactivate()
				end
			end)
		end
	end

	-- ========================================================================
	-- 2. REAL PLAYERGUI DETECTOR (Cast Btn, Reel In, Cast Meter, Minigame)
	-- ========================================================================
	local CacheUI = {
		CastBtn = nil,
		ReelBtn = nil,
		MiniOverlay = nil,
		MeterBg = nil,
		MeterFill = nil,
		MiniBar = nil
	}

	local function IsVisibleTree(obj)
		local cur = obj
		while cur and cur ~= game do
			if cur:IsA("GuiObject") and not cur.Visible then
				return false
			elseif cur:IsA("LayerCollector") and not cur.Enabled then
				return false
			end
			cur = cur.Parent
		end
		return true
	end

	local function ScanActionButtons()
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return nil, nil end

		local castBtn, reelBtn = nil, nil
		for _, desc in ipairs(pg:GetDescendants()) do
			if (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc) then
				local txt = string.lower(desc.Text or "")
				if txt == "cast" then
					castBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
				elseif string.find(txt, "reel", 1, true) then
					reelBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
				end
			end
		end
		CacheUI.CastBtn = castBtn
		CacheUI.ReelBtn = reelBtn
		return castBtn, reelBtn
	end

	-- Membaca tingkat pengisian meter lemparan (mendukung Frame, ImageLabel, CanvasGroup)
	local function ReadCastMeterReal()
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return false, 0 end

		local function computeRatio(bg, fill)
			if not (bg and fill and bg.Parent and fill.Parent) then return nil end
			if not (IsVisibleTree(bg) and IsVisibleTree(fill)) then return nil end
			local bgH = bg.AbsoluteSize.Y
			if bgH < 30 then return nil end
			local fillH = fill.AbsoluteSize.Y
			if fillH > 0 and fillH <= bgH + 2 then
				return math.clamp(fillH / bgH, 0, 1)
			end
			return nil
		end

		if CacheUI.MeterBg and CacheUI.MeterFill then
			local r = computeRatio(CacheUI.MeterBg, CacheUI.MeterFill)
			if r ~= nil then return true, r end
		end

		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

		for _, obj in ipairs(pg:GetDescendants()) do
			if obj:IsA("GuiObject") and obj.Visible and obj.AbsoluteSize.X >= 5 and obj.AbsoluteSize.X <= 36 and obj.AbsoluteSize.Y >= 50 and obj.AbsoluteSize.Y <= 240 then
				local cx = (obj.AbsolutePosition.X + obj.AbsoluteSize.X * 0.5) / vp.X
				local cy = (obj.AbsolutePosition.Y + obj.AbsoluteSize.Y * 0.5) / vp.Y
				if cx >= 0.30 and cx <= 0.70 and cy >= 0.20 and cy <= 0.75 and IsVisibleTree(obj) then
					for _, child in ipairs(obj:GetChildren()) do
						if child:IsA("GuiObject") and child.Visible and child.AbsoluteSize.X >= 3 then
							local r = computeRatio(obj, child)
							if r ~= nil then
								CacheUI.MeterBg = obj
								CacheUI.MeterFill = child
								return true, r
							end
						end
					end
				end
			end
		end
		return false, 0
	end

	local function CheckPerfectTextReal()
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return false end
		for _, desc in ipairs(pg:GetDescendants()) do
			if (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc) then
				local txt = string.upper(desc.Text or "")
				if string.find(txt, "PERFECT", 1, true) then
					return true
				end
			end
		end
		return false
	end

	-- Pindai Bar Minigame + Area Klik Minigame
	local function ScanMinigameReal()
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return false, 0.5, 0.5, 0.2 end

		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

		local barContainer = CacheUI.MiniBar
		if not (barContainer and barContainer.Parent and IsVisibleTree(barContainer) and barContainer.AbsoluteSize.X > vp.X * 0.22) then
			barContainer = nil
			for _, obj in ipairs(pg:GetDescendants()) do
				if obj:IsA("GuiObject") and obj.Visible and obj.AbsoluteSize.X >= vp.X * 0.22 and obj.AbsoluteSize.Y >= 12 and obj.AbsoluteSize.Y <= 75 then
					local cy = (obj.AbsolutePosition.Y + obj.AbsoluteSize.Y * 0.5) / vp.Y
					local cx = (obj.AbsolutePosition.X + obj.AbsoluteSize.X * 0.5) / vp.X
					if cy >= 0.72 and cy <= 0.96 and cx >= 0.30 and cx <= 0.70 and IsVisibleTree(obj) then
						local visChildren = 0
						for _, ch in ipairs(obj:GetChildren()) do
							if ch:IsA("GuiObject") and ch.Visible then visChildren = visChildren + 1 end
						end
						if visChildren >= 2 then
							barContainer = obj
							CacheUI.MiniBar = obj
							break
						end
					end
				end
			end
		end

		if not barContainer then
			return false, 0.5, 0.5, 0.2
		end

		-- Cari tombol overlay full-screen / minigame jika ada
		local overlayBtn = barContainer:FindFirstAncestorWhichIsA("GuiButton")
		if not overlayBtn and barContainer.Parent then
			overlayBtn = barContainer.Parent:FindFirstChildWhichIsA("GuiButton")
		end
		CacheUI.MiniOverlay = overlayBtn or barContainer

		local barLeft = barContainer.AbsolutePosition.X
		local barWidth = math.max(barContainer.AbsoluteSize.X, 1)

		local zoneCenter, zoneWidthNorm = nil, 0.2
		local markerCenter = nil

		for _, ch in ipairs(barContainer:GetDescendants()) do
			if ch:IsA("GuiObject") and ch.Visible and ch ~= barContainer then
				local w = ch.AbsoluteSize.X
				local h = ch.AbsoluteSize.Y
				if h >= barContainer.AbsoluteSize.Y * 0.40 and w > 0 and w < barWidth * 0.94 then
					local centerNorm = ((ch.AbsolutePosition.X + w * 0.5) - barLeft) / barWidth
					if w <= 18 then
						markerCenter = math.clamp(centerNorm, 0, 1)
					else
						zoneCenter = math.clamp(centerNorm, 0, 1)
						zoneWidthNorm = w / barWidth
					end
				end
			end
		end

		if zoneCenter ~= nil and markerCenter ~= nil then
			return true, markerCenter, zoneCenter, zoneWidthNorm
		end
		return false, 0.5, 0.5, 0.2
	end

	-- ========================================================================
	-- 3. UI PANEL (Embedded di Tab Fishing QUANTUMBLOXHUB)
	-- ========================================================================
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
		Instance.new("UIStroke", card).Color = Theme.Border
		return card
	end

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
	PhaseLbl.Text = "IDLE  ·  Zero-Mouse Auto Ready"
	PhaseLbl.TextColor3 = Theme.Text
	PhaseLbl.Font = Enum.Font.GothamBold
	PhaseLbl.TextSize = 11
	PhaseLbl.TextXAlignment = Enum.TextXAlignment.Left

	local modeInfo = (hasFireSignal or hasGetConns) and "Executor Signal Hook Active" or "Tool Direct Mode"
	local DiagLbl = Instance.new("TextLabel", StatusCard)
	DiagLbl.Size = UDim2.new(1, -24, 0, 14)
	DiagLbl.Position = UDim2.fromOffset(18, 25)
	DiagLbl.BackgroundTransparency = 1
	DiagLbl.Text = "Engine v6.5  ·  " .. modeInfo
	DiagLbl.TextColor3 = Theme.Accent
	DiagLbl.Font = Enum.Font.Gotham
	DiagLbl.TextSize = 10
	DiagLbl.TextXAlignment = Enum.TextXAlignment.Left

	local ProgWrap = Instance.new("Frame", container)
	ProgWrap.LayoutOrder = 2
	ProgWrap.Size = UDim2.new(1, 0, 0, 6)
	ProgWrap.BackgroundColor3 = Theme.Bg
	Instance.new("UICorner", ProgWrap).CornerRadius = UDim.new(1, 0)

	local ProgFill = Instance.new("Frame", ProgWrap)
	ProgFill.Size = UDim2.new(0, 0, 1, 0)
	ProgFill.BackgroundColor3 = Theme.Accent
	Instance.new("UICorner", ProgFill).CornerRadius = UDim.new(1, 0)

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

	local StartBtn = Instance.new("TextButton", container)
	StartBtn.LayoutOrder = 4
	StartBtn.Size = UDim2.new(1, 0, 0, 34)
	StartBtn.BackgroundColor3 = Theme.Success
	StartBtn.Text = "▶   START AUTO FISHING"
	StartBtn.TextColor3 = Color3.new(1, 1, 1)
	StartBtn.Font = Enum.Font.GothamBold
	StartBtn.TextSize = 12
	Instance.new("UICorner", StartBtn).CornerRadius = UDim.new(0, 8)

	local PerfCard = MakeCard(5, 34)
	local PerfLbl = Instance.new("TextLabel", PerfCard)
	PerfLbl.Size = UDim2.new(1, -60, 1, 0)
	PerfLbl.Position = UDim2.fromOffset(10, 0)
	PerfLbl.BackgroundTransparency = 1
	PerfLbl.Text = "Perfect Cast (Auto Meter)"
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

	local SpotCard = MakeCard(6, 34)
	local SpotLbl = Instance.new("TextLabel", SpotCard)
	SpotLbl.Size = UDim2.new(1, -85, 1, 0)
	SpotLbl.Position = UDim2.fromOffset(10, 0)
	SpotLbl.BackgroundTransparency = 1
	SpotLbl.Text = string.format("Spot: %.2f, %.2f", Config.SpotX, Config.SpotY)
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

	local LogCard = MakeCard(7, 42)
	local LogLbl = Instance.new("TextLabel", LogCard)
	LogLbl.Size = UDim2.new(1, -16, 1, -8)
	LogLbl.Position = UDim2.fromOffset(8, 4)
	LogLbl.BackgroundTransparency = 1
	LogLbl.Text = "[SYSTEM] v6.5 Zero-Mouse siap. Mouse/KB bebas dipakai."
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

	-- ========================================================================
	-- 4. TRUE AUTOMATIC FISHING ENGINE (ZERO CURSOR / ZERO KEYBOARD)
	-- ========================================================================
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
		if State.CastHeld then
			DispatchEngineHold(CacheUI.CastBtn, false)
			State.CastHeld = false
		end
		if State.HoldOn then
			DispatchEngineHold(CacheUI.MiniOverlay, false)
			State.HoldOn = false
		end
		ProgFill.Size = UDim2.new(0, 0, 1, 0)
	end

	local function RunCycle(g)
		while State.Aktif and State.Gen == g do
			local ok, err = pcall(function()
				ScanActionButtons()

				local miniNow = ScanMinigameReal()
				if not miniNow then
					-- FASE 1: Pastikan Joran terpasang & arahkan karakter ke titik air
					PhaseLbl.Text = "AIMING  ·  Mengunci Arah Air"
					Stripe.BackgroundColor3 = Theme.Accent
					lastBeat = os.clock()

					GetEquippedRod()
					FaceCharacterToSpot()
					if not WaitMs(Config.ResumeMs, g) then return end

					-- FASE 2: Mulai Cast via Engine Signal (Tanpa Gerak Mouse)
					PhaseLbl.Text = "CASTING  ·  Mengisi Power Meter"
					Stripe.BackgroundColor3 = Color3.fromRGB(251, 191, 36)
					ScanActionButtons()
					DispatchEngineHold(CacheUI.CastBtn, true)
					State.CastHeld = true

					local t0 = os.clock()
					local prevFt, prevT, peakFt, peakT, platT = 0, t0, 0, 0, 0

					while (os.clock() - t0) < (Config.ChargeMax / 1000) do
						if not State.Aktif or State.Gen ~= g then ReleaseAll() return end
						lastBeat = os.clock()

						local found, ft = ReadCastMeterReal()
						local now = os.clock()

						if found then
							ProgFill.Size = UDim2.new(math.clamp(ft, 0, 1), 0, 1, 0)

							if not Config.PerfectCast and ft >= 0.45 then
								break
							end

							local vel = (ft - prevFt) / math.max(now - prevT, 0.001)
							if ft > peakFt then peakFt, peakT = ft, now end

							if math.abs(ft - prevFt) < 0.008 and ft >= 0.85 then
								if platT == 0 then platT = now end
							else
								platT = 0
							end

							local hitPeak = (ft >= 0.94) and ((now - peakT) >= (Config.TopHoldMs / 1000))
							local hitAntic = (vel > 0.05) and ((ft + vel * (Config.LatMs / 1000)) >= 0.87) and (ft >= 0.78)
							local hitDrop = (peakFt >= 0.85) and (ft < peakFt - 0.025)
							local hitPlat = (platT > 0) and ((now - platT) >= (Config.PlateauMs / 1000))

							if hitPeak or hitAntic or hitDrop or hitPlat then
								Log(string.format("Auto-Release pada %.0f%%", ft * 100))
								break
							end

							prevFt, prevT = ft, now
						else
							local fallbackDur = Config.PerfectCast and 1.25 or 0.45
							local elapsed = now - t0
							ProgFill.Size = UDim2.new(math.clamp(elapsed / fallbackDur, 0, 1), 0, 1, 0)
							if elapsed >= fallbackDur then
								Log("Auto-Release (Timer Mode)")
								break
							end
						end

						task.wait(0.016)
					end

					ReleaseAll()
					if not WaitMs(350, g) then return end

					Stats.Casts = Stats.Casts + 1
					if CheckPerfectTextReal() then
						Stats.Perf = Stats.Perf + 1
						Log("PERFECT CAST berhasil!")
					end

					-- FASE 3: Tunggu Ikan Menyambar
					PhaseLbl.Text = "WAITING  ·  Menunggu Gigitan"
					Stripe.BackgroundColor3 = Theme.Accent
					local biteT0 = os.clock()
					local gotBite = false

					while (os.clock() - biteT0) < (Config.BiteMs / 1000) do
						if not State.Aktif or State.Gen ~= g then return end
						lastBeat = os.clock()

						local activeMini = ScanMinigameReal()
						if activeMini then
							gotBite = true
							break
						end

						local _, reelBtn = ScanActionButtons()
						if (os.clock() - biteT0) > 4.0 and not reelBtn and not activeMini then
							Log("Umpan belum mendarat, mengulang cast...")
							break
						end

						task.wait(0.05)
					end

					if not gotBite then
						return
					end
				end

				-- FASE 4: MINIGAME OTOMATIS (Tanpa Sentuh Layar / Mouse)
				PhaseLbl.Text = "MINIGAME  ·  Auto Reeling..."
				Stripe.BackgroundColor3 = Theme.Success
				Log("Minigame terdeteksi! Mengontrol bar otomatis...")

				local miniT0 = os.clock()
				local prevM, prevZ, prevMT = nil, nil, os.clock()
				local absentFrames = 0

				while (os.clock() - miniT0) < (Config.MaxMiniMs / 1000) do
					if not State.Aktif or State.Gen ~= g then ReleaseAll() return end
					lastBeat = os.clock()

					local active, mPos, zPos, zWidth = ScanMinigameReal()
					local now = os.clock()

					if active then
						absentFrames = 0
						ProgFill.Size = UDim2.new(mPos, 0, 1, 0)

						local dt = math.max(now - prevMT, 0.01)
						local vm = prevM and ((mPos - prevM) / dt) or 0
						local vz = prevZ and ((zPos - prevZ) / dt) or 0
						prevM, prevZ, prevMT = mPos, zPos, now

						local lookAhead = 0.055
						local predDiff = (mPos + vm * lookAhead) - (zPos + vz * lookAhead)
						local deadzone = math.clamp(zWidth * 0.14, 0.015, 0.04)

						local wantHold = State.HoldOn
						if predDiff > deadzone then
							wantHold = true
						elseif predDiff < -deadzone then
							wantHold = false
						end

						if wantHold ~= State.HoldOn then
							DispatchEngineHold(CacheUI.MiniOverlay, wantHold)
							State.HoldOn = wantHold
						end
					else
						absentFrames = absentFrames + 1
						if absentFrames > 12 then
							break
						end
					end

					task.wait(0.016)
				end

				ReleaseAll()

				-- FASE 5: Selesai & Reset
				PhaseLbl.Text = "CAUGHT  ·  Siklus Selesai"
				ProgFill.Size = UDim2.new(1, 0, 1, 0)
				Stats.Rounds = Stats.Rounds + 1
				lastProg, lastBeat = os.clock(), os.clock()
				Log("Ikan selesai diproses! Menunggu siklus berikutnya...")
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
		PhaseLbl.Text = "IDLE  ·  Zero-Mouse Auto Ready"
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
		Log("Auto Fishing dihentikan.")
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
		Log("Auto Fishing v6.5 aktif (Zero-Mouse Mode).")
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
		Log("Sentuh area air sekali saja untuk mengunci arah lemparan.")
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
			FaceCharacterToSpot()
			Log(string.format("Arah air terkunci (%.2f, %.2f)", Config.SpotX, Config.SpotY))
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
