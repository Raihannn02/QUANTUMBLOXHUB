-- QUANTUMBLOXHUB Module: Auto Fishing v15.2 (15-State Machine + Xeno Windows & Mobile Fix)
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")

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
	local Conns = {}
	local Threads = {}

	local MapData = {
		PlaceId = game.PlaceId,
		Name = "Own A World"
	}
	if MapDB and type(MapDB.BuildClientMap) == "function" then
		local okMap, resMap = pcall(MapDB.BuildClientMap, game.PlaceId)
		if okMap and type(resMap) == "table" then
			MapData = resMap
		end
	end

	-- ========================================================================
	-- 1. KONFIGURASI & 15-STATE MACHINE DEFINITIONS
	-- ========================================================================
	local States = {
		IDLE = "IDLE",
		CAST = "CAST",
		CAST_HOLD = "CAST_HOLD",
		PERFECT_CAST_CHECK = "PERFECT_CAST_CHECK",
		RELEASE_CAST = "RELEASE_CAST",
		WAITING_FOR_BITE = "WAITING_FOR_BITE",
		BITE_DETECTED = "BITE_DETECTED",
		MINIGAME_DETECTION = "MINIGAME_DETECTION",
		MINIGAME_ACTIVE = "MINIGAME_ACTIVE",
		MINIGAME_HOLD = "MINIGAME_HOLD",
		MINIGAME_RELEASE = "MINIGAME_RELEASE",
		CATCH_CONFIRMATION = "CATCH_CONFIRMATION",
		CATCH_SUCCESS = "CATCH_SUCCESS",
		RECOVERY = "RECOVERY",
		STOPPED = "STOPPED"
	}

	local Config = {
		HoldCastMs = 1050,        -- Durasi hold terkalibrasi untuk Perfect Cast
		ChargeMaxMs = 3600,       -- Batas maksimal menahan Cast
		BiteTimeoutMs = 30000,    -- Batas maksimal menunggu ikan memakan umpan
		MinigameTimeoutMs = 45000,-- Batas maksimal durasi minigame
		PostCatchDelayMs = 850,   -- Jeda aman setelah tangkapan terkonfirmasi
		LatencyLeadMs = 28,       -- Kompensasi latensi rilis Perfect Cast
		RodHotbarSlot = 2,        -- Slot Fishing di QuickBar Own A World (1=Fist, 2=Fishing)
		PerfectCastEnabled = true,
		CastDir = "Right",
		SpotNX = nil,             -- Spot lemparan (normalisasi 0-1 terhadap viewport), diisi via tombol Set Spot
		SpotNY = nil
	}

	-- Nama elemen UI asli Own A World (hasil inspeksi); dapat di-override dari database map
	local Names = {
		QuickBar = "QuickBar",
		CastMeter = "CastMeter",
		FishingInput = "FishingInput",
		CatchInput = "CatchInput",
		ReelPanel = "ReelPanel",
		ReelZone = "ReelZone",
		FishNeedle = "FishNeedle"
	}

	-- Override default dari database map (maps.lua) bila tersedia
	do
		local fp = MapData.Fishing
		if type(fp) == "table" and type(fp.Names) == "table" then
			for k, v in pairs(fp.Names) do Names[k] = v end
		end
		if type(fp) == "table" then
			Config.HoldCastMs = tonumber(fp.DefaultHoldMs) or Config.HoldCastMs
			Config.ChargeMaxMs = tonumber(fp.ChargeMaxMs) or Config.ChargeMaxMs
			Config.RodHotbarSlot = tonumber(fp.RodHotbarSlot) or Config.RodHotbarSlot
			Config.PostCatchDelayMs = tonumber(fp.PostCatchDelayMs) or Config.PostCatchDelayMs
		end
	end

	local Runtime = {
		Running = false,
		SessionId = 0,
		CurrentState = States.STOPPED,
		PrevState = States.STOPPED,
		StateEnteredAt = os.clock(),
		LastError = "None",
		WindowFocused = true,
		ConsecutiveCastFails = 0,
		CastStatus = "Ready",
		PerfectStatus = "Standby",
		BiteStatus = "Standby",
		MinigameStatus = "Standby",
		CatchStatus = "Standby",
		RecoveryStatus = "Standby"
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
	-- 2. EXECUTOR CAPABILITY PROBE & INPUT ABSTRACTION (XENO WINDOWS + MOBILE)
	-- ========================================================================
	local ExecutorCaps = {
		VIM = nil,
		HasVIM = false,
		HasMouse1Global = (type(mouse1press) == "function" and type(mouse1release) == "function"),
		HasMouseMoveAbs = (type(mousemoveabs) == "function"),
		HasKeyPress = (type(keypress) == "function" and type(keyrelease) == "function"),
		HasGetConnections = (type(getconnections) == "function"),
		IsLClosure = (type(islclosure) == "function") and islclosure or function() return true end,
		Platform = "Windows"
	}

	pcall(function()
		ExecutorCaps.VIM = game:GetService("VirtualInputManager")
		ExecutorCaps.HasVIM = (ExecutorCaps.VIM ~= nil)
	end)

	do
		local touch = false
		local keyboard = false
		pcall(function()
			touch = UIS.TouchEnabled
			keyboard = UIS.KeyboardEnabled
		end)
		if touch and not keyboard then
			ExecutorCaps.Platform = "Mobile"
		else
			ExecutorCaps.Platform = "Windows"
		end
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

	local function InvokeSafeConnections(signal, ...)
		if not (signal and ExecutorCaps.HasGetConnections) then return end
		local args = { ... }
		pcall(function()
			for _, conn in ipairs(getconnections(signal)) do
				if conn.Enabled and IsSafeGameClosure(conn.Function) then
					task.spawn(function()
						pcall(conn.Function, unpack(args))
					end)
				end
			end
		end)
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

	-- Spot lemparan: posisi kursor di area air (game melempar ke posisi kursor saat Click & Hold)
	local function GetSpot()
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		if Config.SpotNX and Config.SpotNY then
			return vp.X * Config.SpotNX, vp.Y * Config.SpotNY
		end
		-- Fallback otomatis: sedikit di kanan/kiri-bawah karakter (area air)
		local px, py = vp.X * 0.58, vp.Y * 0.62
		pcall(function()
			local hrp = LocalPlayer.Character.HumanoidRootPart
			local p = cam:WorldToViewportPoint(hrp.Position)
			local s = (Config.CastDir == "Left") and -1 or 1
			px = p.X + s * vp.X * 0.06
			py = p.Y - GetGuiInset().Y + vp.Y * 0.09
		end)
		return px, py
	end

	local function MoveCursorTo(px, py)
		local inset = GetGuiInset()
		local ix, iy = math.floor(px + inset.X), math.floor(py + inset.Y)
		if ExecutorCaps.HasMouseMoveAbs then
			pcall(mousemoveabs, ix, iy)
		end
		if ExecutorCaps.HasVIM then
			pcall(function() ExecutorCaps.VIM:SendMouseMoveEvent(ix, iy, game) end)
		end
	end

	local function IsOurHubUI(obj)
		if not (rootGui and obj) then return false end
		local ok, res = pcall(function() return obj == rootGui or obj:IsDescendantOf(rootGui) end)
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

	-- Input Abstraction: Unified State & Adapters
	local InputState = {
		ActiveChannels = {}
	}

	local WindowsInputAdapter = {}
	function WindowsInputAdapter.Hold(px, py, targetBtn, overlayBtns)
		local inset = GetGuiInset()
		local ix, iy = math.floor(px + inset.X), math.floor(py + inset.Y)

		-- Pindahkan kursor ke area layar game (di luar panel hub) sebelum menekan klik
		if ExecutorCaps.HasMouseMoveAbs then
			pcall(mousemoveabs, ix, iy)
		end
		if ExecutorCaps.HasVIM then
			pcall(function()
				ExecutorCaps.VIM:SendMouseMoveEvent(ix, iy, game)
			end)
		end

		if targetBtn and IsSafeGameGui(targetBtn) and targetBtn:IsA("GuiButton") then
			InvokeSafeConnections(targetBtn.MouseButton1Down, px, py)
		end
		if type(overlayBtns) == "table" then
			for _, b in ipairs(overlayBtns) do
				if IsSafeGameGui(b) and b:IsA("GuiButton") then
					InvokeSafeConnections(b.MouseButton1Down, px, py)
				end
			end
		end

		-- Gunakan mouse1press() (native Xeno) sekaligus VIM untuk kompatibilitas penuh
		if ExecutorCaps.HasMouse1Global then
			pcall(mouse1press)
		end
		if ExecutorCaps.HasVIM then
			pcall(function()
				ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, true, game, 1)
			end)
		end
	end

	function WindowsInputAdapter.Release(px, py, targetBtn, overlayBtns)
		local inset = GetGuiInset()
		local ix, iy = math.floor(px + inset.X), math.floor(py + inset.Y)

		if targetBtn and IsSafeGameGui(targetBtn) and targetBtn:IsA("GuiButton") then
			InvokeSafeConnections(targetBtn.MouseButton1Up, px, py)
			InvokeSafeConnections(targetBtn.MouseButton1Click)
			InvokeSafeConnections(targetBtn.Activated)
		end
		if type(overlayBtns) == "table" then
			for _, b in ipairs(overlayBtns) do
				if IsSafeGameGui(b) and b:IsA("GuiButton") then
					InvokeSafeConnections(b.MouseButton1Up, px, py)
					InvokeSafeConnections(b.MouseButton1Click)
					InvokeSafeConnections(b.Activated)
				end
			end
		end

		if ExecutorCaps.HasMouse1Global then
			pcall(mouse1release)
		end
		if ExecutorCaps.HasVIM then
			pcall(function()
				ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, false, game, 1)
			end)
		end
	end

	local MobileInputAdapter = {}
	function MobileInputAdapter.Hold(px, py, targetBtn, overlayBtns, fingerId)
		local inset = GetGuiInset()
		local ix, iy = px + inset.X, py + inset.Y

		if targetBtn and IsSafeGameGui(targetBtn) and targetBtn:IsA("GuiButton") then
			InvokeSafeConnections(targetBtn.MouseButton1Down, px, py)
		end
		if type(overlayBtns) == "table" then
			for _, b in ipairs(overlayBtns) do
				if IsSafeGameGui(b) and b:IsA("GuiButton") then
					InvokeSafeConnections(b.MouseButton1Down, px, py)
				end
			end
		end

		if ExecutorCaps.HasVIM then
			pcall(function()
				ExecutorCaps.VIM:SendTouchEvent(fingerId or 2, 0, ix, iy)
				ExecutorCaps.VIM:SendMouseMoveEvent(ix, iy, game)
				ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, true, game, 1)
			end)
		end
	end

	function MobileInputAdapter.Release(px, py, targetBtn, overlayBtns, fingerId)
		local inset = GetGuiInset()
		local ix, iy = px + inset.X, py + inset.Y

		if targetBtn and IsSafeGameGui(targetBtn) and targetBtn:IsA("GuiButton") then
			InvokeSafeConnections(targetBtn.MouseButton1Up, px, py)
			InvokeSafeConnections(targetBtn.MouseButton1Click)
			InvokeSafeConnections(targetBtn.Activated)
		end
		if type(overlayBtns) == "table" then
			for _, b in ipairs(overlayBtns) do
				if IsSafeGameGui(b) and b:IsA("GuiButton") then
					InvokeSafeConnections(b.MouseButton1Up, px, py)
					InvokeSafeConnections(b.MouseButton1Click)
					InvokeSafeConnections(b.Activated)
				end
			end
		end

		if ExecutorCaps.HasVIM then
			pcall(function()
				ExecutorCaps.VIM:SendTouchEvent(fingerId or 2, 2, ix, iy)
				ExecutorCaps.VIM:SendMouseButtonEvent(ix, iy, 0, false, game, 1)
			end)
		end
	end

	local InputAbstraction = {}
	function InputAbstraction.IsHeld(channel)
		return InputState.ActiveChannels[channel] ~= nil
	end

	function InputAbstraction.Hold(channel, opts)
		if InputState.ActiveChannels[channel] then return true end
		opts = opts or {}
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		local px = opts.x or (vp.X * 0.50)
		local py = opts.y or (vp.Y * 0.35)

		InputState.ActiveChannels[channel] = {
			x = px,
			y = py,
			targetBtn = opts.targetBtn,
			overlayBtns = opts.overlayBtns,
			fingerId = opts.fingerId or 2
		}

		if ExecutorCaps.Platform == "Mobile" then
			MobileInputAdapter.Hold(px, py, opts.targetBtn, opts.overlayBtns, opts.fingerId or 2)
		else
			WindowsInputAdapter.Hold(px, py, opts.targetBtn, opts.overlayBtns)
		end

		if opts.activateTool then
			pcall(function()
				local char = LocalPlayer and LocalPlayer.Character
				local tool = char and char:FindFirstChildOfClass("Tool")
				if tool then tool:Activate() end
			end)
		end
		return true
	end

	function InputAbstraction.Release(channel)
		local data = InputState.ActiveChannels[channel]
		if not data then return end
		InputState.ActiveChannels[channel] = nil

		if ExecutorCaps.Platform == "Mobile" then
			MobileInputAdapter.Release(data.x, data.y, data.targetBtn, data.overlayBtns, data.fingerId)
		else
			WindowsInputAdapter.Release(data.x, data.y, data.targetBtn, data.overlayBtns)
		end

		pcall(function()
			local char = LocalPlayer and LocalPlayer.Character
			local tool = char and char:FindFirstChildOfClass("Tool")
			if tool then tool:Deactivate() end
		end)
	end

	function InputAbstraction.ReleaseAll()
		for ch, _ in pairs(InputState.ActiveChannels) do
			pcall(InputAbstraction.Release, ch)
		end
		InputState.ActiveChannels = {}
		if ExecutorCaps.HasMouse1Global then
			pcall(mouse1release)
		end
	end

	-- ========================================================================
	-- 3. CORE FISHING MODULES (CUSTOM HOTBAR ROD, CAST, BITE, MINIGAME, CATCH)
	-- ========================================================================
	local UICache = {
		CastBtn = nil,
		ReelBanner = nil,
		PowerMeter = nil,
		MinigameTrack = nil,
		MinigameOverlays = {},
		LastFullScanT = 0
	}

	-- Layer input klik fullscreen milik game (PlayerGui.FishingInput.CatchInput)
	local function GetCatchInputList()
		local list = {}
		pcall(function()
			local pg = GetPlayerGui()
			local fi = pg and pg:FindFirstChild(Names.FishingInput)
			local ci = fi and fi:FindFirstChild(Names.CatchInput, true)
			if ci and ci:IsA("GuiButton") then table.insert(list, ci) end
		end)
		return list
	end

	local function CleanText(str)
		local s = tostring(str or "")
		s = string.gsub(s, "<[^>]+>", "")
		s = string.gsub(s, "&amp;", "&")
		return string.lower((string.gsub(s, "^%s*(.-)%s*$", "%1")))
	end

	-- Module A: Rod Controller (Mendukung Custom Hotbar Own A World + Tool Standar)
	local RodController = {}
	function RodController.IsCharacterReady()
		-- Own A World adalah game 2D kustom: karakter Roblox mungkin tanpa HumanoidRootPart/Humanoid.
		-- Jangan memblokir; hanya tolak bila Humanoid ada dan sudah mati.
		if not LocalPlayer then return false end
		local char = LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health <= 0 then return false end
		return true
	end

	-- Own A World: SproutHud.QuickBar berisi ImageButton slot (kiri->kanan) + frame "Brackets" kuning penanda slot terpilih
	function RodController.GetQuickSlots()
		local slots, brackets = {}, nil
		pcall(function()
			local pg = GetPlayerGui()
			local qb = pg and pg:FindFirstChild(Names.QuickBar, true)
			if not (qb and qb:IsA("GuiObject")) then return end
			for _, d in ipairs(qb:GetDescendants()) do
				if d:IsA("ImageButton") and d.Name ~= "InventoryButton" and d.AbsoluteSize.X >= 28 and d.AbsoluteSize.X <= 95 then
					table.insert(slots, d)
				elseif d.Name == "Brackets" and d:IsA("GuiObject") then
					brackets = d
				end
			end
			table.sort(slots, function(a, b) return a.AbsolutePosition.X < b.AbsolutePosition.X end)
		end)
		return slots, brackets
	end

	function RodController.IsSlotSelected(slotNum)
		local slots, brackets = RodController.GetQuickSlots()
		local btn = slots[tonumber(slotNum) or Config.RodHotbarSlot]
		if not (btn and brackets and brackets.Visible) then return nil end
		local bx = brackets.AbsolutePosition.X + brackets.AbsoluteSize.X * 0.5
		local sx = btn.AbsolutePosition.X + btn.AbsoluteSize.X * 0.5
		return math.abs(bx - sx) < btn.AbsoluteSize.X * 0.6
	end

	function RodController.SelectHotbarSlot(slotNum)
		local slotStr = tostring(slotNum or Config.RodHotbarSlot)
		local clickedSlot = false

		-- 0. Klik slot berdasarkan urutan di QuickBar (akurat untuk Own A World)
		pcall(function()
			local slots = RodController.GetQuickSlots()
			local btn = slots[tonumber(slotNum or Config.RodHotbarSlot)]
			if not btn then return end
			local cx = btn.AbsolutePosition.X + btn.AbsoluteSize.X * 0.5
			local cy = btn.AbsolutePosition.Y + btn.AbsoluteSize.Y * 0.5
			InvokeSafeConnections(btn.MouseButton1Click)
			InvokeSafeConnections(btn.Activated)
			if ExecutorCaps.Platform == "Mobile" then
				MobileInputAdapter.Hold(cx, cy, btn, nil, 5)
				task.wait(0.05)
				MobileInputAdapter.Release(cx, cy, btn, nil, 5)
			else
				WindowsInputAdapter.Hold(cx, cy, btn, nil)
				task.wait(0.05)
				WindowsInputAdapter.Release(cx, cy, btn, nil)
			end
			clickedSlot = true
		end)

		-- 1. Fallback: cari label angka slot pada hotbar kustom (Y > 85%)
		if not clickedSlot then pcall(function()
			local pg = GetPlayerGui()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			if not pg then return end

			for _, desc in ipairs(pg:GetDescendants()) do
				if not IsOurHubUI(desc) and desc:IsA("TextLabel") and IsVisibleTree(desc) then
					if CleanText(desc.Text) == slotStr then
						local slotFrame = desc:FindFirstAncestorWhichIsA("GuiButton") or desc.Parent
						if slotFrame and slotFrame:IsA("GuiObject") then
							local cyNorm = (slotFrame.AbsolutePosition.Y + slotFrame.AbsoluteSize.Y * 0.5) / math.max(vp.Y, 1)
							if cyNorm >= 0.85 and slotFrame.AbsoluteSize.X >= 28 and slotFrame.AbsoluteSize.X <= 95 then
								local cx = slotFrame.AbsolutePosition.X + slotFrame.AbsoluteSize.X * 0.5
								local cy = slotFrame.AbsolutePosition.Y + slotFrame.AbsoluteSize.Y * 0.5
								if slotFrame:IsA("GuiButton") then
									InvokeSafeConnections(slotFrame.MouseButton1Click)
									InvokeSafeConnections(slotFrame.Activated)
								end
								if ExecutorCaps.Platform == "Mobile" then
									MobileInputAdapter.Hold(cx, cy, slotFrame, nil, 5)
									task.wait(0.05)
									MobileInputAdapter.Release(cx, cy, slotFrame, nil, 5)
								else
									WindowsInputAdapter.Hold(cx, cy, slotFrame, nil)
									task.wait(0.05)
									WindowsInputAdapter.Release(cx, cy, slotFrame, nil)
								end
								clickedSlot = true
								break
							end
						end
					end
				end
			end
		end) end

		-- 2. Fallback tombol keyboard angka di Windows
		if not clickedSlot and ExecutorCaps.Platform == "Windows" then
			local keyCodeByte = 0x30 + (tonumber(slotNum) or Config.RodHotbarSlot)
			if ExecutorCaps.HasKeyPress then
				pcall(function()
					keypress(keyCodeByte)
					task.wait(0.05)
					keyrelease(keyCodeByte)
				end)
			elseif ExecutorCaps.HasVIM then
				pcall(function()
					local keyNames = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" }
					local enumKey = Enum.KeyCode[keyNames[tonumber(slotNum) or Config.RodHotbarSlot] or "Two"]
					if enumKey then
						ExecutorCaps.VIM:SendKeyEvent(true, enumKey, false, game)
						task.wait(0.05)
						ExecutorCaps.VIM:SendKeyEvent(false, enumKey, false, game)
					end
				end)
			end
		end
	end

	function RodController.EnsureRodReady(forceSelectSlot)
		if not RodController.IsCharacterReady() then
			return false
		end

		-- Cek jika game menggunakan Roblox Tool standar
		local char = LocalPlayer.Character
		local tool = char and char:FindFirstChildOfClass("Tool")
		if tool then
			return true
		end

		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local bp = LocalPlayer:FindFirstChild("Backpack")
		if hum and bp then
			for _, item in ipairs(bp:GetChildren()) do
				if item:IsA("Tool") then
					local n = string.lower(item.Name)
					if string.find(n, "rod", 1, true) or string.find(n, "fish", 1, true) then
						pcall(function() hum:EquipTool(item) end)
						task.wait(0.15)
						return true
					end
				end
			end
		end

		-- Own A World menggunakan Custom Hotbar (tanpa instance Tool): pilih slot hanya jika belum terpilih
		local selected = RodController.IsSlotSelected(Config.RodHotbarSlot)
		if selected == false or (selected == nil and forceSelectSlot) then
			RodController.SelectHotbarSlot(Config.RodHotbarSlot)
			task.wait(0.2)
		end

		return true
	end

	function RodController.ApplyFacingDirection()
		pcall(function()
			local char = LocalPlayer and LocalPlayer.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			if not hrp then return end
			local dirX = (Config.CastDir == "Left") and -10 or 10
			hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + Vector3.new(dirX, 0, 0))
		end)
	end

	-- Module B: Cast & Bite UI Scanner
	local GameStateScanner = {}
	function GameStateScanner.ScanHUD(force)
		local now = os.clock()
		if not force and (now - UICache.LastFullScanT) < 0.14 then
			local cOk = UICache.CastBtn and UICache.CastBtn.Parent and IsVisibleTree(UICache.CastBtn)
			local rOk = UICache.ReelBanner and UICache.ReelBanner.Parent and IsVisibleTree(UICache.ReelBanner)
			return cOk and UICache.CastBtn or nil, rOk and UICache.ReelBanner or nil
		end

		UICache.LastFullScanT = now
		local pg = GetPlayerGui()
		if not pg then return nil, nil end

		local castBtn, reelBanner = nil, nil
		pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

			for _, desc in ipairs(pg:GetDescendants()) do
				if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc)
						and not desc:FindFirstAncestor("Chat") then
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

	function GameStateScanner.HasTextInGame(keywordLower)
		local roots = {}
		local pg = GetPlayerGui()
		if pg then table.insert(roots, pg) end
		if LocalPlayer and LocalPlayer.Character then table.insert(roots, LocalPlayer.Character) end

		for _, root in ipairs(roots) do
			local ok, found, fullText = pcall(function()
				for _, desc in ipairs(root:GetDescendants()) do
					if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc)
						and not desc:FindFirstAncestor("Chat") then
						local clean = CleanText(desc.Text)
						if string.find(clean, keywordLower, 1, true) then
							return true, desc.Text
						end
					end
				end
				return false, ""
			end)
			if ok and found then
				return true, fullText
			end
		end
		return false, ""
	end

	-- Module C: Perfect Cast Detector (Power Meter BillboardGui / PlayerGui)
	local PerfectCastDetector = {}
	local function IsGreenish(col)
		if typeof(col) ~= "Color3" then return false end
		return (col.G > col.R * 1.12) and (col.G > col.B * 1.12) and (col.G > 0.28)
	end

	function PerfectCastDetector.ReadPowerBar()
		local function parseBar(bg)
			local ok, ratio, target, lit = pcall(function()
				if not (bg and bg:IsA("GuiObject") and bg.Parent and not IsOurHubUI(bg) and IsVisibleTree(bg)) then
					return nil, nil
				end
				local w, h = bg.AbsoluteSize.X, bg.AbsoluteSize.Y
				local isVert = (h >= w * 1.6) and (w >= 3 and w <= 65) and (h >= 24 and h <= 280)
				if not isVert then return nil, nil end

				local detectedFill = nil
				local greenTarget = 0.88
				local zoneLit = false

				for _, ch in ipairs(bg:GetDescendants()) do
					if ch:IsA("GuiObject") and ch.Visible and ch ~= bg then
						local cw, chH = ch.AbsoluteSize.X, ch.AbsoluteSize.Y
						if cw >= w * 0.25 and cw <= w + 8 then
							local relTop = ch.AbsolutePosition.Y - bg.AbsolutePosition.Y
							local green = IsGreenish(ch.BackgroundColor3) or (ch:IsA("ImageLabel") and IsGreenish(ch.ImageColor3))

							if green and relTop <= h * 0.35 and chH >= 3 and chH <= h * 0.40 then
								greenTarget = math.clamp(1 - ((relTop + chH * 0.5) / h), 0.74, 0.96)
								zoneLit = true -- zona hijau ditemukan (meter valid walau fill masih 0)
							elseif chH >= 2 and chH < h * 0.98 and not (relTop <= 4 and chH < h * 0.30) then
								local r = math.clamp(chH / h, 0, 1)
								if not detectedFill or r > detectedFill then
									detectedFill = r
								end
							end
						end
					end
				end
				return detectedFill or (zoneLit and 0 or nil), greenTarget, zoneLit
			end)
			if ok and ratio ~= nil then
				return ratio, target, lit
			end
			return nil, nil, nil
		end

		if UICache.PowerMeter then
			local r, t, l = parseBar(UICache.PowerMeter)
			if r ~= nil then return true, r, t, l end
		end

		-- Cari langsung berdasarkan nama elemen asli (PlayerGui...Dialogs.CastMeter)
		do
			local pgx = GetPlayerGui()
			local cm = pgx and pgx:FindFirstChild(Names.CastMeter, true)
			if cm then
				local r, t, l = parseBar(cm)
				if r ~= nil then
					UICache.PowerMeter = cm
					return true, r, t, l
				end
			end
		end

		local roots = {}
		if LocalPlayer and LocalPlayer.Character then table.insert(roots, LocalPlayer.Character) end
		local pg = GetPlayerGui()
		if pg then table.insert(roots, pg) end

		for _, root in ipairs(roots) do
			local foundObj, foundR, foundT, foundL = nil, nil, nil, nil
			pcall(function()
				for _, obj in ipairs(root:GetDescendants()) do
					if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj.Visible then
						local r, t, l = parseBar(obj)
						if r ~= nil then
							foundObj, foundR, foundT, foundL = obj, r, t, l
							break
						end
					end
				end
			end)
			if foundObj and foundR ~= nil then
				UICache.PowerMeter = foundObj
				return true, foundR, foundT, foundL
			end
		end
		return false, 0, 0.88, false
	end

	-- Module D: Minigame Detector ("Click & Hold Anywhere!" + Garis Tegak "|")
	local MinigameDetector = {}
	local lastMiniScanT = 0

	function MinigameDetector.ScanGeneric()
		local pg = GetPlayerGui()
		if not pg then return false, 0.5, 0.5, 0.2, 0 end

		local ok, active, lineNorm, barNorm, barWidthNorm, progNorm = pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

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

				-- Cari di seluruh ScreenGui induk prompt agar tidak terlewat jika terpisah sub-frame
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

								UICache.MinigameOverlays = GetCatchInputList()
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

			local lineCandidate = nil
			local barCandidate = nil
			local progRatio = 0

			local searchContainer = track.Parent or track
			for _, ch in ipairs(searchContainer:GetDescendants()) do
				if (ch:IsA("Frame") or ch:IsA("ImageLabel")) and ch.Visible and ch ~= track then
					local w = ch.AbsoluteSize.X
					local h = ch.AbsoluteSize.Y
					local relX = ch.AbsolutePosition.X - tLeft
					local relY = ch.AbsolutePosition.Y - track.AbsolutePosition.Y

					-- Garis "|" menjulur di atas/bawah track (relY negatif) sehingga toleransi dilonggarkan
					if relX >= -8 and (relX + w) <= (tWidth + 8) and relY >= -(tHeight * 1.2 + 12) and relY <= (tHeight + 18) then
						local centerNorm = math.clamp(((ch.AbsolutePosition.X + w * 0.5) - tLeft) / tWidth, 0, 1)

						-- 1. Progress Bar tipis di bagian bawah track
						if h >= 2 and h < tHeight * 0.35 and w > h * 2 and relY >= tHeight * 0.55 then
							local p = math.clamp(w / tWidth, 0, 1)
							if p > progRatio and p < 0.995 then
								progRatio = p
							end
						-- 2. Garis Lurus Tegak "|" (tipis <= 14px & tinggi >= 45% track)
						elseif w >= 1 and w <= math.max(14, tWidth * 0.045) and h >= tHeight * 0.45 and h <= tHeight * 2.2 then
							if not lineCandidate or w < lineCandidate.w then
								lineCandidate = { w = w, center = centerNorm }
							end
						-- 3. Bar Penangkap (berubah warna Hijau/Kuning/Merah, lebar 16px - 75% track)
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

	-- Scan utama: memakai nama elemen asli Own A World (ReelPanel / ReelZone / FishNeedle), fallback ke ScanGeneric
	function MinigameDetector.Scan()
		local pg = GetPlayerGui()
		if not pg then return false, 0.5, 0.5, 0.2, 0 end

		local ok, active, lineNorm, barNorm, barWidthNorm, progNorm = pcall(function()
			local panel = UICache.ReelPanel
			if not (panel and panel.Parent and IsVisibleTree(panel)) then
				panel = pg:FindFirstChild(Names.ReelPanel, true)
				if not (panel and panel:IsA("GuiObject") and IsVisibleTree(panel)) then
					UICache.ReelPanel = nil
					return nil -- panel tidak ada: coba deteksi generik
				end
				UICache.ReelPanel = panel
				UICache.MinigameOverlays = GetCatchInputList()
			end

			local zone = panel:FindFirstChild(Names.ReelZone, true)
			local needle = panel:FindFirstChild(Names.FishNeedle, true)
			if not (zone and needle and zone:IsA("GuiObject") and needle:IsA("GuiObject")
				and IsVisibleTree(zone) and IsVisibleTree(needle)) then
				return false, 0.5, 0.5, 0.2, 0
			end

			-- Track = frame terlebar yang sejajar dengan zona (tinggi & Y sama)
			local zy, zh, zw = zone.AbsolutePosition.Y, zone.AbsoluteSize.Y, zone.AbsoluteSize.X
			local tLeft, tWidth = panel.AbsolutePosition.X, panel.AbsoluteSize.X
			local bestW = 0
			local progBg, progFill = nil, nil
			for _, d in ipairs(panel:GetDescendants()) do
				if d:IsA("Frame") and d.Visible then
					local w, h = d.AbsoluteSize.X, d.AbsoluteSize.Y
					if math.abs(h - zh) <= 2 and math.abs(d.AbsolutePosition.Y - zy) <= 2 and w > zw * 1.5 and w > bestW then
						bestW = w
						tLeft, tWidth = d.AbsolutePosition.X, w
					elseif h <= 10 and h >= 2 and w >= 40 then
						-- Progress bar tipis: background (terlebar) + fill (lebih sempit, Y sama)
						if not progBg or w > progBg.AbsoluteSize.X then
							if progBg then progFill = progBg end
							progBg = d
						elseif not progFill or w > progFill.AbsoluteSize.X then
							progFill = d
						end
					end
				end
			end
			tWidth = math.max(tWidth, 1)

			local prog = 0
			if progBg and progFill and progFill ~= progBg and progBg.AbsoluteSize.X > 0
				and math.abs(progFill.AbsolutePosition.Y - progBg.AbsolutePosition.Y) <= 2 then
				prog = math.clamp(progFill.AbsoluteSize.X / progBg.AbsoluteSize.X, 0, 1)
			end

			local needleC = math.clamp(((needle.AbsolutePosition.X + needle.AbsoluteSize.X * 0.5) - tLeft) / tWidth, 0, 1)
			local zoneC = math.clamp(((zone.AbsolutePosition.X + zw * 0.5) - tLeft) / tWidth, 0, 1)
			return true, needleC, zoneC, zw / tWidth, prog
		end)

		if ok and active ~= nil then
			return active, lineNorm, barNorm, barWidthNorm, progNorm
		end
		return MinigameDetector.ScanGeneric()
	end

	-- Module E: Catch Detector
	local CatchDetector = {}
	function CatchDetector.CheckModal()
		local hasGotIt, txt0 = GameStateScanner.HasTextInGame("got it")
		if hasGotIt then return true, txt0 end
		local hasLanded, txt1 = GameStateScanner.HasTextInGame("catch landed")
		if hasLanded then return true, txt1 end
		local hasCaught, txt2 = GameStateScanner.HasTextInGame("you caught")
		if hasCaught then return true, txt2 end
		return false, ""
	end

	-- ========================================================================
	-- 4. CONTROL PANEL UI (Mempertahankan Tema QUANTUMBLOXHUB)
	-- ========================================================================
	local ListLayout = Instance.new("UIListLayout", container)
	ListLayout.Padding = UDim.new(0, 5)
	ListLayout.SortOrder = Enum.SortOrder.LayoutOrder

	local Pad = Instance.new("UIPadding", container)
	Pad.PaddingTop = UDim.new(0, 5)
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

	local StatusCard = MakeCard(1, 44)
	local Stripe = Instance.new("Frame", StatusCard)
	Stripe.Size = UDim2.new(0, 4, 1, -12)
	Stripe.Position = UDim2.fromOffset(6, 6)
	Stripe.BackgroundColor3 = Theme.SubText
	Instance.new("UICorner", Stripe).CornerRadius = UDim.new(1, 0)

	local StateLbl = Instance.new("TextLabel", StatusCard)
	StateLbl.Size = UDim2.new(1, -24, 0, 18)
	StateLbl.Position = UDim2.fromOffset(18, 4)
	StateLbl.BackgroundTransparency = 1
	StateLbl.Text = "STATE: STOPPED  ·  " .. ExecutorCaps.Platform
	StateLbl.TextColor3 = Theme.Text
	StateLbl.Font = Enum.Font.GothamBold
	StateLbl.TextSize = 11
	StateLbl.TextXAlignment = Enum.TextXAlignment.Left

	local SubStateLbl = Instance.new("TextLabel", StatusCard)
	SubStateLbl.Size = UDim2.new(1, -24, 0, 14)
	SubStateLbl.Position = UDim2.fromOffset(18, 23)
	SubStateLbl.BackgroundTransparency = 1
	SubStateLbl.Text = string.format("v15.2 · %s · M1:%s", MapData.Name, ExecutorCaps.HasMouse1Global and "OK" or "VIM")
	SubStateLbl.TextColor3 = Theme.Accent
	SubStateLbl.Font = Enum.Font.Gotham
	SubStateLbl.TextSize = 10
	SubStateLbl.TextXAlignment = Enum.TextXAlignment.Left

	local ProgWrap = Instance.new("Frame", container)
	ProgWrap.LayoutOrder = 2
	ProgWrap.Size = UDim2.new(1, 0, 0, 5)
	ProgWrap.BackgroundColor3 = Theme.Bg
	Instance.new("UICorner", ProgWrap).CornerRadius = UDim.new(1, 0)

	local ProgFill = Instance.new("Frame", ProgWrap)
	ProgFill.Size = UDim2.new(0, 0, 1, 0)
	ProgFill.BackgroundColor3 = Theme.Accent
	Instance.new("UICorner", ProgFill).CornerRadius = UDim.new(1, 0)

	local StatRow = Instance.new("Frame", container)
	StatRow.LayoutOrder = 3
	StatRow.Size = UDim2.new(1, 0, 0, 40)
	StatRow.BackgroundTransparency = 1

	local function CreateStatTile(xScale, label)
		local tile = Instance.new("Frame", StatRow)
		tile.Size = UDim2.new(0.318, 0, 1, 0)
		tile.Position = UDim2.new(xScale, 0, 0, 0)
		tile.BackgroundColor3 = Theme.Bg
		Instance.new("UICorner", tile).CornerRadius = UDim.new(0, 7)
		Instance.new("UIStroke", tile).Color = Theme.Border

		local val = Instance.new("TextLabel", tile)
		val.Size = UDim2.new(1, 0, 0, 19)
		val.Position = UDim2.fromOffset(0, 3)
		val.BackgroundTransparency = 1
		val.Text = "0"
		val.TextColor3 = Theme.Text
		val.Font = Enum.Font.GothamBold
		val.TextSize = 12

		local cap = Instance.new("TextLabel", tile)
		cap.Size = UDim2.new(1, 0, 0, 13)
		cap.Position = UDim2.fromOffset(0, 23)
		cap.BackgroundTransparency = 1
		cap.Text = label
		cap.TextColor3 = Theme.SubText
		cap.Font = Enum.Font.GothamBold
		cap.TextSize = 9
		return val
	end

	local TileCatch = CreateStatTile(0, "TOTAL CATCH")
	local TilePerf = CreateStatTile(0.341, "PERFECT")
	local TileTime = CreateStatTile(0.682, "SESSION")
	TileTime.Text = "00:00:00"

	local StartBtn = Instance.new("TextButton", container)
	StartBtn.LayoutOrder = 4
	StartBtn.Size = UDim2.new(1, 0, 0, 32)
	StartBtn.BackgroundColor3 = Theme.Success
	StartBtn.Text = "▶   START AUTO FISHING"
	StartBtn.TextColor3 = Color3.new(1, 1, 1)
	StartBtn.Font = Enum.Font.GothamBold
	StartBtn.TextSize = 12
	Instance.new("UICorner", StartBtn).CornerRadius = UDim.new(0, 8)

	local TelemetryCard = MakeCard(5, 52)
	local TelemetryLbl = Instance.new("TextLabel", TelemetryCard)
	TelemetryLbl.Size = UDim2.new(1, -14, 1, -6)
	TelemetryLbl.Position = UDim2.fromOffset(7, 3)
	TelemetryLbl.BackgroundTransparency = 1
	TelemetryLbl.Text = "Cast: Ready | Perf: Standby | Bite: Standby\nMini: Standby | Catch: 0 | Rec: OK"
	TelemetryLbl.TextColor3 = Theme.Text
	TelemetryLbl.Font = Enum.Font.Code
	TelemetryLbl.TextSize = 9
	TelemetryLbl.TextWrapped = true
	TelemetryLbl.TextXAlignment = Enum.TextXAlignment.Left
	TelemetryLbl.TextYAlignment = Enum.TextYAlignment.Center

	local PerfCard = MakeCard(6, 30)
	local PerfLbl = Instance.new("TextLabel", PerfCard)
	PerfLbl.Size = UDim2.new(1, -60, 1, 0)
	PerfLbl.Position = UDim2.fromOffset(10, 0)
	PerfLbl.BackgroundTransparency = 1
	PerfLbl.Text = "Perfect Cast (Auto Green Zone)"
	PerfLbl.TextColor3 = Theme.Text
	PerfLbl.Font = Enum.Font.GothamSemibold
	PerfLbl.TextSize = 11
	PerfLbl.TextXAlignment = Enum.TextXAlignment.Left

	local SwitchBg = Instance.new("TextButton", PerfCard)
	SwitchBg.Size = UDim2.fromOffset(38, 18)
	SwitchBg.Position = UDim2.new(1, -46, 0.5, -9)
	SwitchBg.BackgroundColor3 = Theme.Success
	SwitchBg.Text = ""
	Instance.new("UICorner", SwitchBg).CornerRadius = UDim.new(1, 0)

	local SwitchKnob = Instance.new("Frame", SwitchBg)
	SwitchKnob.Size = UDim2.fromOffset(14, 14)
	SwitchKnob.Position = UDim2.fromOffset(22, 2)
	SwitchKnob.BackgroundColor3 = Color3.new(1, 1, 1)
	Instance.new("UICorner", SwitchKnob).CornerRadius = UDim.new(1, 0)

	local HoldCard = MakeCard(7, 30)
	local HoldLbl = Instance.new("TextLabel", HoldCard)
	HoldLbl.Size = UDim2.new(1, -95, 1, 0)
	HoldLbl.Position = UDim2.fromOffset(10, 0)
	HoldLbl.BackgroundTransparency = 1
	HoldLbl.Text = "Cast Hold: " .. tostring(Config.HoldCastMs) .. " ms"
	HoldLbl.TextColor3 = Theme.Text
	HoldLbl.Font = Enum.Font.GothamSemibold
	HoldLbl.TextSize = 11
	HoldLbl.TextXAlignment = Enum.TextXAlignment.Left

	local MinusBtn = Instance.new("TextButton", HoldCard)
	MinusBtn.Size = UDim2.fromOffset(34, 20)
	MinusBtn.Position = UDim2.new(1, -78, 0.5, -10)
	MinusBtn.BackgroundColor3 = Theme.SurfaceHover
	MinusBtn.Text = "-25"
	MinusBtn.TextColor3 = Theme.Text
	MinusBtn.Font = Enum.Font.GothamBold
	MinusBtn.TextSize = 10
	Instance.new("UICorner", MinusBtn).CornerRadius = UDim.new(0, 6)

	local PlusBtn = Instance.new("TextButton", HoldCard)
	PlusBtn.Size = UDim2.fromOffset(34, 20)
	PlusBtn.Position = UDim2.new(1, -40, 0.5, -10)
	PlusBtn.BackgroundColor3 = Theme.SurfaceHover
	PlusBtn.Text = "+25"
	PlusBtn.TextColor3 = Theme.Text
	PlusBtn.Font = Enum.Font.GothamBold
	PlusBtn.TextSize = 10
	Instance.new("UICorner", PlusBtn).CornerRadius = UDim.new(0, 6)

	local DirCard = MakeCard(8, 30)
	local DirLbl = Instance.new("TextLabel", DirCard)
	DirLbl.Size = UDim2.new(1, -95, 1, 0)
	DirLbl.Position = UDim2.fromOffset(10, 0)
	DirLbl.BackgroundTransparency = 1
	DirLbl.Text = "Arah Lemparan: " .. Config.CastDir
	DirLbl.TextColor3 = Theme.Text
	DirLbl.Font = Enum.Font.GothamSemibold
	DirLbl.TextSize = 11
	DirLbl.TextXAlignment = Enum.TextXAlignment.Left

	local DirBtn = Instance.new("TextButton", DirCard)
	DirBtn.Size = UDim2.fromOffset(80, 20)
	DirBtn.Position = UDim2.new(1, -86, 0.5, -10)
	DirBtn.BackgroundColor3 = Theme.AccentDark
	DirBtn.Text = "⇄ Ganti Arah"
	DirBtn.TextColor3 = Theme.Accent
	DirBtn.Font = Enum.Font.GothamBold
	DirBtn.TextSize = 10
	Instance.new("UICorner", DirBtn).CornerRadius = UDim.new(0, 6)

	local SpotCard = MakeCard(9, 30)
	local SpotLbl = Instance.new("TextLabel", SpotCard)
	SpotLbl.Size = UDim2.new(1, -95, 1, 0)
	SpotLbl.Position = UDim2.fromOffset(10, 0)
	SpotLbl.BackgroundTransparency = 1
	SpotLbl.Text = "Spot: Auto (belum diset)"
	SpotLbl.TextColor3 = Theme.Text
	SpotLbl.Font = Enum.Font.GothamSemibold
	SpotLbl.TextSize = 11
	SpotLbl.TextXAlignment = Enum.TextXAlignment.Left

	local SpotBtn = Instance.new("TextButton", SpotCard)
	SpotBtn.Size = UDim2.fromOffset(80, 20)
	SpotBtn.Position = UDim2.new(1, -86, 0.5, -10)
	SpotBtn.BackgroundColor3 = Theme.AccentDark
	SpotBtn.Text = "◎ Set Spot"
	SpotBtn.TextColor3 = Theme.Accent
	SpotBtn.Font = Enum.Font.GothamBold
	SpotBtn.TextSize = 10
	Instance.new("UICorner", SpotBtn).CornerRadius = UDim.new(0, 6)

	local LogCard = MakeCard(10, 40)
	local LogLbl = Instance.new("TextLabel", LogCard)
	LogLbl.Size = UDim2.new(1, -14, 1, -6)
	LogLbl.Position = UDim2.fromOffset(7, 3)
	LogLbl.BackgroundTransparency = 1
	LogLbl.Text = "[SYSTEM] State Machine v15.2 siap (" .. ExecutorCaps.Platform .. ")."
	LogLbl.TextColor3 = Theme.SubText
	LogLbl.Font = Enum.Font.Code
	LogLbl.TextSize = 10
	LogLbl.TextWrapped = true
	LogLbl.TextXAlignment = Enum.TextXAlignment.Left
	LogLbl.TextYAlignment = Enum.TextYAlignment.Top

	local function Log(msg, isErr)
		if isErr then
			Runtime.LastError = tostring(msg)
		end
		LogLbl.Text = (isErr and "[ERR] " or "[LOG] ") .. tostring(msg)
		LogLbl.TextColor3 = isErr and Theme.Danger or Theme.SubText
	end

	local function RefreshTelemetryUI()
		StateLbl.Text = string.format("STATE: %s  ·  %s", Runtime.CurrentState, ExecutorCaps.Platform)
		TelemetryLbl.Text = string.format(
			"Cast: %s | Perf: %s | Bite: %s\nMini: %s | Catch: %s | Rec: %s",
			Runtime.CastStatus,
			Runtime.PerfectStatus,
			Runtime.BiteStatus,
			Runtime.MinigameStatus,
			Runtime.CatchStatus,
			Runtime.RecoveryStatus
		)
	end

	-- ========================================================================
	-- 5. STATE MACHINE CONTROLLER & RECOVERY MANAGER
	-- ========================================================================
	local function TransitionTo(newState, stripeColor)
		if Runtime.CurrentState == newState then return end
		Runtime.PrevState = Runtime.CurrentState
		Runtime.CurrentState = newState
		Runtime.StateEnteredAt = os.clock()
		if stripeColor then
			Stripe.BackgroundColor3 = stripeColor
		end
		RefreshTelemetryUI()
	end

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

	local function RunStateMachine(sid)
		TransitionTo(States.IDLE, Theme.SubText)

		while Runtime.Running and Runtime.SessionId == sid do
			local ok, err = pcall(function()
				-- ------------------------------------------------------------
				-- 1. IDLE -> Verifikasi Karakter & Kesiapan Hotbar Joran
				-- ------------------------------------------------------------
				if Runtime.CurrentState == States.IDLE then
					if not Runtime.WindowFocused then
						Runtime.RecoveryStatus = "Paused (Unfocused)"
						RefreshTelemetryUI()
						WaitInterruptible(0.3, sid)
						return
					end

					if not RodController.EnsureRodReady(Runtime.ConsecutiveCastFails > 0) then
						Runtime.CastStatus = "Spawning..."
						RefreshTelemetryUI()
						WaitInterruptible(0.5, sid)
						return
					end

					local miniAlready = MinigameDetector.Scan()
					local _, reelAlready = GameStateScanner.ScanHUD(true)
					if miniAlready then
						TransitionTo(States.MINIGAME_DETECTION, Theme.Success)
					elseif reelAlready then
						TransitionTo(States.WAITING_FOR_BITE, Theme.Accent)
					else
						TransitionTo(States.CAST, Color3.fromRGB(251, 191, 36))
					end

				-- ------------------------------------------------------------
				-- 2. CAST -> Mulai Input Hold pada Tombol CAST / Layar Game
				-- ------------------------------------------------------------
				elseif Runtime.CurrentState == States.CAST then
					InputAbstraction.ReleaseAll()
					RodController.ApplyFacingDirection()
					if not WaitInterruptible(0.15, sid) then return end

					local castBtn, reelBanner = GameStateScanner.ScanHUD(true)
					if reelBanner then
						TransitionTo(States.WAITING_FOR_BITE, Theme.Accent)
						return
					end

					local cam = workspace.CurrentCamera
					local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
					local holdOpts = {
						activateTool = true,
						fingerId = 3
					}

					if castBtn then
						local cx = castBtn.AbsolutePosition.X + (castBtn.AbsoluteSize.X * 0.5)
						local cy = castBtn.AbsolutePosition.Y + (castBtn.AbsoluteSize.Y * 0.5)
						if (cy / math.max(vp.Y, 1)) <= 0.85 then
							holdOpts.x = cx
							holdOpts.y = cy
							holdOpts.targetBtn = castBtn
						else
							holdOpts.x, holdOpts.y = GetSpot()
						end
					else
						-- Tahan klik tepat di Spot (area air) agar lemparan masuk air
						holdOpts.x, holdOpts.y = GetSpot()
						holdOpts.targetBtn = GetCatchInputList()[1]
					end

					MoveCursorTo(holdOpts.x, holdOpts.y)
					if not WaitInterruptible(0.1, sid) then return end
					InputAbstraction.Hold("cast", holdOpts)
					Runtime.CastStatus = "Holding"
					Runtime.PerfectStatus = "Charging..."
					TransitionTo(States.CAST_HOLD, Color3.fromRGB(251, 191, 36))

				-- ------------------------------------------------------------
				-- 3. CAST_HOLD & 4. PERFECT_CAST_CHECK
				-- ------------------------------------------------------------
				elseif Runtime.CurrentState == States.CAST_HOLD or Runtime.CurrentState == States.PERFECT_CAST_CHECK then
					TransitionTo(States.PERFECT_CAST_CHECK, Color3.fromRGB(251, 191, 36))

					local t0 = os.clock()
					local prevRatio, prevT, peakRatio = 0, t0, 0
					local meterSeen = false

					while (os.clock() - t0) < (Config.ChargeMaxMs / 1000) do
						if not Runtime.Running or Runtime.SessionId ~= sid then
							InputAbstraction.ReleaseAll()
							return
						end

						local found, ratio, greenZone, zoneLit = PerfectCastDetector.ReadPowerBar()
						local now = os.clock()

						if found then
							meterSeen = true
							ProgFill.Size = UDim2.new(math.clamp(ratio, 0, 1), 0, 1, 0)
							Runtime.PerfectStatus = string.format("Bar %.0f%%", ratio * 100)
							RefreshTelemetryUI()

							if not Config.PerfectCastEnabled and ratio >= 0.45 then
								break
							end

							local dt = math.max(now - prevT, 0.001)
							local vel = (ratio - prevRatio) / dt
							if ratio > peakRatio then peakRatio = ratio end

							local predictedRatio = ratio + (vel * (Config.LatencyLeadMs / 1000))
							if (vel > 0.02 and predictedRatio >= greenZone) or ratio >= 0.93 or (peakRatio >= 0.85 and ratio < peakRatio - 0.02) then
								Log(string.format("Power Bar %.0f%% mencapai Zona Hijau!", ratio * 100))
								break
							end

							prevRatio, prevT = ratio, now
						elseif not meterSeen then
							local targetSec = Config.PerfectCastEnabled and (Config.HoldCastMs / 1000) or 0.45
							local elapsed = now - t0
							ProgFill.Size = UDim2.new(math.clamp(elapsed / targetSec, 0, 1), 0, 1, 0)
							if elapsed >= targetSec then
								Log(string.format("Cast Hold %d ms selesai -> Release!", Config.HoldCastMs))
								break
							end
						end

						task.wait(0.016)
					end

					TransitionTo(States.RELEASE_CAST, Theme.Accent)

				-- ------------------------------------------------------------
				-- 5. RELEASE_CAST -> Lepaskan Hold & Konfirmasi Lemparan Masuk Air
				-- ------------------------------------------------------------
				elseif Runtime.CurrentState == States.RELEASE_CAST then
					InputAbstraction.Release("cast")
					ProgFill.Size = UDim2.new(0, 0, 1, 0)
					Runtime.CastStatus = "Released"

					local confirmDeadline = os.clock() + 2.2
					local castConfirmed = false
					local gotPerfectText = false

					while os.clock() < confirmDeadline do
						if not Runtime.Running or Runtime.SessionId ~= sid then return end
						local _, reelBanner = GameStateScanner.ScanHUD(true)
						local miniNow = MinigameDetector.Scan()
						if not gotPerfectText then
							gotPerfectText = GameStateScanner.HasTextInGame("perfect cast")
						end
						if reelBanner or miniNow then
							castConfirmed = true
							break
						end
						task.wait(0.04)
					end

					if not castConfirmed then
						Runtime.ConsecutiveCastFails = Runtime.ConsecutiveCastFails + 1
						Runtime.CastStatus = "Retry Slot #" .. tostring(Config.RodHotbarSlot)
						Log("Cast belum masuk air, memilih slot hotbar Rod lalu ulang...", true)
						TransitionTo(States.RECOVERY, Theme.Danger)
						return
					end

					Runtime.ConsecutiveCastFails = 0
					Stats.TotalCasts = Stats.TotalCasts + 1
					if gotPerfectText then
						Stats.PerfectCount = Stats.PerfectCount + 1
						Runtime.PerfectStatus = "PERFECT!"
						Log("PERFECT CAST! terkonfirmasi.")
					else
						Runtime.PerfectStatus = "Normal Cast"
					end

					Runtime.CastStatus = "In Water"
					Runtime.BiteStatus = "Waiting..."
					TransitionTo(States.WAITING_FOR_BITE, Theme.Accent)

				-- ------------------------------------------------------------
				-- 6. WAITING_FOR_BITE -> Tunggu Ikan Memakan Umpan (Tanpa Spam!)
				-- ------------------------------------------------------------
				elseif Runtime.CurrentState == States.WAITING_FOR_BITE then
					local waitStart = os.clock()
					local biteTriggered = false

					while (os.clock() - waitStart) < (Config.BiteTimeoutMs / 1000) do
						if not Runtime.Running or Runtime.SessionId ~= sid then return end

						local miniActive = MinigameDetector.Scan()
						local hasClickHoldPrompt = GameStateScanner.HasTextInGame("click & hold")
						if miniActive or hasClickHoldPrompt then
							biteTriggered = true
							break
						end

						local _, reelBanner = GameStateScanner.ScanHUD(false)
						if (os.clock() - waitStart) > 2.5 and not reelBanner and not miniActive then
							Runtime.BiteStatus = "Line Lost"
							Log("Banner 'Reel In...' hilang sebelum bite, memulihkan...", true)
							TransitionTo(States.RECOVERY, Theme.Danger)
							return
						end

						task.wait(0.03)
					end

					if biteTriggered then
						Runtime.BiteStatus = "BITE!"
						TransitionTo(States.BITE_DETECTED, Theme.Success)
					else
						Runtime.BiteStatus = "Timeout"
						Log("Timeout menunggu ikan (30d), mengulang siklus.", true)
						TransitionTo(States.RECOVERY, Theme.Danger)
					end

				-- ------------------------------------------------------------
				-- 7. BITE_DETECTED -> 8. MINIGAME_DETECTION
				-- ------------------------------------------------------------
				elseif Runtime.CurrentState == States.BITE_DETECTED or Runtime.CurrentState == States.MINIGAME_DETECTION then
					TransitionTo(States.MINIGAME_DETECTION, Theme.Success)
					Runtime.MinigameStatus = "Scanning UI..."

					local detectStart = os.clock()
					local detected = false
					while (os.clock() - detectStart) < 2.0 do
						if not Runtime.Running or Runtime.SessionId ~= sid then return end
						local active = MinigameDetector.Scan()
						if active then
							detected = true
							break
						end
						task.wait(0.02)
					end

					if detected then
						Log("Minigame aktif! Bar melacak garis tegak '|'...")
						TransitionTo(States.MINIGAME_ACTIVE, Theme.Success)
					else
						Runtime.MinigameStatus = "Not Detected"
						Log("UI Minigame tidak terbaca setelah bite, masuk Recovery.", true)
						TransitionTo(States.RECOVERY, Theme.Danger)
					end

				-- ------------------------------------------------------------
				-- 9. MINIGAME_ACTIVE <-> 10. MINIGAME_HOLD / 11. MINIGAME_RELEASE
				-- ------------------------------------------------------------
				elseif Runtime.CurrentState == States.MINIGAME_ACTIVE
					or Runtime.CurrentState == States.MINIGAME_HOLD
					or Runtime.CurrentState == States.MINIGAME_RELEASE then

					local miniStart = os.clock()
					local prevLine, prevBar, prevT = nil, nil, os.clock()
					local missingFrames = 0
					local lastKnownProgress = 0
					local gotItDuringMini = false

					local cam = workspace.CurrentCamera
					local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
					local holdPointX, holdPointY = GetSpot()
					local sVL, sVB = 0, 0
					local invert, calScore, calN = false, 0, 0

					while (os.clock() - miniStart) < (Config.MinigameTimeoutMs / 1000) do
						if not Runtime.Running or Runtime.SessionId ~= sid then
							InputAbstraction.ReleaseAll()
							return
						end

						local active, lineNorm, barNorm, barWidthNorm, progNorm = MinigameDetector.Scan()
						local now = os.clock()
						if progNorm > lastKnownProgress then
							lastKnownProgress = progNorm
						end

						if GameStateScanner.HasTextInGame("got it") then
							gotItDuringMini = true
							lastKnownProgress = 1
							break
						end

						if active then
							missingFrames = 0
							ProgFill.Size = UDim2.new(math.clamp(lastKnownProgress > 0 and lastKnownProgress or lineNorm, 0, 1), 0, 1, 0)

							local dt = math.max(now - prevT, 0.01)
							sVL = sVL * 0.5 + (prevLine and ((lineNorm - prevLine) / dt) or 0) * 0.5
							sVB = sVB * 0.5 + (prevBar and ((barNorm - prevBar) / dt) or 0) * 0.5
							local vLine, vBar = sVL, sVB
							prevLine, prevBar, prevT = lineNorm, barNorm, now

							-- Auto-kalibrasi arah: normalnya Hold = bar ke kanan. Jika terbalik, invert.
							if math.abs(vBar) > 0.04 then
								calScore = calScore + (InputAbstraction.IsHeld("minigame") and vBar or -vBar)
								calN = calN + 1
								if calN >= 12 then invert = (calScore < 0) end
							end

							-- Prediksi posisi 85ms ke depan: Hold = bar ke kanan, Release = bar ke kiri
							local lookAhead = 0.085
							local predLine = lineNorm + (vLine * lookAhead)
							local predBar = barNorm + (vBar * lookAhead)
							local diff = predLine - predBar
							local deadzone = math.clamp(barWidthNorm * 0.10, 0.012, 0.03)

							local currentlyHeld = InputAbstraction.IsHeld("minigame")
							local wantHold = currentlyHeld

							if barNorm >= 0.92 and lineNorm < 0.90 then
								wantHold = invert
							elseif diff > deadzone then
								wantHold = not invert
							elseif diff < -deadzone then
								wantHold = invert
							end

							if wantHold and not currentlyHeld then
								InputAbstraction.Hold("minigame", {
									x = holdPointX,
									y = holdPointY,
									overlayBtns = UICache.MinigameOverlays,
									fingerId = 4
								})
								TransitionTo(States.MINIGAME_HOLD, Theme.Success)
							elseif not wantHold and currentlyHeld then
								InputAbstraction.Release("minigame")
								TransitionTo(States.MINIGAME_RELEASE, Theme.Accent)
							end

							Runtime.MinigameStatus = string.format("| %.0f%% vs Bar %.0f%%", lineNorm * 100, barNorm * 100)
							SubStateLbl.Text = string.format("Minigame: Garis | %.0f%% · Bar %.0f%% · Prog %.0f%%", lineNorm * 100, barNorm * 100, lastKnownProgress * 100)
						else
							missingFrames = missingFrames + 1
							if missingFrames >= 8 then
								break
							end
						end

						task.wait(0.016)
					end

					InputAbstraction.Release("minigame")
					SubStateLbl.Text = string.format("v15.2 · %s · M1:%s", MapData.Name, ExecutorCaps.HasMouse1Global and "OK" or "VIM")
					Runtime.CatchStatus = gotItDuringMini and "GOT IT!" or "Verifying..."
					TransitionTo(States.CATCH_CONFIRMATION, Theme.Accent)

				-- ------------------------------------------------------------
				-- 12. CATCH_CONFIRMATION -> Validasi Hasil Tangkapan
				-- ------------------------------------------------------------
				elseif Runtime.CurrentState == States.CATCH_CONFIRMATION then
					InputAbstraction.ReleaseAll()

					local verifyDeadline = os.clock() + 1.1
					local confirmedCatch = (Runtime.CatchStatus == "GOT IT!")

					while not confirmedCatch and os.clock() < verifyDeadline do
						if not Runtime.Running or Runtime.SessionId ~= sid then return end
						if CatchDetector.CheckModal() then
							confirmedCatch = true
							break
						end
						task.wait(0.05)
					end

					local stillMini = MinigameDetector.Scan()
					local _, stillReel = GameStateScanner.ScanHUD(true)

					if confirmedCatch or (not stillMini and not stillReel) then
						TransitionTo(States.CATCH_SUCCESS, Theme.Success)
					else
						Runtime.CatchStatus = "Incomplete"
						Log("Minigame belum tuntas, masuk ke Recovery.", true)
						TransitionTo(States.RECOVERY, Theme.Danger)
					end

				-- ------------------------------------------------------------
				-- 13. CATCH_SUCCESS -> Catat Hasil & Kembali ke CAST
				-- ------------------------------------------------------------
				elseif Runtime.CurrentState == States.CATCH_SUCCESS then
					Stats.TotalCatch = Stats.TotalCatch + 1
					Runtime.CatchStatus = "Caught #" .. tostring(Stats.TotalCatch)
					Runtime.RecoveryStatus = "OK"
					ProgFill.Size = UDim2.new(1, 0, 1, 0)
					Log("Ikan tertangkap! Total Catch: " .. tostring(Stats.TotalCatch))

					if not WaitInterruptible(Config.PostCatchDelayMs / 1000, sid) then return end
					-- Tunggu popup "CATCH LANDED" hilang dulu, agar klik cast berikutnya tidak tertahan popup
					local modalStart = os.clock()
					while CatchDetector.CheckModal() and (os.clock() - modalStart) < 8 do
						if not WaitInterruptible(0.25, sid) then return end
					end
					ProgFill.Size = UDim2.new(0, 0, 1, 0)
					UICache.MinigameTrack = nil
					TransitionTo(States.CAST, Color3.fromRGB(251, 191, 36))

				-- ------------------------------------------------------------
				-- 14. RECOVERY -> Pemulihan Aman & Pemilihan Slot Rod
				-- ------------------------------------------------------------
				elseif Runtime.CurrentState == States.RECOVERY then
					InputAbstraction.ReleaseAll()
					ProgFill.Size = UDim2.new(0, 0, 1, 0)
					UICache.CastBtn = nil
					UICache.ReelBanner = nil
					UICache.PowerMeter = nil
					UICache.MinigameTrack = nil

					Runtime.RecoveryStatus = "Recovering..."
					RefreshTelemetryUI()

					if not WaitInterruptible(0.45, sid) then return end
					RodController.SelectHotbarSlot(Config.RodHotbarSlot)
					if not WaitInterruptible(0.25, sid) then return end

					Runtime.RecoveryStatus = "Recovered"
					TransitionTo(States.IDLE, Theme.SubText)
				end
			end)

			if not ok then
				InputAbstraction.ReleaseAll()
				Log("Runtime error: " .. tostring(err), true)
				TransitionTo(States.RECOVERY, Theme.Danger)
				WaitInterruptible(0.8, sid)
			end

			task.wait(0.016)
		end

		InputAbstraction.ReleaseAll()
		TransitionTo(States.STOPPED, Theme.SubText)
	end

	-- ========================================================================
	-- 6. KONTROL START / STOP & EVENT BINDING
	-- ========================================================================
	local function StopAutoFishing()
		if not Runtime.Running then return end
		Runtime.Running = false
		Runtime.SessionId = Runtime.SessionId + 1
		if Stats.TimerActive then
			Stats.AccumulatedSec = Stats.AccumulatedSec + (os.clock() - Stats.SessionStartT)
			Stats.TimerActive = false
		end
		InputAbstraction.ReleaseAll()
		ProgFill.Size = UDim2.new(0, 0, 1, 0)
		TransitionTo(States.STOPPED, Theme.SubText)
		StartBtn.Text = "▶   START AUTO FISHING"
		TweenService:Create(StartBtn, TweenInfo.new(0.18), { BackgroundColor3 = Theme.Success }):Play()
		Log("Auto Fishing dihentikan. Seluruh input telah dilepaskan.")
	end

	local function StartAutoFishing()
		if Runtime.Running then return end
		Runtime.Running = true
		Runtime.SessionId = Runtime.SessionId + 1
		local sid = Runtime.SessionId

		if not Stats.TimerActive then
			Stats.TimerActive = true
			Stats.SessionStartT = os.clock()
		end

		StartBtn.Text = "■   STOP AUTO FISHING"
		TweenService:Create(StartBtn, TweenInfo.new(0.18), { BackgroundColor3 = Theme.Danger }):Play()
		Log("Auto Fishing v15.2 dimulai pada " .. ExecutorCaps.Platform .. ".")
		table.insert(Threads, task.spawn(function()
			RunStateMachine(sid)
		end))
	end

	table.insert(Conns, StartBtn.MouseButton1Click:Connect(function()
		if Runtime.Running then
			StopAutoFishing()
		else
			StartAutoFishing()
		end
	end))

	table.insert(Conns, SwitchBg.MouseButton1Click:Connect(function()
		Config.PerfectCastEnabled = not Config.PerfectCastEnabled
		TweenService:Create(SwitchBg, TweenInfo.new(0.18), {
			BackgroundColor3 = Config.PerfectCastEnabled and Theme.Success or Theme.Border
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

	table.insert(Conns, DirBtn.MouseButton1Click:Connect(function()
		Config.CastDir = (Config.CastDir == "Right") and "Left" or "Right"
		DirLbl.Text = "Arah Lemparan: " .. Config.CastDir
		RodController.ApplyFacingDirection()
		Log("Arah lemparan diubah ke: " .. Config.CastDir)
	end))

	-- Set Spot: klik tombol, lalu klik titik di area air pada layar game
	local capturingSpot = false
	table.insert(Conns, SpotBtn.MouseButton1Click:Connect(function()
		capturingSpot = true
		SpotBtn.Text = "Klik di air..."
		Log("Klik titik di AIR pada layar game untuk menentukan Spot lemparan.")
	end))

	table.insert(Conns, UIS.InputBegan:Connect(function(input, gameProcessed)
		-- gameProcessed diabaikan: layer klik game (CatchInput) selalu menandai input sebagai processed
		if not capturingSpot then return end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		-- Abaikan klik yang jatuh di dalam panel hub sendiri
		local insideHub = false
		pcall(function()
			if not rootGui then return end
			for _, g in ipairs(rootGui:GetDescendants()) do
				if g:IsA("GuiObject") and g.Visible then
					local ap, sz = g.AbsolutePosition, g.AbsoluteSize
					if input.Position.X >= ap.X and input.Position.X <= ap.X + sz.X
						and input.Position.Y >= ap.Y and input.Position.Y <= ap.Y + sz.Y
						and g.BackgroundTransparency < 1 then
						insideHub = true
						break
					end
				end
			end
		end)
		if insideHub then return end
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		Config.SpotNX = math.clamp(input.Position.X / math.max(vp.X, 1), 0.02, 0.98)
		Config.SpotNY = math.clamp(input.Position.Y / math.max(vp.Y, 1), 0.02, 0.98)
		capturingSpot = false
		SpotBtn.Text = "◎ Set Spot"
		SpotLbl.Text = string.format("Spot: %.0f%% , %.0f%%", Config.SpotNX * 100, Config.SpotNY * 100)
		Log("Spot lemparan tersimpan.")
	end))

	table.insert(Conns, UIS.WindowFocused:Connect(function()
		Runtime.WindowFocused = true
	end))

	table.insert(Conns, UIS.WindowFocusReleased:Connect(function()
		Runtime.WindowFocused = false
		InputAbstraction.ReleaseAll()
	end))

	table.insert(Threads, task.spawn(function()
		while container and container.Parent do
			local elapsed = Stats.AccumulatedSec + (Stats.TimerActive and (os.clock() - Stats.SessionStartT) or 0)
			local perfPct = Stats.TotalCasts > 0 and math.floor((Stats.PerfectCount / Stats.TotalCasts) * 100 + 0.5) or 0

			TileCatch.Text = tostring(Stats.TotalCatch)
			TilePerf.Text = tostring(perfPct) .. "%"
			TileTime.Text = string.format(
				"%02d:%02d:%02d",
				math.floor(elapsed / 3600),
				math.floor((elapsed % 3600) / 60),
				math.floor(elapsed % 60)
			)

			if Runtime.Running and (os.clock() - Runtime.StateEnteredAt) > 55 then
				Log("Watchdog mendeteksi state macet (" .. Runtime.CurrentState .. "), memulihkan...", true)
				InputAbstraction.ReleaseAll()
				Runtime.SessionId = Runtime.SessionId + 1
				local newSid = Runtime.SessionId
				TransitionTo(States.RECOVERY, Theme.Danger)
				table.insert(Threads, task.spawn(function()
					RunStateMachine(newSid)
				end))
			end

			task.wait(1)
		end
	end))

	return function()
		StopAutoFishing()
		for _, c in ipairs(Conns) do pcall(function() c:Disconnect() end) end
		for _, t in ipairs(Threads) do pcall(task.cancel, t) end
	end
end

return Module
