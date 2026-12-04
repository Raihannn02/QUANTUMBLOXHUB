-- QUANTUMBLOXHUB Module: Auto Fishing v19.5 (Pixel-Accurate Spot & True O(1) Zero-Lag)
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer
local Module = {}

function Module.Mount(container, Theme, rootGui)
	Theme = Theme or {}
	local C = {
		Bg = Theme.Bg or Color3.fromRGB(10, 14, 26),
		Panel = Theme.Panel or Color3.fromRGB(18, 26, 45),
		Card = Theme.Card or Theme.Surface or Color3.fromRGB(22, 32, 56),
		Input = Theme.Input or Color3.fromRGB(14, 20, 36),
		SurfaceHover = Theme.SurfaceHover or Color3.fromRGB(34, 48, 79),
		Border = Theme.Stroke or Theme.Border or Color3.fromRGB(42, 53, 80),
		Text = Theme.Text or Color3.fromRGB(230, 235, 245),
		SubText = Theme.Muted or Theme.SubText or Color3.fromRGB(152, 163, 186),
		Accent = Theme.Accent or Color3.fromRGB(122, 162, 247),
		AccentDark = Theme.AccentDark or Color3.fromRGB(24, 42, 76),
		Success = Theme.Success or Color3.fromRGB(46, 160, 67),
		Warning = Color3.fromRGB(245, 158, 11),
		Danger = Theme.Danger or Color3.fromRGB(218, 54, 51),
	}

	local Conns = {}
	local Threads = {}

	-- Muat database map di background (non-blocking)
	table.insert(Threads, task.spawn(function()
		local okHttp, rawCode = pcall(function()
			return game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/database/maps.lua?t=" .. tostring(os.time()))
		end)
		if okHttp and type(rawCode) == "string" and #rawCode > 20 then
			local fn = loadstring(rawCode)
			if type(fn) == "function" then
				local okRun, lib = pcall(fn)
				if okRun and type(lib) == "table" and type(lib.BuildClientMap) == "function" then
					pcall(lib.BuildClientMap, game.PlaceId)
				end
			end
		end
	end))

	-- ========================================================================
	-- 1. KONFIGURASI & STATE MACHINE
	-- ========================================================================
	local States = {
		IDLE = "IDLE",
		SET_SPOT = "SET_SPOT",
		CAST_HOLD = "CAST_HOLD",
		RELEASE_CAST = "RELEASE_CAST",
		WAITING_FOR_BITE = "WAITING_FOR_BITE",
		MINIGAME_ACTIVE = "MINIGAME_ACTIVE",
		CATCH_CONFIRM = "CATCH_CONFIRM",
		STOPPED = "STOPPED",
	}

	local Config = {
		HasSpot = false,
		SpotNormX = 0.65,
		SpotNormY = 0.56,
		ShowMarker = true,
		HoldCastMs = 1050,
		ChargeMaxMs = 3500,
		BiteTimeoutMs = 28000,
		MinigameTimeoutMs = 40000,
		PostCatchDelayMs = 800,
		LeadMs = 80,
		LatencyLeadMs = 28,
		PerfectCastEnabled = true,
	}

	local Runtime = {
		Running = false,
		PickingSpot = false,
		SessionId = 0,
		CurrentState = States.STOPPED,
		StateEnteredAt = os.clock(),
		WindowFocused = true,
		LastUiFlushT = 0,
		DiagSpot = "Belum Di-set",
		DiagCast = "Standby",
		DiagBite = "Standby",
		DiagMini = "Standby",
	}

	local Stats = {
		TotalCatch = 0,
		TotalCasts = 0,
		PerfectCount = 0,
		AccumulatedSec = 0,
		SessionStartT = 0,
		TimerActive = false,
	}

	-- ========================================================================
	-- 2. EXECUTOR CAPABILITY & LIGHTWEIGHT INPUT ADAPTER
	-- ========================================================================
	local ExecutorCaps = {
		VIM = nil,
		HasVIM = false,
		HasFireSignal = (type(firesignal) == "function"),
		HasGetConnections = (type(getconnections) == "function"),
		IsLClosure = (type(islclosure) == "function") and islclosure or function()
			return true
		end,
		Platform = "Windows",
	}

	pcall(function()
		ExecutorCaps.VIM = game:GetService("VirtualInputManager")
		ExecutorCaps.HasVIM = (ExecutorCaps.VIM ~= nil)
	end)

	do
		local touch, keyboard = false, false
		pcall(function()
			touch = UIS.TouchEnabled
			keyboard = UIS.KeyboardEnabled
		end)
		ExecutorCaps.Platform = (touch and not keyboard) and "Mobile" or "Windows"
	end

	local function GetViewportSize()
		local cam = workspace.CurrentCamera
		return (cam and cam.ViewportSize) or Vector2.new(1280, 720)
	end

	local function GetGuiInset()
		local ok, inset = pcall(function()
			return GuiService:GetGuiInset()
		end)
		return ok and inset or Vector2.new(0, 0)
	end

	-- Mengembalikan koordinat layar mentah (sudah termasuk GuiInset)
	local function GetSpotPixel()
		local vp = GetViewportSize()
		return math.floor(Config.SpotNormX * vp.X + 0.5), math.floor(Config.SpotNormY * vp.Y + 0.5)
	end

	local function GetPlayerGui()
		if not LocalPlayer then
			return nil
		end
		local ok, pg = pcall(function()
			return LocalPlayer:FindFirstChild("PlayerGui")
		end)
		return ok and pg or nil
	end

	local MarkerGui = nil
	local function IsOurHubUI(obj)
		if not obj then
			return false
		end
		local ok, res = pcall(function()
			if rootGui and (obj == rootGui or obj:IsDescendantOf(rootGui)) then
				return true
			end
			if MarkerGui and (obj == MarkerGui or obj:IsDescendantOf(MarkerGui)) then
				return true
			end
			return false
		end)
		return ok and res
	end

	local function SetHubVisible(visible)
		if not rootGui then
			return
		end
		pcall(function()
			if rootGui:IsA("LayerCollector") then
				rootGui.Enabled = visible
			elseif rootGui:IsA("GuiObject") then
				rootGui.Visible = visible
			end
		end)
	end

	local function IsSafeGameGui(obj)
		if not obj or IsOurHubUI(obj) then
			return false
		end
		local pg = GetPlayerGui()
		if not pg then
			return false
		end
		local ok, isDesc = pcall(function()
			return obj:IsDescendantOf(pg)
		end)
		return ok and isDesc
	end

	local function IsVisibleTree(obj)
		local ok, vis = pcall(function()
			local cur = obj
			local depth = 0
			while cur and cur ~= game and depth < 12 do
				if cur:IsA("GuiObject") and not cur.Visible then
					return false
				elseif cur:IsA("LayerCollector") and not cur.Enabled then
					return false
				end
				cur = cur.Parent
				depth = depth + 1
			end
			return true
		end)
		return ok and vis
	end

	local function IsSafeGameClosure(fn)
		if type(fn) ~= "function" then
			return false
		end
		if not ExecutorCaps.IsLClosure(fn) then
			return false
		end
		if type(getfenv) == "function" then
			local ok, env = pcall(getfenv, fn)
			if ok and type(env) == "table" and env.script then
				local okFull, full = pcall(function()
					return env.script:GetFullName()
				end)
				if okFull and full then
					if string.find(full, "CoreGui", 1, true)
						or string.find(full, "CorePackages", 1, true)
						or string.find(full, "RobloxGui", 1, true)
					then
						return false
					end
				end
			end
		end
		return true
	end

	local function FireButtonSignal(signal, ...)
		if not signal then
			return
		end
		local args = { ... }
		if ExecutorCaps.HasGetConnections then
			pcall(function()
				for _, conn in ipairs(getconnections(signal)) do
					if conn.Enabled and IsSafeGameClosure(conn.Function) then
						task.spawn(conn.Function, unpack(args))
					end
				end
			end)
		elseif ExecutorCaps.HasFireSignal then
			pcall(firesignal, signal, unpack(args))
		end
	end

	local InputState = {
		ActiveChannels = {},
		LastMoveX = -1,
		LastMoveY = -1,
	}

	-- ix, iy = koordinat layar mentah (raw screen coordinates)
	local function SendPlatformHold(ix, iy, targetBtn, fingerId)
		local inset = GetGuiInset()
		local guiX, guiY = ix - inset.X, iy - inset.Y

		if ExecutorCaps.HasVIM then
			pcall(function()
				if ExecutorCaps.Platform == "Mobile" then
					ExecutorCaps.VIM:SendTouchEvent(fingerId or 2, 0, ix, iy)
				end
				if InputState.LastMoveX ~= ix or InputState.LastMoveY ~= iy then
					ExecutorCaps.VIM:SendMouseMoveEvent(ix, iy, game)
					InputState.LastMoveX = ix
					InputState.LastMoveY = iy
				end
				ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, true, game, 1)
			end)
		end

		if targetBtn and IsSafeGameGui(targetBtn) and targetBtn:IsA("GuiButton") then
			FireButtonSignal(targetBtn.MouseButton1Down, guiX, guiY)
		end
	end

	local function SendPlatformRelease(ix, iy, targetBtn, fingerId)
		local inset = GetGuiInset()
		local guiX, guiY = ix - inset.X, iy - inset.Y

		if ExecutorCaps.HasVIM then
			pcall(function()
				if ExecutorCaps.Platform == "Mobile" then
					ExecutorCaps.VIM:SendTouchEvent(fingerId or 2, 2, ix, iy)
				end
				ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, false, game, 1)
			end)
		end

		if targetBtn and IsSafeGameGui(targetBtn) and targetBtn:IsA("GuiButton") then
			FireButtonSignal(targetBtn.MouseButton1Up, guiX, guiY)
			FireButtonSignal(targetBtn.MouseButton1Click)
			FireButtonSignal(targetBtn.Activated)
		end
	end

	local Input = {}
	function Input.IsHeld(ch)
		return InputState.ActiveChannels[ch] ~= nil
	end

	function Input.Hold(ch, opts)
		if InputState.ActiveChannels[ch] then
			return true
		end
		opts = opts or {}
		local sx, sy = GetSpotPixel()
		local ix = opts.x or sx
		local iy = opts.y or sy

		InputState.ActiveChannels[ch] = {
			x = ix,
			y = iy,
			targetBtn = opts.targetBtn,
			fingerId = opts.fingerId or 2,
		}
		SendPlatformHold(ix, iy, opts.targetBtn, opts.fingerId or 2)

		if opts.activateTool then
			pcall(function()
				local char = LocalPlayer and LocalPlayer.Character
				local tool = char and char:FindFirstChildOfClass("Tool")
				if tool then
					tool:Activate()
				end
			end)
		end
		return true
	end

	function Input.Release(ch)
		local data = InputState.ActiveChannels[ch]
		if not data then
			return
		end
		InputState.ActiveChannels[ch] = nil
		SendPlatformRelease(data.x, data.y, data.targetBtn, data.fingerId)

		if ch == "cast" then
			pcall(function()
				local char = LocalPlayer and LocalPlayer.Character
				local tool = char and char:FindFirstChildOfClass("Tool")
				if tool then
					tool:Deactivate()
				end
			end)
		end
	end

	function Input.TapSpot(ix, iy)
		SendPlatformHold(ix, iy, nil, 5)
		task.wait(0.03)
		SendPlatformRelease(ix, iy, nil, 5)
	end

	function Input.ReleaseAll()
		for ch, _ in pairs(InputState.ActiveChannels) do
			pcall(Input.Release, ch)
		end
		InputState.ActiveChannels = {}
	end

	-- ========================================================================
	-- 3. PIXEL-ACCURATE VISUAL SPOT RETICLE & PICKER OVERLAY
	-- ========================================================================
	local ReticleFrame, PickerBanner
	do
		MarkerGui = Instance.new("ScreenGui")
		MarkerGui.Name = "QBH_SpotMarker"
		MarkerGui.ResetOnSpawn = false
		MarkerGui.IgnoreGuiInset = true
		MarkerGui.DisplayOrder = 999998
		local okParent = pcall(function()
			MarkerGui.Parent = CoreGui
		end)
		if not okParent then
			local pg = GetPlayerGui()
			if pg then
				MarkerGui.Parent = pg
			end
		end

		-- Reticle tepat berpusat pada (sx, sy) di ruang koordinat layar mentah
		ReticleFrame = Instance.new("Frame", MarkerGui)
		ReticleFrame.Size = UDim2.fromOffset(26, 26)
		ReticleFrame.AnchorPoint = Vector2.new(0.5, 0.5)
		ReticleFrame.BackgroundColor3 = C.Accent
		ReticleFrame.BackgroundTransparency = 0.88
		ReticleFrame.Visible = false
		Instance.new("UICorner", ReticleFrame).CornerRadius = UDim.new(1, 0)

		local rStroke = Instance.new("UIStroke", ReticleFrame)
		rStroke.Color = C.Accent
		rStroke.Thickness = 1.6

		-- 4 Garis Crosshair Presisi
		local function MakeTick(pos, size)
			local t = Instance.new("Frame", ReticleFrame)
			t.AnchorPoint = Vector2.new(0.5, 0.5)
			t.Position = pos
			t.Size = size
			t.BackgroundColor3 = C.Accent
			t.BorderSizePixel = 0
		end
		MakeTick(UDim2.new(0.5, 0, 0, 1), UDim2.fromOffset(2, 5))
		MakeTick(UDim2.new(0.5, 0, 1, -1), UDim2.fromOffset(2, 5))
		MakeTick(UDim2.new(0, 1, 0.5, 0), UDim2.fromOffset(5, 2))
		MakeTick(UDim2.new(1, -1, 0.5, 0), UDim2.fromOffset(5, 2))

		-- Pinpoint pusat 4x4 piksel
		local rDot = Instance.new("Frame", ReticleFrame)
		rDot.Size = UDim2.fromOffset(4, 4)
		rDot.AnchorPoint = Vector2.new(0.5, 0.5)
		rDot.Position = UDim2.fromScale(0.5, 0.5)
		rDot.BackgroundColor3 = C.Success
		rDot.BorderSizePixel = 0
		Instance.new("UICorner", rDot).CornerRadius = UDim.new(1, 0)
		local dotStroke = Instance.new("UIStroke", rDot)
		dotStroke.Color = Color3.fromRGB(10, 14, 26)
		dotStroke.Thickness = 1

		local rTag = Instance.new("TextLabel", ReticleFrame)
		rTag.Size = UDim2.fromOffset(72, 15)
		rTag.AnchorPoint = Vector2.new(0.5, 0)
		rTag.Position = UDim2.new(0.5, 0, 1, 5)
		rTag.BackgroundColor3 = C.Bg
		rTag.BackgroundTransparency = 0.12
		rTag.Text = "SPOT CAST"
		rTag.TextColor3 = C.Accent
		rTag.Font = Enum.Font.GothamBold
		rTag.TextSize = 9
		Instance.new("UICorner", rTag).CornerRadius = UDim.new(0, 4)
		local tagStroke = Instance.new("UIStroke", rTag)
		tagStroke.Color = C.Border
		tagStroke.Thickness = 1

		PickerBanner = Instance.new("Frame", MarkerGui)
		PickerBanner.Size = UDim2.fromOffset(340, 38)
		PickerBanner.AnchorPoint = Vector2.new(0.5, 0)
		PickerBanner.Position = UDim2.new(0.5, 0, 0, 52)
		PickerBanner.BackgroundColor3 = C.Bg
		PickerBanner.Visible = false
		Instance.new("UICorner", PickerBanner).CornerRadius = UDim.new(0, 10)
		local pStroke = Instance.new("UIStroke", PickerBanner)
		pStroke.Color = C.Accent
		pStroke.Thickness = 1.5

		local pLbl = Instance.new("TextLabel", PickerBanner)
		pLbl.Size = UDim2.new(1, -16, 1, 0)
		pLbl.Position = UDim2.fromOffset(8, 0)
		pLbl.BackgroundTransparency = 1
		pLbl.Text = "KLIK / TAP KOLAM AIR UNTUK SET SPOT (ESC: BATAL)"
		pLbl.TextColor3 = C.Text
		pLbl.Font = Enum.Font.GothamBold
		pLbl.TextSize = 10
	end

	local function UpdateReticleVisual()
		if not ReticleFrame then
			return
		end
		local sx, sy = GetSpotPixel()
		ReticleFrame.Position = UDim2.fromOffset(sx, sy)
		ReticleFrame.Visible = Config.HasSpot and Config.ShowMarker
	end

	-- ========================================================================
	-- 4. TRUE O(1) OBJECT CACHING DETECTOR (ANTI DROP FPS & ANTI LAG)
	-- ========================================================================
	local UICache = {
		FishingGui = nil,
		CastBtn = nil,
		ReelBanner = nil,
		PerfectBanner = nil,
		PowerMeter = nil,
		PowerFill = nil,
		PowerGreenY = 0.88,
		MinigameTrack = nil,
		LineObj = nil,
		BarObj = nil,
		ProgObj = nil,
		LastHudScanT = 0,
		LastPowerScanT = 0,
		LastMiniFindT = 0,
	}

	local function CleanText(str)
		local s = tostring(str or "")
		s = string.gsub(s, "<[^>]+>", "")
		s = string.gsub(s, "&amp;", "&")
		return string.lower((string.gsub(s, "^%s*(.-)%s*$", "%1")))
	end

	local function FaceTowardSpot()
		pcall(function()
			local char = LocalPlayer and LocalPlayer.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			local cam = workspace.CurrentCamera
			if not (hrp and cam) then
				return
			end
			local hrpScreen = cam:WorldToViewportPoint(hrp.Position)
			local sx = GetSpotPixel()
			local dirX = (sx < hrpScreen.X) and -10 or 10
			hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + Vector3.new(dirX, 0, 0))
		end)
	end

	-- O(1) HUD Check dengan cooldown pemindaian agar tidak membebani CPU
	local function ScanHUD()
		local cOk = UICache.CastBtn and UICache.CastBtn.Parent and IsVisibleTree(UICache.CastBtn)
		local rOk = UICache.ReelBanner and UICache.ReelBanner.Parent and IsVisibleTree(UICache.ReelBanner)
		if cOk or rOk then
			return cOk and UICache.CastBtn or nil, rOk and UICache.ReelBanner or nil
		end

		local now = os.clock()
		if (now - UICache.LastHudScanT) < 0.55 then
			return nil, nil
		end
		UICache.LastHudScanT = now

		local pg = GetPlayerGui()
		if not pg then
			return nil, nil
		end

		local scope = (UICache.FishingGui and UICache.FishingGui.Parent) and UICache.FishingGui or pg
		local castBtn, reelBanner = nil, nil

		pcall(function()
			local vp = GetViewportSize()
			for _, desc in ipairs(scope:GetDescendants()) do
				if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and desc.Visible then
					local txt = CleanText(desc.Text)
					if txt == "cast" and IsVisibleTree(desc) then
						local btn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
						local cyNorm = (btn.AbsolutePosition.Y + btn.AbsoluteSize.Y * 0.5) / math.max(vp.Y, 1)
						if cyNorm <= 0.85 then
							castBtn = btn
							UICache.FishingGui = btn:FindFirstAncestorWhichIsA("ScreenGui") or UICache.FishingGui
						end
					elseif string.find(txt, "reel in", 1, true) and IsVisibleTree(desc) then
						reelBanner = desc
						UICache.FishingGui = desc:FindFirstAncestorWhichIsA("ScreenGui") or UICache.FishingGui
					end
				end
			end
		end)

		UICache.CastBtn = castBtn
		UICache.ReelBanner = reelBanner
		return castBtn, reelBanner
	end

	local function CheckPerfectTextFast()
		if UICache.PerfectBanner and UICache.PerfectBanner.Parent then
			if UICache.PerfectBanner.Visible and IsVisibleTree(UICache.PerfectBanner) then
				if string.find(CleanText(UICache.PerfectBanner.Text), "perfect cast", 1, true) then
					return true
				end
			end
		end

		local scope = (UICache.FishingGui and UICache.FishingGui.Parent) and UICache.FishingGui or GetPlayerGui()
		if not scope then
			return false
		end

		local ok, found = pcall(function()
			for _, desc in ipairs(scope:GetDescendants()) do
				if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and desc.Visible then
					if string.find(CleanText(desc.Text), "perfect cast", 1, true) and IsVisibleTree(desc) then
						UICache.PerfectBanner = desc
						return true
					end
				end
			end
			return false
		end)
		return ok and found
	end

	local function IsGreenish(col)
		if typeof(col) ~= "Color3" then
			return false
		end
		return (col.G > col.R * 1.12) and (col.G > col.B * 1.12) and (col.G > 0.28)
	end

	-- True O(1) Power Bar Reader: hanya scan sekali, frame berikutnya langsung baca AbsoluteSize
	local function ReadPowerBarO1()
		local meter = UICache.PowerMeter
		local fill = UICache.PowerFill

		if meter and meter.Parent and fill and fill.Parent then
			if meter.Visible and fill.Visible and IsVisibleTree(meter) then
				local h = math.max(meter.AbsoluteSize.Y, 1)
				local ratio = math.clamp(fill.AbsoluteSize.Y / h, 0, 1)
				return true, ratio, UICache.PowerGreenY
			end
		end

		UICache.PowerMeter = nil
		UICache.PowerFill = nil

		local now = os.clock()
		if (now - UICache.LastPowerScanT) < 0.25 then
			return false, 0, 0.88
		end
		UICache.LastPowerScanT = now

		local char = LocalPlayer and LocalPlayer.Character
		if not char then
			return false, 0, 0.88
		end

		local foundR, foundT = nil, 0.88
		pcall(function()
			for _, obj in ipairs(char:GetDescendants()) do
				if obj:IsA("GuiObject") and obj.Visible and IsVisibleTree(obj) then
					local w, h = obj.AbsoluteSize.X, obj.AbsoluteSize.Y
					if (h >= w * 1.6) and (w >= 3 and w <= 65) and (h >= 24 and h <= 280) then
						local bestFillObj = nil
						for _, ch in ipairs(obj:GetDescendants()) do
							if ch:IsA("GuiObject") and ch.Visible and ch ~= obj then
								local cw, chH = ch.AbsoluteSize.X, ch.AbsoluteSize.Y
								if cw >= w * 0.25 and cw <= w + 8 then
									local relTop = ch.AbsolutePosition.Y - obj.AbsolutePosition.Y
									local green = IsGreenish(ch.BackgroundColor3)
										or (ch:IsA("ImageLabel") and IsGreenish(ch.ImageColor3))
									if green and relTop <= h * 0.35 and chH >= 3 and chH <= h * 0.40 then
										foundT = math.clamp(1 - ((relTop + chH * 0.5) / h), 0.74, 0.96)
									elseif chH >= 2 and chH < h * 0.98 and not (relTop <= 4 and chH < h * 0.30) then
										local r = math.clamp(chH / h, 0, 1)
										if not foundR or r > foundR then
											foundR = r
											bestFillObj = ch
										end
									end
								end
							end
						end
						if foundR ~= nil and bestFillObj then
							UICache.PowerMeter = obj
							UICache.PowerFill = bestFillObj
							UICache.PowerGreenY = foundT
							break
						end
					end
				end
			end
		end)

		if foundR ~= nil then
			return true, foundR, foundT
		end
		return false, 0, 0.88
	end

	-- True O(1) Minigame Scanner (tanpa mengklik tombol HUD acak)
	local function ScanMinigameFast()
		local track = UICache.MinigameTrack
		local lineObj = UICache.LineObj
		local barObj = UICache.BarObj

		if track and track.Parent and lineObj and lineObj.Parent and barObj and barObj.Parent then
			if track.Visible and lineObj.Visible and barObj.Visible then
				local tLeft = track.AbsolutePosition.X
				local tWidth = math.max(track.AbsoluteSize.X, 1)
				local lineNorm = math.clamp(((lineObj.AbsolutePosition.X + lineObj.AbsoluteSize.X * 0.5) - tLeft) / tWidth, 0, 1)
				local barNorm = math.clamp(((barObj.AbsolutePosition.X + barObj.AbsoluteSize.X * 0.5) - tLeft) / tWidth, 0, 1)
				local barWidthNorm = barObj.AbsoluteSize.X / tWidth
				local progNorm = 0
				local pObj = UICache.ProgObj
				if pObj and pObj.Parent and pObj.Visible then
					progNorm = math.clamp(pObj.AbsoluteSize.X / tWidth, 0, 1)
				end
				return true, lineNorm, barNorm, barWidthNorm, progNorm
			end
		end

		UICache.MinigameTrack = nil
		UICache.LineObj = nil
		UICache.BarObj = nil
		UICache.ProgObj = nil

		local now = os.clock()
		if (now - UICache.LastMiniFindT) < 0.30 then
			return false, 0.5, 0.5, 0.2, 0
		end
		UICache.LastMiniFindT = now

		local pg = GetPlayerGui()
		if not pg then
			return false, 0.5, 0.5, 0.2, 0
		end

		local ok, active, lineNorm, barNorm, barWidthNorm, progNorm = pcall(function()
			local vp = GetViewportSize()
			local searchScope = (UICache.FishingGui and UICache.FishingGui.Parent) and UICache.FishingGui or pg
			local promptLbl = nil

			for _, desc in ipairs(searchScope:GetDescendants()) do
				if not IsOurHubUI(desc) and desc:IsA("TextLabel") and desc.Visible then
					local txt = CleanText(desc.Text)
					if string.find(txt, "click & hold", 1, true) or string.find(txt, "hold anywhere", 1, true) then
						if IsVisibleTree(desc) then
							promptLbl = desc
							UICache.FishingGui = desc:FindFirstAncestorWhichIsA("ScreenGui") or UICache.FishingGui
							break
						end
					end
				end
			end

			local scope = (promptLbl and promptLbl:FindFirstAncestorWhichIsA("ScreenGui")) or searchScope
			local foundTrack = nil

			for _, obj in ipairs(scope:GetDescendants()) do
				if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj ~= promptLbl and obj.Visible then
					local ow, oh = obj.AbsoluteSize.X, obj.AbsoluteSize.Y
					local cy = (obj.AbsolutePosition.Y + oh * 0.5) / math.max(vp.Y, 1)
					if ow >= vp.X * 0.22 and oh >= 12 and oh <= 90 and cy >= 0.58 and cy <= 0.95 and IsVisibleTree(obj) then
						foundTrack = obj
						break
					end
				end
			end

			if not foundTrack then
				return false, 0.5, 0.5, 0.2, 0
			end

			local tLeft = foundTrack.AbsolutePosition.X
			local tWidth = math.max(foundTrack.AbsoluteSize.X, 1)
			local tHeight = math.max(foundTrack.AbsoluteSize.Y, 1)

			local bestLine, bestLineW = nil, 9999
			local bestBar, bestBarW = nil, 0
			local bestProg, progRatio = nil, 0

			local searchContainer = foundTrack.Parent or foundTrack
			for _, ch in ipairs(searchContainer:GetDescendants()) do
				if (ch:IsA("Frame") or ch:IsA("ImageLabel")) and ch.Visible and ch ~= foundTrack then
					local w = ch.AbsoluteSize.X
					local h = ch.AbsoluteSize.Y
					local relX = ch.AbsolutePosition.X - tLeft
					local relY = ch.AbsolutePosition.Y - foundTrack.AbsolutePosition.Y

					if relX >= -8 and (relX + w) <= (tWidth + 8) and relY >= -12 and relY <= (tHeight + 18) then
						if h >= 2 and h < tHeight * 0.35 and w > h * 2 and relY >= tHeight * 0.55 then
							local p = math.clamp(w / tWidth, 0, 1)
							if p > progRatio and p < 0.995 then
								progRatio = p
								bestProg = ch
							end
						elseif w >= 1 and w <= math.max(14, tWidth * 0.045) and h >= tHeight * 0.45 then
							if w < bestLineW then
								bestLineW = w
								bestLine = ch
							end
						elseif w >= 16 and w <= tWidth * 0.75 and h >= tHeight * 0.45 then
							if w > bestBarW then
								bestBarW = w
								bestBar = ch
							end
						end
					end
				end
			end

			if bestLine and bestBar then
				UICache.MinigameTrack = foundTrack
				UICache.LineObj = bestLine
				UICache.BarObj = bestBar
				UICache.ProgObj = bestProg

				local lNorm = math.clamp(((bestLine.AbsolutePosition.X + bestLine.AbsoluteSize.X * 0.5) - tLeft) / tWidth, 0, 1)
				local bNorm = math.clamp(((bestBar.AbsolutePosition.X + bestBar.AbsoluteSize.X * 0.5) - tLeft) / tWidth, 0, 1)
				return true, lNorm, bNorm, (bestBarW / tWidth), progRatio
			end

			return false, 0.5, 0.5, 0.2, 0
		end)

		if ok then
			return active, lineNorm, barNorm, barWidthNorm, progNorm
		end
		return false, 0.5, 0.5, 0.2, 0
	end

	-- ========================================================================
	-- 5. MODULAR MULTI-SECTION CARD UI (PROFESIONAL & KONSISTEN)
	-- ========================================================================
	local Host = container
	if not container:IsA("ScrollingFrame") then
		if container.AutomaticSize == Enum.AutomaticSize.Y then
			if not container:FindFirstChildOfClass("UIListLayout") then
				local l = Instance.new("UIListLayout", container)
				l.Padding = UDim.new(0, 10)
				l.SortOrder = Enum.SortOrder.LayoutOrder
			end
		else
			local sc = Instance.new("ScrollingFrame", container)
			sc.Size = UDim2.fromScale(1, 1)
			sc.BackgroundTransparency = 1
			sc.BorderSizePixel = 0
			sc.ScrollBarThickness = 3
			sc.ScrollBarImageColor3 = C.Border
			sc.CanvasSize = UDim2.new(0, 0, 0, 0)
			sc.AutomaticCanvasSize = Enum.AutomaticSize.Y
			local l = Instance.new("UIListLayout", sc)
			l.Padding = UDim.new(0, 10)
			l.SortOrder = Enum.SortOrder.LayoutOrder
			local p = Instance.new("UIPadding", sc)
			p.PaddingTop = UDim.new(0, 6)
			p.PaddingBottom = UDim.new(0, 10)
			p.PaddingLeft = UDim.new(0, 6)
			p.PaddingRight = UDim.new(0, 8)
			Host = sc
		end
	end

	local function CreateSubSection(parent, order, titleText, bodyHeight, widthUDim)
		local card = Instance.new("Frame", parent)
		card.LayoutOrder = order
		card.Size = widthUDim and UDim2.new(widthUDim.X.Scale, widthUDim.X.Offset, 0, bodyHeight + 40)
			or UDim2.new(1, 0, 0, bodyHeight + 40)
		card.BackgroundColor3 = C.Card
		card.BorderSizePixel = 0
		card.ClipsDescendants = true
		Instance.new("UICorner", card).CornerRadius = UDim.new(0, 12)
		local st = Instance.new("UIStroke", card)
		st.Color = C.Border
		st.Thickness = 1

		local head = Instance.new("Frame", card)
		head.Size = UDim2.new(1, 0, 0, 40)
		head.BackgroundTransparency = 1

		local hTitle = Instance.new("TextLabel", head)
		hTitle.Position = UDim2.fromOffset(14, 0)
		hTitle.Size = UDim2.new(1, -48, 1, 0)
		hTitle.BackgroundTransparency = 1
		hTitle.Text = titleText
		hTitle.TextColor3 = C.Text
		hTitle.Font = Enum.Font.GothamBold
		hTitle.TextSize = 13
		hTitle.TextXAlignment = Enum.TextXAlignment.Left

		local chev = Instance.new("TextButton", head)
		chev.AnchorPoint = Vector2.new(1, 0.5)
		chev.Position = UDim2.new(1, -10, 0.5, 0)
		chev.Size = UDim2.fromOffset(24, 24)
		chev.BackgroundTransparency = 1
		chev.Text = "^"
		chev.TextColor3 = C.SubText
		chev.Font = Enum.Font.GothamBold
		chev.TextSize = 13

		local div = Instance.new("Frame", card)
		div.Position = UDim2.fromOffset(0, 39)
		div.Size = UDim2.new(1, 0, 0, 1)
		div.BackgroundColor3 = C.Border
		div.BorderSizePixel = 0

		local body = Instance.new("Frame", card)
		body.Name = "Body"
		body.Position = UDim2.fromOffset(0, 40)
		body.Size = UDim2.new(1, 0, 0, bodyHeight)
		body.BackgroundTransparency = 1

		local open = true
		table.insert(Conns, chev.MouseButton1Click:Connect(function()
			open = not open
			chev.Text = open and "^" or "v"
			body.Visible = open
			div.Visible = open
			card.Size = UDim2.new(card.Size.X.Scale, card.Size.X.Offset, 0, open and (bodyHeight + 40) or 40)
		end))

		return body, card
	end

	-- ------------------------------------------------------------------------
	-- SUB-JUDUL 1: FISHING CONTROL & 4-STEP PIPELINE
	-- ------------------------------------------------------------------------
	local ControlBody = CreateSubSection(Host, 1, "Fishing Control & 4-Step Pipeline", 126)

	local BadgePill = Instance.new("Frame", ControlBody)
	BadgePill.Size = UDim2.fromOffset(82, 20)
	BadgePill.Position = UDim2.fromOffset(14, 10)
	BadgePill.BackgroundColor3 = C.Input
	Instance.new("UICorner", BadgePill).CornerRadius = UDim.new(1, 0)
	Instance.new("UIStroke", BadgePill).Color = C.Border

	local BadgeDot = Instance.new("Frame", BadgePill)
	BadgeDot.Size = UDim2.fromOffset(6, 6)
	BadgeDot.Position = UDim2.fromOffset(9, 7)
	BadgeDot.BackgroundColor3 = C.SubText
	Instance.new("UICorner", BadgeDot).CornerRadius = UDim.new(1, 0)

	local BadgeTxt = Instance.new("TextLabel", BadgePill)
	BadgeTxt.Size = UDim2.new(1, -20, 1, 0)
	BadgeTxt.Position = UDim2.fromOffset(20, 0)
	BadgeTxt.BackgroundTransparency = 1
	BadgeTxt.Text = "OFFLINE"
	BadgeTxt.TextColor3 = C.SubText
	BadgeTxt.Font = Enum.Font.GothamBold
	BadgeTxt.TextSize = 9
	BadgeTxt.TextXAlignment = Enum.TextXAlignment.Left

	local PlatformTag = Instance.new("TextLabel", ControlBody)
	PlatformTag.Size = UDim2.fromOffset(130, 20)
	PlatformTag.Position = UDim2.new(1, -144, 0, 10)
	PlatformTag.BackgroundTransparency = 1
	PlatformTag.Text = string.upper(ExecutorCaps.Platform) .. " · v19.5"
	PlatformTag.TextColor3 = C.Accent
	PlatformTag.Font = Enum.Font.GothamBold
	PlatformTag.TextSize = 10
	PlatformTag.TextXAlignment = Enum.TextXAlignment.Right

	local TitleLbl = Instance.new("TextLabel", ControlBody)
	TitleLbl.Size = UDim2.new(1, -28, 0, 18)
	TitleLbl.Position = UDim2.fromOffset(14, 34)
	TitleLbl.BackgroundTransparency = 1
	TitleLbl.Text = "Menunggu Start · Set Spot Cast Dulu"
	TitleLbl.TextColor3 = C.Text
	TitleLbl.Font = Enum.Font.GothamBold
	TitleLbl.TextSize = 12
	TitleLbl.TextXAlignment = Enum.TextXAlignment.Left

	local StepRow = Instance.new("Frame", ControlBody)
	StepRow.Size = UDim2.new(1, -28, 0, 18)
	StepRow.Position = UDim2.fromOffset(14, 56)
	StepRow.BackgroundTransparency = 1

	local StepNames = { "1. SPOT", "2. PERFECT", "3. REEL IN", "4. MINI BAR" }
	local StepPills = {}
	for i, sName in ipairs(StepNames) do
		local pill = Instance.new("TextLabel", StepRow)
		pill.Size = UDim2.new(0.238, 0, 1, 0)
		pill.Position = UDim2.new((i - 1) * 0.254, 0, 0, 0)
		pill.BackgroundColor3 = C.Input
		pill.Text = sName
		pill.TextColor3 = C.SubText
		pill.Font = Enum.Font.GothamBold
		pill.TextSize = 9
		Instance.new("UICorner", pill).CornerRadius = UDim.new(0, 5)
		StepPills[i] = pill
	end

	local ProgTrack = Instance.new("Frame", ControlBody)
	ProgTrack.Size = UDim2.new(1, -28, 0, 4)
	ProgTrack.Position = UDim2.fromOffset(14, 78)
	ProgTrack.BackgroundColor3 = C.Input
	Instance.new("UICorner", ProgTrack).CornerRadius = UDim.new(1, 0)

	local ProgFill = Instance.new("Frame", ProgTrack)
	ProgFill.Size = UDim2.new(0, 0, 1, 0)
	ProgFill.BackgroundColor3 = C.Accent
	Instance.new("UICorner", ProgFill).CornerRadius = UDim.new(1, 0)

	local StartBtn = Instance.new("TextButton", ControlBody)
	StartBtn.Size = UDim2.new(1, -28, 0, 32)
	StartBtn.Position = UDim2.fromOffset(14, 86)
	StartBtn.BackgroundColor3 = C.Success
	StartBtn.AutoButtonColor = false
	StartBtn.Text = "▶   START AUTO FISHING"
	StartBtn.TextColor3 = Color3.new(1, 1, 1)
	StartBtn.Font = Enum.Font.GothamBold
	StartBtn.TextSize = 12
	Instance.new("UICorner", StartBtn).CornerRadius = UDim.new(0, 8)

	-- ------------------------------------------------------------------------
	-- SUB-JUDUL 2: STEP 1 · TARGET SPOT CAST (DESAIN TOMBOL & IKON PROFESIONAL)
	-- ------------------------------------------------------------------------
	local SpotBody = CreateSubSection(Host, 2, "Step 1 · Target Spot Cast (Kolam Air)", 50)

	local SpotBox = Instance.new("Frame", SpotBody)
	SpotBox.Position = UDim2.fromOffset(14, 9)
	SpotBox.Size = UDim2.new(1, -176, 0, 32)
	SpotBox.BackgroundColor3 = C.Input
	Instance.new("UICorner", SpotBox).CornerRadius = UDim.new(0, 8)
	Instance.new("UIStroke", SpotBox).Color = C.Border

	local SpotCoordLbl = Instance.new("TextLabel", SpotBox)
	SpotCoordLbl.Size = UDim2.new(1, -18, 1, 0)
	SpotCoordLbl.Position = UDim2.fromOffset(12, 0)
	SpotCoordLbl.BackgroundTransparency = 1
	SpotCoordLbl.Text = "Belum di-set (Klik Set Spot)"
	SpotCoordLbl.TextColor3 = C.Warning
	SpotCoordLbl.Font = Enum.Font.GothamSemibold
	SpotCoordLbl.TextSize = 11
	SpotCoordLbl.TextXAlignment = Enum.TextXAlignment.Left

	-- Tombol Set Spot dengan ikon vektor Crosshair tajam + teks kontras tinggi
	local SetSpotBtn = Instance.new("TextButton", SpotBody)
	SetSpotBtn.Size = UDim2.fromOffset(106, 32)
	SetSpotBtn.Position = UDim2.new(1, -156, 0, 9)
	SetSpotBtn.BackgroundColor3 = C.SurfaceHover
	SetSpotBtn.AutoButtonColor = false
	SetSpotBtn.Text = ""
	Instance.new("UICorner", SetSpotBtn).CornerRadius = UDim.new(0, 8)
	local sBtnStroke = Instance.new("UIStroke", SetSpotBtn)
	sBtnStroke.Color = C.Accent
	sBtnStroke.Thickness = 1

	local spotIconWrap = Instance.new("Frame", SetSpotBtn)
	spotIconWrap.Position = UDim2.fromOffset(14, 9)
	spotIconWrap.Size = UDim2.fromOffset(14, 14)
	spotIconWrap.BackgroundTransparency = 1

	local spotRing = Instance.new("Frame", spotIconWrap)
	spotRing.AnchorPoint = Vector2.new(0.5, 0.5)
	spotRing.Position = UDim2.fromScale(0.5, 0.5)
	spotRing.Size = UDim2.fromOffset(10, 10)
	spotRing.BackgroundTransparency = 1
	Instance.new("UICorner", spotRing).CornerRadius = UDim.new(1, 0)
	local spotRingStroke = Instance.new("UIStroke", spotRing)
	spotRingStroke.Color = C.Accent
	spotRingStroke.Thickness = 1.4

	local spotCenter = Instance.new("Frame", spotIconWrap)
	spotCenter.AnchorPoint = Vector2.new(0.5, 0.5)
	spotCenter.Position = UDim2.fromScale(0.5, 0.5)
	spotCenter.Size = UDim2.fromOffset(3, 3)
	spotCenter.BackgroundColor3 = C.Accent
	spotCenter.BorderSizePixel = 0
	Instance.new("UICorner", spotCenter).CornerRadius = UDim.new(1, 0)

	local setSpotTextLbl = Instance.new("TextLabel", SetSpotBtn)
	setSpotTextLbl.Position = UDim2.fromOffset(33, 0)
	setSpotTextLbl.Size = UDim2.new(1, -38, 1, 0)
	setSpotTextLbl.BackgroundTransparency = 1
	setSpotTextLbl.Text = "Set Spot"
	setSpotTextLbl.TextColor3 = C.Text
	setSpotTextLbl.Font = Enum.Font.GothamBold
	setSpotTextLbl.TextSize = 11
	setSpotTextLbl.TextXAlignment = Enum.TextXAlignment.Left

	-- Tombol Toggle Visibilitas Reticle dengan Ikon Mata Vektor (Tanpa Emoji)
	local MarkerBtn = Instance.new("TextButton", SpotBody)
	MarkerBtn.Size = UDim2.fromOffset(36, 32)
	MarkerBtn.Position = UDim2.new(1, -44, 0, 9)
	MarkerBtn.BackgroundColor3 = C.AccentDark
	MarkerBtn.AutoButtonColor = false
	MarkerBtn.Text = ""
	Instance.new("UICorner", MarkerBtn).CornerRadius = UDim.new(0, 8)
	local markerBtnStroke = Instance.new("UIStroke", MarkerBtn)
	markerBtnStroke.Color = C.Accent
	markerBtnStroke.Thickness = 1

	local eyeWrap = Instance.new("Frame", MarkerBtn)
	eyeWrap.AnchorPoint = Vector2.new(0.5, 0.5)
	eyeWrap.Position = UDim2.fromScale(0.5, 0.5)
	eyeWrap.Size = UDim2.fromOffset(18, 12)
	eyeWrap.BackgroundTransparency = 1

	local eyeOutline = Instance.new("Frame", eyeWrap)
	eyeOutline.AnchorPoint = Vector2.new(0.5, 0.5)
	eyeOutline.Position = UDim2.fromScale(0.5, 0.5)
	eyeOutline.Size = UDim2.fromOffset(16, 10)
	eyeOutline.BackgroundTransparency = 1
	Instance.new("UICorner", eyeOutline).CornerRadius = UDim.new(1, 0)
	local eyeOutlineStroke = Instance.new("UIStroke", eyeOutline)
	eyeOutlineStroke.Color = C.Accent
	eyeOutlineStroke.Thickness = 1.4

	local eyePupil = Instance.new("Frame", eyeWrap)
	eyePupil.AnchorPoint = Vector2.new(0.5, 0.5)
	eyePupil.Position = UDim2.fromScale(0.5, 0.5)
	eyePupil.Size = UDim2.fromOffset(4, 4)
	eyePupil.BackgroundColor3 = C.Accent
	eyePupil.BorderSizePixel = 0
	Instance.new("UICorner", eyePupil).CornerRadius = UDim.new(1, 0)

	local eyeSlash = Instance.new("Frame", eyeWrap)
	eyeSlash.AnchorPoint = Vector2.new(0.5, 0.5)
	eyeSlash.Position = UDim2.fromScale(0.5, 0.5)
	eyeSlash.Size = UDim2.fromOffset(18, 1.5)
	eyeSlash.Rotation = -32
	eyeSlash.BackgroundColor3 = C.SubText
	eyeSlash.BorderSizePixel = 0
	eyeSlash.Visible = false

	-- ------------------------------------------------------------------------
	-- SUB-JUDUL 3: SESSION PERFORMANCE METRICS
	-- ------------------------------------------------------------------------
	local MetricBody = CreateSubSection(Host, 3, "Session Performance Metrics", 64)

	local MetricGrid = Instance.new("Frame", MetricBody)
	MetricGrid.Position = UDim2.fromOffset(14, 8)
	MetricGrid.Size = UDim2.new(1, -28, 0, 48)
	MetricGrid.BackgroundTransparency = 1

	local function MakeMetricTile(index, capText)
		local tile = Instance.new("Frame", MetricGrid)
		tile.Size = UDim2.new(0.238, 0, 1, 0)
		tile.Position = UDim2.new((index - 1) * 0.254, 0, 0, 0)
		tile.BackgroundColor3 = C.Input
		Instance.new("UICorner", tile).CornerRadius = UDim.new(0, 8)
		Instance.new("UIStroke", tile).Color = C.Border

		local val = Instance.new("TextLabel", tile)
		val.Size = UDim2.new(1, -6, 0, 20)
		val.Position = UDim2.fromOffset(3, 6)
		val.BackgroundTransparency = 1
		val.Text = "0"
		val.TextColor3 = C.Text
		val.Font = Enum.Font.GothamBold
		val.TextSize = 13

		local cap = Instance.new("TextLabel", tile)
		cap.Size = UDim2.new(1, -6, 0, 14)
		cap.Position = UDim2.fromOffset(3, 27)
		cap.BackgroundTransparency = 1
		cap.Text = capText
		cap.TextColor3 = C.SubText
		cap.Font = Enum.Font.GothamBold
		cap.TextSize = 8
		return val
	end

	local TileCatch = MakeMetricTile(1, "CAUGHT")
	local TilePerf = MakeMetricTile(2, "PERFECT")
	local TileRate = MakeMetricTile(3, "FISH/HR")
	local TileTime = MakeMetricTile(4, "TIME")
	TileTime.Text = "00:00"

	-- ------------------------------------------------------------------------
	-- SUB-JUDUL 4 & 5 (BERDAMPINGAN): TELEMETRY & PRECISION CALIBRATION
	-- ------------------------------------------------------------------------
	local SplitRow = Instance.new("Frame", Host)
	SplitRow.LayoutOrder = 4
	SplitRow.Size = UDim2.new(1, 0, 0, 144)
	SplitRow.BackgroundTransparency = 1

	local SplitLayout = Instance.new("UIListLayout", SplitRow)
	SplitLayout.FillDirection = Enum.FillDirection.Horizontal
	SplitLayout.Padding = UDim.new(0, 12)
	SplitLayout.SortOrder = Enum.SortOrder.LayoutOrder

	local DiagBody = CreateSubSection(SplitRow, 1, "Live 4-Stage Telemetry", 104, UDim2.new(0.5, -6, 0, 0))
	local function MakeDiagRow(yOff, keyText)
		local rowBg = Instance.new("Frame", DiagBody)
		rowBg.Position = UDim2.fromOffset(12, yOff)
		rowBg.Size = UDim2.new(1, -24, 0, 20)
		rowBg.BackgroundColor3 = C.Input
		Instance.new("UICorner", rowBg).CornerRadius = UDim.new(0, 5)

		local k = Instance.new("TextLabel", rowBg)
		k.Size = UDim2.fromOffset(88, 20)
		k.Position = UDim2.fromOffset(8, 0)
		k.BackgroundTransparency = 1
		k.Text = keyText
		k.TextColor3 = C.SubText
		k.Font = Enum.Font.GothamSemibold
		k.TextSize = 10
		k.TextXAlignment = Enum.TextXAlignment.Left

		local v = Instance.new("TextLabel", rowBg)
		v.Size = UDim2.new(1, -102, 0, 20)
		v.Position = UDim2.fromOffset(94, 0)
		v.BackgroundTransparency = 1
		v.Text = "Standby"
		v.TextColor3 = C.Text
		v.Font = Enum.Font.Code
		v.TextSize = 10
		v.TextXAlignment = Enum.TextXAlignment.Right
		return v
	end

	local ValSpot = MakeDiagRow(8, "1. Spot Aim")
	local ValCast = MakeDiagRow(31, "2. Cast Power")
	local ValBite = MakeDiagRow(54, "3. Reel / Bite")
	local ValMini = MakeDiagRow(77, "4. Mini Bar")

	local CalibBody = CreateSubSection(SplitRow, 2, "Precision Calibration", 104, UDim2.new(0.5, -6, 0, 0))

	local PerfRow = Instance.new("Frame", CalibBody)
	PerfRow.Position = UDim2.fromOffset(12, 8)
	PerfRow.Size = UDim2.new(1, -24, 0, 28)
	PerfRow.BackgroundColor3 = C.Input
	Instance.new("UICorner", PerfRow).CornerRadius = UDim.new(0, 6)

	local PerfLbl = Instance.new("TextLabel", PerfRow)
	PerfLbl.Size = UDim2.new(1, -54, 1, 0)
	PerfLbl.Position = UDim2.fromOffset(8, 0)
	PerfLbl.BackgroundTransparency = 1
	PerfLbl.Text = "Auto Perfect Cast"
	PerfLbl.TextColor3 = C.Text
	PerfLbl.Font = Enum.Font.GothamSemibold
	PerfLbl.TextSize = 11
	PerfLbl.TextXAlignment = Enum.TextXAlignment.Left

	local SwitchBg = Instance.new("TextButton", PerfRow)
	SwitchBg.Size = UDim2.fromOffset(36, 18)
	SwitchBg.Position = UDim2.new(1, -44, 0.5, -9)
	SwitchBg.BackgroundColor3 = C.Success
	SwitchBg.AutoButtonColor = false
	SwitchBg.Text = ""
	Instance.new("UICorner", SwitchBg).CornerRadius = UDim.new(1, 0)

	local SwitchKnob = Instance.new("Frame", SwitchBg)
	SwitchKnob.Size = UDim2.fromOffset(14, 14)
	SwitchKnob.Position = UDim2.fromOffset(20, 2)
	SwitchKnob.BackgroundColor3 = Color3.new(1, 1, 1)
	Instance.new("UICorner", SwitchKnob).CornerRadius = UDim.new(1, 0)

	local HoldRow = Instance.new("Frame", CalibBody)
	HoldRow.Position = UDim2.fromOffset(12, 40)
	HoldRow.Size = UDim2.new(1, -24, 0, 26)
	HoldRow.BackgroundColor3 = C.Input
	Instance.new("UICorner", HoldRow).CornerRadius = UDim.new(0, 6)

	local HoldLbl = Instance.new("TextLabel", HoldRow)
	HoldLbl.Size = UDim2.new(1, -84, 1, 0)
	HoldLbl.Position = UDim2.fromOffset(8, 0)
	HoldLbl.BackgroundTransparency = 1
	HoldLbl.Text = "Hold: " .. tostring(Config.HoldCastMs) .. " ms"
	HoldLbl.TextColor3 = C.Text
	HoldLbl.Font = Enum.Font.GothamSemibold
	HoldLbl.TextSize = 10
	HoldLbl.TextXAlignment = Enum.TextXAlignment.Left

	local MinusBtn = Instance.new("TextButton", HoldRow)
	MinusBtn.Size = UDim2.fromOffset(34, 20)
	MinusBtn.Position = UDim2.new(1, -74, 0.5, -10)
	MinusBtn.BackgroundColor3 = C.SurfaceHover
	MinusBtn.AutoButtonColor = false
	MinusBtn.Text = "-25"
	MinusBtn.TextColor3 = C.Text
	MinusBtn.Font = Enum.Font.GothamBold
	MinusBtn.TextSize = 9
	Instance.new("UICorner", MinusBtn).CornerRadius = UDim.new(0, 5)

	local PlusBtn = Instance.new("TextButton", HoldRow)
	PlusBtn.Size = UDim2.fromOffset(34, 20)
	PlusBtn.Position = UDim2.new(1, -38, 0.5, -10)
	PlusBtn.BackgroundColor3 = C.SurfaceHover
	PlusBtn.AutoButtonColor = false
	PlusBtn.Text = "+25"
	PlusBtn.TextColor3 = C.Text
	PlusBtn.Font = Enum.Font.GothamBold
	PlusBtn.TextSize = 9
	Instance.new("UICorner", PlusBtn).CornerRadius = UDim.new(0, 5)

	local LeadRow = Instance.new("Frame", CalibBody)
	LeadRow.Position = UDim2.fromOffset(12, 70)
	LeadRow.Size = UDim2.new(1, -24, 0, 26)
	LeadRow.BackgroundColor3 = C.Input
	Instance.new("UICorner", LeadRow).CornerRadius = UDim.new(0, 6)

	local LeadLbl = Instance.new("TextLabel", LeadRow)
	LeadLbl.Size = UDim2.new(1, -84, 1, 0)
	LeadLbl.Position = UDim2.fromOffset(8, 0)
	LeadLbl.BackgroundTransparency = 1
	LeadLbl.Text = "Lead: " .. tostring(Config.LeadMs) .. " ms"
	LeadLbl.TextColor3 = C.Text
	LeadLbl.Font = Enum.Font.GothamSemibold
	LeadLbl.TextSize = 10
	LeadLbl.TextXAlignment = Enum.TextXAlignment.Left

	local LeadMinusBtn = Instance.new("TextButton", LeadRow)
	LeadMinusBtn.Size = UDim2.fromOffset(34, 20)
	LeadMinusBtn.Position = UDim2.new(1, -74, 0.5, -10)
	LeadMinusBtn.BackgroundColor3 = C.SurfaceHover
	LeadMinusBtn.AutoButtonColor = false
	LeadMinusBtn.Text = "-10"
	LeadMinusBtn.TextColor3 = C.Text
	LeadMinusBtn.Font = Enum.Font.GothamBold
	LeadMinusBtn.TextSize = 9
	Instance.new("UICorner", LeadMinusBtn).CornerRadius = UDim.new(0, 5)

	local LeadPlusBtn = Instance.new("TextButton", LeadRow)
	LeadPlusBtn.Size = UDim2.fromOffset(34, 20)
	LeadPlusBtn.Position = UDim2.new(1, -38, 0.5, -10)
	LeadPlusBtn.BackgroundColor3 = C.SurfaceHover
	LeadPlusBtn.AutoButtonColor = false
	LeadPlusBtn.Text = "+10"
	LeadPlusBtn.TextColor3 = C.Text
	LeadPlusBtn.Font = Enum.Font.GothamBold
	LeadPlusBtn.TextSize = 9
	Instance.new("UICorner", LeadPlusBtn).CornerRadius = UDim.new(0, 5)

	-- ------------------------------------------------------------------------
	-- SUB-JUDUL 6: ACTIVITY LOG CONSOLE
	-- ------------------------------------------------------------------------
	local LogBody = CreateSubSection(Host, 5, "Activity Log", 44)

	local LogBox = Instance.new("Frame", LogBody)
	LogBox.Position = UDim2.fromOffset(14, 8)
	LogBox.Size = UDim2.new(1, -28, 0, 28)
	LogBox.BackgroundColor3 = C.Input
	Instance.new("UICorner", LogBox).CornerRadius = UDim.new(0, 7)

	local LogLbl = Instance.new("TextLabel", LogBox)
	LogLbl.Size = UDim2.new(1, -16, 1, 0)
	LogLbl.Position = UDim2.fromOffset(8, 0)
	LogLbl.BackgroundTransparency = 1
	LogLbl.Text = "[READY] Klik 'Set Spot' lalu pilih kolam air di layar."
	LogLbl.TextColor3 = C.SubText
	LogLbl.Font = Enum.Font.Code
	LogLbl.TextSize = 10
	LogLbl.TextTruncate = Enum.TextTruncate.AtEnd
	LogLbl.TextXAlignment = Enum.TextXAlignment.Left

	local function Log(msg, isErr)
		LogLbl.Text = (isErr and "[WARN] " or "[INFO] ") .. tostring(msg)
		LogLbl.TextColor3 = isErr and C.Warning or C.SubText
	end

	local function SetActiveStep(stepNum, headline, badgeText, badgeColor)
		if headline then
			TitleLbl.Text = headline
		end
		if badgeText then
			BadgeTxt.Text = badgeText
		end
		if badgeColor then
			BadgeDot.BackgroundColor3 = badgeColor
			BadgeTxt.TextColor3 = badgeColor
		end

		for i, pill in ipairs(StepPills) do
			if stepNum == 0 then
				pill.BackgroundColor3 = C.Input
				pill.TextColor3 = C.SubText
			elseif i < stepNum then
				pill.BackgroundColor3 = Color3.fromRGB(16, 56, 44)
				pill.TextColor3 = C.Success
			elseif i == stepNum then
				pill.BackgroundColor3 = C.AccentDark
				pill.TextColor3 = C.Accent
			else
				pill.BackgroundColor3 = C.Input
				pill.TextColor3 = C.SubText
			end
		end
	end

	local function FlushDiagUI(force)
		local now = os.clock()
		if not force and (now - Runtime.LastUiFlushT) < 0.15 then
			return
		end
		Runtime.LastUiFlushT = now
		ValSpot.Text = Runtime.DiagSpot
		ValCast.Text = Runtime.DiagCast
		ValBite.Text = Runtime.DiagBite
		ValMini.Text = Runtime.DiagMini
	end

	-- ========================================================================
	-- 6. PIXEL-ACCURATE SPOT CAST PICKER
	-- ========================================================================
	local function BeginSpotPicker()
		if Runtime.PickingSpot then
			return
		end
		Runtime.PickingSpot = true
		SetActiveStep(1, "Klik / Tap Titik Air di Layar...", "SET SPOT", C.Accent)
		Log("Klik kolam air di layar (tekan ESC untuk batal)...")

		if PickerBanner then
			PickerBanner.Visible = true
		end
		SetHubVisible(false)

		local pickConn
		local function FinishPicker(cancelled)
			if not Runtime.PickingSpot then
				return
			end
			Runtime.PickingSpot = false
			if pickConn then
				pcall(function()
					pickConn:Disconnect()
				end)
				pickConn = nil
			end
			if PickerBanner then
				PickerBanner.Visible = false
			end
			SetHubVisible(true)
			if cancelled then
				SetActiveStep(0, "Pemilihan Spot Dibatalkan", "OFFLINE", C.SubText)
				Log("Pemilihan Spot Cast dibatalkan.", true)
			end
		end

		pickConn = UIS.InputBegan:Connect(function(input)
			if not Runtime.PickingSpot then
				return
			end

			if input.KeyCode == Enum.KeyCode.Escape or input.UserInputType == Enum.UserInputType.MouseButton2 then
				FinishPicker(true)
				return
			end

			local isClick = (input.UserInputType == Enum.UserInputType.MouseButton1)
			local isTouch = (input.UserInputType == Enum.UserInputType.Touch)
			if not (isClick or isTouch) then
				return
			end

			local inset = GetGuiInset()
			local rawX = input.Position.X + inset.X
			local rawY = input.Position.Y + inset.Y

			if PickerBanner and PickerBanner.Visible then
				local bPos = PickerBanner.AbsolutePosition
				local bSize = PickerBanner.AbsoluteSize
				if rawX >= bPos.X
					and rawX <= (bPos.X + bSize.X)
					and rawY >= bPos.Y
					and rawY <= (bPos.Y + bSize.Y)
				then
					return
				end
			end

			local vp = GetViewportSize()
			Config.SpotNormX = math.clamp(rawX / math.max(vp.X, 1), 0.01, 0.99)
			Config.SpotNormY = math.clamp(rawY / math.max(vp.Y, 1), 0.01, 0.99)
			Config.HasSpot = true

			local sx, sy = GetSpotPixel()
			SpotCoordLbl.Text = string.format("Terkunci: X=%d, Y=%d", sx, sy)
			SpotCoordLbl.TextColor3 = C.Success
			Runtime.DiagSpot = string.format("X:%d Y:%d (OK)", sx, sy)
			FlushDiagUI(true)
			UpdateReticleVisual()

			FinishPicker(false)
			SetActiveStep(0, "Spot Siap · Tekan Start Auto Fishing", "READY", C.Success)
			Log(string.format("Spot Cast dikunci presisi pada (%d, %d).", sx, sy))
		end)
		table.insert(Conns, pickConn)

		task.delay(15, function()
			if Runtime.PickingSpot then
				FinishPicker(true)
			end
		end)
	end

	-- ========================================================================
	-- 7. CORE 4-STEP FISHING LOOP (TRUE O(1) ZERO-LAG ENGINE)
	-- ========================================================================
	local function WaitInterruptible(sec, sid)
		local deadline = os.clock() + sec
		while os.clock() < deadline do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				return false
			end
			task.wait(0.04)
		end
		return true
	end

	local function RunFishingLoop(sid)
		while Runtime.Running and Runtime.SessionId == sid do
			local ok, err = pcall(function()
				if not Runtime.WindowFocused then
					SetActiveStep(0, "Dijeda (Jendela Tidak Aktif)", "PAUSED", C.Warning)
					WaitInterruptible(0.3, sid)
					return
				end

				local sx, sy = GetSpotPixel()
				Runtime.DiagSpot = string.format("X:%d Y:%d", sx, sy)
				FlushDiagUI(false)

				local miniAlready = ScanMinigameFast()
				local _, reelAlready = ScanHUD()

				if not miniAlready and not reelAlready then
					-- STEP 1: SET SPOT CAST
					Runtime.CurrentState = States.SET_SPOT
					Runtime.StateEnteredAt = os.clock()
					SetActiveStep(1, "Step 1 · Mengunci Spot Cast", "STEP 1/4", C.Accent)

					FaceTowardSpot()
					Input.TapSpot(sx, sy)
					if not WaitInterruptible(0.10, sid) then
						return
					end

					-- STEP 2: CAST & HOLD SAMPAI PERFECT CAST
					Runtime.CurrentState = States.CAST_HOLD
					Runtime.StateEnteredAt = os.clock()
					SetActiveStep(2, "Step 2 · Cast & Hold (Perfect Cast)", "STEP 2/4", C.Warning)

					local castBtn = ScanHUD()
					local holdOpts = {
						x = sx,
						y = sy,
						activateTool = true,
						fingerId = 3,
					}
					if ExecutorCaps.Platform == "Mobile" and castBtn then
						local inset = GetGuiInset()
						holdOpts.x = castBtn.AbsolutePosition.X + castBtn.AbsoluteSize.X * 0.5 + inset.X
						holdOpts.y = castBtn.AbsolutePosition.Y + castBtn.AbsoluteSize.Y * 0.5 + inset.Y
						holdOpts.targetBtn = castBtn
					end

					Input.Hold("cast", holdOpts)

					local t0 = os.clock()
					local prevRatio, prevT, peakRatio = 0, t0, 0
					local meterChecked = false
					local hasPowerBar = false
					local targetSec = Config.PerfectCastEnabled and (Config.HoldCastMs / 1000) or 0.45

					while (os.clock() - t0) < (Config.ChargeMaxMs / 1000) do
						if not Runtime.Running or Runtime.SessionId ~= sid then
							Input.ReleaseAll()
							return
						end

						local now = os.clock()
						if not meterChecked and (now - t0) >= 0.08 then
							meterChecked = true
							hasPowerBar = ReadPowerBarO1()
						end

						if hasPowerBar then
							local found, ratio, greenZone = ReadPowerBarO1()
							if found then
								if (now - Runtime.LastUiFlushT) >= 0.12 then
									ProgFill.Size = UDim2.new(math.clamp(ratio, 0, 1), 0, 1, 0)
									Runtime.DiagCast = string.format("Meter %.0f%%", ratio * 100)
									FlushDiagUI(true)
								end

								if not Config.PerfectCastEnabled and ratio >= 0.45 then
									break
								end

								local dt = math.max(now - prevT, 0.001)
								local vel = (ratio - prevRatio) / dt
								if ratio > peakRatio then
									peakRatio = ratio
								end

								local pred = ratio + (vel * (Config.LatencyLeadMs / 1000))
								if (vel > 0.02 and pred >= greenZone) or ratio >= 0.93 or (peakRatio >= 0.85 and ratio < peakRatio - 0.02) then
									break
								end
								prevRatio, prevT = ratio, now
							end
						else
							local elapsed = now - t0
							if (now - Runtime.LastUiFlushT) >= 0.12 then
								ProgFill.Size = UDim2.new(math.clamp(elapsed / targetSec, 0, 1), 0, 1, 0)
								Runtime.DiagCast = string.format("Hold %d/%dms", math.floor(elapsed * 1000), Config.HoldCastMs)
								FlushDiagUI(true)
							end
							if elapsed >= targetSec then
								break
							end
						end
						task.wait(0.03)
					end

					Runtime.CurrentState = States.RELEASE_CAST
					Input.Release("cast")
					ProgFill.Size = UDim2.new(0, 0, 1, 0)

					local confirmDeadline = os.clock() + 1.1
					local castOk = false
					local isPerfect = false

					while os.clock() < confirmDeadline do
						if not Runtime.Running or Runtime.SessionId ~= sid then
							return
						end
						local _, rBanner = ScanHUD()
						local mNow = ScanMinigameFast()
						if not isPerfect then
							isPerfect = CheckPerfectTextFast()
						end
						if rBanner or mNow then
							castOk = true
							break
						end
						task.wait(0.10)
					end

					if not castOk then
						Runtime.DiagCast = "Gagal (Ulang)"
						FlushDiagUI(true)
						Log("Umpan belum masuk air. Pastikan Spot Cast tepat di atas air!", true)
						WaitInterruptible(0.5, sid)
						return
					end

					Stats.TotalCasts = Stats.TotalCasts + 1
					if isPerfect then
						Stats.PerfectCount = Stats.PerfectCount + 1
						Runtime.DiagCast = "PERFECT CAST!"
						Log("PERFECT CAST berhasil!")
					else
						Runtime.DiagCast = "Cast Masuk Air"
					end
					FlushDiagUI(true)
				end

				-- STEP 3: REEL IN...
				if not ScanMinigameFast() then
					Runtime.CurrentState = States.WAITING_FOR_BITE
					Runtime.StateEnteredAt = os.clock()
					SetActiveStep(3, "Step 3 · Reel In (Menunggu Bite)", "STEP 3/4", C.Accent)
					Runtime.DiagBite = "Menunggu..."
					FlushDiagUI(true)

					local biteFlag = false
					local listenScope = (UICache.FishingGui and UICache.FishingGui.Parent) and UICache.FishingGui or GetPlayerGui()
					local biteConn = nil
					if listenScope then
						biteConn = listenScope.DescendantAdded:Connect(function(desc)
							if biteFlag or not desc:IsA("TextLabel") then
								return
							end
							local t = CleanText(desc.Text)
							if string.find(t, "click & hold", 1, true) or string.find(t, "hold anywhere", 1, true) then
								biteFlag = true
							end
						end)
					end

					local function CleanupBite()
						if biteConn then
							pcall(function()
								biteConn:Disconnect()
							end)
							biteConn = nil
						end
					end

					local waitT0 = os.clock()
					local gotBite = false

					while (os.clock() - waitT0) < (Config.BiteTimeoutMs / 1000) do
						if not Runtime.Running or Runtime.SessionId ~= sid then
							CleanupBite()
							return
						end

						if biteFlag or ScanMinigameFast() then
							gotBite = true
							break
						end

						if (os.clock() - waitT0) > 2.5 then
							local _, rBanner = ScanHUD()
							if not rBanner then
								CleanupBite()
								Runtime.DiagBite = "Terlepas"
								FlushDiagUI(true)
								Log("Spanduk 'Reel In...' hilang, mengulang lemparan...", true)
								return
							end
						end

						task.wait(0.10)
					end

					CleanupBite()

					if not gotBite then
						Runtime.DiagBite = "Timeout"
						FlushDiagUI(true)
						Log("Ikan belum memakan umpan, melempar ulang...", true)
						return
					end

					Runtime.DiagBite = "BITE!"
					FlushDiagUI(true)
				end

				-- STEP 4: MEKANIK MINI BAR (TRUE O(1) TRACKING)
				Runtime.CurrentState = States.MINIGAME_ACTIVE
				Runtime.StateEnteredAt = os.clock()
				SetActiveStep(4, "Step 4 · Mini Bar (Melacak Garis |)", "STEP 4/4", C.Success)
				Log("Minigame aktif! Bar melacak garis tegak '|'...")

				local miniT0 = os.clock()
				local prevLine, prevBar, prevT = nil, nil, os.clock()
				local missingFrames = 0
				local lastProg = 0

				while (os.clock() - miniT0) < (Config.MinigameTimeoutMs / 1000) do
					if not Runtime.Running or Runtime.SessionId ~= sid then
						Input.ReleaseAll()
						return
					end

					local active, lineNorm, barNorm, barWidthNorm, progNorm = ScanMinigameFast()
					local now = os.clock()
					if progNorm > lastProg then
						lastProg = progNorm
					end

					if active then
						missingFrames = 0

						local dt = math.max(now - prevT, 0.01)
						local vLine = prevLine and ((lineNorm - prevLine) / dt) or 0
						local vBar = prevBar and ((barNorm - prevBar) / dt) or 0
						prevLine, prevBar, prevT = lineNorm, barNorm, now

						local lookAhead = Config.LeadMs / 1000
						local predLine = lineNorm + (vLine * lookAhead)
						local predBar = barNorm + (vBar * lookAhead)
						local diff = predLine - predBar
						local deadzone = math.clamp(barWidthNorm * 0.10, 0.012, 0.03)

						local isHeld = Input.IsHeld("minigame")
						local wantHold = isHeld

						if barNorm >= 0.92 and lineNorm < 0.90 then
							wantHold = false
						elseif diff > deadzone then
							wantHold = true
						elseif diff < -deadzone then
							wantHold = false
						end

						if wantHold and not isHeld then
							Input.Hold("minigame", {
								x = sx,
								y = sy,
								fingerId = 4,
							})
						elseif not wantHold and isHeld then
							Input.Release("minigame")
						end

						if (now - Runtime.LastUiFlushT) >= 0.15 then
							ProgFill.Size = UDim2.new(math.clamp(lastProg > 0 and lastProg or lineNorm, 0, 1), 0, 1, 0)
							Runtime.DiagMini = string.format(
								"|:%d%% Bar:%d%% %s",
								math.floor(lineNorm * 100),
								math.floor(barNorm * 100),
								Input.IsHeld("minigame") and "HOLD" or "REL"
							)
							FlushDiagUI(true)
						end
					else
						missingFrames = missingFrames + 1
						if missingFrames >= 6 then
							break
						end
					end

					task.wait(0.03)
				end

				Input.Release("minigame")
				Runtime.CurrentState = States.CATCH_CONFIRM
				ProgFill.Size = UDim2.new(1, 0, 1, 0)

				Stats.TotalCatch = Stats.TotalCatch + 1
				Runtime.DiagMini = "Selesai (#" .. tostring(Stats.TotalCatch) .. ")"
				FlushDiagUI(true)
				Log("Ikan berhasil ditangkap! Total: " .. tostring(Stats.TotalCatch))

				if not WaitInterruptible(Config.PostCatchDelayMs / 1000, sid) then
					return
				end
				ProgFill.Size = UDim2.new(0, 0, 1, 0)
				UICache.MinigameTrack = nil
				UICache.LineObj = nil
				UICache.BarObj = nil
				UICache.ProgObj = nil
			end)

			if not ok then
				Input.ReleaseAll()
				Log("Pemulihan error: " .. tostring(err), true)
				WaitInterruptible(0.8, sid)
			end

			task.wait(0.04)
		end

		Input.ReleaseAll()
		Runtime.CurrentState = States.STOPPED
		SetActiveStep(0, "Auto Fishing Berhenti", "OFFLINE", C.SubText)
	end

	-- ========================================================================
	-- 8. EVENT BINDINGS & LIFECYCLE
	-- ========================================================================
	local function StopFishing()
		if not Runtime.Running then
			return
		end
		Runtime.Running = false
		Runtime.SessionId = Runtime.SessionId + 1
		if Stats.TimerActive then
			Stats.AccumulatedSec = Stats.AccumulatedSec + (os.clock() - Stats.SessionStartT)
			Stats.TimerActive = false
		end
		Input.ReleaseAll()
		ProgFill.Size = UDim2.new(0, 0, 1, 0)
		SetActiveStep(0, "Auto Fishing Berhenti", "OFFLINE", C.SubText)
		StartBtn.Text = "▶   START AUTO FISHING"
		TweenService:Create(StartBtn, TweenInfo.new(0.18), { BackgroundColor3 = C.Success }):Play()
		Log("Auto Fishing dihentikan.")
	end

	local function StartFishing()
		if Runtime.Running then
			return
		end
		if not Config.HasSpot then
			Log("Set Spot Cast terlebih dahulu pada kolam air!", true)
			BeginSpotPicker()
			return
		end

		Runtime.Running = true
		Runtime.SessionId = Runtime.SessionId + 1
		Runtime.StateEnteredAt = os.clock()
		local sid = Runtime.SessionId

		if not Stats.TimerActive then
			Stats.TimerActive = true
			Stats.SessionStartT = os.clock()
		end

		StartBtn.Text = "■   STOP AUTO FISHING"
		TweenService:Create(StartBtn, TweenInfo.new(0.18), { BackgroundColor3 = C.Danger }):Play()
		Log("Auto Fishing v19.5 (Zero-Lag) berjalan.")
		table.insert(Threads, task.spawn(function()
			RunFishingLoop(sid)
		end))
	end

	table.insert(Conns, StartBtn.MouseButton1Click:Connect(function()
		if Runtime.Running then
			StopFishing()
		else
			StartFishing()
		end
	end))

	table.insert(Conns, SetSpotBtn.MouseButton1Click:Connect(function()
		if Runtime.Running then
			StopFishing()
		end
		BeginSpotPicker()
	end))

	table.insert(Conns, MarkerBtn.MouseButton1Click:Connect(function()
		Config.ShowMarker = not Config.ShowMarker
		MarkerBtn.BackgroundColor3 = Config.ShowMarker and C.AccentDark or C.Input
		markerBtnStroke.Color = Config.ShowMarker and C.Accent or C.Border
		eyeOutlineStroke.Color = Config.ShowMarker and C.Accent or C.SubText
		eyePupil.BackgroundColor3 = Config.ShowMarker and C.Accent or C.SubText
		eyeSlash.Visible = not Config.ShowMarker
		UpdateReticleVisual()
	end))

	table.insert(Conns, SwitchBg.MouseButton1Click:Connect(function()
		Config.PerfectCastEnabled = not Config.PerfectCastEnabled
		TweenService:Create(SwitchBg, TweenInfo.new(0.18), {
			BackgroundColor3 = Config.PerfectCastEnabled and C.Success or C.Border,
		}):Play()
		TweenService:Create(SwitchKnob, TweenInfo.new(0.18), {
			Position = Config.PerfectCastEnabled and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2),
		}):Play()
	end))

	table.insert(Conns, MinusBtn.MouseButton1Click:Connect(function()
		Config.HoldCastMs = math.max(300, Config.HoldCastMs - 25)
		HoldLbl.Text = "Hold: " .. tostring(Config.HoldCastMs) .. " ms"
	end))

	table.insert(Conns, PlusBtn.MouseButton1Click:Connect(function()
		Config.HoldCastMs = math.min(3500, Config.HoldCastMs + 25)
		HoldLbl.Text = "Hold: " .. tostring(Config.HoldCastMs) .. " ms"
	end))

	table.insert(Conns, LeadMinusBtn.MouseButton1Click:Connect(function()
		Config.LeadMs = math.max(10, Config.LeadMs - 10)
		LeadLbl.Text = "Lead: " .. tostring(Config.LeadMs) .. " ms"
	end))

	table.insert(Conns, LeadPlusBtn.MouseButton1Click:Connect(function()
		Config.LeadMs = math.min(250, Config.LeadMs + 10)
		LeadLbl.Text = "Lead: " .. tostring(Config.LeadMs) .. " ms"
	end))

	table.insert(Conns, UIS.WindowFocused:Connect(function()
		Runtime.WindowFocused = true
	end))

	table.insert(Conns, UIS.WindowFocusReleased:Connect(function()
		Runtime.WindowFocused = false
		Input.ReleaseAll()
	end))

	-- Timer & Watchdog ringan (1x per detik)
	table.insert(Threads, task.spawn(function()
		while container and container.Parent do
			local el = Stats.AccumulatedSec + (Stats.TimerActive and (os.clock() - Stats.SessionStartT) or 0)
			local perfPct = Stats.TotalCasts > 0 and math.floor((Stats.PerfectCount / Stats.TotalCasts) * 100 + 0.5) or 0
			local fph = el > 10 and math.floor((Stats.TotalCatch / el) * 3600 + 0.5) or 0

			TileCatch.Text = tostring(Stats.TotalCatch)
			TilePerf.Text = tostring(perfPct) .. "%"
			TileRate.Text = tostring(fph)
			TileTime.Text = string.format("%02d:%02d", math.floor(el / 60), math.floor(el % 60))

			UpdateReticleVisual()

			if Runtime.Running and (os.clock() - Runtime.StateEnteredAt) > 50 then
				Log("Watchdog memulihkan siklus macet...", true)
				Input.ReleaseAll()
				Runtime.SessionId = Runtime.SessionId + 1
				Runtime.StateEnteredAt = os.clock()
				local newSid = Runtime.SessionId
				table.insert(Threads, task.spawn(function()
					RunFishingLoop(newSid)
				end))
			end
			task.wait(1)
		end
	end))

	return function()
		StopFishing()
		Runtime.PickingSpot = false
		SetHubVisible(true)
		if MarkerGui then
			pcall(function()
				MarkerGui:Destroy()
			end)
		end
		for _, c in ipairs(Conns) do
			pcall(function()
				c:Disconnect()
			end)
		end
		for _, t in ipairs(Threads) do
			pcall(task.cancel, t)
		end
	end
end

return Module
