-- QUANTUMBLOXHUB Module: Auto Fishing v6.4 (Real PlayerGui Scanner & Full Fix)
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")

local LocalPlayer = Players.LocalPlayer
local Module = {}

function Module.Mount(container, Theme, rootGui)
	local Conns = {}
	local Threads = {}

	local Config = {
		BiteMs = 25000,
		PostMs = 2800,
		ResumeMs = 250,
		MaxMiniMs = 60000,
		ChargeMax = 4000,
		PlateauMs = 80,
		TopHoldMs = 25,
		LatMs = 35,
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
	-- 1. INPUT ENGINE (GuiInset Corrected + Touch/Mouse + Button Signal)
	-- ========================================================================
	local vim = nil
	pcall(function() vim = game:GetService("VirtualInputManager") end)

	local function GetInset()
		local ok, inset = pcall(function() return GuiService:GetGuiInset() end)
		return ok and inset or Vector2.new(0, 0)
	end

	local function FireButtonSignals(btn)
		if not btn then return end
		if type(firesignal) == "function" then
			pcall(firesignal, btn.MouseButton1Click)
			pcall(firesignal, btn.Activated)
		elseif type(getconnections) == "function" then
			pcall(function()
				for _, c in ipairs(getconnections(btn.MouseButton1Click)) do c:Fire() end
				for _, c in ipairs(getconnections(btn.Activated)) do c:Fire() end
			end)
		end
	end

	local function HoldButtonSignals(btn, isHeld)
		if not btn then return end
		if type(firesignal) == "function" then
			if isHeld then
				pcall(firesignal, btn.MouseButton1Down)
				pcall(firesignal, btn.InputBegan)
			else
				pcall(firesignal, btn.MouseButton1Up)
				pcall(firesignal, btn.MouseButton1Click)
				pcall(firesignal, btn.InputEnded)
			end
		elseif type(getconnections) == "function" then
			pcall(function()
				local sig = isHeld and btn.MouseButton1Down or btn.MouseButton1Up
				for _, c in ipairs(getconnections(sig)) do c:Fire() end
			end)
		end
	end

	local function SendScreenTap(nx, ny)
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		local inset = GetInset()
		local px = (nx * vp.X) + inset.X
		local py = (ny * vp.Y) + inset.Y
		if vim then
			pcall(function()
				vim:SendMouseMoveEvent(px, py, game)
				vim:SendMouseButtonEvent(px, py, 0, true, game, 1)
				task.wait(0.04)
				vim:SendMouseButtonEvent(px, py, 0, false, game, 1)
			end)
		end
	end

	local function SendScreenHold(nx, ny, isHeld)
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		local inset = GetInset()
		local px = (nx * vp.X) + inset.X
		local py = (ny * vp.Y) + inset.Y
		if type(mouse1press) == "function" and type(mouse1release) == "function" then
			pcall(function()
				if isHeld then mouse1press() else mouse1release() end
			end)
		end
		if vim then
			pcall(function()
				if isHeld then vim:SendMouseMoveEvent(px, py, game) end
				vim:SendMouseButtonEvent(px, py, 0, isHeld, game, 1)
			end)
		end
	end

	-- ========================================================================
	-- 2. REAL PLAYERGUI DETECTOR (Cast Btn, Meter, Reel In, Minigame Bar)
	-- ========================================================================
	local CacheUI = {
		CastBtn = nil,
		ReelBtn = nil,
		MeterFill = nil,
		MeterBg = nil,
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

	-- Cari tombol CAST dan Reel In di PlayerGui
	local function FindGameButtons()
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return nil, nil end

		local castBtn, reelBtn = nil, nil
		for _, desc in ipairs(pg:GetDescendants()) do
			if desc:IsA("TextLabel") or desc:IsA("TextButton") then
				local txt = string.lower(desc.Text or "")
				if txt == "cast" and IsVisibleTree(desc) then
					castBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
				elseif string.find(txt, "reel in", 1, true) and IsVisibleTree(desc) then
					reelBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
				end
			end
		end
		CacheUI.CastBtn = castBtn
		CacheUI.ReelBtn = reelBtn
		return castBtn, reelBtn
	end

	-- Baca Meter Perfect Cast (Bar vertikal di dekat karakter saat tahan cast)
	local function ReadCastMeterReal()
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return false, 0 end

		-- Cek cache terlebih dahulu
		if CacheUI.MeterFill and CacheUI.MeterFill.Parent and IsVisibleTree(CacheUI.MeterFill) then
			local parentBg = CacheUI.MeterFill.Parent
			if parentBg and parentBg:IsA("GuiObject") and parentBg.AbsoluteSize.Y > 20 then
				local ratio = math.clamp(CacheUI.MeterFill.AbsoluteSize.Y / parentBg.AbsoluteSize.Y, 0, 1)
				return true, ratio
			end
		end

		-- Pindai frame vertikal tipis di area tengah layar (X: 35%-65%, Y: 30%-70%)
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

		for _, obj in ipairs(pg:GetDescendants()) do
			if obj:IsA("Frame") and obj.Visible and obj.AbsoluteSize.X >= 6 and obj.AbsoluteSize.X <= 32 and obj.AbsoluteSize.Y >= 55 and obj.AbsoluteSize.Y <= 220 then
				local cx = (obj.AbsolutePosition.X + obj.AbsoluteSize.X * 0.5) / vp.X
				local cy = (obj.AbsolutePosition.Y + obj.AbsoluteSize.Y * 0.5) / vp.Y
				if cx >= 0.35 and cx <= 0.65 and cy >= 0.25 and cy <= 0.72 and IsVisibleTree(obj) then
					-- Cari child fill di dalamnya
					for _, child in ipairs(obj:GetChildren()) do
						if child:IsA("Frame") and child.Visible and child.AbsoluteSize.X >= 4 then
							CacheUI.MeterBg = obj
							CacheUI.MeterFill = child
							local ratio = math.clamp(child.AbsoluteSize.Y / math.max(obj.AbsoluteSize.Y, 1), 0, 1)
							return true, ratio
						end
					end
				end
			end
		end
		return false, 0
	end

	-- Cek teks "PERFECT" muncul setelah cast dilepas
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

	-- Pindai Bar Minigame ("Click & Hold Anywhere!" + Bar Horizontal + Zona Hijau + Garis Emas)
	local function ScanMinigameReal()
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return false, 0.5, 0.5, 0.2 end

		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

		-- Cari container bar horizontal lebar di bagian bawah layar (Y: 75%-95%, Lebar > 25% layar)
		local barContainer = CacheUI.MiniBar
		if not (barContainer and barContainer.Parent and IsVisibleTree(barContainer) and barContainer.AbsoluteSize.X > vp.X * 0.25) then
			barContainer = nil
			for _, obj in ipairs(pg:GetDescendants()) do
				if obj:IsA("GuiObject") and obj.Visible and obj.AbsoluteSize.X >= vp.X * 0.25 and obj.AbsoluteSize.Y >= 14 and obj.AbsoluteSize.Y <= 70 then
					local cy = (obj.AbsolutePosition.Y + obj.AbsoluteSize.Y * 0.5) / vp.Y
					local cx = (obj.AbsolutePosition.X + obj.AbsoluteSize.X * 0.5) / vp.X
					if cy >= 0.75 and cy <= 0.96 and cx >= 0.35 and cx <= 0.65 and IsVisibleTree(obj) then
						-- Pastikan punya minimal 2 child (zona berwarna + marker garis)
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

		local barLeft = barContainer.AbsolutePosition.X
		local barWidth = math.max(barContainer.AbsoluteSize.X, 1)

		local zoneCenter, zoneWidthNorm = nil, 0.2
		local markerCenter = nil

		for _, ch in ipairs(barContainer:GetDescendants()) do
			if ch:IsA("GuiObject") and ch.Visible and ch ~= barContainer then
				local w = ch.AbsoluteSize.X
				local h = ch.AbsoluteSize.Y
				if h >= barContainer.AbsoluteSize.Y * 0.45 and w > 0 and w < barWidth * 0.92 then
					local centerNorm = ((ch.AbsolutePosition.X + w * 0.5) - barLeft) / barWidth
					if w <= 16 then
						-- Garis marker tipis (emas/kuning/putih)
						markerCenter = math.clamp(centerNorm, 0, 1)
					elseif w > 16 then
						-- Zona berwarna (hijau/kuning/merah)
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
	PhaseLbl.Text = "IDLE  ·  Ready to fish"
	PhaseLbl.TextColor3 = Theme.Text
	PhaseLbl.Font = Enum.Font.GothamBold
	PhaseLbl.TextSize = 11
	PhaseLbl.TextXAlignment = Enum.TextXAlignment.Left

	local DiagLbl = Instance.new("TextLabel", StatusCard)
	DiagLbl.Size = UDim2.new(1, -24, 0, 14)
	DiagLbl.Position = UDim2.fromOffset(18, 25)
	DiagLbl.BackgroundTransparency = 1
	DiagLbl.Text = "Engine v6.4  ·  Real PlayerGui Scanner"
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
	LogLbl.Text = "[SYSTEM] v6.4 siap. Tekan Start untuk memancing."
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
	-- 4. FIXED FISHING LOOP (CAST + PERFECT CAST + MINIGAME)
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

	local function SetHoldAction(isHeld, useCastBtn)
		local castBtn = useCastBtn and CacheUI.CastBtn or nil
		if castBtn and castBtn:IsA("GuiButton") then
			HoldButtonSignals(castBtn, isHeld)
			local absPos = castBtn.AbsolutePosition
			local absSize = castBtn.AbsoluteSize
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			local bx = (absPos.X + absSize.X * 0.5) / math.max(vp.X, 1)
			local by = (absPos.Y + absSize.Y * 0.5) / math.max(vp.Y, 1)
			SendScreenHold(bx, by, isHeld)
		else
			SendScreenHold(Config.SpotX, Config.SpotY, isHeld)
		end
	end

	local function ReleaseAll()
		if State.CastHeld then
			SetHoldAction(false, true)
			State.CastHeld = false
		end
		if State.HoldOn then
			SetHoldAction(false, false)
			State.HoldOn = false
		end
		ProgFill.Size = UDim2.new(0, 0, 1, 0)
	end

	local function RunCycle(g)
		while State.Aktif and State.Gen == g do
			local ok, err = pcall(function()
				FindGameButtons()

				-- Cek jika minigame sudah aktif di layar
				local miniNow = ScanMinigameReal()
				if not miniNow then
					-- FASE 1: Arahkan karakter ke Spot Cast (Air)
					PhaseLbl.Text = "AIMING  ·  Tap Spot Cast"
					Stripe.BackgroundColor3 = Theme.Accent
					lastBeat = os.clock()
					SendScreenTap(Config.SpotX, Config.SpotY)
					if not WaitMs(Config.ResumeMs, g) then return end

					-- FASE 2: Tahan Cast & Pantau Meter Perfect Cast
					PhaseLbl.Text = "CASTING  ·  Holding Cast"
					Stripe.BackgroundColor3 = Color3.fromRGB(251, 191, 36)
					FindGameButtons()
					SetHoldAction(true, true)
					State.CastHeld = true

					local t0 = os.clock()
					local prevFt, prevT, peakFt, peakT, platT = 0, t0, 0, 0, 0
					local meterDetected = false

					while (os.clock() - t0) < (Config.ChargeMax / 1000) do
						if not State.Aktif or State.Gen ~= g then ReleaseAll() return end
						lastBeat = os.clock()

						local found, ft = ReadCastMeterReal()
						local now = os.clock()

						if found then
							meterDetected = true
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

							-- Rilis tepat di zona hijau atas (~86% - 100%)
							local hitPeak = (ft >= 0.94) and ((now - peakT) >= (Config.TopHoldMs / 1000))
							local hitAntic = (vel > 0.05) and ((ft + vel * (Config.LatMs / 1000)) >= 0.87) and (ft >= 0.78)
							local hitDrop = (peakFt >= 0.85) and (ft < peakFt - 0.025)
							local hitPlat = (platT > 0) and ((now - platT) >= (Config.PlateauMs / 1000))

							if hitPeak or hitAntic or hitDrop or hitPlat then
								Log(string.format("Cast dilepas pada %.0f%%", ft * 100))
								break
							end

							prevFt, prevT = ft, now
						else
							-- Fallback jika meter UI tersembunyi: tahan 1.25 detik untuk Perfect Cast
							local fallbackDur = Config.PerfectCast and 1.25 or 0.45
							local elapsed = now - t0
							ProgFill.Size = UDim2.new(math.clamp(elapsed / fallbackDur, 0, 1), 0, 1, 0)
							if elapsed >= fallbackDur then
								Log("Cast dilepas (Timer Fallback)")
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
						Log("PERFECT CAST terdeteksi!")
					end

					-- FASE 3: Tunggu Umpan Mendarat ("Reel In.." muncul)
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

						-- Jika tombol Reel In hilang setelah sempat muncul > 2 detik tanpa minigame, cast ulang
						local _, reelBtn = FindGameButtons()
						if (os.clock() - biteT0) > 4.0 and not reelBtn and not activeMini then
							Log("Umpan tidak di air / hilang, mengulang cast...")
							break
						end

						task.wait(0.05)
					end

					if not gotBite then
						return
					end
				end

				-- FASE 4: MINIGAME CONTROLLER (Zona Hijau Mengejar Garis Emas)
				PhaseLbl.Text = "MINIGAME  ·  Menarik Ikan!"
				Stripe.BackgroundColor3 = Theme.Success
				Log("Minigame aktif! Mengontrol bar...")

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

						-- Hitung kecepatan relatif garis emas vs zona hijau
						local dt = math.max(now - prevMT, 0.01)
						local vm = prevM and ((mPos - prevM) / dt) or 0
						local vz = prevZ and ((zPos - prevZ) / dt) or 0
						prevM, prevZ, prevMT = mPos, zPos, now

						-- Prediksi posisi 60ms ke depan untuk meredam kelembaman bar
						local lookAhead = 0.06
						local predDiff = (mPos + vm * lookAhead) - (zPos + vz * lookAhead)
						local deadzone = math.clamp(zWidth * 0.14, 0.015, 0.04)

						local wantHold = State.HoldOn
						if predDiff > deadzone then
							wantHold = true  -- Garis emas di kanan -> Tahan agar zona naik ke kanan
						elseif predDiff < -deadzone then
							wantHold = false -- Garis emas di kiri -> Lepas agar zona turun ke kiri
						end

						if wantHold ~= State.HoldOn then
							SetHoldAction(wantHold, false)
							State.HoldOn = wantHold
						end
					else
						absentFrames = absentFrames + 1
						if absentFrames > 12 then
							-- Bar minigame sudah menghilang (ikan tertangkap atau lepas)
							break
						end
					end

					task.wait(0.016)
				end

				ReleaseAll()

				-- FASE 5: Post-Catch Reset
				PhaseLbl.Text = "CAUGHT  ·  Resetting Rod"
				ProgFill.Size = UDim2.new(1, 0, 1, 0)
				Stats.Rounds = Stats.Rounds + 1
				lastProg, lastBeat = os.clock(), os.clock()
				Log("Selesai 1 putaran! Menunggu reset...")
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
		Log("Auto Fishing v6.4 dimulai...")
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
