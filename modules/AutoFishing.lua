-- QUANTUMBLOXHUB Module: Auto Fishing v21.0 (Full Functional Engine, Real Bait Sync & Zero-Lag UI)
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

	-- Clean up any leftover spot markers or duplicate UI elements before mounting
	pcall(function()
		local oldCoreMarker = CoreGui:FindFirstChild("QBH_SpotMarker")
		if oldCoreMarker then
			oldCoreMarker:Destroy()
		end
		local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
		if pg then
			local oldPgMarker = pg:FindFirstChild("QBH_SpotMarker")
			if oldPgMarker then
				oldPgMarker:Destroy()
			end
		end
	end)

	for _, child in ipairs(container:GetChildren()) do
		if not child:IsA("UIPadding") and not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end

	-- Non-blocking map metadata loader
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
	-- 1. CONFIGURATION, STATE MACHINE & BAIT DATA MODELS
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
		PerfectCastEnabled = true,
		HoldCastMs = 1050,
		NormalCastHoldMs = 380,
		PerfectTargetPct = 88,
		ChargeMaxMs = 3500,
		BiteTimeoutMs = 28000,
		MinigameTimeoutMs = 38000,
		PostCatchDelayMs = 750,
		LeadMs = 80,
		LatencyLeadMs = 28,
		AutoEquipBait = true,
		AutoSwitchBait = true,
		AutoFaceSpot = true,
		SelectedBaitKey = "AUTO",
	}

	local Runtime = {
		Running = false,
		PickingSpot = false,
		IsEquippingBait = false,
		SessionId = 0,
		ActiveLoopThread = nil,
		CurrentState = States.STOPPED,
		StateEnteredAt = os.clock(),
		LastHeartbeatAt = os.clock(),
		WindowFocused = true,
		LastUiFlushT = 0,
		LastConsoleMsg = "",
		DiagSpot = "Not Set",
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

	local BaitInventory = {
		Items = {}, -- { key, name, count, slotIndex, guiBtn, slotFrame, countLabel, source, isEquipped }
		LastScanT = 0,
		SyncScheduled = false,
	}

	local ActiveBaitState = {
		IsEquipped = false,
		Name = "None (No Bait Equipped)",
		Count = 0,
		Key = nil,
		Source = "None",
		StatusTag = "UNEQUIPPED",
	}

	-- ========================================================================
	-- 2. EXECUTOR CAPABILITY & SAFE INPUT ADAPTER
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

	function Input.TapSpot(ix, iy, targetBtn)
		SendPlatformHold(ix, iy, targetBtn, 5)
		task.wait(0.03)
		SendPlatformRelease(ix, iy, targetBtn, 5)
	end

	function Input.ReleaseAll()
		local pending = {}
		for ch, data in pairs(InputState.ActiveChannels) do
			pending[ch] = data
		end
		InputState.ActiveChannels = {}

		for ch, data in pairs(pending) do
			pcall(SendPlatformRelease, data.x, data.y, data.targetBtn, data.fingerId)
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
		PickerBanner.Size = UDim2.fromOffset(360, 38)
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
		pLbl.Text = "CLICK / TAP WATER AREA TO SET CAST SPOT (ESC: CANCEL)"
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
	-- 4. REAL-TIME BAIT INVENTORY & EQUIPPED BAIT SYNCHRONIZATION
	-- ========================================================================
	local UICache = {
		FishingGui = nil,
		HotbarGui = nil,
		InventoryGui = nil,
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

	local BAIT_KEYWORDS = {
		"bait", "worm", "shrimp", "minnow", "grub", "leech",
		"lure", "glow", "abyssal", "magnet", "cricket", "larva",
		"prawn", "squid", "krill", "roe", "maggot", "fish food",
	}

	local function IsBaitName(rawStr)
		local lower = CleanText(rawStr)
		if lower == "" then
			return false
		end
		for _, kw in ipairs(BAIT_KEYWORDS) do
			if string.find(lower, kw, 1, true) then
				return true
			end
		end
		return false
	end

	local function ParseStackNumber(txt)
		local clean = CleanText(txt)
		local numStr = string.match(clean, "^[x×]?(%d+)$") or string.match(clean, "(%d+)")
		return numStr and tonumber(numStr) or nil
	end

	-- Inspect a UI slot frame to determine if the game marks it as currently equipped/selected
	local function IsSlotVisuallyEquipped(slotFrame)
		if not slotFrame or not slotFrame.Parent then
			return false
		end
		local ok, eq = pcall(function()
			local attrEq = slotFrame:GetAttribute("Equipped") or slotFrame:GetAttribute("IsEquipped") or slotFrame:GetAttribute("Selected")
			if attrEq == true then
				return true
			end

			for _, ch in ipairs(slotFrame:GetDescendants()) do
				if ch:IsA("UIStroke") and ch.Enabled and ch.Thickness >= 1.5 then
					local c = ch.Color
					-- Gold / bright green / bright cyan selection ring used by hotbar/inventory
					if (c.R > 0.75 and c.G > 0.65 and c.B < 0.45)
						or (c.G > 0.72 and c.R < 0.45)
						or (c.R > 0.85 and c.G > 0.85 and c.B > 0.85)
					then
						return true
					end
				elseif ch:IsA("TextLabel") and ch.Visible then
					local t = CleanText(ch.Text)
					if t == "equipped" or t == "active" or t == "e" then
						return true
					end
				end
			end
			return false
		end)
		return ok and eq
	end

	-- Read actual equipped bait directly from game state (Attributes, Character Tools, or Equipped Slots)
	local function DetectActualEquippedBait()
		-- 1. Check Character, Rod Tool, and LocalPlayer Attributes / ValueBase objects
		local okAttr, attrResult = pcall(function()
			local targets = {}
			if LocalPlayer then
				table.insert(targets, LocalPlayer)
				if LocalPlayer.Character then
					table.insert(targets, LocalPlayer.Character)
					local rod = LocalPlayer.Character:FindFirstChildOfClass("Tool")
					if rod then
						table.insert(targets, rod)
					end
				end
			end

			local keys = { "EquippedBait", "ActiveBait", "SelectedBait", "CurrentBait", "Bait", "BaitType" }
			for _, target in ipairs(targets) do
				for _, k in ipairs(keys) do
					local val = target:GetAttribute(k)
					if type(val) == "string" and val ~= "" and string.lower(val) ~= "none" then
						local cnt = tonumber(target:GetAttribute("BaitAmount") or target:GetAttribute("BaitCount") or target:GetAttribute("Amount")) or 0
						return {
							IsEquipped = true,
							Name = val,
							Count = cnt,
							Source = target.Name,
						}
					end
					local childVal = target:FindFirstChild(k)
					if childVal and childVal:IsA("StringValue") and childVal.Value ~= "" and string.lower(childVal.Value) ~= "none" then
						local cntObj = target:FindFirstChild("BaitAmount") or target:FindFirstChild("BaitCount")
						local cnt = (cntObj and cntObj:IsA("ValueBase")) and tonumber(cntObj.Value) or 0
						return {
							IsEquipped = true,
							Name = childVal.Value,
							Count = cnt,
							Source = target.Name,
						}
					end
				end
			end
			return nil
		end)

		if okAttr and attrResult then
			-- Enrich count from synced inventory if attribute didn't carry count
			if attrResult.Count <= 0 then
				for _, it in ipairs(BaitInventory.Items) do
					if string.find(CleanText(it.name), CleanText(attrResult.Name), 1, true) then
						attrResult.Count = it.count or 0
						attrResult.Key = it.key
						break
					end
				end
			end
			return attrResult
		end

		-- 2. Check if a Bait Tool is currently equipped inside Character
		local okTool, toolResult = pcall(function()
			local char = LocalPlayer and LocalPlayer.Character
			if not char then
				return nil
			end
			for _, item in ipairs(char:GetChildren()) do
				if item:IsA("Tool") and IsBaitName(item.Name) then
					local amt = item:GetAttribute("Amount") or item:GetAttribute("Count") or item:GetAttribute("Quantity")
					if not amt then
						local v = item:FindFirstChild("Amount") or item:FindFirstChild("Count")
						if v and v:IsA("ValueBase") then
							amt = tonumber(v.Value)
						end
					end
					return {
						IsEquipped = true,
						Name = item.Name,
						Count = tonumber(amt) or 1,
						Key = "tool_" .. item.Name,
						Source = "Character Hand",
					}
				end
			end
			return nil
		end)

		if okTool and toolResult then
			return toolResult
		end

		-- 3. Check synced Hotbar / Inventory slots for active equipped highlight or verified equipped flag
		for _, it in ipairs(BaitInventory.Items) do
			if (it.count or 0) > 0 and (it.isEquipped or IsSlotVisuallyEquipped(it.slotFrame)) then
				it.isEquipped = true
				return {
					IsEquipped = true,
					Name = it.name,
					Count = it.count or 0,
					Key = it.key,
					Source = it.source,
				}
			end
		end

		-- 4. If Hotbar has an active bait consumable slot (e.g. Slot 2 bait stack > 0) while rod is equipped
		for _, it in ipairs(BaitInventory.Items) do
			if it.source == "Hotbar" and (it.count or 0) > 0 then
				return {
					IsEquipped = true,
					Name = it.name,
					Count = it.count or 0,
					Key = it.key,
					Source = "Hotbar Slot " .. tostring(it.slotIndex or "?"),
				}
			end
		end

		return {
			IsEquipped = false,
			Name = "None (No Bait Equipped)",
			Count = 0,
			Key = nil,
			Source = "None",
		}
	end

	local BaitUiHooks = {}
	local RefreshBaitUI = nil
	local Log = nil

	local function ScheduleBaitRefresh()
		if BaitInventory.SyncScheduled then
			return
		end
		BaitInventory.SyncScheduled = true
		task.delay(0.12, function()
			BaitInventory.SyncScheduled = false
			if container and container.Parent and RefreshBaitUI then
				RefreshBaitUI(false)
			end
		end)
	end

	local function SyncBaitInventory(force)
		local now = os.clock()
		if not force and (now - BaitInventory.LastScanT) < 1.5 then
			return BaitInventory.Items
		end
		BaitInventory.LastScanT = now

		local prevEquippedMap = {}
		for _, oldItem in ipairs(BaitInventory.Items) do
			if oldItem.isEquipped then
				prevEquippedMap[oldItem.key] = true
			end
		end

		local foundList = {}
		local seenKeys = {}

		local function AddBaitEntry(key, displayName, count, slotIdx, guiBtn, slotFrame, countLbl, sourceTag)
			if seenKeys[key] then
				return
			end
			seenKeys[key] = true
			local visEq = IsSlotVisuallyEquipped(slotFrame) or (prevEquippedMap[key] == true)
			table.insert(foundList, {
				key = key,
				name = displayName,
				count = count or 0,
				slotIndex = slotIdx,
				guiBtn = guiBtn,
				slotFrame = slotFrame,
				countLabel = countLbl,
				source = sourceTag,
				isEquipped = visEq,
			})

			-- O(1) property listener on stack counter label (no full GUI tree polling needed)
			if countLbl and not BaitUiHooks[countLbl] then
				BaitUiHooks[countLbl] = true
				table.insert(Conns, countLbl:GetPropertyChangedSignal("Text"):Connect(function()
					ScheduleBaitRefresh()
				end))
			end
		end

		-- 1. Scan Backpack & Character Tools
		pcall(function()
			local containers = {}
			if LocalPlayer and LocalPlayer:FindFirstChild("Backpack") then
				table.insert(containers, LocalPlayer.Backpack)
			end
			if LocalPlayer and LocalPlayer.Character then
				table.insert(containers, LocalPlayer.Character)
			end
			for _, cont in ipairs(containers) do
				for _, item in ipairs(cont:GetChildren()) do
					if item:IsA("Tool") and IsBaitName(item.Name) then
						local amt = item:GetAttribute("Amount") or item:GetAttribute("Count") or item:GetAttribute("Quantity")
						if not amt then
							local valObj = item:FindFirstChild("Amount") or item:FindFirstChild("Count")
							if valObj and valObj:IsA("ValueBase") then
								amt = tonumber(valObj.Value)
							end
						end
						AddBaitEntry(
							"tool_" .. item.Name,
							item.Name,
							tonumber(amt) or 1,
							nil,
							nil,
							nil,
							nil,
							cont == LocalPlayer.Character and "Character" or "Backpack"
						)
					end
				end
			end
		end)

		-- 2. Scan Hotbar & Inventory UI (uses cached ScreenGuis when available)
		local pg = GetPlayerGui()
		if pg then
			pcall(function()
				local vp = GetViewportSize()
				local hotbarSlots = {}
				local scanScopes = {}

				if UICache.HotbarGui and UICache.HotbarGui.Parent then
					table.insert(scanScopes, UICache.HotbarGui)
				end
				if UICache.InventoryGui and UICache.InventoryGui.Parent and UICache.InventoryGui ~= UICache.HotbarGui then
					table.insert(scanScopes, UICache.InventoryGui)
				end
				if #scanScopes == 0 or force then
					scanScopes = { pg }
				end

				local scannedObjs = {}
				for _, scope in ipairs(scanScopes) do
					for _, obj in ipairs(scope:GetDescendants()) do
						if not scannedObjs[obj] and not IsOurHubUI(obj) and (obj:IsA("GuiButton") or obj:IsA("Frame")) and obj.Visible then
							scannedObjs[obj] = true
							local w, h = obj.AbsoluteSize.X, obj.AbsoluteSize.Y
							if w >= 28 and w <= 96 and h >= 28 and h <= 96 then
								local cx = obj.AbsolutePosition.X + w * 0.5
								local cy = obj.AbsolutePosition.Y + h * 0.5

								-- Bottom Hotbar slots (e.g., Own A World hotbar)
								if cy >= vp.Y * 0.80 and cx >= vp.X * 0.25 and cx <= vp.X * 0.75 then
									local btn = obj:IsA("GuiButton") and obj or obj:FindFirstAncestorWhichIsA("GuiButton") or obj:FindFirstChildWhichIsA("GuiButton")
									UICache.HotbarGui = obj:FindFirstAncestorWhichIsA("ScreenGui") or UICache.HotbarGui
									table.insert(hotbarSlots, {
										obj = obj,
										btn = btn or obj,
										x = cx,
									})
								end

								-- Explicit Bait attributes or labels inside Backpack/Inventory grid slots
								local attrName = obj:GetAttribute("ItemName") or obj:GetAttribute("Item") or obj:GetAttribute("Name") or obj:GetAttribute("Id")
								local attrCount = obj:GetAttribute("Amount") or obj:GetAttribute("Count") or obj:GetAttribute("Quantity")
								local foundName = (attrName and IsBaitName(tostring(attrName))) and tostring(attrName) or nil
								local foundCount = tonumber(attrCount)
								local foundCountLbl = nil

								for _, ch in ipairs(obj:GetDescendants()) do
									if ch:IsA("TextLabel") and ch.Visible and ch.Text ~= "" then
										local t = ch.Text
										if IsBaitName(t) then
											foundName = (string.gsub(t, "<[^>]+>", ""))
										else
											local n = ParseStackNumber(t)
											if n and n >= 0 and n < 100000 then
												foundCount = n
												foundCountLbl = ch
											end
										end
									end
								end

								if not foundName and IsBaitName(obj.Name) then
									foundName = obj.Name
								end

								if foundName then
									local btn = obj:IsA("GuiButton") and obj or obj:FindFirstAncestorWhichIsA("GuiButton") or obj:FindFirstChildWhichIsA("GuiButton")
									UICache.InventoryGui = obj:FindFirstAncestorWhichIsA("ScreenGui") or UICache.InventoryGui
									local key = "inv_" .. string.lower(foundName)
									AddBaitEntry(key, foundName, foundCount or 0, nil, btn, obj, foundCountLbl, "Inventory")
								end
							end
						end
					end
				end

				-- Deduplicate and sort hotbar slots left-to-right
				table.sort(hotbarSlots, function(a, b)
					return a.x < b.x
				end)

				local uniqueHotbar = {}
				for _, s in ipairs(hotbarSlots) do
					local dup = false
					for _, u in ipairs(uniqueHotbar) do
						if math.abs(u.x - s.x) < 18 then
							dup = true
							break
						end
					end
					if not dup then
						table.insert(uniqueHotbar, s)
					end
				end

				for idx, slot in ipairs(uniqueHotbar) do
					local stackNum = nil
					local stackLbl = nil
					local explicitName = nil
					for _, ch in ipairs(slot.obj:GetDescendants()) do
						if ch:IsA("TextLabel") and ch.Visible and ch.Text ~= "" then
							if IsBaitName(ch.Text) then
								explicitName = (string.gsub(ch.Text, "<[^>]+>", ""))
							else
								local n = ParseStackNumber(ch.Text)
								if n and n >= 0 then
									stackNum = n
									stackLbl = ch
								end
							end
						end
					end

					if explicitName or (stackNum and stackNum > 1 and idx >= 2 and idx <= 4) then
						local labelName = explicitName or ("Hotbar Slot " .. tostring(idx) .. " Bait")
						local key = "hotbar_" .. tostring(idx)
						AddBaitEntry(key, labelName, stackNum or 0, idx, slot.btn, slot.obj, stackLbl, "Hotbar")
					end
				end
			end)
		end

		BaitInventory.Items = foundList

		-- Re-evaluate actual equipped bait after inventory sync
		local eqInfo = DetectActualEquippedBait()
		ActiveBaitState.IsEquipped = eqInfo.IsEquipped
		ActiveBaitState.Name = eqInfo.Name
		ActiveBaitState.Count = eqInfo.Count
		ActiveBaitState.Key = eqInfo.Key
		ActiveBaitState.Source = eqInfo.Source
		if not eqInfo.IsEquipped then
			ActiveBaitState.StatusTag = (#foundList > 0) and "UNEQUIPPED" or "NO BAIT"
		elseif (eqInfo.Count or 0) <= 0 then
			ActiveBaitState.StatusTag = "DEPLETED"
		else
			ActiveBaitState.StatusTag = "EQUIPPED"
		end

		return foundList
	end

	local SLOT_KEYCODES = {
		[1] = Enum.KeyCode.One,
		[2] = Enum.KeyCode.Two,
		[3] = Enum.KeyCode.Three,
		[4] = Enum.KeyCode.Four,
		[5] = Enum.KeyCode.Five,
		[6] = Enum.KeyCode.Six,
		[7] = Enum.KeyCode.Seven,
		[8] = Enum.KeyCode.Eight,
		[9] = Enum.KeyCode.Nine,
	}

	-- Perform real in-game equip action for a validated bait item
	local function PerformRealBaitEquip(baitItem)
		if not baitItem or (baitItem.count or 0) <= 0 then
			return false, "Bait is depleted or unavailable"
		end
		if Runtime.IsEquippingBait then
			return false, "Bait equip already in progress"
		end

		Runtime.IsEquippingBait = true
		local success = false
		local reason = "Unable to verify equip state"

		local ok, err = pcall(function()
			-- Case 1: Roblox Tool in Backpack -> Equip to Character
			if baitItem.source == "Backpack" or baitItem.source == "Character" then
				local char = LocalPlayer and LocalPlayer.Character
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				local bp = LocalPlayer and LocalPlayer:FindFirstChild("Backpack")
				local tool = (char and char:FindFirstChild(baitItem.name)) or (bp and bp:FindFirstChild(baitItem.name))
				if tool and tool:IsA("Tool") and char then
					if tool.Parent ~= char then
						if hum then
							hum:EquipTool(tool)
						else
							tool.Parent = char
						end
						task.wait(0.08)
					end
					if tool.Parent == char then
						success = true
					else
						reason = "Tool failed to equip into Character"
					end
				else
					reason = "Bait tool not found in Backpack"
				end
				return
			end

			-- Case 2: Hotbar / Inventory UI Button
			if baitItem.guiBtn and baitItem.guiBtn.Parent and IsVisibleTree(baitItem.guiBtn) then
				local pos = baitItem.guiBtn.AbsolutePosition
				local sz = baitItem.guiBtn.AbsoluteSize
				local inset = GetGuiInset()
				local cx = pos.X + sz.X * 0.5 + inset.X
				local cy = pos.Y + sz.Y * 0.5 + inset.Y

				Input.TapSpot(cx, cy, baitItem.guiBtn)
				task.wait(0.08)

				-- Also check if an Inventory detail popup opened with an "Equip" / "Use" button
				if baitItem.source == "Inventory" and UICache.InventoryGui and UICache.InventoryGui.Parent then
					for _, desc in ipairs(UICache.InventoryGui:GetDescendants()) do
						if not IsOurHubUI(desc) and (desc:IsA("TextButton") or desc:IsA("TextLabel")) and desc.Visible then
							local txt = CleanText(desc.Text)
							if txt == "equip" or txt == "use" or txt == "use bait" or txt == "equip bait" then
								local eqBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton")
								if eqBtn and IsVisibleTree(eqBtn) then
									local ePos = eqBtn.AbsolutePosition
									local eSz = eqBtn.AbsoluteSize
									Input.TapSpot(ePos.X + eSz.X * 0.5 + inset.X, ePos.Y + eSz.Y * 0.5 + inset.Y, eqBtn)
									task.wait(0.08)
									break
								end
							end
						end
					end
				end

				-- Mark slot state & re-verify against real game state
				for _, it in ipairs(BaitInventory.Items) do
					it.isEquipped = (it.key == baitItem.key)
				end
				success = true
				return
			end

			-- Case 3: Hotbar KeyCode fallback (Slots 1-9)
			if baitItem.slotIndex and SLOT_KEYCODES[baitItem.slotIndex] and ExecutorCaps.HasVIM then
				local kc = SLOT_KEYCODES[baitItem.slotIndex]
				ExecutorCaps.VIM:SendKeyEvent(true, kc, false, game)
				task.wait(0.03)
				ExecutorCaps.VIM:SendKeyEvent(false, kc, false, game)
				task.wait(0.08)
				for _, it in ipairs(BaitInventory.Items) do
					it.isEquipped = (it.key == baitItem.key)
				end
				success = true
				return
			end

			reason = "Bait UI slot is hidden (open Backpack or place bait in Hotbar)"
		end)

		Runtime.IsEquippingBait = false

		if not ok then
			return false, tostring(err)
		end

		if success then
			SyncBaitInventory(true)
			if RefreshBaitUI then
				RefreshBaitUI(false)
			end
		end
		return success, reason
	end

	-- Coordinate Auto Equip & Auto Switch Bait before casting
	local function EnsureBaitReadyForCast()
		SyncBaitInventory(false)

		if not Config.AutoEquipBait and not Config.AutoSwitchBait then
			return true
		end

		local items = BaitInventory.Items
		if #items == 0 then
			return true -- Allow fishing without bait if user owns none
		end

		-- Determine currently active/selected target bait
		local targetItem = nil
		if Config.SelectedBaitKey ~= "AUTO" then
			for _, it in ipairs(items) do
				if it.key == Config.SelectedBaitKey then
					targetItem = it
					break
				end
			end
		else
			-- In AUTO mode, prefer already equipped bait if it still has stock, otherwise highest stock
			if ActiveBaitState.IsEquipped and ActiveBaitState.Key then
				for _, it in ipairs(items) do
					if it.key == ActiveBaitState.Key and (it.count or 0) > 0 then
						targetItem = it
						break
					end
				end
			end
			if not targetItem then
				local bestCount = 0
				for _, it in ipairs(items) do
					if (it.count or 0) > bestCount then
						bestCount = it.count or 0
						targetItem = it
					end
				end
			end
		end

		-- Handle depleted target bait via Auto Switch Bait
		if targetItem and (targetItem.count or 0) <= 0 then
			if Config.AutoSwitchBait then
				local fallback = nil
				local bestCount = 0
				for _, it in ipairs(items) do
					if it.key ~= targetItem.key and (it.count or 0) > bestCount then
						bestCount = it.count or 0
						fallback = it
					end
				end
				if fallback then
					Config.SelectedBaitKey = fallback.key
					targetItem = fallback
					if Log then
						Log(string.format("Bait depleted — Auto Switch selected %s (x%d).", fallback.name, fallback.count))
					end
				else
					if Log then
						Log("All synced baits are depleted (0 remaining).", true)
					end
					return false
				end
			else
				if Log then
					Log(string.format("Selected bait '%s' is depleted (Enable Auto Switch Bait).", targetItem.name), true)
				end
				return false
			end
		end

		-- Equip the target bait if Auto Equip is ON and it's not yet equipped
		if targetItem and Config.AutoEquipBait then
			local alreadyActive = ActiveBaitState.IsEquipped and (ActiveBaitState.Key == targetItem.key) and (ActiveBaitState.Count > 0)
			if not alreadyActive then
				local okEquip, failReason = PerformRealBaitEquip(targetItem)
				if okEquip then
					if Log then
						Log(string.format("Equipped bait: %s (x%d).", targetItem.name, targetItem.count or 0))
					end
				else
					if Log then
						Log(string.format("Bait equip warning: %s", tostring(failReason)), true)
					end
				end
			end
		end

		return true
	end

	-- ========================================================================
	-- 5. O(1) GAME MECHANIC DETECTORS (CAST, POWER BAR, BITE, MINIGAME)
	-- ========================================================================
	local function FaceTowardSpot()
		if not Config.AutoFaceSpot then
			return
		end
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

	local function ScanHUD()
		local cOk = UICache.CastBtn and UICache.CastBtn.Parent and IsVisibleTree(UICache.CastBtn)
		local rOk = UICache.ReelBanner and UICache.ReelBanner.Parent and IsVisibleTree(UICache.ReelBanner)
		if cOk or rOk then
			return cOk and UICache.CastBtn or nil, rOk and UICache.ReelBanner or nil
		end

		local now = os.clock()
		if (now - UICache.LastHudScanT) < 0.75 then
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
		if (now - UICache.LastMiniFindT) < 0.35 then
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
	-- 6. FULL ENGLISH UI COMPONENTS (TOGGLES, SLIDERS & CARDS)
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

	local function CreateCardSection(parent, order, titleText)
		local card = Instance.new("Frame", parent)
		card.LayoutOrder = order
		card.Size = UDim2.new(1, 0, 0, 40)
		card.AutomaticSize = Enum.AutomaticSize.Y
		card.BackgroundColor3 = C.Card
		card.BorderSizePixel = 0
		Instance.new("UICorner", card).CornerRadius = UDim.new(0, 12)
		local st = Instance.new("UIStroke", card)
		st.Color = C.Border
		st.Thickness = 1

		local head = Instance.new("Frame", card)
		head.Size = UDim2.new(1, 0, 0, 38)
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
		div.Position = UDim2.fromOffset(0, 37)
		div.Size = UDim2.new(1, 0, 0, 1)
		div.BackgroundColor3 = C.Border
		div.BorderSizePixel = 0

		local body = Instance.new("Frame", card)
		body.Name = "Body"
		body.Position = UDim2.fromOffset(0, 38)
		body.Size = UDim2.new(1, 0, 0, 0)
		body.AutomaticSize = Enum.AutomaticSize.Y
		body.BackgroundTransparency = 1

		local pad = Instance.new("UIPadding", body)
		pad.PaddingTop = UDim.new(0, 10)
		pad.PaddingBottom = UDim.new(0, 12)
		pad.PaddingLeft = UDim.new(0, 14)
		pad.PaddingRight = UDim.new(0, 14)

		local list = Instance.new("UIListLayout", body)
		list.Padding = UDim.new(0, 8)
		list.SortOrder = Enum.SortOrder.LayoutOrder

		local open = true
		table.insert(Conns, chev.MouseButton1Click:Connect(function()
			open = not open
			chev.Text = open and "^" or "v"
			body.Visible = open
			div.Visible = open
			card.AutomaticSize = open and Enum.AutomaticSize.Y or Enum.AutomaticSize.None
			card.Size = UDim2.new(1, 0, 0, 38)
		end))

		return body, card
	end

	local function CreateInteractiveToggle(parent, order, titleText, subtitleText, defaultVal, onChange)
		local hasSub = (subtitleText ~= nil and subtitleText ~= "")
		local row = Instance.new("TextButton", parent)
		row.LayoutOrder = order
		row.Size = UDim2.new(1, 0, 0, hasSub and 44 or 34)
		row.BackgroundColor3 = C.Input
		row.AutoButtonColor = false
		row.Text = ""
		Instance.new("UICorner", row).CornerRadius = UDim.new(0, 8)
		local rStroke = Instance.new("UIStroke", row)
		rStroke.Color = C.Border
		rStroke.Thickness = 1

		local tLbl = Instance.new("TextLabel", row)
		tLbl.Position = UDim2.fromOffset(12, hasSub and 5 or 0)
		tLbl.Size = UDim2.new(1, -92, 0, hasSub and 18 or 34)
		tLbl.BackgroundTransparency = 1
		tLbl.Text = titleText
		tLbl.TextColor3 = C.Text
		tLbl.Font = Enum.Font.GothamBold
		tLbl.TextSize = 12
		tLbl.TextXAlignment = Enum.TextXAlignment.Left

		if hasSub then
			local sLbl = Instance.new("TextLabel", row)
			sLbl.Position = UDim2.fromOffset(12, 23)
			sLbl.Size = UDim2.new(1, -92, 0, 15)
			sLbl.BackgroundTransparency = 1
			sLbl.Text = subtitleText
			sLbl.TextColor3 = C.SubText
			sLbl.Font = Enum.Font.Gotham
			sLbl.TextSize = 10
			sLbl.TextTruncate = Enum.TextTruncate.AtEnd
			sLbl.TextXAlignment = Enum.TextXAlignment.Left
		end

		local stateBadge = Instance.new("TextLabel", row)
		stateBadge.AnchorPoint = Vector2.new(1, 0.5)
		stateBadge.Position = UDim2.new(1, -56, 0.5, 0)
		stateBadge.Size = UDim2.fromOffset(28, 16)
		stateBadge.BackgroundTransparency = 1
		stateBadge.Font = Enum.Font.GothamBold
		stateBadge.TextSize = 10
		stateBadge.TextXAlignment = Enum.TextXAlignment.Right

		local track = Instance.new("Frame", row)
		track.AnchorPoint = Vector2.new(1, 0.5)
		track.Position = UDim2.new(1, -12, 0.5, 0)
		track.Size = UDim2.fromOffset(38, 20)
		track.BorderSizePixel = 0
		Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

		local knob = Instance.new("Frame", track)
		knob.Size = UDim2.fromOffset(14, 14)
		knob.BackgroundColor3 = Color3.new(1, 1, 1)
		knob.BorderSizePixel = 0
		Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)

		local isOn = (defaultVal == true)
		local function ApplyVisual(instant)
			stateBadge.Text = isOn and "ON" or "OFF"
			stateBadge.TextColor3 = isOn and C.Success or C.SubText
			rStroke.Color = isOn and Color3.fromRGB(48, 84, 130) or C.Border
			local tCol = isOn and C.Success or C.Border
			local kPos = isOn and UDim2.fromOffset(21, 3) or UDim2.fromOffset(3, 3)
			if instant then
				track.BackgroundColor3 = tCol
				knob.Position = kPos
			else
				TweenService:Create(track, TweenInfo.new(0.15), { BackgroundColor3 = tCol }):Play()
				TweenService:Create(knob, TweenInfo.new(0.15), { Position = kPos }):Play()
			end
		end
		ApplyVisual(true)

		local function SetValue(val, silent)
			local nextVal = (val == true)
			if isOn == nextVal and not silent then
				return
			end
			isOn = nextVal
			ApplyVisual(false)
			if not silent and type(onChange) == "function" then
				task.spawn(onChange, isOn)
			end
		end

		table.insert(Conns, row.MouseButton1Click:Connect(function()
			SetValue(not isOn, false)
		end))

		return {
			Set = function(_, v, silent)
				SetValue(v, silent)
			end,
			Get = function()
				return isOn
			end,
		}
	end

	local function CreateInteractiveSlider(parent, order, titleText, minVal, maxVal, stepVal, defaultVal, suffix, onChange)
		local box = Instance.new("Frame", parent)
		box.LayoutOrder = order
		box.Size = UDim2.new(1, 0, 0, 48)
		box.BackgroundColor3 = C.Input
		box.BorderSizePixel = 0
		Instance.new("UICorner", box).CornerRadius = UDim.new(0, 8)
		local bStroke = Instance.new("UIStroke", box)
		bStroke.Color = C.Border
		bStroke.Thickness = 1

		local tLbl = Instance.new("TextLabel", box)
		tLbl.Position = UDim2.fromOffset(12, 6)
		tLbl.Size = UDim2.new(1, -96, 0, 18)
		tLbl.BackgroundTransparency = 1
		tLbl.Text = titleText
		tLbl.TextColor3 = C.Text
		tLbl.Font = Enum.Font.GothamBold
		tLbl.TextSize = 11
		tLbl.TextXAlignment = Enum.TextXAlignment.Left

		local valBadge = Instance.new("TextLabel", box)
		valBadge.Position = UDim2.new(1, -88, 0, 6)
		valBadge.Size = UDim2.fromOffset(76, 18)
		valBadge.BackgroundColor3 = C.Card
		valBadge.TextColor3 = C.Accent
		valBadge.Font = Enum.Font.GothamBold
		valBadge.TextSize = 11
		Instance.new("UICorner", valBadge).CornerRadius = UDim.new(0, 5)

		local hitZone = Instance.new("TextButton", box)
		hitZone.Position = UDim2.fromOffset(12, 26)
		hitZone.Size = UDim2.new(1, -24, 0, 18)
		hitZone.BackgroundTransparency = 1
		hitZone.Text = ""

		local track = Instance.new("Frame", hitZone)
		track.AnchorPoint = Vector2.new(0, 0.5)
		track.Position = UDim2.fromScale(0, 0.5)
		track.Size = UDim2.new(1, 0, 0, 6)
		track.BackgroundColor3 = C.Border
		track.BorderSizePixel = 0
		Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)

		local fill = Instance.new("Frame", track)
		fill.Size = UDim2.fromScale(0, 1)
		fill.BackgroundColor3 = C.Accent
		fill.BorderSizePixel = 0
		Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)

		local thumb = Instance.new("Frame", track)
		thumb.AnchorPoint = Vector2.new(0.5, 0.5)
		thumb.Position = UDim2.fromScale(0, 0.5)
		thumb.Size = UDim2.fromOffset(14, 14)
		thumb.BackgroundColor3 = Color3.new(1, 1, 1)
		thumb.BorderSizePixel = 0
		Instance.new("UICorner", thumb).CornerRadius = UDim.new(1, 0)
		local thumbStroke = Instance.new("UIStroke", thumb)
		thumbStroke.Color = C.Accent
		thumbStroke.Thickness = 2

		local step = stepVal or 1
		local current = math.clamp(defaultVal or minVal, minVal, maxVal)

		local function SnapValue(raw)
			local snapped = minVal + math.floor(((raw - minVal) / step) + 0.5) * step
			return math.clamp(snapped, minVal, maxVal)
		end

		local function SetSlider(val, fireCb)
			current = SnapValue(val)
			local alpha = (maxVal > minVal) and ((current - minVal) / (maxVal - minVal)) or 0
			fill.Size = UDim2.fromScale(alpha, 1)
			thumb.Position = UDim2.fromScale(alpha, 0.5)
			valBadge.Text = tostring(current) .. (suffix or "")
			if fireCb and type(onChange) == "function" then
				task.spawn(onChange, current)
			end
		end
		SetSlider(current, false)

		local sliding = false
		local function UpdateFromX(screenX)
			local tLeft = track.AbsolutePosition.X
			local tWidth = track.AbsoluteSize.X
			if tWidth > 0 then
				local alpha = math.clamp((screenX - tLeft) / tWidth, 0, 1)
				SetSlider(minVal + (maxVal - minVal) * alpha, true)
			end
		end

		table.insert(Conns, hitZone.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				sliding = true
				bStroke.Color = C.Accent
				UpdateFromX(input.Position.X)
			end
		end))

		table.insert(Conns, UIS.InputChanged:Connect(function(input)
			if sliding and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				UpdateFromX(input.Position.X)
			end
		end))

		table.insert(Conns, UIS.InputEnded:Connect(function(input)
			if sliding and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
				sliding = false
				bStroke.Color = C.Border
			end
		end))

		return {
			Set = function(_, v)
				SetSlider(v, true)
			end,
			Get = function()
				return current
			end,
		}
	end

	-- ========================================================================
	-- 7. SECTION 1: FISHING CONTROL & PIPELINE
	-- ========================================================================
	local ControlBody = CreateCardSection(Host, 1, "1. Fishing Control & Pipeline")

	local TopStatusRow = Instance.new("Frame", ControlBody)
	TopStatusRow.LayoutOrder = 1
	TopStatusRow.Size = UDim2.new(1, 0, 0, 22)
	TopStatusRow.BackgroundTransparency = 1

	local BadgePill = Instance.new("Frame", TopStatusRow)
	BadgePill.Size = UDim2.fromOffset(88, 22)
	BadgePill.BackgroundColor3 = C.Input
	Instance.new("UICorner", BadgePill).CornerRadius = UDim.new(1, 0)
	Instance.new("UIStroke", BadgePill).Color = C.Border

	local BadgeDot = Instance.new("Frame", BadgePill)
	BadgeDot.Size = UDim2.fromOffset(6, 6)
	BadgeDot.Position = UDim2.fromOffset(9, 8)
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

	local PlatformTag = Instance.new("TextLabel", TopStatusRow)
	PlatformTag.Size = UDim2.fromOffset(140, 22)
	PlatformTag.Position = UDim2.new(1, -140, 0, 0)
	PlatformTag.BackgroundTransparency = 1
	PlatformTag.Text = string.upper(ExecutorCaps.Platform) .. " · v21.0"
	PlatformTag.TextColor3 = C.Accent
	PlatformTag.Font = Enum.Font.GothamBold
	PlatformTag.TextSize = 10
	PlatformTag.TextXAlignment = Enum.TextXAlignment.Right

	local TitleLbl = Instance.new("TextLabel", ControlBody)
	TitleLbl.LayoutOrder = 2
	TitleLbl.Size = UDim2.new(1, 0, 0, 18)
	TitleLbl.BackgroundTransparency = 1
	TitleLbl.Text = "Ready to Fish · Set Water Spot First"
	TitleLbl.TextColor3 = C.Text
	TitleLbl.Font = Enum.Font.GothamBold
	TitleLbl.TextSize = 12
	TitleLbl.TextXAlignment = Enum.TextXAlignment.Left

	local StepRow = Instance.new("Frame", ControlBody)
	StepRow.LayoutOrder = 3
	StepRow.Size = UDim2.new(1, 0, 0, 20)
	StepRow.BackgroundTransparency = 1

	local StepNames = { "1. SPOT", "2. CAST", "3. REEL IN", "4. MINI BAR" }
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
	ProgTrack.LayoutOrder = 4
	ProgTrack.Size = UDim2.new(1, 0, 0, 5)
	ProgTrack.BackgroundColor3 = C.Input
	Instance.new("UICorner", ProgTrack).CornerRadius = UDim.new(1, 0)

	local ProgFill = Instance.new("Frame", ProgTrack)
	ProgFill.Size = UDim2.new(0, 0, 1, 0)
	ProgFill.BackgroundColor3 = C.Accent
	Instance.new("UICorner", ProgFill).CornerRadius = UDim.new(1, 0)

	local MasterToggleCtrl = nil
	local StartFishing, StopFishing

	MasterToggleCtrl = CreateInteractiveToggle(
		ControlBody,
		5,
		"Auto Fishing",
		"Run automated 4-step fishing cycle",
		false,
		function(val)
			if val then
				StartFishing()
			else
				StopFishing()
			end
		end
	)

	local MetricGrid = Instance.new("Frame", ControlBody)
	MetricGrid.LayoutOrder = 6
	MetricGrid.Size = UDim2.new(1, 0, 0, 48)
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

	-- ========================================================================
	-- 8. SECTION 2: TARGET SPOT & ACTIVE BAIT SYSTEM
	-- ========================================================================
	local SpotBaitBody = CreateCardSection(Host, 2, "2. Target Spot & Bait System")

	-- Row 1: Target Water Spot
	local SpotRow = Instance.new("Frame", SpotBaitBody)
	SpotRow.LayoutOrder = 1
	SpotRow.Size = UDim2.new(1, 0, 0, 34)
	SpotRow.BackgroundTransparency = 1

	local SpotBox = Instance.new("Frame", SpotRow)
	SpotBox.Size = UDim2.new(1, -152, 1, 0)
	SpotBox.BackgroundColor3 = C.Input
	Instance.new("UICorner", SpotBox).CornerRadius = UDim.new(0, 8)
	Instance.new("UIStroke", SpotBox).Color = C.Border

	local SpotCoordLbl = Instance.new("TextLabel", SpotBox)
	SpotCoordLbl.Size = UDim2.new(1, -18, 1, 0)
	SpotCoordLbl.Position = UDim2.fromOffset(12, 0)
	SpotCoordLbl.BackgroundTransparency = 1
	SpotCoordLbl.Text = "Water Spot: Not Set (Click Set Spot)"
	SpotCoordLbl.TextColor3 = C.Warning
	SpotCoordLbl.Font = Enum.Font.GothamSemibold
	SpotCoordLbl.TextSize = 11
	SpotCoordLbl.TextXAlignment = Enum.TextXAlignment.Left

	local SetSpotBtn = Instance.new("TextButton", SpotRow)
	SetSpotBtn.Size = UDim2.fromOffset(104, 34)
	SetSpotBtn.Position = UDim2.new(1, -144, 0, 0)
	SetSpotBtn.BackgroundColor3 = C.SurfaceHover
	SetSpotBtn.AutoButtonColor = false
	SetSpotBtn.Text = ""
	Instance.new("UICorner", SetSpotBtn).CornerRadius = UDim.new(0, 8)
	local sBtnStroke = Instance.new("UIStroke", SetSpotBtn)
	sBtnStroke.Color = C.Accent
	sBtnStroke.Thickness = 1

	local spotIconWrap = Instance.new("Frame", SetSpotBtn)
	spotIconWrap.Position = UDim2.fromOffset(13, 10)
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
	setSpotTextLbl.Position = UDim2.fromOffset(32, 0)
	setSpotTextLbl.Size = UDim2.new(1, -36, 1, 0)
	setSpotTextLbl.BackgroundTransparency = 1
	setSpotTextLbl.Text = "Set Spot"
	setSpotTextLbl.TextColor3 = C.Text
	setSpotTextLbl.Font = Enum.Font.GothamBold
	setSpotTextLbl.TextSize = 11
	setSpotTextLbl.TextXAlignment = Enum.TextXAlignment.Left

	local MarkerBtn = Instance.new("TextButton", SpotRow)
	MarkerBtn.Size = UDim2.fromOffset(34, 34)
	MarkerBtn.Position = UDim2.new(1, -34, 0, 0)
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

	-- Row 2: Dedicated Real-Time Active Bait Status Card
	local ActiveBaitCard = Instance.new("Frame", SpotBaitBody)
	ActiveBaitCard.LayoutOrder = 2
	ActiveBaitCard.Size = UDim2.new(1, 0, 0, 50)
	ActiveBaitCard.BackgroundColor3 = C.Input
	Instance.new("UICorner", ActiveBaitCard).CornerRadius = UDim.new(0, 8)
	local activeBaitStroke = Instance.new("UIStroke", ActiveBaitCard)
	activeBaitStroke.Color = C.Border
	activeBaitStroke.Thickness = 1

	local abTopCap = Instance.new("TextLabel", ActiveBaitCard)
	abTopCap.Position = UDim2.fromOffset(12, 6)
	abTopCap.Size = UDim2.fromOffset(120, 14)
	abTopCap.BackgroundTransparency = 1
	abTopCap.Text = "ACTIVE BAIT"
	abTopCap.TextColor3 = C.SubText
	abTopCap.Font = Enum.Font.GothamBold
	abTopCap.TextSize = 9
	abTopCap.TextXAlignment = Enum.TextXAlignment.Left

	local abStatusPill = Instance.new("TextLabel", ActiveBaitCard)
	abStatusPill.AnchorPoint = Vector2.new(1, 0)
	abStatusPill.Position = UDim2.new(1, -12, 0, 6)
	abStatusPill.Size = UDim2.fromOffset(82, 16)
	abStatusPill.BackgroundColor3 = C.Card
	abStatusPill.Text = "UNEQUIPPED"
	abStatusPill.TextColor3 = C.Warning
	abStatusPill.Font = Enum.Font.GothamBold
	abStatusPill.TextSize = 9
	Instance.new("UICorner", abStatusPill).CornerRadius = UDim.new(0, 4)

	local abNameLbl = Instance.new("TextLabel", ActiveBaitCard)
	abNameLbl.Position = UDim2.fromOffset(12, 23)
	abNameLbl.Size = UDim2.new(1, -24, 0, 18)
	abNameLbl.BackgroundTransparency = 1
	abNameLbl.Text = "None (No Bait Equipped)"
	abNameLbl.TextColor3 = C.Text
	abNameLbl.Font = Enum.Font.GothamBold
	abNameLbl.TextSize = 11
	abNameLbl.TextTruncate = Enum.TextTruncate.AtEnd
	abNameLbl.TextXAlignment = Enum.TextXAlignment.Left

	-- Row 3: Target Bait Dropdown + Sync Bag Button
	local BaitDropdownWrap = Instance.new("Frame", SpotBaitBody)
	BaitDropdownWrap.LayoutOrder = 3
	BaitDropdownWrap.Size = UDim2.new(1, 0, 0, 36)
	BaitDropdownWrap.AutomaticSize = Enum.AutomaticSize.Y
	BaitDropdownWrap.BackgroundColor3 = C.Input
	Instance.new("UICorner", BaitDropdownWrap).CornerRadius = UDim.new(0, 8)
	Instance.new("UIStroke", BaitDropdownWrap).Color = C.Border

	local BaitHeaderBtn = Instance.new("TextButton", BaitDropdownWrap)
	BaitHeaderBtn.Size = UDim2.new(1, -86, 0, 36)
	BaitHeaderBtn.BackgroundTransparency = 1
	BaitHeaderBtn.Text = ""

	local baitTitleLbl = Instance.new("TextLabel", BaitHeaderBtn)
	baitTitleLbl.Position = UDim2.fromOffset(12, 0)
	baitTitleLbl.Size = UDim2.new(0.38, 0, 1, 0)
	baitTitleLbl.BackgroundTransparency = 1
	baitTitleLbl.Text = "Target Bait"
	baitTitleLbl.TextColor3 = C.Text
	baitTitleLbl.Font = Enum.Font.GothamBold
	baitTitleLbl.TextSize = 11
	baitTitleLbl.TextXAlignment = Enum.TextXAlignment.Left

	local baitSelectedLbl = Instance.new("TextLabel", BaitHeaderBtn)
	baitSelectedLbl.Position = UDim2.new(0.38, 0, 0, 0)
	baitSelectedLbl.Size = UDim2.new(0.62, -8, 1, 0)
	baitSelectedLbl.BackgroundTransparency = 1
	baitSelectedLbl.Text = "Auto (Highest Stock)  v"
	baitSelectedLbl.TextColor3 = C.Accent
	baitSelectedLbl.Font = Enum.Font.GothamBold
	baitSelectedLbl.TextSize = 11
	baitSelectedLbl.TextTruncate = Enum.TextTruncate.AtEnd
	baitSelectedLbl.TextXAlignment = Enum.TextXAlignment.Right

	local SyncNowBtn = Instance.new("TextButton", BaitDropdownWrap)
	SyncNowBtn.Position = UDim2.new(1, -80, 0, 5)
	SyncNowBtn.Size = UDim2.fromOffset(74, 26)
	SyncNowBtn.BackgroundColor3 = C.SurfaceHover
	SyncNowBtn.AutoButtonColor = false
	SyncNowBtn.Text = "Sync Bag"
	SyncNowBtn.TextColor3 = C.Accent
	SyncNowBtn.Font = Enum.Font.GothamBold
	SyncNowBtn.TextSize = 10
	Instance.new("UICorner", SyncNowBtn).CornerRadius = UDim.new(0, 6)
	Instance.new("UIStroke", SyncNowBtn).Color = C.Accent

	local BaitOptionsList = Instance.new("Frame", BaitDropdownWrap)
	BaitOptionsList.Position = UDim2.fromOffset(0, 36)
	BaitOptionsList.Size = UDim2.new(1, 0, 0, 0)
	BaitOptionsList.AutomaticSize = Enum.AutomaticSize.Y
	BaitOptionsList.BackgroundTransparency = 1
	BaitOptionsList.Visible = false

	local baitListPad = Instance.new("UIPadding", BaitOptionsList)
	baitListPad.PaddingLeft = UDim.new(0, 8)
	baitListPad.PaddingRight = UDim.new(0, 8)
	baitListPad.PaddingBottom = UDim.new(0, 8)

	local baitListLayout = Instance.new("UIListLayout", BaitOptionsList)
	baitListLayout.Padding = UDim.new(0, 4)
	baitListLayout.SortOrder = Enum.SortOrder.LayoutOrder

	local baitDropdownOpen = false
	RefreshBaitUI = function(rebuildDropdown)
		-- 1. Update Dedicated Active Bait Card from actual game state
		if ActiveBaitState.IsEquipped and (ActiveBaitState.Count or 0) > 0 then
			abStatusPill.Text = "EQUIPPED"
			abStatusPill.TextColor3 = C.Success
			activeBaitStroke.Color = Color3.fromRGB(46, 120, 74)
			abNameLbl.Text = string.format("%s  ·  Stock: %d (%s)", ActiveBaitState.Name, ActiveBaitState.Count, ActiveBaitState.Source)
			abNameLbl.TextColor3 = C.Text
		elseif ActiveBaitState.IsEquipped and (ActiveBaitState.Count or 0) <= 0 then
			abStatusPill.Text = "DEPLETED"
			abStatusPill.TextColor3 = C.Danger
			activeBaitStroke.Color = C.Danger
			abNameLbl.Text = string.format("%s  ·  0 Remaining", ActiveBaitState.Name)
			abNameLbl.TextColor3 = C.Warning
		else
			abStatusPill.Text = ActiveBaitState.StatusTag or "UNEQUIPPED"
			abStatusPill.TextColor3 = C.Warning
			activeBaitStroke.Color = C.Border
			abNameLbl.Text = "None (No Bait Equipped)"
			abNameLbl.TextColor3 = C.SubText
		end

		-- 2. Update Dropdown Header Label
		local items = BaitInventory.Items
		local activeDisplay = "Auto (Highest Stock)"
		if Config.SelectedBaitKey ~= "AUTO" then
			local foundTarget = false
			for _, it in ipairs(items) do
				if it.key == Config.SelectedBaitKey then
					activeDisplay = string.format("%s (x%d)", it.name, it.count or 0)
					foundTarget = true
					break
				end
			end
			if not foundTarget then
				activeDisplay = "Selected Bait Unavailable"
			end
		elseif #items > 0 then
			local top = items[1]
			for _, it in ipairs(items) do
				if (it.count or 0) > (top.count or 0) then
					top = it
				end
			end
			activeDisplay = string.format("Auto: %s (x%d)", top.name, top.count or 0)
		end
		baitSelectedLbl.Text = activeDisplay .. (baitDropdownOpen and "  ^" or "  v")

		if not rebuildDropdown and not baitDropdownOpen then
			return
		end

		for _, ch in ipairs(BaitOptionsList:GetChildren()) do
			if ch:IsA("TextButton") or ch:IsA("TextLabel") then
				ch:Destroy()
			end
		end

		local function AddDropdownRow(orderIdx, key, labelText, isSelected, baitRef)
			local optBtn = Instance.new("TextButton", BaitOptionsList)
			optBtn.LayoutOrder = orderIdx
			optBtn.Size = UDim2.new(1, 0, 0, 26)
			optBtn.BackgroundColor3 = isSelected and C.AccentDark or C.Card
			optBtn.AutoButtonColor = false
			optBtn.Text = "  " .. labelText
			optBtn.TextColor3 = isSelected and C.Accent or C.Text
			optBtn.Font = isSelected and Enum.Font.GothamBold or Enum.Font.Gotham
			optBtn.TextSize = 11
			optBtn.TextXAlignment = Enum.TextXAlignment.Left
			Instance.new("UICorner", optBtn).CornerRadius = UDim.new(0, 6)

			table.insert(Conns, optBtn.MouseButton1Click:Connect(function()
				Config.SelectedBaitKey = key
				baitDropdownOpen = false
				BaitOptionsList.Visible = false
				if baitRef and Config.AutoEquipBait then
					task.spawn(function()
						local okEq, errEq = PerformRealBaitEquip(baitRef)
						if okEq and Log then
							Log(string.format("Equipped bait: %s (x%d).", baitRef.name, baitRef.count or 0))
						elseif not okEq and Log then
							Log(string.format("Failed to equip %s: %s", baitRef.name, tostring(errEq)), true)
						end
						RefreshBaitUI(false)
					end)
				elseif key == "AUTO" and Config.AutoEquipBait then
					task.spawn(function()
						EnsureBaitReadyForCast()
						RefreshBaitUI(false)
					end)
				else
					RefreshBaitUI(false)
				end
			end))
		end

		AddDropdownRow(1, "AUTO", "Auto Select (Highest Available Stock)", Config.SelectedBaitKey == "AUTO", nil)
		for idx, it in ipairs(items) do
			local eqMark = (ActiveBaitState.Key == it.key and ActiveBaitState.IsEquipped) and " [EQUIPPED]" or ""
			local txt = string.format("%s  ·  Stock: %d (%s)%s", it.name, it.count or 0, it.source, eqMark)
			AddDropdownRow(idx + 1, it.key, txt, Config.SelectedBaitKey == it.key, it)
		end

		if #items == 0 then
			local emptyLbl = Instance.new("TextLabel", BaitOptionsList)
			emptyLbl.LayoutOrder = 2
			emptyLbl.Size = UDim2.new(1, 0, 0, 24)
			emptyLbl.BackgroundTransparency = 1
			emptyLbl.Text = "  No bait detected — open Backpack or place bait in Hotbar, then click Sync Bag"
			emptyLbl.TextColor3 = C.SubText
			emptyLbl.Font = Enum.Font.Gotham
			emptyLbl.TextSize = 10
			emptyLbl.TextXAlignment = Enum.TextXAlignment.Left
		end
	end

	table.insert(Conns, BaitHeaderBtn.MouseButton1Click:Connect(function()
		baitDropdownOpen = not baitDropdownOpen
		BaitOptionsList.Visible = baitDropdownOpen
		if baitDropdownOpen then
			SyncBaitInventory(true)
		end
		RefreshBaitUI(true)
	end))

	-- Row 4 & 5: Interactive Bait Toggles (ON/OFF)
	CreateInteractiveToggle(
		SpotBaitBody,
		4,
		"Auto Equip Bait",
		"Automatically equip selected target bait before casting",
		Config.AutoEquipBait,
		function(v)
			Config.AutoEquipBait = v
			if v then
				EnsureBaitReadyForCast()
				RefreshBaitUI(false)
			end
		end
	)

	CreateInteractiveToggle(
		SpotBaitBody,
		5,
		"Auto Switch Bait",
		"Automatically switch to next available bait when depleted",
		Config.AutoSwitchBait,
		function(v)
			Config.AutoSwitchBait = v
			if v then
				EnsureBaitReadyForCast()
				RefreshBaitUI(false)
			end
		end
	)

	-- ========================================================================
	-- 9. SECTION 3: CAST & MINIGAME CALIBRATION (TOGGLES & DRAGGABLE SLIDERS)
	-- ========================================================================
	local CalibBody = CreateCardSection(Host, 3, "3. Cast & Minigame Calibration")

	CreateInteractiveToggle(
		CalibBody,
		1,
		"Perfect Cast",
		"ON: Auto-release in green zone · OFF: Standard normal cast",
		Config.PerfectCastEnabled,
		function(v)
			Config.PerfectCastEnabled = v
			if Log then
				Log(v and "Cast Mode set to Perfect Cast (ON)." or "Cast Mode set to Normal Cast (OFF).")
			end
		end
	)

	CreateInteractiveToggle(
		CalibBody,
		2,
		"Auto Face Water Spot",
		"Rotate character toward locked water spot before casting",
		Config.AutoFaceSpot,
		function(v)
			Config.AutoFaceSpot = v
		end
	)

	CreateInteractiveSlider(
		CalibBody,
		3,
		"Perfect Cast Hold Fallback",
		300,
		2500,
		25,
		Config.HoldCastMs,
		" ms",
		function(val)
			Config.HoldCastMs = val
		end
	)

	CreateInteractiveSlider(
		CalibBody,
		4,
		"Normal Cast Hold Duration",
		150,
		1200,
		25,
		Config.NormalCastHoldMs,
		" ms",
		function(val)
			Config.NormalCastHoldMs = val
		end
	)

	CreateInteractiveSlider(
		CalibBody,
		5,
		"Perfect Green Zone Target",
		70,
		98,
		1,
		Config.PerfectTargetPct,
		"%",
		function(val)
			Config.PerfectTargetPct = val
			UICache.PowerGreenY = val / 100
		end
	)

	CreateInteractiveSlider(
		CalibBody,
		6,
		"Mini Bar Lead Prediction",
		10,
		200,
		5,
		Config.LeadMs,
		" ms",
		function(val)
			Config.LeadMs = val
		end
	)

	CreateInteractiveSlider(
		CalibBody,
		7,
		"Post-Catch Delay",
		200,
		2500,
		50,
		Config.PostCatchDelayMs,
		" ms",
		function(val)
			Config.PostCatchDelayMs = val
		end
	)

	-- ========================================================================
	-- 10. SECTION 4: LIVE TRACK & CONSOLE (SINGLE ACTIVE PANEL)
	-- ========================================================================
	local ConsoleBody = CreateCardSection(Host, 4, "4. Live Track & Console")

	local DiagGrid = Instance.new("Frame", ConsoleBody)
	DiagGrid.LayoutOrder = 1
	DiagGrid.Size = UDim2.new(1, 0, 0, 52)
	DiagGrid.BackgroundTransparency = 1

	local function MakeDiagCell(colIdx, rowIdx, keyText)
		local cell = Instance.new("Frame", DiagGrid)
		cell.Size = UDim2.new(0.49, 0, 0, 24)
		cell.Position = UDim2.new(colIdx == 1 and 0 or 0.51, 0, 0, rowIdx == 1 and 0 or 28)
		cell.BackgroundColor3 = C.Input
		Instance.new("UICorner", cell).CornerRadius = UDim.new(0, 6)

		local k = Instance.new("TextLabel", cell)
		k.Size = UDim2.fromOffset(78, 24)
		k.Position = UDim2.fromOffset(8, 0)
		k.BackgroundTransparency = 1
		k.Text = keyText
		k.TextColor3 = C.SubText
		k.Font = Enum.Font.GothamSemibold
		k.TextSize = 10
		k.TextXAlignment = Enum.TextXAlignment.Left

		local v = Instance.new("TextLabel", cell)
		v.Size = UDim2.new(1, -92, 0, 24)
		v.Position = UDim2.fromOffset(84, 0)
		v.BackgroundTransparency = 1
		v.Text = "Standby"
		v.TextColor3 = C.Text
		v.Font = Enum.Font.Code
		v.TextSize = 10
		v.TextTruncate = Enum.TextTruncate.AtEnd
		v.TextXAlignment = Enum.TextXAlignment.Right
		return v
	end

	local ValSpot = MakeDiagCell(1, 1, "1. Spot Aim")
	local ValCast = MakeDiagCell(2, 1, "2. Cast Mode")
	local ValBite = MakeDiagCell(1, 2, "3. Reel/Bite")
	local ValMini = MakeDiagCell(2, 2, "4. Mini Bar")

	local SingleConsoleBox = Instance.new("Frame", ConsoleBody)
	SingleConsoleBox.LayoutOrder = 2
	SingleConsoleBox.Size = UDim2.new(1, 0, 0, 28)
	SingleConsoleBox.BackgroundColor3 = C.Input
	Instance.new("UICorner", SingleConsoleBox).CornerRadius = UDim.new(0, 7)
	Instance.new("UIStroke", SingleConsoleBox).Color = C.Border

	local ConsoleLbl = Instance.new("TextLabel", SingleConsoleBox)
	ConsoleLbl.Size = UDim2.new(1, -16, 1, 0)
	ConsoleLbl.Position = UDim2.fromOffset(10, 0)
	ConsoleLbl.BackgroundTransparency = 1
	ConsoleLbl.Text = "[READY] Click 'Set Spot' and select the water area on screen."
	ConsoleLbl.TextColor3 = C.SubText
	ConsoleLbl.Font = Enum.Font.Code
	ConsoleLbl.TextSize = 10
	ConsoleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	ConsoleLbl.TextXAlignment = Enum.TextXAlignment.Left

	Log = function(msg, isWarn)
		local formatted = (isWarn and "[WARN] " or "[LIVE] ") .. tostring(msg)
		if Runtime.LastConsoleMsg == formatted then
			return
		end
		Runtime.LastConsoleMsg = formatted
		ConsoleLbl.Text = formatted
		ConsoleLbl.TextColor3 = isWarn and C.Warning or C.SubText
	end

	local function SetActiveStep(stepNum, headline, badgeText, badgeColor)
		if headline and TitleLbl.Text ~= headline then
			TitleLbl.Text = headline
		end
		if badgeText and BadgeTxt.Text ~= badgeText then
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
		if not force and (now - Runtime.LastUiFlushT) < 0.16 then
			return
		end
		Runtime.LastUiFlushT = now
		if ValSpot.Text ~= Runtime.DiagSpot then
			ValSpot.Text = Runtime.DiagSpot
		end
		if ValCast.Text ~= Runtime.DiagCast then
			ValCast.Text = Runtime.DiagCast
		end
		if ValBite.Text ~= Runtime.DiagBite then
			ValBite.Text = Runtime.DiagBite
		end
		if ValMini.Text ~= Runtime.DiagMini then
			ValMini.Text = Runtime.DiagMini
		end
	end

	-- Initial Bait Inventory Sync & Targeted Event Hooks
	SyncBaitInventory(true)
	RefreshBaitUI(true)

	table.insert(Conns, SyncNowBtn.MouseButton1Click:Connect(function()
		local items = SyncBaitInventory(true)
		RefreshBaitUI(true)
		Log(string.format("Inventory synced: %d bait slot(s) found.", #items))
	end))

	if LocalPlayer then
		local bp = LocalPlayer:FindFirstChild("Backpack")
		if bp then
			table.insert(Conns, bp.ChildAdded:Connect(function()
				SyncBaitInventory(true)
				ScheduleBaitRefresh()
			end))
			table.insert(Conns, bp.ChildRemoved:Connect(function()
				SyncBaitInventory(true)
				ScheduleBaitRefresh()
			end))
		end
		table.insert(Conns, LocalPlayer.CharacterAdded:Connect(function(newChar)
			UICache.PowerMeter = nil
			UICache.PowerFill = nil
			table.insert(Conns, newChar.ChildAdded:Connect(function()
				SyncBaitInventory(true)
				ScheduleBaitRefresh()
			end))
			table.insert(Conns, newChar.ChildRemoved:Connect(function()
				SyncBaitInventory(true)
				ScheduleBaitRefresh()
			end))
		end))
		if LocalPlayer.Character then
			table.insert(Conns, LocalPlayer.Character.ChildAdded:Connect(function()
				SyncBaitInventory(true)
				ScheduleBaitRefresh()
			end))
			table.insert(Conns, LocalPlayer.Character.ChildRemoved:Connect(function()
				SyncBaitInventory(true)
				ScheduleBaitRefresh()
			end))
		end
	end

	-- ========================================================================
	-- 11. PIXEL-ACCURATE SPOT CAST PICKER
	-- ========================================================================
	local function BeginSpotPicker()
		if Runtime.PickingSpot then
			return
		end
		Runtime.PickingSpot = true
		SetActiveStep(1, "Click / Tap Water Area on Screen...", "SET SPOT", C.Accent)
		Log("Click the water spot on screen (ESC or Right-Click to cancel)...")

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
				SetActiveStep(0, "Spot Selection Cancelled", "OFFLINE", C.SubText)
				Log("Water spot selection cancelled.", true)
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
			SpotCoordLbl.Text = string.format("Water Spot: X=%d, Y=%d (Locked)", sx, sy)
			SpotCoordLbl.TextColor3 = C.Success
			Runtime.DiagSpot = string.format("X:%d Y:%d", sx, sy)
			FlushDiagUI(true)
			UpdateReticleVisual()

			FinishPicker(false)
			SetActiveStep(0, "Spot Ready · Turn ON Auto Fishing", "READY", C.Success)
			Log(string.format("Water spot locked at (%d, %d).", sx, sy))
		end)
		table.insert(Conns, pickConn)

		task.delay(15, function()
			if Runtime.PickingSpot then
				FinishPicker(true)
			end
		end)
	end

	-- ========================================================================
	-- 12. CORE 4-STEP FISHING LOOP (SEPARATE PERFECT / NORMAL CAST PIPELINES)
	-- ========================================================================
	local function WaitInterruptible(sec, sid)
		local deadline = os.clock() + sec
		while os.clock() < deadline do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				return false
			end
			Runtime.LastHeartbeatAt = os.clock()
			task.wait(0.05)
		end
		return true
	end

	-- Independent Normal Cast pipeline (no Perfect Cast meter polling)
	local function ExecuteNormalCast(sid, sx, sy, castBtn)
		SetActiveStep(2, "Step 2 · Executing Normal Cast", "STEP 2/4", C.Accent)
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
		local holdSec = math.clamp(Config.NormalCastHoldMs / 1000, 0.12, 1.5)
		local t0 = os.clock()

		while (os.clock() - t0) < holdSec do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				Input.ReleaseAll()
				return false, false
			end
			local elapsed = os.clock() - t0
			Runtime.LastHeartbeatAt = os.clock()
			if (os.clock() - Runtime.LastUiFlushT) >= 0.12 then
				ProgFill.Size = UDim2.new(math.clamp(elapsed / holdSec, 0, 1), 0, 1, 0)
				Runtime.DiagCast = string.format("Normal %dms", Config.NormalCastHoldMs)
				FlushDiagUI(true)
			end
			task.wait(0.03)
		end

		Runtime.CurrentState = States.RELEASE_CAST
		Input.Release("cast")
		ProgFill.Size = UDim2.new(0, 0, 1, 0)

		local confirmDeadline = os.clock() + 1.1
		while os.clock() < confirmDeadline do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				return false, false
			end
			Runtime.LastHeartbeatAt = os.clock()
			local _, rBanner = ScanHUD()
			local mNow = ScanMinigameFast()
			if rBanner or mNow then
				return true, false
			end
			task.wait(0.10)
		end

		return false, false
	end

	-- Dedicated Perfect Cast pipeline with graceful miss handling
	local function ExecutePerfectCast(sid, sx, sy, castBtn)
		SetActiveStep(2, "Step 2 · Charging Perfect Cast", "STEP 2/4", C.Warning)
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
		local fallbackSec = math.clamp(Config.HoldCastMs / 1000, 0.25, 3.0)

		while (os.clock() - t0) < (Config.ChargeMaxMs / 1000) do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				Input.ReleaseAll()
				return false, false
			end

			local now = os.clock()
			Runtime.LastHeartbeatAt = now

			if not meterChecked and (now - t0) >= 0.08 then
				meterChecked = true
				hasPowerBar = ReadPowerBarO1()
			end

			if hasPowerBar then
				local found, ratio, greenZone = ReadPowerBarO1()
				if found then
					local targetZone = math.clamp(Config.PerfectTargetPct / 100, greenZone - 0.04, 0.96)
					if (now - Runtime.LastUiFlushT) >= 0.12 then
						ProgFill.Size = UDim2.new(math.clamp(ratio, 0, 1), 0, 1, 0)
						Runtime.DiagCast = string.format("Meter %.0f%%", ratio * 100)
						FlushDiagUI(true)
					end

					local dt = math.max(now - prevT, 0.001)
					local vel = (ratio - prevRatio) / dt
					if ratio > peakRatio then
						peakRatio = ratio
					end

					local pred = ratio + (vel * (Config.LatencyLeadMs / 1000))
					if (vel > 0.02 and pred >= targetZone) or ratio >= 0.94 or (peakRatio >= 0.85 and ratio < peakRatio - 0.02) then
						break
					end
					prevRatio, prevT = ratio, now
				end
			else
				local elapsed = now - t0
				if (now - Runtime.LastUiFlushT) >= 0.12 then
					ProgFill.Size = UDim2.new(math.clamp(elapsed / fallbackSec, 0, 1), 0, 1, 0)
					Runtime.DiagCast = string.format("Hold %d/%dms", math.floor(elapsed * 1000), Config.HoldCastMs)
					FlushDiagUI(true)
				end
				if elapsed >= fallbackSec then
					break
				end
			end
			task.wait(0.03)
		end

		Runtime.CurrentState = States.RELEASE_CAST
		Input.Release("cast")
		ProgFill.Size = UDim2.new(0, 0, 1, 0)

		local confirmDeadline = os.clock() + 1.1
		local castLanded = false
		local isPerfect = false

		while os.clock() < confirmDeadline do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				return false, false
			end
			Runtime.LastHeartbeatAt = os.clock()
			local _, rBanner = ScanHUD()
			local mNow = ScanMinigameFast()
			if not isPerfect then
				isPerfect = CheckPerfectTextFast()
			end
			if rBanner or mNow then
				castLanded = true
				break
			end
			task.wait(0.10)
		end

		return castLanded, isPerfect
	end

	local function RunFishingLoop(sid)
		while Runtime.Running and Runtime.SessionId == sid do
			local ok, err = pcall(function()
				Runtime.LastHeartbeatAt = os.clock()

				if not Runtime.WindowFocused then
					SetActiveStep(0, "Paused (Game Window Unfocused)", "PAUSED", C.Warning)
					WaitInterruptible(0.35, sid)
					return
				end

				local sx, sy = GetSpotPixel()
				Runtime.DiagSpot = string.format("X:%d Y:%d", sx, sy)
				FlushDiagUI(false)

				local miniAlready = ScanMinigameFast()
				local _, reelAlready = ScanHUD()

				if not miniAlready and not reelAlready then
					-- STEP 1: SYNC BAIT & TARGET WATER SPOT
					Runtime.CurrentState = States.SET_SPOT
					Runtime.StateEnteredAt = os.clock()
					SetActiveStep(1, "Step 1 · Syncing Bait & Aiming Spot", "STEP 1/4", C.Accent)

					EnsureBaitReadyForCast()
					FaceTowardSpot()
					Input.TapSpot(sx, sy, nil)
					if not WaitInterruptible(0.10, sid) then
						return
					end

					-- STEP 2: CAST (BRANCHED BY PERFECT CAST ON/OFF)
					Runtime.CurrentState = States.CAST_HOLD
					Runtime.StateEnteredAt = os.clock()
					local castBtn = ScanHUD()

					local castOk, isPerfect = false, false
					if Config.PerfectCastEnabled then
						castOk, isPerfect = ExecutePerfectCast(sid, sx, sy, castBtn)
					else
						castOk, isPerfect = ExecuteNormalCast(sid, sx, sy, castBtn)
					end

					if not castOk then
						Runtime.DiagCast = "Retry Cast"
						FlushDiagUI(true)
						Log("Bobber did not land in water — retrying cast...", true)
						WaitInterruptible(0.55, sid)
						return
					end

					Stats.TotalCasts = Stats.TotalCasts + 1
					if Config.PerfectCastEnabled then
						if isPerfect then
							Stats.PerfectCount = Stats.PerfectCount + 1
							Runtime.DiagCast = "PERFECT!"
							Log("Perfect Cast achieved!")
						else
							Runtime.DiagCast = "Normal (Missed)"
							Log("Perfect Cast missed (Normal cast landed) — waiting for bite...")
						end
					else
						Runtime.DiagCast = "Normal Cast"
						Log("Normal Cast landed in water.")
					end
					FlushDiagUI(true)
				end

				-- STEP 3: REEL IN (EVENT-DRIVEN BITE DETECTION)
				if not ScanMinigameFast() then
					Runtime.CurrentState = States.WAITING_FOR_BITE
					Runtime.StateEnteredAt = os.clock()
					SetActiveStep(3, "Step 3 · Waiting for Bite (Reel In)", "STEP 3/4", C.Accent)
					Runtime.DiagBite = "Waiting..."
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
						Runtime.LastHeartbeatAt = os.clock()

						if biteFlag or ScanMinigameFast() then
							gotBite = true
							break
						end

						if (os.clock() - waitT0) > 2.5 then
							local _, rBanner = ScanHUD()
							if not rBanner then
								CleanupBite()
								Runtime.DiagBite = "Lost"
								FlushDiagUI(true)
								Log("Reel In banner disappeared — recasting...", true)
								return
							end
						end

						task.wait(0.10)
					end

					CleanupBite()

					if not gotBite then
						Runtime.DiagBite = "Timeout"
						FlushDiagUI(true)
						Log("Bite timed out — recasting...", true)
						return
					end

					Runtime.DiagBite = "BITE!"
					FlushDiagUI(true)
				end

				-- STEP 4: MINI BAR TRACKING
				Runtime.CurrentState = States.MINIGAME_ACTIVE
				Runtime.StateEnteredAt = os.clock()
				SetActiveStep(4, "Step 4 · Tracking Minigame Bar", "STEP 4/4", C.Success)
				Log("Minigame active — tracking target indicator...")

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
					Runtime.LastHeartbeatAt = now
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

						if (now - Runtime.LastUiFlushT) >= 0.16 then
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

					task.wait(0.035)
				end

				Input.Release("minigame")
				Runtime.CurrentState = States.CATCH_CONFIRM
				ProgFill.Size = UDim2.new(1, 0, 1, 0)

				Stats.TotalCatch = Stats.TotalCatch + 1
				Runtime.DiagMini = "Caught (#" .. tostring(Stats.TotalCatch) .. ")"
				FlushDiagUI(true)
				Log("Fish caught! Session total: " .. tostring(Stats.TotalCatch))

				-- Sync bait inventory after catch & switch if depleted
				SyncBaitInventory(true)
				RefreshBaitUI(false)
				EnsureBaitReadyForCast()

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
				Log("Cycle recovered from error: " .. tostring(err), true)
				WaitInterruptible(0.8, sid)
			end

			task.wait(0.05)
		end

		Input.ReleaseAll()
		Runtime.CurrentState = States.STOPPED
		SetActiveStep(0, "Auto Fishing Stopped", "OFFLINE", C.SubText)
	end

	-- ========================================================================
	-- 13. LIFECYCLE CONTROLS, EVENT BINDINGS & WATCHDOG
	-- ========================================================================
	StopFishing = function()
		Runtime.Running = false
		Runtime.SessionId = Runtime.SessionId + 1
		if Runtime.ActiveLoopThread then
			pcall(task.cancel, Runtime.ActiveLoopThread)
			Runtime.ActiveLoopThread = nil
		end
		if Stats.TimerActive then
			Stats.AccumulatedSec = Stats.AccumulatedSec + (os.clock() - Stats.SessionStartT)
			Stats.TimerActive = false
		end
		Input.ReleaseAll()
		ProgFill.Size = UDim2.new(0, 0, 1, 0)
		SetActiveStep(0, "Auto Fishing Stopped", "OFFLINE", C.SubText)
		if MasterToggleCtrl then
			MasterToggleCtrl:Set(false, true)
		end
		Log("Auto Fishing stopped.")
	end

	StartFishing = function()
		if Runtime.Running then
			return
		end
		if not Config.HasSpot then
			if MasterToggleCtrl then
				MasterToggleCtrl:Set(false, true)
			end
			Log("Please set a Water Spot before starting Auto Fishing!", true)
			BeginSpotPicker()
			return
		end

		if Runtime.ActiveLoopThread then
			pcall(task.cancel, Runtime.ActiveLoopThread)
			Runtime.ActiveLoopThread = nil
		end

		Runtime.Running = true
		Runtime.SessionId = Runtime.SessionId + 1
		Runtime.StateEnteredAt = os.clock()
		Runtime.LastHeartbeatAt = os.clock()
		local sid = Runtime.SessionId

		if not Stats.TimerActive then
			Stats.TimerActive = true
			Stats.SessionStartT = os.clock()
		end

		if MasterToggleCtrl then
			MasterToggleCtrl:Set(true, true)
		end
		Log(string.format("Auto Fishing v21.0 started (Perfect Cast: %s).", Config.PerfectCastEnabled and "ON" or "OFF"))
		Runtime.ActiveLoopThread = task.spawn(function()
			RunFishingLoop(sid)
		end)
		table.insert(Threads, Runtime.ActiveLoopThread)
	end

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

	table.insert(Conns, UIS.WindowFocused:Connect(function()
		Runtime.WindowFocused = true
	end))

	table.insert(Conns, UIS.WindowFocusReleased:Connect(function()
		Runtime.WindowFocused = false
		Input.ReleaseAll()
	end))

	-- Lightweight 1Hz Metrics Timer & Stalled-Thread Watchdog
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

			if Runtime.Running and (os.clock() - Runtime.LastHeartbeatAt) > 15 then
				Log("Watchdog detected stalled loop — recovering session...", true)
				Input.ReleaseAll()
				if Runtime.ActiveLoopThread then
					pcall(task.cancel, Runtime.ActiveLoopThread)
					Runtime.ActiveLoopThread = nil
				end
				Runtime.SessionId = Runtime.SessionId + 1
				Runtime.StateEnteredAt = os.clock()
				Runtime.LastHeartbeatAt = os.clock()
				local newSid = Runtime.SessionId
				Runtime.ActiveLoopThread = task.spawn(function()
					RunFishingLoop(newSid)
				end)
				table.insert(Threads, Runtime.ActiveLoopThread)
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
