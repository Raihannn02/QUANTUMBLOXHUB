-- QUANTUMBLOXHUB Module: Auto Fishing v6.6 (True Zero-Cursor Automation & Full Fix)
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
		PostMs = 2400,
		ResumeMs = 200,
		MaxMiniMs = 60000,
		ChargeMax = 3800,
		TargetFill = 0.90,
		LatMs = 25,
		WatchdogBeatTimeout = 20,
		WatchdogProgTimeout = 150,
		PerfectCast = true,
		SpotX = 0.56,
		SpotY = 0.52
	}

	local State = {
		Aktif = false,
		Gen = 0,
		VirtualHold = false,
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
	-- 1. EXECUTOR METAMETHOD & SIGNAL ENGINE (0% Gerak Kursor / 0% Keyboard)
	-- ========================================================================
	local hasFireSignal = (type(firesignal) == "function")
	local hasGetConns = (type(getconnections) == "function")
	local hasHookMeta = (type(hookmetamethod) == "function") and (type(getnamecallmethod) == "function")
	local hookInstalled = false

	-- Konversi Spot (0..1) ke posisi 3D Dunia via Raycast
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

	-- Pasang hook ringan agar game mengira tombol ditahan & Mouse.Hit mengarah ke air
	-- TANPA menggerakkan kursor mouse atau menyentuh keyboard fisik sama sekali
	if hasHookMeta then
		pcall(function()
			local oldNamecall
			oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
				local method = getnamecallmethod()
				if State.Aktif and State.VirtualHold and self == UIS then
					if method == "IsMouseButtonPressed" then
						local btn = ...
						if btn == Enum.UserInputType.MouseButton1 then
							return true
						end
					elseif method == "GetMouseButtonsPressed" then
						return { { UserInputType = Enum.UserInputType.MouseButton1 } }
					end
				end
				return oldNamecall(self, ...)
			end)

			local mouse = LocalPlayer and LocalPlayer:GetMouse()
			if mouse then
				local oldIndex
				oldIndex = hookmetamethod(game, "__index", function(self, key)
					if State.Aktif and self == mouse then
						if key == "Hit" then
							return CFrame.new(GetSpotWorldPosition())
						elseif key == "Target" then
							return workspace.Terrain
						end
					end
					return oldIndex(self, key)
				end)
			end
			hookInstalled = true
		end)
	end

	local function GetEquippedRod()
		local char = LocalPlayer and LocalPlayer.Character
		if not char then return nil end
		local tool = char:FindFirstChildOfClass("Tool")
		if tool then return tool end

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

	local function FireLuauSignal(sig, ...)
		if not sig then return end
		local args = { ... }
		if hasFireSignal then
			pcall(function() firesignal(sig, unpack(args)) end)
		elseif hasGetConns then
			pcall(function()
				for _, conn in ipairs(getconnections(sig)) do
					if conn.Enabled then
						if conn.Function then
							task.spawn(conn.Function, unpack(args))
						elseif conn.Fire then
							conn:Fire(unpack(args))
						end
					end
				end
			end)
		end
	end

	-- Eksekusi Hold/Release murni lewat Engine (tanpa VirtualInputManager / tanpa kursor)
	local function SetEngineHold(targetGuiObj, isHeld)
		State.VirtualHold = isHeld

		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		local pos2D = Vector2.new(Config.SpotX * vp.X, Config.SpotY * vp.Y)

		if targetGuiObj and targetGuiObj:IsA("GuiObject") then
			pos2D = targetGuiObj.AbsolutePosition + (targetGuiObj.AbsoluteSize * 0.5)
		end

		local fakeInputMouse = {
			UserInputType = Enum.UserInputType.MouseButton1,
			UserInputState = isHeld and Enum.UserInputState.Begin or Enum.UserInputState.End,
			Position = Vector3.new(pos2D.X, pos2D.Y, 0),
			Delta = Vector3.zero,
			KeyCode = Enum.KeyCode.Unknown
		}

		local fakeInputTouch = {
			UserInputType = Enum.UserInputType.Touch,
			UserInputState = isHeld and Enum.UserInputState.Begin or Enum.UserInputState.End,
			Position = Vector3.new(pos2D.X, pos2D.Y, 0),
			Delta = Vector3.zero,
			KeyCode = Enum.KeyCode.Unknown
		}

		-- 1. Trigger sinyal pada tombol UI spesifik (CAST / Minigame Overlay)
		if targetGuiObj then
			if isHeld then
				if targetGuiObj:IsA("GuiButton") then
					FireLuauSignal(targetGuiObj.MouseButton1Down, pos2D.X, pos2D.Y)
				end
				FireLuauSignal(targetGuiObj.InputBegan, fakeInputMouse)
				FireLuauSignal(targetGuiObj.InputBegan, fakeInputTouch)
			else
				if targetGuiObj:IsA("GuiButton") then
					FireLuauSignal(targetGuiObj.MouseButton1Up, pos2D.X, pos2D.Y)
					FireLuauSignal(targetGuiObj.MouseButton1Click)
					FireLuauSignal(targetGuiObj.Activated, fakeInputMouse, 1)
				end
				FireLuauSignal(targetGuiObj.InputEnded, fakeInputMouse)
				FireLuauSignal(targetGuiObj.InputEnded, fakeInputTouch)
			end
		end

		-- 2. Trigger listener global UserInputService (untuk "Click & Hold Anywhere!")
		if isHeld then
			FireLuauSignal(UIS.InputBegan, fakeInputMouse, false)
			FireLuauSignal(UIS.InputBegan, fakeInputTouch, false)
			FireLuauSignal(UIS.TouchStarted, fakeInputTouch, false)
		else
			FireLuauSignal(UIS.InputEnded, fakeInputMouse, false)
			FireLuauSignal(UIS.InputEnded, fakeInputTouch, false)
			FireLuauSignal(UIS.TouchEnded, fakeInputTouch, false)
		end

		-- 3. Trigger langsung pada Tool joran
		local rod = GetEquippedRod()
		if rod then
			pcall(function()
				if isHeld then rod:Activate() else rod:Deactivate() end
			end)
		end
	end

	-- ========================================================================
	-- 2. ACCURATE UI & WORLD DETECTOR (Cast Meter, Buttons, Minigame Bar)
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

	-- Pindai Meter Vertikal Perfect Cast di PlayerGui MAUPUN BillboardGui Karakter
	local function ReadCastMeterReal()
		local function tryExtractRatio(bg)
			if not (bg and bg:IsA("GuiObject") and bg.Parent and IsVisibleTree(bg)) then return nil end
			local bgW, bgH = bg.AbsoluteSize.X, bg.AbsoluteSize.Y
			if bgW < 4 or bgW > 45 or bgH < 45 or bgH > 260 then return nil end

			local bestRatio = nil
			for _, ch in ipairs(bg:GetDescendants()) do
				if ch:IsA("GuiObject") and ch.Visible and ch ~= bg then
					local cw, chH = ch.AbsoluteSize.X, ch.AbsoluteSize.Y
					-- Fill bar umumnya memiliki lebar hampir sama dengan container dan tinggi <= container
					if cw >= bgW * 0.45 and cw <= bgW + 2 and chH >= 2 and chH < bgH * 0.98 then
						-- Abaikan zona hijau statis di puncak (biasanya tinggi tetap ~15-25%)
						local isTopStaticZone = (ch.AbsolutePosition.Y <= bg.AbsolutePosition.Y + 4) and (chH < bgH * 0.30)
						if not isTopStaticZone then
							local r = math.clamp(chH / bgH, 0, 1)
							if not bestRatio or r > bestRatio then
								bestRatio = r
								CacheUI.MeterFill = ch
							end
						end
					end
				end
			end
			return bestRatio
		end

		if CacheUI.MeterBg then
			local r = tryExtractRatio(CacheUI.MeterBg)
			if r ~= nil then return true, r end
		end

		local roots = {}
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if pg then table.insert(roots, pg) end
		if LocalPlayer and LocalPlayer.Character then table.insert(roots, LocalPlayer.Character) end

		for _, root in ipairs(roots) do
			for _, obj in ipairs(root:GetDescendants()) do
				if obj:IsA("GuiObject") and obj.Visible and obj.AbsoluteSize.X >= 5 and obj.AbsoluteSize.X <= 42 and obj.AbsoluteSize.Y >= 50 and obj.AbsoluteSize.Y <= 250 then
					local r = tryExtractRatio(obj)
					if r ~= nil then
						CacheUI.MeterBg = obj
						return true, r
					end
				end
			end
		end
		return false, 0
	end

	local function CheckPerfectTextReal()
		local roots = {}
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if pg then table.insert(roots, pg) end
		if LocalPlayer and LocalPlayer.Character then table.insert(roots, LocalPlayer.Character) end

		for _, root in ipairs(roots) do
			for _, desc in ipairs(root:GetDescendants()) do
				if (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc) then
					if string.find(string.upper(desc.Text or ""), "PERFECT", 1, true) then
						return true
					end
				end
			end
		end
		return false
	end

	-- Pindai Bar Minigame dengan jangkar teks "Click & Hold Anywhere!"
	local function ScanMinigameReal()
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return false, 0.5, 0.5, 0.2 end

		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

		local barContainer = CacheUI.MiniBar
		if not (barContainer and barContainer.Parent and IsVisibleTree(barContainer) and barContainer.AbsoluteSize.X > vp.X * 0.20) then
			barContainer = nil

			-- 1. Cari jangkar teks "Click & Hold" terlebih dahulu
			local anchorLbl = nil
			for _, desc in ipairs(pg:GetDescendants()) do
				if desc:IsA("TextLabel") and IsVisibleTree(desc) then
					local txt = string.lower(desc.Text or "")
					if string.find(txt, "hold anywhere", 1, true) or string.find(txt, "click & hold", 1, true) then
						anchorLbl = desc
						break
					end
				end
			end

			-- 2. Cari bar horizontal di dekat jangkar atau di bagian bawah layar
			local searchScope = (anchorLbl and anchorLbl.Parent) or pg
			for _, obj in ipairs(searchScope:GetDescendants()) do
				if obj:IsA("GuiObject") and obj ~= anchorLbl and obj.Visible and obj.AbsoluteSize.X >= vp.X * 0.20 and obj.AbsoluteSize.Y >= 12 and obj.AbsoluteSize.Y <= 70 then
					local cy = (obj.AbsolutePosition.Y + obj.AbsoluteSize.Y * 0.5) / vp.Y
					if cy >= 0.70 and cy <= 0.96 and IsVisibleTree(obj) then
						barContainer = obj
						CacheUI.MiniBar = obj
						break
					end
				end
			end
		end

		if not barContainer then
			return false, 0.5, 0.5, 0.2
		end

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
				if h >= barContainer.AbsoluteSize.Y * 0.35 and w > 0 and w < barWidth * 0.95 then
					local centerNorm = ((ch.AbsolutePosition.X + w * 0.5) - barLeft) / barWidth
					if w <= 16 then
						-- Garis marker emas/putih vertikal
						markerCenter = math.clamp(centerNorm, 0, 1)
					else
						-- Zona target hijau/berwarna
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
	PhaseLbl.Text = "IDLE  ·  0% Cursor / 0% Keyboard"
	PhaseLbl.TextColor3 = Theme.Text
	PhaseLbl.Font = Enum.Font.GothamBold
	PhaseLbl.TextSize = 11
	PhaseLbl.TextXAlignment = Enum.TextXAlignment.Left

	local engineMode = hookInstalled and "Metamethod + Signal Active" or "Signal + Tool Direct"
	local DiagLbl = Instance.new("TextLabel", StatusCard)
	DiagLbl.Size = UDim2.new(1, -24, 0, 14)
	DiagLbl.Position = UDim2.fromOffset(18, 25)
	DiagLbl.BackgroundTransparency = 1
	DiagLbl.Text = "Engine v6.6  ·  " .. engineMode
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
	LogLbl.Text = "[SYSTEM] v6.6 siap. Cursor & keyboard sepenuhnya bebas."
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
	-- 4. MAIN AUTOMATIC LOOP (CAST + PERFECT CAST + MINIGAME)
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
		State.VirtualHold = false
		if State.CastHeld then
			SetEngineHold(CacheUI.CastBtn, false)
			State.CastHeld = false
		end
		if State.HoldOn then
			SetEngineHold(CacheUI.MiniOverlay, false)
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
					-- FASE 1: Pasang Joran & Arahkan ke Air (Tanpa Gerak Kursor)
					PhaseLbl.Text = "AIMING  ·  Mengunci Target Air"
					Stripe.BackgroundColor3 = Theme.Accent
					lastBeat = os.clock()

					GetEquippedRod()
					FaceCharacterToSpot()
					if not WaitMs(Config.ResumeMs, g) then return end

					-- FASE 2: Cast & Pantau Meter Vertikal (Perfect Cast)
					PhaseLbl.Text = "CASTING  ·  Mengisi Power Meter"
					Stripe.BackgroundColor3 = Color3.fromRGB(251, 191, 36)
					ScanActionButtons()
					SetEngineHold(CacheUI.CastBtn, true)
					State.CastHeld = true

					local t0 = os.clock()
					local prevFt, prevT, peakFt = 0, t0, 0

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

							local dt = math.max(now - prevT, 0.001)
							local vel = (ft - prevFt) / dt
							if ft > peakFt then peakFt = ft end

							local predFt = ft + (vel * (Config.LatMs / 1000))
							local hitTarget = (vel > 0.02 and predFt >= Config.TargetFill)
							local hitPeak = (ft >= 0.93)
							local hitDrop = (peakFt >= 0.85 and ft < peakFt - 0.02)

							if hitTarget or hitPeak or hitDrop then
								Log(string.format("Perfect Release di %.0f%%", ft * 100))
								break
							end

							prevFt, prevT = ft, now
						else
							-- Fallback jika UI meter tersembunyi: 1.55s mencapai puncak hijau
							local fallbackDur = Config.PerfectCast and 1.55 or 0.50
							local elapsed = now - t0
							ProgFill.Size = UDim2.new(math.clamp(elapsed / fallbackDur, 0, 1), 0, 1, 0)
							if elapsed >= fallbackDur then
								Log("Cast dilepas (Timer Sinkron)")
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

					-- FASE 3: Menunggu Ikan Menyambar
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
							Log("Umpan belum masuk air, mengulang cast...")
							break
						end

						task.wait(0.04)
					end

					if not gotBite then
						return
					end
				end

				-- FASE 4: MINIGAME OTOMATIS (Zona Hijau Mengejar Garis Emas)
				PhaseLbl.Text = "MINIGAME  ·  Menarik Ikan"
				Stripe.BackgroundColor3 = Theme.Success
				Log("Minigame aktif! Mengontrol zona hijau...")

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
						local deadzone = math.clamp(zWidth * 0.12, 0.012, 0.035)

						local wantHold = State.HoldOn
						if predDiff > deadzone then
							wantHold = true
						elseif predDiff < -deadzone then
							wantHold = false
						end

						if wantHold ~= State.HoldOn then
							SetEngineHold(CacheUI.MiniOverlay, wantHold)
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

				-- FASE 5: Reset Siklus
				PhaseLbl.Text = "CAUGHT  ·  Resetting Rod"
				ProgFill.Size = UDim2.new(1, 0, 1, 0)
				Stats.Rounds = Stats.Rounds + 1
				lastProg, lastBeat = os.clock(), os.clock()
				Log("Siklus selesai! Menyiapkan lemparan berikutnya...")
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
		PhaseLbl.Text = "IDLE  ·  0% Cursor / 0% Keyboard"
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
		Log("Auto Fishing v6.6 aktif (0% Mouse/KB).")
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
		Log("Klik/sentuh area air sekali untuk mengunci titik lemparan.")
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
			Log(string.format("Titik air terkunci (%.2f, %.2f)", Config.SpotX, Config.SpotY))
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
