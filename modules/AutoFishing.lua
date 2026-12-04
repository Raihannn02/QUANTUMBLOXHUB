-- QUANTUMBLOXHUB Module: Auto Fishing v17.0 (Own A World - Spot Cast + Modern UI)
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer
local Module = {}

-- Muat database map dengan fallback aman
local MapDB = nil
do
	local okHttp, rawCode = pcall(function()
		return game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/database/maps.lua?t=" .. tostring(os.time()))
	end)
	if okHttp and type(rawCode) == "string" and #rawCode > 20 then
		local fn = loadstring(rawCode)
		if type(fn) == "function" then
			local okRun, lib = pcall(fn)
			if okRun and type(lib) == "table" then
				MapDB = lib
			end
		end
	end
end

function Module.Mount(container, Theme, rootGui)
	Theme = Theme or {}
	local C = {
		Bg = Theme.Bg or Color3.fromRGB(15, 19, 28),
		Surface = Theme.Surface or Color3.fromRGB(22, 28, 40),
		SurfaceAlt = Color3.fromRGB(28, 35, 50),
		SurfaceHover = Theme.SurfaceHover or Color3.fromRGB(36, 45, 64),
		Border = Theme.Border or Color3.fromRGB(45, 56, 78),
		Text = Theme.Text or Color3.fromRGB(241, 245, 249),
		SubText = Theme.SubText or Color3.fromRGB(148, 163, 184),
		Accent = Theme.Accent or Color3.fromRGB(56, 189, 248),
		AccentDark = Theme.AccentDark or Color3.fromRGB(14, 52, 78),
		Success = Theme.Success or Color3.fromRGB(16, 185, 129),
		Warning = Color3.fromRGB(245, 158, 11),
		Danger = Theme.Danger or Color3.fromRGB(239, 68, 68)
	}

	local Conns = {}
	local Threads = {}

	local MapData = {
		PlaceId = game.PlaceId,
		Name = "Own A World",
		Database = { TotalEntries = 0 }
	}
	if MapDB and type(MapDB.BuildClientMap) == "function" then
		local okMap, resMap = pcall(MapDB.BuildClientMap, game.PlaceId)
		if okMap and type(resMap) == "table" then
			MapData = resMap
		end
	end

	-- ========================================================================
	-- 1. KONFIGURASI, STATE MACHINE & SPOT CAST DATA
	-- ========================================================================
	local States = {
		IDLE = "IDLE",
		SET_SPOT = "SET_SPOT",
		CAST_HOLD = "CAST_HOLD",
		RELEASE_CAST = "RELEASE_CAST",
		WAITING_FOR_BITE = "WAITING_FOR_BITE",
		MINIGAME_ACTIVE = "MINIGAME_ACTIVE",
		CATCH_CONFIRM = "CATCH_CONFIRM",
		RECOVERY = "RECOVERY",
		STOPPED = "STOPPED"
	}

	local Config = {
		HasSpot = false,
		SpotNormX = 0.65,
		SpotNormY = 0.56,
		ShowMarker = true,
		HoldCastMs = 1050,
		ChargeMaxMs = 3600,
		BiteTimeoutMs = 30000,
		MinigameTimeoutMs = 45000,
		PostCatchDelayMs = 850,
		LeadMs = 80,
		LatencyLeadMs = 28,
		PerfectCastEnabled = true
	}

	local Runtime = {
		Running = false,
		PickingSpot = false,
		SessionId = 0,
		CurrentState = States.STOPPED,
		StateEnteredAt = os.clock(),
		ActiveStep = 0, -- 1: Spot, 2: Perfect Cast, 3: Reel In, 4: Mini Bar
		WindowFocused = true,
		DiagSpot = "Belum Di-set",
		DiagCast = "Standby",
		DiagBite = "Standby",
		DiagMini = "Standby"
	}

	local Stats = {
		TotalCatch = 0,
		TotalCasts = 0,
		PerfectCount = 0,
		AccumulatedSec = 0,
		SessionStartT = 0,
		TimerActive = false
	}

	-- ========================================================================
	-- 2. EXECUTOR CAPABILITIES & UNIFIED INPUT ADAPTER (WINDOWS + MOBILE)
	-- ========================================================================
	local ExecutorCaps = {
		VIM = nil,
		HasVIM = false,
		HasFireSignal = (type(firesignal) == "function"),
		HasGetConnections = (type(getconnections) == "function"),
		IsLClosure = (type(islclosure) == "function") and islclosure or function() return true end,
		Platform = "Windows"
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

	local function GetSpotPixel()
		local vp = GetViewportSize()
		return math.floor(Config.SpotNormX * vp.X + 0.5), math.floor(Config.SpotNormY * vp.Y + 0.5)
	end

	local function GetGuiInset()
		local ok, inset = pcall(function() return GuiService:GetGuiInset() end)
		return ok and inset or Vector2.new(0, 0)
	end

	local function GetPlayerGui()
		if not LocalPlayer then return nil end
		local ok, pg = pcall(function() return LocalPlayer:FindFirstChild("PlayerGui") end)
		return ok and pg or nil
	end

	local MarkerGui = nil
	local function IsOurHubUI(obj)
		if not obj then return false end
		local ok, res = pcall(function()
			if rootGui and (obj == rootGui or obj:IsDescendantOf(rootGui)) then return true end
			if MarkerGui and (obj == MarkerGui or obj:IsDescendantOf(MarkerGui)) then return true end
			return false
		end)
		return ok and res
	end

	local function IsSafeGameGui(obj)
		if not obj or IsOurHubUI(obj) then return false end
		local pg = GetPlayerGui()
		if not pg then return false end
		local ok, isDesc = pcall(function() return obj:IsDescendantOf(pg) end)
		return ok and isDesc
	end

	local function IsVisibleTree(obj)
		local ok, vis = pcall(function()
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
		end)
		return ok and vis
	end

	local function IsSafeGameClosure(fn)
		if type(fn) ~= "function" then return false end
		if not ExecutorCaps.IsLClosure(fn) then return false end
		if type(getfenv) == "function" then
			local ok, env = pcall(getfenv, fn)
			if ok and type(env) == "table" and env.script then
				local okFull, full = pcall(function() return env.script:GetFullName() end)
				if okFull and full then
					if string.find(full, "CoreGui", 1, true)
						or string.find(full, "CorePackages", 1, true)
						or string.find(full, "RobloxGui", 1, true) then
						return false
					end
				end
			end
		end
		return true
	end

	local function FireGameSignal(signal, ...)
		if not signal then return end
		local args = { ... }
		if ExecutorCaps.HasGetConnections then
			pcall(function()
				for _, conn in ipairs(getconnections(signal)) do
					if conn.Enabled and IsSafeGameClosure(conn.Function) then
						task.spawn(function()
							pcall(conn.Function, unpack(args))
						end)
					end
				end
			end)
		elseif ExecutorCaps.HasFireSignal then
			pcall(firesignal, signal, unpack(args))
		end
	end

	local InputState = { ActiveChannels = {} }

	local function SendPlatformHold(px, py, targetBtn, overlayBtns, fingerId)
		local inset = GetGuiInset()
		local ix, iy = px + inset.X, py + inset.Y

		if ExecutorCaps.Platform == "Mobile" then
			if ExecutorCaps.HasVIM then
				pcall(function()
					ExecutorCaps.VIM:SendTouchEvent(fingerId or 2, 0, ix, iy)
					ExecutorCaps.VIM:SendMouseMoveEvent(ix, iy, game)
					ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, true, game, 1)
				end)
			end
			FireGameSignal(UIS.InputBegan, {
				UserInputType = Enum.UserInputType.Touch,
				UserInputState = Enum.UserInputState.Begin,
				Position = Vector3.new(px, py, 0),
				Delta = Vector3.zero,
				KeyCode = Enum.KeyCode.Unknown
			}, false)
		else
			if ExecutorCaps.HasVIM then
				pcall(function()
					ExecutorCaps.VIM:SendMouseMoveEvent(ix, iy, game)
					ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, true, game, 1)
				end)
			end
			pcall(function()
				local m = LocalPlayer and LocalPlayer:GetMouse()
				if m then FireGameSignal(m.Button1Down) end
			end)
			FireGameSignal(UIS.InputBegan, {
				UserInputType = Enum.UserInputType.MouseButton1,
				UserInputState = Enum.UserInputState.Begin,
				Position = Vector3.new(px, py, 0),
				Delta = Vector3.zero,
				KeyCode = Enum.KeyCode.Unknown
			}, false)
		end

		if targetBtn and IsSafeGameGui(targetBtn) and targetBtn:IsA("GuiButton") then
			FireGameSignal(targetBtn.MouseButton1Down, px, py)
		end
		if type(overlayBtns) == "table" then
			for _, b in ipairs(overlayBtns) do
				if IsSafeGameGui(b) and b:IsA("GuiButton") then
					FireGameSignal(b.MouseButton1Down, px, py)
				end
			end
		end
	end

	local function SendPlatformRelease(px, py, targetBtn, overlayBtns, fingerId)
		local inset = GetGuiInset()
		local ix, iy = px + inset.X, py + inset.Y

		if ExecutorCaps.Platform == "Mobile" then
			if ExecutorCaps.HasVIM then
				pcall(function()
					ExecutorCaps.VIM:SendTouchEvent(fingerId or 2, 2, ix, iy)
					ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, false, game, 1)
				end)
			end
			FireGameSignal(UIS.InputEnded, {
				UserInputType = Enum.UserInputType.Touch,
				UserInputState = Enum.UserInputState.End,
				Position = Vector3.new(px, py, 0),
				Delta = Vector3.zero,
				KeyCode = Enum.KeyCode.Unknown
			}, false)
		else
			if ExecutorCaps.HasVIM then
				pcall(function()
					ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, false, game, 1)
				end)
			end
			pcall(function()
				local m = LocalPlayer and LocalPlayer:GetMouse()
				if m then FireGameSignal(m.Button1Up) end
			end)
			FireGameSignal(UIS.InputEnded, {
				UserInputType = Enum.UserInputType.MouseButton1,
				UserInputState = Enum.UserInputState.End,
				Position = Vector3.new(px, py, 0),
				Delta = Vector3.zero,
				KeyCode = Enum.KeyCode.Unknown
			}, false)
		end

		if targetBtn and IsSafeGameGui(targetBtn) and targetBtn:IsA("GuiButton") then
			FireGameSignal(targetBtn.MouseButton1Up, px, py)
			FireGameSignal(targetBtn.MouseButton1Click)
			FireGameSignal(targetBtn.Activated)
		end
		if type(overlayBtns) == "table" then
			for _, b in ipairs(overlayBtns) do
				if IsSafeGameGui(b) and b:IsA("GuiButton") then
					FireGameSignal(b.MouseButton1Up, px, py)
					FireGameSignal(b.MouseButton1Click)
					FireGameSignal(b.Activated)
				end
			end
		end
	end

	local Input = {}
	function Input.IsHeld(ch)
		return InputState.ActiveChannels[ch] ~= nil
	end

	function Input.Hold(ch, opts)
		if InputState.ActiveChannels[ch] then return true end
		opts = opts or {}
		local sx, sy = GetSpotPixel()
		local px = opts.x or sx
		local py = opts.y or sy

		InputState.ActiveChannels[ch] = {
			x = px,
			y = py,
			targetBtn = opts.targetBtn,
			overlayBtns = opts.overlayBtns,
			fingerId = opts.fingerId or 2
		}
		SendPlatformHold(px, py, opts.targetBtn, opts.overlayBtns, opts.fingerId or 2)

		if opts.activateTool then
			pcall(function()
				local char = LocalPlayer and LocalPlayer.Character
				local tool = char and char:FindFirstChildOfClass("Tool")
				if tool then tool:Activate() end
			end)
		end
		return true
	end

	function Input.Release(ch)
		local data = InputState.ActiveChannels[ch]
		if not data then return end
		InputState.ActiveChannels[ch] = nil
		SendPlatformRelease(data.x, data.y, data.targetBtn, data.overlayBtns, data.fingerId)

		pcall(function()
			local char = LocalPlayer and LocalPlayer.Character
			local tool = char and char:FindFirstChildOfClass("Tool")
			if tool then tool:Deactivate() end
		end)
	end

	function Input.TapSpot(px, py)
		SendPlatformHold(px, py, nil, nil, 5)
		task.wait(0.04)
		SendPlatformRelease(px, py, nil, nil, 5)
	end

	function Input.ReleaseAll()
		for ch, _ in pairs(InputState.ActiveChannels) do
			pcall(Input.Release, ch)
		end
		InputState.ActiveChannels = {}
	end

	-- ========================================================================
	-- 3. VISUAL SPOT RETICLE & PICKER OVERLAY
	-- ========================================================================
	local ReticleFrame, PickerBanner
	do
		MarkerGui = Instance.new("ScreenGui")
		MarkerGui.Name = "QBH_SpotMarker"
		MarkerGui.ResetOnSpawn = false
		MarkerGui.IgnoreGuiInset = true
		MarkerGui.DisplayOrder = 999
		local okParent = pcall(function() MarkerGui.Parent = CoreGui end)
		if not okParent then
			local pg = GetPlayerGui()
			if pg then MarkerGui.Parent = pg end
		end

		-- Reticle pada Spot Cast
		ReticleFrame = Instance.new("Frame", MarkerGui)
		ReticleFrame.Size = UDim2.fromOffset(30, 30)
		ReticleFrame.AnchorPoint = Vector2.new(0.5, 0.5)
		ReticleFrame.BackgroundColor3 = C.Accent
		ReticleFrame.BackgroundTransparency = 0.82
		ReticleFrame.Visible = false
		Instance.new("UICorner", ReticleFrame).CornerRadius = UDim.new(1, 0)

		local rStroke = Instance.new("UIStroke", ReticleFrame)
		rStroke.Color = C.Accent
		rStroke.Thickness = 2

		local rDot = Instance.new("Frame", ReticleFrame)
		rDot.Size = UDim2.fromOffset(6, 6)
		rDot.AnchorPoint = Vector2.new(0.5, 0.5)
		rDot.Position = UDim2.fromScale(0.5, 0.5)
		rDot.BackgroundColor3 = C.Success
		Instance.new("UICorner", rDot).CornerRadius = UDim.new(1, 0)

		local rTag = Instance.new("TextLabel", ReticleFrame)
		rTag.Size = UDim2.fromOffset(82, 16)
		rTag.AnchorPoint = Vector2.new(0.5, 0)
		rTag.Position = UDim2.new(0.5, 0, 1, 4)
		rTag.BackgroundColor3 = C.Bg
		rTag.BackgroundTransparency = 0.15
		rTag.Text = "SPOT CAST"
		rTag.TextColor3 = C.Accent
		rTag.Font = Enum.Font.GothamBold
		rTag.TextSize = 9
		Instance.new("UICorner", rTag).CornerRadius = UDim.new(0, 4)

		-- Banner saat memilih Spot Cast
		PickerBanner = Instance.new("Frame", MarkerGui)
		PickerBanner.Size = UDim2.fromOffset(340, 38)
		PickerBanner.AnchorPoint = Vector2.new(0.5, 0)
		PickerBanner.Position = UDim2.new(0.5, 0, 0, 46)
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
		pLbl.Text = "🎯 KLIK / TAP KOLAM AIR UNTUK MENGUNCI SPOT CAST"
		pLbl.TextColor3 = C.Text
		pLbl.Font = Enum.Font.GothamBold
		pLbl.TextSize = 11
	end

	local function UpdateReticleVisual()
		if not ReticleFrame then return end
		local sx, sy = GetSpotPixel()
		ReticleFrame.Position = UDim2.fromOffset(sx, sy)
		ReticleFrame.Visible = Config.HasSpot and Config.ShowMarker
	end

	-- ========================================================================
	-- 4. DETEKTOR MEKANIK GAME (SPOT AIM, POWER BAR, BITE, MINI BAR, CATCH)
	-- ========================================================================
	local UICache = {
		CastBtn = nil,
		ReelBanner = nil,
		PowerMeter = nil,
		MinigameTrack = nil,
		MinigameOverlays = {},
		LastScanT = 0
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
			if not (hrp and cam) then return end
			local hrpScreen = cam:WorldToViewportPoint(hrp.Position)
			local sx = GetSpotPixel()
			local dirX = (sx < hrpScreen.X) and -10 or 10
			hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + Vector3.new(dirX, 0, 0))
		end)
	end

	local function ScanHUD(force)
		local now = os.clock()
		if not force and (now - UICache.LastScanT) < 0.14 then
			local cOk = UICache.CastBtn and UICache.CastBtn.Parent and IsVisibleTree(UICache.CastBtn)
			local rOk = UICache.ReelBanner and UICache.ReelBanner.Parent and IsVisibleTree(UICache.ReelBanner)
			return cOk and UICache.CastBtn or nil, rOk and UICache.ReelBanner or nil
		end

		UICache.LastScanT = now
		local pg = GetPlayerGui()
		if not pg then return nil, nil end

		local castBtn, reelBanner = nil, nil
		pcall(function()
			local vp = GetViewportSize()
			for _, desc in ipairs(pg:GetDescendants()) do
				if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc) then
					local txt = CleanText(desc.Text)
					if txt == "cast" then
						local btn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
						local cyNorm = (btn.AbsolutePosition.Y + btn.AbsoluteSize.Y * 0.5) / math.max(vp.Y, 1)
						if cyNorm <= 0.85 then
							castBtn = btn
						end
					elseif string.find(txt, "reel in", 1, true) then
						reelBanner = desc
					end
				end
			end
		end)

		UICache.CastBtn = castBtn
		UICache.ReelBanner = reelBanner
		return castBtn, reelBanner
	end

	local function HasTextInGame(keywordLower)
		local roots = {}
		local pg = GetPlayerGui()
		if pg then table.insert(roots, pg) end
		if LocalPlayer and LocalPlayer.Character then table.insert(roots, LocalPlayer.Character) end

		for _, root in ipairs(roots) do
			local ok, found = pcall(function()
				for _, desc in ipairs(root:GetDescendants()) do
					if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc) then
						if string.find(CleanText(desc.Text), keywordLower, 1, true) then
							return true
						end
					end
				end
				return false
			end)
			if ok and found then return true end
		end
		return false
	end

	local function IsGreenish(col)
		if typeof(col) ~= "Color3" then return false end
		return (col.G > col.R * 1.12) and (col.G > col.B * 1.12) and (col.G > 0.28)
	end

	local function ReadPowerBar()
		local function parseBar(bg)
			local ok, ratio, target = pcall(function()
				if not (bg and bg:IsA("GuiObject") and bg.Parent and not IsOurHubUI(bg) and IsVisibleTree(bg)) then
					return nil, nil
				end
				local w, h = bg.AbsoluteSize.X, bg.AbsoluteSize.Y
				if not ((h >= w * 1.6) and (w >= 3 and w <= 65) and (h >= 24 and h <= 280)) then
					return nil, nil
				end

				local detectedFill = nil
				local greenTarget = 0.88

				for _, ch in ipairs(bg:GetDescendants()) do
					if ch:IsA("GuiObject") and ch.Visible and ch ~= bg then
						local cw, chH = ch.AbsoluteSize.X, ch.AbsoluteSize.Y
						if cw >= w * 0.25 and cw <= w + 8 then
							local relTop = ch.AbsolutePosition.Y - bg.AbsolutePosition.Y
							local green = IsGreenish(ch.BackgroundColor3) or (ch:IsA("ImageLabel") and IsGreenish(ch.ImageColor3))

							if green and relTop <= h * 0.35 and chH >= 3 and chH <= h * 0.40 then
								greenTarget = math.clamp(1 - ((relTop + chH * 0.5) / h), 0.74, 0.96)
							elseif chH >= 2 and chH < h * 0.98 and not (relTop <= 4 and chH < h * 0.30) then
								local r = math.clamp(chH / h, 0, 1)
								if not detectedFill or r > detectedFill then
									detectedFill = r
								end
							end
						end
					end
				end
				return detectedFill, greenTarget
			end)
			if ok and ratio ~= nil then return ratio, target end
			return nil, nil
		end

		if UICache.PowerMeter then
			local r, t = parseBar(UICache.PowerMeter)
			if r ~= nil then return true, r, t end
		end

		local roots = {}
		if LocalPlayer and LocalPlayer.Character then table.insert(roots, LocalPlayer.Character) end
		local pg = GetPlayerGui()
		if pg then table.insert(roots, pg) end

		for _, root in ipairs(roots) do
			local foundObj, foundR, foundT = nil, nil, nil
			pcall(function()
				for _, obj in ipairs(root:GetDescendants()) do
					if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj.Visible then
						local r, t = parseBar(obj)
						if r ~= nil then
							foundObj, foundR, foundT = obj, r, t
							break
						end
					end
				end
			end)
			if foundObj and foundR ~= nil then
				UICache.PowerMeter = foundObj
				return true, foundR, foundT
			end
		end
		return false, 0, 0.88
	end

	local lastMiniScanT = 0
	local function ScanMinigame()
		local pg = GetPlayerGui()
		if not pg then return false, 0.5, 0.5, 0.2, 0 end

		local ok, active, lineNorm, barNorm, barWidthNorm, progNorm = pcall(function()
			local vp = GetViewportSize()
			local hasPrompt = false
			local promptLbl = nil

			for _, desc in ipairs(pg:GetDescendants()) do
				if not IsOurHubUI(desc) and desc:IsA("TextLabel") and IsVisibleTree(desc) then
					local txt = CleanText(desc.Text)
					if string.find(txt, "click & hold", 1, true) or string.find(txt, "hold anywhere", 1, true) then
						hasPrompt = true
						promptLbl = desc
						break
					end
				end
			end

			local track = UICache.MinigameTrack
			if not (track and track.Parent and not IsOurHubUI(track) and IsVisibleTree(track) and track.AbsoluteSize.X > vp.X * 0.18) then
				track = nil
				local now = os.clock()
				if not hasPrompt and (now - lastMiniScanT) < 0.08 then
					return false, 0.5, 0.5, 0.2, 0
				end
				lastMiniScanT = now

				local scope = (promptLbl and promptLbl:FindFirstAncestorWhichIsA("ScreenGui")) or pg
				for _, obj in ipairs(scope:GetDescendants()) do
					if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj ~= promptLbl and obj.Visible then
						local ow, oh = obj.AbsoluteSize.X, obj.AbsoluteSize.Y
						local cy = (obj.AbsolutePosition.Y + oh * 0.5) / math.max(vp.Y, 1)
						if ow >= vp.X * 0.22 and oh >= 12 and oh <= 90 and cy >= 0.58 and cy <= 0.95 and IsVisibleTree(obj) then
							local childFrames = 0
							for _, ch in ipairs(obj:GetDescendants()) do
								if (ch:IsA("Frame") or ch:IsA("ImageLabel")) and ch.Visible and ch ~= obj and ch.AbsoluteSize.X >= 1 and ch.AbsoluteSize.X < ow * 0.85 then
									childFrames = childFrames + 1
								end
							end
							if childFrames >= 2 then
								track = obj
								UICache.MinigameTrack = obj

								local sGui = obj:FindFirstAncestorWhichIsA("ScreenGui") or obj.Parent
								local overlays = {}
								if sGui then
									for _, b in ipairs(sGui:GetDescendants()) do
										if b:IsA("GuiButton") and b.Visible then
											table.insert(overlays, b)
										end
									end
								end
								UICache.MinigameOverlays = overlays
								break
							end
						end
					end
				end
			end

			if not track then
				return false, 0.5, 0.5, 0.2, 0
			end

			local tLeft = track.AbsolutePosition.X
			local tWidth = math.max(track.AbsoluteSize.X, 1)
			local tHeight = math.max(track.AbsoluteSize.Y, 1)

			local lineCandidate, barCandidate = nil, nil
			local progRatio = 0

			local searchContainer = track.Parent or track
			for _, ch in ipairs(searchContainer:GetDescendants()) do
				if (ch:IsA("Frame") or ch:IsA("ImageLabel")) and ch.Visible and ch ~= track then
					local w = ch.AbsoluteSize.X
					local h = ch.AbsoluteSize.Y
					local relX = ch.AbsolutePosition.X - tLeft
					local relY = ch.AbsolutePosition.Y - track.AbsolutePosition.Y

					if relX >= -8 and (relX + w) <= (tWidth + 8) and relY >= -12 and relY <= (tHeight + 18) then
						local centerNorm = math.clamp(((ch.AbsolutePosition.X + w * 0.5) - tLeft) / tWidth, 0, 1)

						if h >= 2 and h < tHeight * 0.35 and w > h * 2 and relY >= tHeight * 0.55 then
							local p = math.clamp(w / tWidth, 0, 1)
							if p > progRatio and p < 0.995 then
								progRatio = p
							end
						elseif w >= 1 and w <= math.max(14, tWidth * 0.045) and h >= tHeight * 0.45 then
							if not lineCandidate or w < lineCandidate.w then
								lineCandidate = { w = w, center = centerNorm }
							end
						elseif w >= 16 and w <= tWidth * 0.75 and h >= tHeight * 0.45 then
							if not barCandidate or w > barCandidate.w then
								barCandidate = { w = w, center = centerNorm }
							end
						end
					end
				end
			end

			if lineCandidate and barCandidate then
				return true, lineCandidate.center, barCandidate.center, (barCandidate.w / tWidth), progRatio
			end
			return false, 0.5, 0.5, 0.2, progRatio
		end)

		if ok then
			return active, lineNorm, barNorm, barWidthNorm, progNorm
		end
		return false, 0.5, 0.5, 0.2, 0
	end

	-- ========================================================================
	-- 5. MODERN PROFESSIONAL UI LAYOUT (Clean Cards, Stepper & Diagnostics)
	-- ========================================================================
	local Scroll = Instance.new("ScrollingFrame", container)
	Scroll.Size = UDim2.fromScale(1, 1)
	Scroll.BackgroundTransparency = 1
	Scroll.BorderSizePixel = 0
	Scroll.ScrollBarThickness = 3
	Scroll.ScrollBarImageColor3 = C.Border
	Scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	Scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y

	local ListLayout = Instance.new("UIListLayout", Scroll)
	ListLayout.Padding = UDim.new(0, 8)
	ListLayout.SortOrder = Enum.SortOrder.LayoutOrder

	local Pad = Instance.new("UIPadding", Scroll)
	Pad.PaddingTop = UDim.new(0, 6)
	Pad.PaddingLeft = UDim.new(0, 6)
	Pad.PaddingRight = UDim.new(0, 8)
	Pad.PaddingBottom = UDim.new(0, 10)

	local function CreateCard(order, height)
		local card = Instance.new("Frame", Scroll)
		card.LayoutOrder = order
		card.Size = UDim2.new(1, 0, 0, height)
		card.BackgroundColor3 = C.Surface
		card.BorderSizePixel = 0
		Instance.new("UICorner", card).CornerRadius = UDim.new(0, 10)
		local stroke = Instance.new("UIStroke", card)
		stroke.Color = C.Border
		stroke.Thickness = 1
		return card
	end

	-- [CARD 1] Header Status & 4-Step Pipeline
	local HeaderCard = CreateCard(1, 78)

	local BadgePill = Instance.new("Frame", HeaderCard)
	BadgePill.Size = UDim2.fromOffset(74, 20)
	BadgePill.Position = UDim2.fromOffset(10, 10)
	BadgePill.BackgroundColor3 = C.SurfaceHover
	Instance.new("UICorner", BadgePill).CornerRadius = UDim.new(1, 0)

	local BadgeDot = Instance.new("Frame", BadgePill)
	BadgeDot.Size = UDim2.fromOffset(6, 6)
	BadgeDot.Position = UDim2.fromOffset(8, 7)
	BadgeDot.BackgroundColor3 = C.SubText
	Instance.new("UICorner", BadgeDot).CornerRadius = UDim.new(1, 0)

	local BadgeTxt = Instance.new("TextLabel", BadgePill)
	BadgeTxt.Size = UDim2.new(1, -18, 1, 0)
	BadgeTxt.Position = UDim2.fromOffset(16, 0)
	BadgeTxt.BackgroundTransparency = 1
	BadgeTxt.Text = "OFFLINE"
	BadgeTxt.TextColor3 = C.SubText
	BadgeTxt.Font = Enum.Font.GothamBold
	BadgeTxt.TextSize = 9
	BadgeTxt.TextXAlignment = Enum.TextXAlignment.Left

	local PlatformTag = Instance.new("TextLabel", HeaderCard)
	PlatformTag.Size = UDim2.fromOffset(110, 20)
	PlatformTag.Position = UDim2.new(1, -120, 0, 10)
	PlatformTag.BackgroundTransparency = 1
	PlatformTag.Text = string.upper(ExecutorCaps.Platform) .. " · v17.0"
	PlatformTag.TextColor3 = C.Accent
	PlatformTag.Font = Enum.Font.GothamBold
	PlatformTag.TextSize = 9
	PlatformTag.TextXAlignment = Enum.TextXAlignment.Right

	local TitleLbl = Instance.new("TextLabel", HeaderCard)
	TitleLbl.Size = UDim2.new(1, -20, 0, 18)
	TitleLbl.Position = UDim2.fromOffset(10, 33)
	TitleLbl.BackgroundTransparency = 1
	TitleLbl.Text = "Menunggu Start · Set Spot Cast Dulu"
	TitleLbl.TextColor3 = C.Text
	TitleLbl.Font = Enum.Font.GothamBold
	TitleLbl.TextSize = 12
	TitleLbl.TextXAlignment = Enum.TextXAlignment.Left

	-- 4-Step Visual Indicator
	local StepRow = Instance.new("Frame", HeaderCard)
	StepRow.Size = UDim2.new(1, -20, 0, 16)
	StepRow.Position = UDim2.fromOffset(10, 54)
	StepRow.BackgroundTransparency = 1

	local StepNames = { "1. SPOT", "2. PERFECT", "3. REEL IN", "4. MINI BAR" }
	local StepPills = {}
	for i, sName in ipairs(StepNames) do
		local pill = Instance.new("TextLabel", StepRow)
		pill.Size = UDim2.new(0.238, 0, 1, 0)
		pill.Position = UDim2.new((i - 1) * 0.254, 0, 0, 0)
		pill.BackgroundColor3 = C.Bg
		pill.Text = sName
		pill.TextColor3 = C.SubText
		pill.Font = Enum.Font.GothamBold
		pill.TextSize = 8
		Instance.new("UICorner", pill).CornerRadius = UDim.new(0, 4)
		StepPills[i] = pill
	end

	-- Progress Strip
	local ProgTrack = Instance.new("Frame", Scroll)
	ProgTrack.LayoutOrder = 2
	ProgTrack.Size = UDim2.new(1, 0, 0, 4)
	ProgTrack.BackgroundColor3 = C.Surface
	Instance.new("UICorner", ProgTrack).CornerRadius = UDim.new(1, 0)

	local ProgFill = Instance.new("Frame", ProgTrack)
	ProgFill.Size = UDim2.new(0, 0, 1, 0)
	ProgFill.BackgroundColor3 = C.Accent
	Instance.new("UICorner", ProgFill).CornerRadius = UDim.new(1, 0)

	-- [CARD 2] Primary Action Button (Start / Stop)
	local StartBtn = Instance.new("TextButton", Scroll)
	StartBtn.LayoutOrder = 3
	StartBtn.Size = UDim2.new(1, 0, 0, 36)
	StartBtn.BackgroundColor3 = C.Success
	StartBtn.Text = "▶   START AUTO FISHING"
	StartBtn.TextColor3 = Color3.new(1, 1, 1)
	StartBtn.Font = Enum.Font.GothamBold
	StartBtn.TextSize = 12
	Instance.new("UICorner", StartBtn).CornerRadius = UDim.new(0, 9)

	-- [CARD 3] Step 1: Spot Cast Configuration Card
	local SpotCard = CreateCard(4, 66)

	local SpotTitle = Instance.new("TextLabel", SpotCard)
	SpotTitle.Size = UDim2.new(1, -20, 0, 16)
	SpotTitle.Position = UDim2.fromOffset(10, 8)
	SpotTitle.BackgroundTransparency = 1
	SpotTitle.Text = "STEP 1 · TARGET SPOT CAST (KOLAM AIR)"
	SpotTitle.TextColor3 = C.SubText
	SpotTitle.Font = Enum.Font.GothamBold
	SpotTitle.TextSize = 9
	SpotTitle.TextXAlignment = Enum.TextXAlignment.Left

	local SpotCoordLbl = Instance.new("TextLabel", SpotCard)
	SpotCoordLbl.Size = UDim2.new(1, -152, 0, 26)
	SpotCoordLbl.Position = UDim2.fromOffset(10, 30)
	SpotCoordLbl.BackgroundTransparency = 1
	SpotCoordLbl.Text = "Belum di-set (Wajib pilih air)"
	SpotCoordLbl.TextColor3 = C.Warning
	SpotCoordLbl.Font = Enum.Font.GothamSemibold
	SpotCoordLbl.TextSize = 11
	SpotCoordLbl.TextXAlignment = Enum.TextXAlignment.Left

	local SetSpotBtn = Instance.new("TextButton", SpotCard)
	SetSpotBtn.Size = UDim2.fromOffset(92, 26)
	SetSpotBtn.Position = UDim2.new(1, -142, 0, 30)
	SetSpotBtn.BackgroundColor3 = C.AccentDark
	SetSpotBtn.Text = "📍 Set Spot"
	SetSpotBtn.TextColor3 = C.Accent
	SetSpotBtn.Font = Enum.Font.GothamBold
	SetSpotBtn.TextSize = 10
	Instance.new("UICorner", SetSpotBtn).CornerRadius = UDim.new(0, 6)
	local sBtnStroke = Instance.new("UIStroke", SetSpotBtn)
	sBtnStroke.Color = C.Accent
	sBtnStroke.Thickness = 1

	local MarkerBtn = Instance.new("TextButton", SpotCard)
	MarkerBtn.Size = UDim2.fromOffset(38, 26)
	MarkerBtn.Position = UDim2.new(1, -46, 0, 30)
	MarkerBtn.BackgroundColor3 = C.SurfaceHover
	MarkerBtn.Text = "👁"
	MarkerBtn.TextColor3 = C.Text
	MarkerBtn.Font = Enum.Font.GothamBold
	MarkerBtn.TextSize = 11
	Instance.new("UICorner", MarkerBtn).CornerRadius = UDim.new(0, 6)

	-- [CARD 4] 4-Tile Performance Metrics
	local MetricGrid = Instance.new("Frame", Scroll)
	MetricGrid.LayoutOrder = 5
	MetricGrid.Size = UDim2.new(1, 0, 0, 46)
	MetricGrid.BackgroundTransparency = 1

	local function MakeMetricTile(index, label)
		local tile = Instance.new("Frame", MetricGrid)
		tile.Size = UDim2.new(0.238, 0, 1, 0)
		tile.Position = UDim2.new((index - 1) * 0.254, 0, 0, 0)
		tile.BackgroundColor3 = C.Surface
		Instance.new("UICorner", tile).CornerRadius = UDim.new(0, 8)
		Instance.new("UIStroke", tile).Color = C.Border

		local val = Instance.new("TextLabel", tile)
		val.Size = UDim2.new(1, -4, 0, 20)
		val.Position = UDim2.fromOffset(2, 5)
		val.BackgroundTransparency = 1
		val.Text = "0"
		val.TextColor3 = C.Text
		val.Font = Enum.Font.GothamBold
		val.TextSize = 12

		local cap = Instance.new("TextLabel", tile)
		cap.Size = UDim2.new(1, -4, 0, 14)
		cap.Position = UDim2.fromOffset(2, 26)
		cap.BackgroundTransparency = 1
		cap.Text = label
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

	-- [CARD 5] Live 4-Stage Telemetry Details
	local DiagCard = CreateCard(6, 76)
	local function MakeDiagRow(yOff, keyText)
		local k = Instance.new("TextLabel", DiagCard)
		k.Size = UDim2.fromOffset(92, 16)
		k.Position = UDim2.fromOffset(10, yOff)
		k.BackgroundTransparency = 1
		k.Text = keyText
		k.TextColor3 = C.SubText
		k.Font = Enum.Font.GothamSemibold
		k.TextSize = 10
		k.TextXAlignment = Enum.TextXAlignment.Left

		local v = Instance.new("TextLabel", DiagCard)
		v.Size = UDim2.new(1, -112, 0, 16)
		v.Position = UDim2.fromOffset(102, yOff)
		v.BackgroundTransparency = 1
		v.Text = "Standby"
		v.TextColor3 = C.Text
		v.Font = Enum.Font.Code
		v.TextSize = 10
		v.TextXAlignment = Enum.TextXAlignment.Right
		return v
	end

	local ValSpot = MakeDiagRow(6, "1. Spot Aim")
	local ValCast = MakeDiagRow(23, "2. Cast Power")
	local ValBite = MakeDiagRow(40, "3. Reel / Bite")
	local ValMini = MakeDiagRow(57, "4. Mini Bar")

	-- [CARD 6] Precision Calibration Controls
	local CalibCard = CreateCard(7, 74)

	local PerfLbl = Instance.new("TextLabel", CalibCard)
	PerfLbl.Size = UDim2.new(1, -60, 0, 22)
	PerfLbl.Position = UDim2.fromOffset(10, 8)
	PerfLbl.BackgroundTransparency = 1
	PerfLbl.Text = "Auto Perfect Cast (Green Zone)"
	PerfLbl.TextColor3 = C.Text
	PerfLbl.Font = Enum.Font.GothamSemibold
	PerfLbl.TextSize = 11
	PerfLbl.TextXAlignment = Enum.TextXAlignment.Left

	local SwitchBg = Instance.new("TextButton", CalibCard)
	SwitchBg.Size = UDim2.fromOffset(38, 18)
	SwitchBg.Position = UDim2.new(1, -48, 0, 10)
	SwitchBg.BackgroundColor3 = C.Success
	SwitchBg.Text = ""
	Instance.new("UICorner", SwitchBg).CornerRadius = UDim.new(1, 0)

	local SwitchKnob = Instance.new("Frame", SwitchBg)
	SwitchKnob.Size = UDim2.fromOffset(14, 14)
	SwitchKnob.Position = UDim2.fromOffset(22, 2)
	SwitchKnob.BackgroundColor3 = Color3.new(1, 1, 1)
	Instance.new("UICorner", SwitchKnob).CornerRadius = UDim.new(1, 0)

	local HoldLbl = Instance.new("TextLabel", CalibCard)
	HoldLbl.Size = UDim2.new(1, -100, 0, 24)
	HoldLbl.Position = UDim2.fromOffset(10, 40)
	HoldLbl.BackgroundTransparency = 1
	HoldLbl.Text = "Cast Hold: " .. tostring(Config.HoldCastMs) .. " ms"
	HoldLbl.TextColor3 = C.Text
	HoldLbl.Font = Enum.Font.GothamSemibold
	HoldLbl.TextSize = 11
	HoldLbl.TextXAlignment = Enum.TextXAlignment.Left

	local MinusBtn = Instance.new("TextButton", CalibCard)
	MinusBtn.Size = UDim2.fromOffset(36, 22)
	MinusBtn.Position = UDim2.new(1, -86, 0, 41)
	MinusBtn.BackgroundColor3 = C.SurfaceHover
	MinusBtn.Text = "-25"
	MinusBtn.TextColor3 = C.Text
	MinusBtn.Font = Enum.Font.GothamBold
	MinusBtn.TextSize = 10
	Instance.new("UICorner", MinusBtn).CornerRadius = UDim.new(0, 6)

	local PlusBtn = Instance.new("TextButton", CalibCard)
	PlusBtn.Size = UDim2.fromOffset(36, 22)
	PlusBtn.Position = UDim2.new(1, -46, 0, 41)
	PlusBtn.BackgroundColor3 = C.SurfaceHover
	PlusBtn.Text = "+25"
	PlusBtn.TextColor3 = C.Text
	PlusBtn.Font = Enum.Font.GothamBold
	PlusBtn.TextSize = 10
	Instance.new("UICorner", PlusBtn).CornerRadius = UDim.new(0, 6)

	-- [CARD 7] Activity Log Console
	local LogCard = CreateCard(8, 44)
	local LogLbl = Instance.new("TextLabel", LogCard)
	LogLbl.Size = UDim2.new(1, -16, 1, -8)
	LogLbl.Position = UDim2.fromOffset(8, 4)
	LogLbl.BackgroundTransparency = 1
	LogLbl.Text = "[READY] Klik '📍 Set Spot' lalu pilih kolam air di layar."
	LogLbl.TextColor3 = C.SubText
	LogLbl.Font = Enum.Font.Code
	LogLbl.TextSize = 10
	LogLbl.TextWrapped = true
	LogLbl.TextXAlignment = Enum.TextXAlignment.Left
	LogLbl.TextYAlignment = Enum.TextYAlignment.Top

	local function Log(msg, isErr)
		LogLbl.Text = (isErr and "[WARN] " or "[INFO] ") .. tostring(msg)
		LogLbl.TextColor3 = isErr and C.Warning or C.SubText
	end

	local function SetActiveStep(stepNum, headline, badgeText, badgeColor)
		Runtime.ActiveStep = stepNum
		if headline then TitleLbl.Text = headline end
		if badgeText then BadgeTxt.Text = badgeText end
		if badgeColor then
			BadgeDot.BackgroundColor3 = badgeColor
			BadgeTxt.TextColor3 = badgeColor
		end

		for i, pill in ipairs(StepPills) do
			if stepNum == 0 then
				pill.BackgroundColor3 = C.Bg
				pill.TextColor3 = C.SubText
			elseif i < stepNum then
				pill.BackgroundColor3 = Color3.fromRGB(16, 56, 44)
				pill.TextColor3 = C.Success
			elseif i == stepNum then
				pill.BackgroundColor3 = C.AccentDark
				pill.TextColor3 = C.Accent
			else
				pill.BackgroundColor3 = C.Bg
				pill.TextColor3 = C.SubText
			end
		end
	end

	local function RefreshDiagRows()
		ValSpot.Text = Runtime.DiagSpot
		ValCast.Text = Runtime.DiagCast
		ValBite.Text = Runtime.DiagBite
		ValMini.Text = Runtime.DiagMini
	end

	-- ========================================================================
	-- 6. INTERACTIVE SPOT CAST PICKER
	-- ========================================================================
	local function BeginSpotPicker()
		if Runtime.PickingSpot then return end
		Runtime.PickingSpot = true
		SetActiveStep(1, "Klik / Tap Titik Air di Layar...", "SET SPOT", C.Accent)
		Log("Klik langsung pada kolam air tempat melempar umpan...")

		if PickerBanner then PickerBanner.Visible = true end
		if rootGui then
			pcall(function() rootGui.Enabled = false end)
		end

		local pickConn
		pickConn = UIS.InputBegan:Connect(function(input, gameProcessed)
			if not Runtime.PickingSpot then
				if pickConn then pickConn:Disconnect() end
				return
			end

			local isClick = (input.UserInputType == Enum.UserInputType.MouseButton1)
			local isTouch = (input.UserInputType == Enum.UserInputType.Touch)
			if not (isClick or isTouch) then return end

			-- Abaikan jika mengklik banner instruksi itu sendiri
			if PickerBanner and PickerBanner.Visible then
				local bPos = PickerBanner.AbsolutePosition
				local bSize = PickerBanner.AbsoluteSize
				if input.Position.X >= bPos.X and input.Position.X <= (bPos.X + bSize.X)
					and input.Position.Y >= bPos.Y and input.Position.Y <= (bPos.Y + bSize.Y) then
					return
				end
			end

			Runtime.PickingSpot = false
			if pickConn then pickConn:Disconnect() end

			local vp = GetViewportSize()
			Config.SpotNormX = math.clamp(input.Position.X / math.max(vp.X, 1), 0.02, 0.98)
			Config.SpotNormY = math.clamp(input.Position.Y / math.max(vp.Y, 1), 0.05, 0.95)
			Config.HasSpot = true

			local sx, sy = GetSpotPixel()
			SpotCoordLbl.Text = string.format("Terkunci: X=%d, Y=%d", sx, sy)
			SpotCoordLbl.TextColor3 = C.Success
			Runtime.DiagSpot = string.format("X:%d Y:%d (OK)", sx, sy)
			RefreshDiagRows()
			UpdateReticleVisual()

			if PickerBanner then PickerBanner.Visible = false end
			if rootGui then
				pcall(function() rootGui.Enabled = true end)
			end

			SetActiveStep(0, "Spot Siap · Tekan Start Auto Fishing", "READY", C.Success)
			Log(string.format("Spot Cast dikunci pada koordinat (%d, %d).", sx, sy))
		end)
		table.insert(Conns, pickConn)
	end

	-- ========================================================================
	-- 7. CORE 4-STEP FISHING STATE MACHINE
	-- ========================================================================
	local function WaitInterruptible(sec, sid)
		local deadline = os.clock() + sec
		while os.clock() < deadline do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				return false
			end
			task.wait(0.016)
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
				RefreshDiagRows()

				-- Cek apakah minigame sudah aktif di tengah jalan
				local miniAlready = ScanMinigame()
				local _, reelAlready = ScanHUD(true)

				if not miniAlready and not reelAlready then
					-- ========================================================
					-- STEP 1: SET SPOT CAST & ARAHKAN KARAKTER KE KOLAM AIR
					-- ========================================================
					Runtime.CurrentState = States.SET_SPOT
					Runtime.StateEnteredAt = os.clock()
					SetActiveStep(1, "Step 1 · Mengunci Spot Cast", "STEP 1/4", C.Accent)

					FaceTowardSpot()
					-- Tap ringan pada koordinat air agar 2D tile selector terkunci pada air
					Input.TapSpot(sx, sy)
					if not WaitInterruptible(0.12, sid) then return end

					-- ========================================================
					-- STEP 2: CAST & HOLD SAMPAI PERFECT CAST
					-- ========================================================
					Runtime.CurrentState = States.CAST_HOLD
					Runtime.StateEnteredAt = os.clock()
					SetActiveStep(2, "Step 2 · Cast & Hold (Perfect Cast)", "STEP 2/4", C.Warning)

					local castBtn = ScanHUD(true)
					local holdOpts = {
						x = sx,
						y = sy,
						activateTool = true,
						fingerId = 3
					}
					if ExecutorCaps.Platform == "Mobile" and castBtn then
						holdOpts.x = castBtn.AbsolutePosition.X + castBtn.AbsoluteSize.X * 0.5
						holdOpts.y = castBtn.AbsolutePosition.Y + castBtn.AbsoluteSize.Y * 0.5
						holdOpts.targetBtn = castBtn
					end

					Input.Hold("cast", holdOpts)

					local t0 = os.clock()
					local prevRatio, prevT, peakRatio = 0, t0, 0
					local meterSeen = false

					while (os.clock() - t0) < (Config.ChargeMaxMs / 1000) do
						if not Runtime.Running or Runtime.SessionId ~= sid then
							Input.ReleaseAll()
							return
						end

						local found, ratio, greenZone = ReadPowerBar()
						local now = os.clock()

						if found then
							meterSeen = true
							ProgFill.Size = UDim2.new(math.clamp(ratio, 0, 1), 0, 1, 0)
							Runtime.DiagCast = string.format("Meter %.0f%%", ratio * 100)
							RefreshDiagRows()

							if not Config.PerfectCastEnabled and ratio >= 0.45 then
								break
							end

							local dt = math.max(now - prevT, 0.001)
							local vel = (ratio - prevRatio) / dt
							if ratio > peakRatio then peakRatio = ratio end

							local pred = ratio + (vel * (Config.LatencyLeadMs / 1000))
							if (vel > 0.02 and pred >= greenZone) or ratio >= 0.93 or (peakRatio >= 0.85 and ratio < peakRatio - 0.02) then
								Log(string.format("Power %.0f%% -> Perfect Release!", ratio * 100))
								break
							end
							prevRatio, prevT = ratio, now
						elseif not meterSeen then
							local targetSec = Config.PerfectCastEnabled and (Config.HoldCastMs / 1000) or 0.45
							local elapsed = now - t0
							ProgFill.Size = UDim2.new(math.clamp(elapsed / targetSec, 0, 1), 0, 1, 0)
							Runtime.DiagCast = string.format("Hold %d/%dms", math.floor(elapsed * 1000), Config.HoldCastMs)
							RefreshDiagRows()
							if elapsed >= targetSec then
								break
							end
						end
						task.wait(0.016)
					end

					Runtime.CurrentState = States.RELEASE_CAST
					Input.Release("cast")
					ProgFill.Size = UDim2.new(0, 0, 1, 0)

					-- Konfirmasi spanduk "Reel In..." atau teks "PERFECT CAST!"
					local confirmDeadline = os.clock() + 1.1
					local castOk = false
					local isPerfect = false

					while os.clock() < confirmDeadline do
						if not Runtime.Running or Runtime.SessionId ~= sid then return end
						local _, rBanner = ScanHUD(true)
						local mNow = ScanMinigame()
						if not isPerfect then
							isPerfect = HasTextInGame("perfect cast")
						end
						if rBanner or mNow then
							castOk = true
							break
						end
						task.wait(0.04)
					end

					if not castOk then
						Runtime.DiagCast = "Gagal (Ulang)"
						RefreshDiagRows()
						Log("Umpan belum masuk air. Pastikan Spot Cast tepat di atas air!", true)
						WaitInterruptible(0.6, sid)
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
					RefreshDiagRows()
				end

				-- ============================================================
				-- STEP 3: REEL IN... (TUNGGU UMPAN DIMAKAN IKAN)
				-- ============================================================
				if not ScanMinigame() then
					Runtime.CurrentState = States.WAITING_FOR_BITE
					Runtime.StateEnteredAt = os.clock()
					SetActiveStep(3, "Step 3 · Reel In (Menunggu Bite)", "STEP 3/4", C.Accent)
					Runtime.DiagBite = "Menunggu..."
					RefreshDiagRows()

					local waitT0 = os.clock()
					local gotBite = false

					while (os.clock() - waitT0) < (Config.BiteTimeoutMs / 1000) do
						if not Runtime.Running or Runtime.SessionId ~= sid then return end

						local miniNow = ScanMinigame()
						if miniNow or HasTextInGame("click & hold") then
							gotBite = true
							break
						end

						local _, rBanner = ScanHUD(false)
						if (os.clock() - waitT0) > 2.5 and not rBanner and not miniNow then
							Runtime.DiagBite = "Terlepas"
							RefreshDiagRows()
							Log("Spanduk 'Reel In...' hilang, mengulang lemparan...", true)
							return
						end

						task.wait(0.03)
					end

					if not gotBite then
						Runtime.DiagBite = "Timeout 30s"
						RefreshDiagRows()
						Log("Ikan belum memakan umpan (30d), melempar ulang...", true)
						return
					end

					Runtime.DiagBite = "BITE!"
					RefreshDiagRows()
				end

				-- ============================================================
				-- STEP 4: MEKANIK MINI BAR (IKUTI GARIS LURUS TEGAK "|")
				-- ============================================================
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

					local active, lineNorm, barNorm, barWidthNorm, progNorm = ScanMinigame()
					local now = os.clock()
					if progNorm > lastProg then lastProg = progNorm end

					if HasTextInGame("got it") then
						lastProg = 1
						break
					end

					if active then
						missingFrames = 0
						ProgFill.Size = UDim2.new(math.clamp(lastProg > 0 and lastProg or lineNorm, 0, 1), 0, 1, 0)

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
								overlayBtns = UICache.MinigameOverlays,
								fingerId = 4
							})
						elseif not wantHold and isHeld then
							Input.Release("minigame")
						end

						Runtime.DiagMini = string.format("|:%d%% Bar:%d%% %s", math.floor(lineNorm * 100), math.floor(barNorm * 100), Input.IsHeld("minigame") and "HOLD" or "REL")
						RefreshDiagRows()
					else
						missingFrames = missingFrames + 1
						if missingFrames >= 8 then
							break
						end
					end

					task.wait(0.016)
				end

				Input.Release("minigame")
				Runtime.CurrentState = States.CATCH_CONFIRM
				ProgFill.Size = UDim2.new(1, 0, 1, 0)

				Stats.TotalCatch = Stats.TotalCatch + 1
				Runtime.DiagMini = "Selesai (#" .. tostring(Stats.TotalCatch) .. ")"
				RefreshDiagRows()
				Log("Ikan berhasil ditangkap! Total: " .. tostring(Stats.TotalCatch))

				if not WaitInterruptible(Config.PostCatchDelayMs / 1000, sid) then return end
				ProgFill.Size = UDim2.new(0, 0, 1, 0)
				UICache.MinigameTrack = nil
			end)

			if not ok then
				Input.ReleaseAll()
				Log("Pemulihan error: " .. tostring(err), true)
				WaitInterruptible(0.8, sid)
			end

			task.wait(0.016)
		end

		Input.ReleaseAll()
		Runtime.CurrentState = States.STOPPED
		SetActiveStep(0, "Auto Fishing Berhenti", "OFFLINE", C.SubText)
	end

	-- ========================================================================
	-- 8. EVENT BINDINGS & LIFECYCLE
	-- ========================================================================
	local function StopFishing()
		if not Runtime.Running then return end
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
		if Runtime.Running then return end
		if not Config.HasSpot then
			Log("Set Spot Cast terlebih dahulu pada kolam air!", true)
			BeginSpotPicker()
			return
		end

		Runtime.Running = true
		Runtime.SessionId = Runtime.SessionId + 1
		local sid = Runtime.SessionId

		if not Stats.TimerActive then
			Stats.TimerActive = true
			Stats.SessionStartT = os.clock()
		end

		StartBtn.Text = "■   STOP AUTO FISHING"
		TweenService:Create(StartBtn, TweenInfo.new(0.18), { BackgroundColor3 = C.Danger }):Play()
		Log("Auto Fishing v17.0 berjalan.")
		table.insert(Threads, task.spawn(function()
			RunFishingLoop(sid)
		end))
	end

	table.insert(Conns, StartBtn.MouseButton1Click:Connect(function()
		if Runtime.Running then StopFishing() else StartFishing() end
	end))

	table.insert(Conns, SetSpotBtn.MouseButton1Click:Connect(function()
		if Runtime.Running then StopFishing() end
		BeginSpotPicker()
	end))

	table.insert(Conns, MarkerBtn.MouseButton1Click:Connect(function()
		Config.ShowMarker = not Config.ShowMarker
		MarkerBtn.BackgroundColor3 = Config.ShowMarker and C.AccentDark or C.SurfaceHover
		MarkerBtn.TextColor3 = Config.ShowMarker and C.Accent or C.SubText
		UpdateReticleVisual()
	end))

	table.insert(Conns, SwitchBg.MouseButton1Click:Connect(function()
		Config.PerfectCastEnabled = not Config.PerfectCastEnabled
		TweenService:Create(SwitchBg, TweenInfo.new(0.18), {
			BackgroundColor3 = Config.PerfectCastEnabled and C.Success or C.Border
		}):Play()
		TweenService:Create(SwitchKnob, TweenInfo.new(0.18), {
			Position = Config.PerfectCastEnabled and UDim2.fromOffset(22, 2) or UDim2.fromOffset(2, 2)
		}):Play()
	end))

	table.insert(Conns, MinusBtn.MouseButton1Click:Connect(function()
		Config.HoldCastMs = math.max(300, Config.HoldCastMs - 25)
		HoldLbl.Text = "Cast Hold: " .. tostring(Config.HoldCastMs) .. " ms"
	end))

	table.insert(Conns, PlusBtn.MouseButton1Click:Connect(function()
		Config.HoldCastMs = math.min(3500, Config.HoldCastMs + 25)
		HoldLbl.Text = "Cast Hold: " .. tostring(Config.HoldCastMs) .. " ms"
	end))

	table.insert(Conns, UIS.WindowFocused:Connect(function()
		Runtime.WindowFocused = true
	end))

	table.insert(Conns, UIS.WindowFocusReleased:Connect(function()
		Runtime.WindowFocused = false
		Input.ReleaseAll()
	end))

	-- Timer & Watchdog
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

			if Runtime.Running and (os.clock() - Runtime.StateEnteredAt) > 55 then
				Log("Watchdog memulihkan siklus macet...", true)
				Input.ReleaseAll()
				Runtime.SessionId = Runtime.SessionId + 1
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
		if MarkerGui then pcall(function() MarkerGui:Destroy() end) end
		for _, c in ipairs(Conns) do pcall(function() c:Disconnect() end) end
		for _, t in ipairs(Threads) do pcall(task.cancel, t) end
	end
end

return Module
