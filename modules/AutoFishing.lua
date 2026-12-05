-- QUANTUMBLOXHUB Module: Auto Fishing v23.3 (Self-Contained, Spritesheet Slot Sync & Zero-Crash Engine)
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local CoreGui = game:GetService("CoreGui")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local Module = {}

-- ============================================================================
-- BUILT-IN SAFE MAP REGISTRY & PERSISTENT CACHE (ZERO EXTERNAL GITHUB DEPENDENCY)
-- ============================================================================
local MapsLib = {}
local CACHE_FILE = "QUANTUMBLOXHUB_mapcache.json"
local LEGACY_CACHE_FILE = "QUANTUMBLOXHUB_mapcache_v2.json"

local function ReadCacheTable(fileName)
	if type(isfile) ~= "function" or type(readfile) ~= "function" then
		return nil
	end
	local ok, decoded = pcall(function()
		if not isfile(fileName) then
			return nil
		end
		local raw = readfile(fileName)
		return HttpService:JSONDecode(raw)
	end)
	if ok and type(decoded) == "table" then
		return decoded
	end
	return nil
end

local function NormalizeSlotSignature(rawSig)
	if type(rawSig) ~= "string" or rawSig == "" then
		return nil
	end
	return rawSig
end

local function DetectGameTitle()
	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfo(game.PlaceId)
	end)
	if ok and type(info) == "table" and type(info.Name) == "string" then
		return info.Name
	end
	return "Own A World"
end

local function LoadPersistedCache(profile)
	for _, fileName in ipairs({ CACHE_FILE, LEGACY_CACHE_FILE }) do
		local decoded = ReadCacheTable(fileName)
		if decoded then
			local entry = decoded[tostring(game.PlaceId)] or decoded[profile.MapId]
			if type(entry) == "table" then
				pcall(function()
					if type(entry.BaitIconMap) == "table" then
						for sig, meta in pairs(entry.BaitIconMap) do
							if type(meta) == "table" and type(meta.name) == "string" then
								profile.BaitIconMap[tostring(sig)] = meta
							end
						end
					end
					if type(entry.Remotes) == "table" then
						if type(entry.Remotes.EquipBaitPath) == "string" then
							profile.Remotes.EquipBaitPath = entry.Remotes.EquipBaitPath
						end
						if type(entry.Remotes.DiscoveredRemotes) == "table" then
							profile.Remotes.DiscoveredRemotes = entry.Remotes.DiscoveredRemotes
						end
					end
				end)
				return
			end
		end
	end
end

function MapsLib.SavePersistedCache(profile)
	if not profile or type(writefile) ~= "function" then
		return false
	end
	local ok = pcall(function()
		-- Merge legacy cache first so old mappings are preserved, then overlay current file
		local rootData = ReadCacheTable(LEGACY_CACHE_FILE) or {}
		local primary = ReadCacheTable(CACHE_FILE)
		if primary then
			for k, v in pairs(primary) do
				rootData[k] = v
			end
		end

		local payload = {
			MapId = profile.MapId,
			DisplayName = profile.DisplayName,
			PlaceId = game.PlaceId,
			ExpectedPlaceVersion = game.PlaceVersion,
			BaitIconMap = profile.BaitIconMap,
			Remotes = profile.Remotes,
			UpdatedAt = os.time(),
		}

		rootData[tostring(game.PlaceId)] = payload
		rootData[profile.MapId] = payload
		writefile(CACHE_FILE, HttpService:JSONEncode(rootData))
	end)
	return ok
end

function MapsLib.RegisterBaitIcon(profile, rawSig, baitName, sourceTag)
	if not profile or type(baitName) ~= "string" or baitName == "" then
		return false
	end
	local sig = NormalizeSlotSignature(rawSig)
	if not sig then
		return false
	end
	profile.BaitIconMap[sig] = {
		name = baitName,
		source = sourceTag or "User Mapped",
	}
	return true
end

function MapsLib.LookupBaitByIcon(profile, rawSig)
	if not profile or type(profile.BaitIconMap) ~= "table" then
		return nil
	end
	local sig = NormalizeSlotSignature(rawSig)
	if not sig then
		return nil
	end
	return profile.BaitIconMap[sig]
end

function MapsLib.BuildClientMap(placeId)
	local title = DetectGameTitle()
	local profile = {
		MapId = "PLACE_" .. tostring(placeId or game.PlaceId),
		DisplayName = title,
		ActivePlaceId = placeId or game.PlaceId,
		CurrentPlaceVersion = game.PlaceVersion,
		VersionDrifted = false,
		UIHints = {
			HotbarMinY = 0.78,
			HotbarMinX = 0.20,
			HotbarMaxX = 0.80,
		},
		BaitKeywords = {
			"bait", "worm", "shrimp", "minnow", "grub", "leech",
			"lure", "glow worm", "abyssal bait", "magnet bait",
			"cricket", "larva", "prawn", "squid", "krill", "roe", "maggot", "chum",
		},
		NonBaitExclusions = {
			"rod", "pole", "wrench", "lock", "door", "block", "seed",
			"tree", "gem", "coin", "xp", "level", "quest", "shop", "menu", "fist",
		},
		BaitIconMap = {},
		Remotes = {
			EquipBaitPath = nil,
			DiscoveredRemotes = {},
		},
	}
	LoadPersistedCache(profile)
	return profile
end

-- ============================================================================
-- BUILT-IN SAFE READ-ONLY MAP INSPECTOR (NEVER CALLS require() ON GAME MODULES)
-- ============================================================================
local MapInspector = {}

local function StripRichTextGlobal(str)
	local s = tostring(str or "")
	s = string.gsub(s, "<[^>]+>", "")
	s = string.gsub(s, "&amp;", "&")
	return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

-- ============================================================================
-- HUD TEXT LEXICON (multi-keyword fallback so UI text updates don't break sync)
-- All helpers expect an already lowercased, rich-text-stripped string.
-- ============================================================================
local LEX = {
	Cast = { "cast" },
	CastExclude = { "broadcast", "recast" },
	Reel = { "reel" },
	Bite = {
		"click & hold", "click and hold", "hold anywhere",
		"hold to", "reel in", "bite",
	},
	Perfect = { "perfect" },
}

local function MatchesLexicon(lowerTxt, list)
	for _, kw in ipairs(list) do
		if string.find(lowerTxt, kw, 1, true) then
			return true
		end
	end
	return false
end

local function IsCastText(lowerTxt)
	if not MatchesLexicon(lowerTxt, LEX.Cast) then
		return false
	end
	return not MatchesLexicon(lowerTxt, LEX.CastExclude)
end

local function IsReelText(lowerTxt)
	return MatchesLexicon(lowerTxt, LEX.Reel)
end

local function IsBiteText(lowerTxt)
	return MatchesLexicon(lowerTxt, LEX.Bite)
end

local function IsPerfectText(lowerTxt)
	return MatchesLexicon(lowerTxt, LEX.Perfect)
end

local function IsActionPromptText(lowerTxt)
	-- "Hold anywhere / click & hold" style prompts only: these indicate the
	-- minigame is actually active (unlike a persistent "reel in" banner).
	return MatchesLexicon(lowerTxt, { "click & hold", "click and hold", "hold anywhere", "hold to" })
end

function MapInspector.IsBaitName(profile, rawStr)
	local lower = string.lower(StripRichTextGlobal(rawStr))
	if lower == "" or #lower < 3 or #lower > 52 then
		return false
	end
	local exclusions = (profile and profile.NonBaitExclusions) or {}
	for _, bad in ipairs(exclusions) do
		if lower == bad or string.find(lower, " " .. bad, 1, true) or string.find(lower, bad .. " ", 1, true) then
			if not string.find(lower, "bait", 1, true) then
				return false
			end
		end
	end
	local keywords = (profile and profile.BaitKeywords) or { "bait", "worm", "shrimp", "lure" }
	for _, kw in ipairs(keywords) do
		if string.find(lower, kw, 1, true) then
			return true
		end
	end
	return false
end

function MapInspector.ScanReplicatedCatalog(profile)
	if not profile then
		return 0
	end
	local discoveredCount = 0

	pcall(function()
		for _, desc in ipairs(ReplicatedStorage:GetDescendants()) do
			local candidateName = nil
			local candidateImg = nil

			local attrName = desc:GetAttribute("DisplayName") or desc:GetAttribute("ItemName") or desc:GetAttribute("Name")
			if type(attrName) == "string" and MapInspector.IsBaitName(profile, attrName) then
				candidateName = StripRichTextGlobal(attrName)
			elseif MapInspector.IsBaitName(profile, desc.Name) then
				candidateName = StripRichTextGlobal(desc.Name)
			end

			if candidateName then
				local attrImg = desc:GetAttribute("Image") or desc:GetAttribute("Icon") or desc:GetAttribute("ImageId")
				if type(attrImg) == "string" or type(attrImg) == "number" then
					candidateImg = string.match(tostring(attrImg), "(%d+)")
				end
				if not candidateImg then
					for _, ch in ipairs(desc:GetChildren()) do
						if ch:IsA("ImageLabel") or ch:IsA("ImageButton") or ch:IsA("Decal") then
							local tex = ch:IsA("Decal") and ch.Texture or ch.Image
							candidateImg = string.match(tostring(tex or ""), "(%d+)")
							if candidateImg then
								break
							end
						end
					end
				end
				if candidateImg then
					if MapsLib.RegisterBaitIcon(profile, "ID:" .. candidateImg, candidateName, "ReplicatedStorage") then
						discoveredCount = discoveredCount + 1
					end
				end
			end
		end
	end)

	if discoveredCount > 0 then
		MapsLib.SavePersistedCache(profile)
	end
	return discoveredCount
end

function MapInspector.DiscoverGameRemotes(profile)
	local found = {}
	local priorityKeywords = { "bait", "equip", "slot", "hotbar", "inv", "item", "fish", "tool", "select", "use", "action", "net", "event" }

	pcall(function()
		for _, desc in ipairs(ReplicatedStorage:GetDescendants()) do
			if desc:IsA("RemoteEvent") or desc:IsA("RemoteFunction") or desc:IsA("UnreliableRemoteEvent") then
				local fullPath = desc:GetFullName()
				local lowerPath = string.lower(fullPath)
				if not string.find(lowerPath, "defaultchatsystem", 1, true) then
					local score = 0
					for _, kw in ipairs(priorityKeywords) do
						if string.find(lowerPath, kw, 1, true) then
							score = score + 1
						end
					end
					table.insert(found, {
						name = desc.Name,
						className = desc.ClassName,
						path = fullPath,
						score = score,
					})
				end
			end
		end
	end)

	table.sort(found, function(a, b)
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.path < b.path
	end)

	if profile and profile.Remotes then
		profile.Remotes.DiscoveredRemotes = found
		if #found > 0 then
			-- Only auto-bind an equip remote when it is a strong, clearly-named match
			local top = found[1]
			local lowerPath = string.lower(top.path)
			local strong = top.score >= 2
				and (string.find(lowerPath, "bait", 1, true) or string.find(lowerPath, "equip", 1, true))
			if strong then
				profile.Remotes.EquipBaitPath = top.path
			elseif profile.Remotes.EquipBaitPath then
				local cur = string.lower(profile.Remotes.EquipBaitPath)
				if not (string.find(cur, "bait", 1, true) or string.find(cur, "equip", 1, true)) then
					profile.Remotes.EquipBaitPath = nil
				end
			end
		end
		MapsLib.SavePersistedCache(profile)
	end

	return found
end

function MapInspector.ResolveRemoteByPath(fullPath)
	if type(fullPath) ~= "string" or fullPath == "" then
		return nil
	end
	local cur = game
	for segment in string.gmatch(fullPath, "[^%.]+") do
		if segment ~= "game" then
			cur = cur:FindFirstChild(segment)
			if not cur then
				return nil
			end
		end
	end
	if cur and (cur:IsA("RemoteEvent") or cur:IsA("RemoteFunction") or cur:IsA("UnreliableRemoteEvent")) then
		return cur
	end
	return nil
end

-- ============================================================================
-- MAIN MODULE MOUNT
-- ============================================================================
function Module.Mount(container, Theme, rootGui, hub, deps)
	Theme = Theme or {}

	-- Optional external dependencies (database/maps.lua + modules/MapInspector.lua)
	-- loaded by main.lua. Fall back to the embedded copies when absent.
	if type(deps) == "table" then
		if type(deps.MapsLib) == "table" and type(deps.MapsLib.BuildClientMap) == "function" then
			MapsLib = deps.MapsLib
		end
		if type(deps.MapInspector) == "table" and type(deps.MapInspector.IsBaitName) == "function" then
			MapInspector = deps.MapInspector
		end
	end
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

	local MapProfile = MapsLib.BuildClientMap(game.PlaceId)

	-- ========================================================================
	-- 1. CONFIGURATION, STATE MACHINE & VERIFIED BAIT DATA MODELS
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
		PreCastAimTap = true,
		PreferCastButton = false,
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
		CastFailStreak = 0,
		MiniFailStreak = 0,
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
		Items = {}, -- { key, name, count, slotSig, hotbarIndex, guiBtn, slotFrame, countLabel, source, isEquipped }
		UnverifiedSlots = {}, -- { slotSig, shortLabel, quantity, zone, hotbarIndex, slotObj, guiBtn, isEquipped }
		LastScanT = 0,
		InFlight = false,
		SyncScheduled = false,
	}

	local ActiveBaitState = {
		Status = "UNKNOWN",
		BaitName = "Scanning...",
		QuantityText = "N/A",
		DetectionDetail = "Initializing spritesheet & inventory scan...",
		Key = nil,
		Count = 0,
		IsEquipped = false,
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
			while cur and cur ~= game and depth < 16 do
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

	local HOTBAR_KEYCODES = {
		Enum.KeyCode.One,
		Enum.KeyCode.Two,
		Enum.KeyCode.Three,
		Enum.KeyCode.Four,
		Enum.KeyCode.Five,
		Enum.KeyCode.Six,
		Enum.KeyCode.Seven,
		Enum.KeyCode.Eight,
		Enum.KeyCode.Nine,
	}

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

	function Input.PressHotbarKey(slotIdx)
		local kc = HOTBAR_KEYCODES[slotIdx]
		if not kc or not ExecutorCaps.HasVIM then
			return false
		end
		local ok = pcall(function()
			ExecutorCaps.VIM:SendKeyEvent(true, kc, false, game)
			task.wait(0.03)
			ExecutorCaps.VIM:SendKeyEvent(false, kc, false, game)
		end)
		return ok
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
	-- 4. SPRITESHEET-AWARE HOTBAR & INVENTORY BAIT DETECTION ENGINE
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

	local function StripRichText(str)
		return StripRichTextGlobal(str)
	end

	local function CleanText(str)
		return string.lower(StripRichText(str))
	end

	local function IsVerifiedBaitName(rawStr)
		return MapInspector.IsBaitName(MapProfile, rawStr)
	end

	local function ParseStrictStackNumber(txt)
		local clean = CleanText(txt)
		if string.find(clean, "/", 1, true) or string.find(clean, ":", 1, true) or string.find(clean, "%", 1, true) then
			return nil
		end
		local numStr = string.match(clean, "^[x×]?(%d+)$")
		if not numStr then
			return nil
		end
		local val = tonumber(numStr)
		if val and val >= 0 and val <= 999999 then
			return val
		end
		return nil
	end

	-- Computes a unique visual fingerprint even when a game uses a single shared pixel-art spritesheet
	local function BuildImageSignature(imgObj)
		if not imgObj or not (imgObj:IsA("ImageLabel") or imgObj:IsA("ImageButton")) then
			return nil, nil
		end
		local rawImg = tostring(imgObj.Image or "")
		if rawImg == "" then
			return nil, nil
		end
		local digits = string.match(rawImg, "(%d+)") or rawImg
		local sig = "ID:" .. digits
		local short = "#" .. string.sub(digits, -5)

		local rectSize = imgObj.ImageRectSize
		local rectOff = imgObj.ImageRectOffset
		if rectSize.X > 0 or rectSize.Y > 0 or rectOff.X > 0 or rectOff.Y > 0 then
			local rx, ry = math.floor(rectOff.X + 0.5), math.floor(rectOff.Y + 0.5)
			local rw, rh = math.floor(rectSize.X + 0.5), math.floor(rectSize.Y + 0.5)
			sig = sig .. string.format("_R%d_%d_%dx%d", rx, ry, rw, rh)
			short = short .. string.format(" (%d,%d)", rx, ry)
		end

		local c = imgObj.ImageColor3
		if c.R < 0.96 or c.G < 0.96 or c.B < 0.96 then
			local hex = string.format("%02x%02x%02x", math.floor(c.R * 255), math.floor(c.G * 255), math.floor(c.B * 255))
			sig = sig .. "_C" .. hex
		end

		return sig, short
	end

	local function CheckYellowSelectionHighlight(inst)
		if not inst then
			return false
		end
		local function IsHighlightColor(col)
			if typeof(col) ~= "Color3" then
				return false
			end
			-- Yellow/Gold or bright Cyan selection border in Own A World
			local isGold = (col.R > 0.72 and col.G > 0.55 and col.B < 0.45)
			local isCyan = (col.G > 0.72 and col.B > 0.72 and col.R < 0.45)
			return isGold or isCyan
		end

		local stroke = inst:FindFirstChildOfClass("UIStroke")
		if stroke and stroke.Enabled and stroke.Thickness >= 1.5 and IsHighlightColor(stroke.Color) then
			return true
		end
		if inst:IsA("GuiObject") and inst.BackgroundTransparency < 0.65 and IsHighlightColor(inst.BackgroundColor3) then
			return true
		end
		if (inst:IsA("ImageLabel") or inst:IsA("ImageButton")) and inst.ImageTransparency < 0.5 and IsHighlightColor(inst.ImageColor3) then
			return true
		end
		return false
	end

	local function ExtractSlotMetadata(slotObj)
		local verifiedName = nil
		local resolveSource = nil
		local stackCount = nil
		local countLabel = nil
		local isSlotEquipped = false
		local slotSig = nil
		local slotShortLabel = nil
		local hasVisualIcon = false

		if CheckYellowSelectionHighlight(slotObj) then
			isSlotEquipped = true
		end

		if slotObj:IsA("ImageLabel") or slotObj:IsA("ImageButton") then
			local s, sh = BuildImageSignature(slotObj)
			if s then
				slotSig = s
				slotShortLabel = sh
				hasVisualIcon = true
			end
		end

		local function CheckAttributes(inst)
			if not inst then
				return
			end
			local cat = inst:GetAttribute("Category") or inst:GetAttribute("ItemType") or inst:GetAttribute("Type")
			local isBaitCat = (type(cat) == "string" and string.find(string.lower(cat), "bait", 1, true) ~= nil)

			local nameAttrs = { "DisplayName", "ItemName", "Item", "BaitName", "Title", "Tooltip", "Name", "Id", "ItemId" }
			for _, attr in ipairs(nameAttrs) do
				local v = inst:GetAttribute(attr)
				if type(v) == "string" and v ~= "" then
					if isBaitCat or IsVerifiedBaitName(v) then
						verifiedName = StripRichText(v)
						resolveSource = "Attribute"
						break
					end
				end
			end

			local countAttrs = { "Amount", "Count", "Quantity", "Stack", "Qty" }
			for _, attr in ipairs(countAttrs) do
				local v = inst:GetAttribute(attr)
				if type(v) == "number" and v >= 0 then
					stackCount = math.floor(v)
					break
				end
			end

			local eqAttr = inst:GetAttribute("Equipped") or inst:GetAttribute("IsEquipped") or inst:GetAttribute("Selected") or inst:GetAttribute("Active")
			if eqAttr == true then
				isSlotEquipped = true
			end
		end

		CheckAttributes(slotObj)

		if not verifiedName and IsVerifiedBaitName(slotObj.Name) then
			verifiedName = StripRichText(slotObj.Name)
			resolveSource = "Instance Name"
		end

		local bestIconArea = 0
		for _, ch in ipairs(slotObj:GetDescendants()) do
			if not verifiedName then
				CheckAttributes(ch)
			end
			if not verifiedName and IsVerifiedBaitName(ch.Name) then
				verifiedName = StripRichText(ch.Name)
				resolveSource = "Child Name"
			end

			if CheckYellowSelectionHighlight(ch) then
				isSlotEquipped = true
			end

			if (ch:IsA("ImageLabel") or ch:IsA("ImageButton")) and ch.Visible and ch.Image ~= "" then
				local area = ch.AbsoluteSize.X * ch.AbsoluteSize.Y
				local s, sh = BuildImageSignature(ch)
				if s and area >= bestIconArea then
					bestIconArea = area
					slotSig = s
					slotShortLabel = sh
					hasVisualIcon = true
				end
			elseif ch:IsA("ViewportFrame") and ch.Visible then
				hasVisualIcon = true
				if not slotSig then
					slotSig = "VP:" .. ch.Name
					slotShortLabel = "Viewport"
				end
			end

			if ch:IsA("StringValue") and not verifiedName and IsVerifiedBaitName(ch.Value) then
				verifiedName = StripRichText(ch.Value)
				resolveSource = "StringValue"
			elseif ch:IsA("IntValue") or ch:IsA("NumberValue") then
				local nLower = string.lower(ch.Name)
				if (nLower == "amount" or nLower == "count" or nLower == "quantity" or nLower == "stack") and not stackCount then
					stackCount = math.floor(ch.Value)
				end
			elseif ch:IsA("BoolValue") then
				local nLower = string.lower(ch.Name)
				if (nLower == "equipped" or nLower == "isequipped" or nLower == "selected") and ch.Value == true then
					isSlotEquipped = true
				end
			elseif ch:IsA("TextLabel") and ch.Visible and ch.Text ~= "" then
				local rawT = StripRichText(ch.Text)
				local cleanT = string.lower(rawT)
				if cleanT == "equipped" or cleanT == "active" then
					isSlotEquipped = true
				elseif not verifiedName and IsVerifiedBaitName(rawT) then
					verifiedName = rawT
					resolveSource = "UI Label"
				else
					local parsed = ParseStrictStackNumber(rawT)
					if parsed ~= nil and stackCount == nil then
						stackCount = parsed
						countLabel = ch
					end
				end
			end
		end

		if not verifiedName and slotSig and MapProfile and type(MapProfile.BaitIconMap) == "table" then
			local iconMeta = MapProfile.BaitIconMap[slotSig]
			if type(iconMeta) == "table" and type(iconMeta.name) == "string" then
				verifiedName = iconMeta.name
				resolveSource = iconMeta.source or "Mapped Icon"
			end
		end

		return verifiedName, stackCount, countLabel, isSlotEquipped, slotSig, slotShortLabel, hasVisualIcon, resolveSource
	end

	local function DetectActualEquippedBait()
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
						local cnt = tonumber(target:GetAttribute("BaitAmount") or target:GetAttribute("BaitCount") or target:GetAttribute("Amount"))
						return {
							IsEquipped = true,
							Name = StripRichText(val),
							Count = cnt,
							Source = target.Name .. " Attribute",
						}
					end
				end
			end
			return nil
		end)

		if okAttr and attrResult then
			for _, it in ipairs(BaitInventory.Items) do
				if string.find(CleanText(it.name), CleanText(attrResult.Name), 1, true) then
					attrResult.Count = it.count
					attrResult.Key = it.key
					break
				end
			end
			return attrResult
		end

		for _, it in ipairs(BaitInventory.Items) do
			if it.isEquipped then
				return {
					IsEquipped = true,
					Name = it.name,
					Count = it.count,
					Key = it.key,
					Source = it.hotbarIndex and ("Hotbar #" .. tostring(it.hotbarIndex)) or it.source,
				}
			end
		end

		return nil
	end

	local function EvaluateActiveBaitStatus()
		local eqInfo = DetectActualEquippedBait()
		local items = BaitInventory.Items

		if eqInfo and eqInfo.IsEquipped then
			local qty = eqInfo.Count
			if qty ~= nil and qty <= 0 then
				ActiveBaitState.Status = "DEPLETED"
				ActiveBaitState.BaitName = eqInfo.Name
				ActiveBaitState.QuantityText = "0"
				ActiveBaitState.DetectionDetail = "Equipped bait has 0 stock remaining (" .. eqInfo.Source .. ")"
				ActiveBaitState.Key = eqInfo.Key
				ActiveBaitState.Count = 0
				ActiveBaitState.IsEquipped = true
				return
			end

			ActiveBaitState.Status = "EQUIPPED"
			ActiveBaitState.BaitName = eqInfo.Name
			ActiveBaitState.QuantityText = (qty ~= nil) and tostring(qty) or "Active"
			ActiveBaitState.DetectionDetail = "Active in " .. eqInfo.Source
			ActiveBaitState.Key = eqInfo.Key
			ActiveBaitState.Count = qty or 1
			ActiveBaitState.IsEquipped = true
			return
		end

		if #items > 0 then
			local focusItem = nil
			if Config.SelectedBaitKey ~= "AUTO" then
				for _, it in ipairs(items) do
					if it.key == Config.SelectedBaitKey then
						focusItem = it
						break
					end
				end
			end
			if not focusItem then
				for _, it in ipairs(items) do
					if not focusItem or (it.count or 0) > (focusItem.count or 0) then
						focusItem = it
					end
				end
			end

			if focusItem and (focusItem.count or 0) <= 0 then
				ActiveBaitState.Status = "DEPLETED"
				ActiveBaitState.BaitName = focusItem.name
				ActiveBaitState.QuantityText = "0"
				ActiveBaitState.DetectionDetail = "Bait in " .. focusItem.source .. " has 0 stock"
				ActiveBaitState.Key = focusItem.key
				ActiveBaitState.Count = 0
				ActiveBaitState.IsEquipped = false
				return
			end

			ActiveBaitState.Status = "IN INVENTORY"
			ActiveBaitState.BaitName = focusItem.name
			ActiveBaitState.QuantityText = tostring(focusItem.count or 0)
			ActiveBaitState.DetectionDetail = string.format("Ready in %s (Auto-equips before cast)", focusItem.source)
			ActiveBaitState.Key = focusItem.key
			ActiveBaitState.Count = focusItem.count or 0
			ActiveBaitState.IsEquipped = false
			return
		end

		if #BaitInventory.UnverifiedSlots > 0 then
			local topSlot = BaitInventory.UnverifiedSlots[1]
			for _, u in ipairs(BaitInventory.UnverifiedSlots) do
				if u.isEquipped or (u.quantity and u.quantity > 1) then
					topSlot = u
					break
				end
			end
			ActiveBaitState.Status = "UNKNOWN"
			ActiveBaitState.BaitName = string.format("%s %s", topSlot.zone, topSlot.shortLabel or "")
			ActiveBaitState.QuantityText = topSlot.quantity and tostring(topSlot.quantity) or "Slot"
			ActiveBaitState.DetectionDetail = string.format(
				"%d slot(s) found — select bait in hotbar & click 'Bind Active Slot'",
				#BaitInventory.UnverifiedSlots
			)
			ActiveBaitState.Key = nil
			ActiveBaitState.Count = 0
			ActiveBaitState.IsEquipped = false
			return
		end

		ActiveBaitState.Status = "NO BAIT"
		ActiveBaitState.BaitName = "None"
		ActiveBaitState.QuantityText = "0"
		ActiveBaitState.DetectionDetail = "No slots detected — ensure hotbar/inventory is visible and click Sync"
		ActiveBaitState.Key = nil
		ActiveBaitState.Count = 0
		ActiveBaitState.IsEquipped = false
	end

	local BaitUiHooks = setmetatable({}, { __mode = "k" })
	local RefreshBaitUI = nil
	local Log = nil

	local function ScheduleBaitRefresh()
		if BaitInventory.SyncScheduled then
			return
		end
		BaitInventory.SyncScheduled = true
		task.delay(0.15, function()
			BaitInventory.SyncScheduled = false
			if container and container.Parent and RefreshBaitUI then
				RefreshBaitUI(false)
			end
		end)
	end

	local function SyncBaitInventory(force)
		if BaitInventory.InFlight then
			return BaitInventory.Items
		end
		local now = os.clock()
		if not force and (now - BaitInventory.LastScanT) < 1.1 then
			return BaitInventory.Items
		end

		BaitInventory.InFlight = true
		BaitInventory.LastScanT = now

		local foundList = {}
		local seenKeys = {}
		local unverifiedList = {}
		local allDetectedSlots = {}

		local function AddVerifiedBait(key, displayName, count, slotSig, hotbarIdx, guiBtn, slotFrame, countLbl, sourceTag, isEq)
			if seenKeys[key] then
				return
			end
			seenKeys[key] = true
			table.insert(foundList, {
				key = key,
				name = displayName,
				count = count or 1,
				slotSig = slotSig,
				hotbarIndex = hotbarIdx,
				guiBtn = guiBtn,
				slotFrame = slotFrame,
				countLabel = countLbl,
				source = sourceTag,
				isEquipped = isEq == true,
			})

			if countLbl and not BaitUiHooks[countLbl] then
				BaitUiHooks[countLbl] = true
				table.insert(Conns, countLbl:GetPropertyChangedSignal("Text"):Connect(function()
					SyncBaitInventory(true)
					ScheduleBaitRefresh()
				end))
			end
		end

		-- 1. Scan Backpack & Character Tools
		pcall(function()
			local containers = {}
			if LocalPlayer and LocalPlayer:FindFirstChild("Backpack") then
				table.insert(containers, { inst = LocalPlayer.Backpack, tag = "Backpack", eq = false })
			end
			if LocalPlayer and LocalPlayer.Character then
				table.insert(containers, { inst = LocalPlayer.Character, tag = "Character", eq = true })
			end
			for _, entry in ipairs(containers) do
				for _, item in ipairs(entry.inst:GetChildren()) do
					if item:IsA("Tool") and IsVerifiedBaitName(item.Name) then
						local amt = item:GetAttribute("Amount") or item:GetAttribute("Count") or item:GetAttribute("Quantity")
						if not amt then
							local valObj = item:FindFirstChild("Amount") or item:FindFirstChild("Count")
							if valObj and valObj:IsA("ValueBase") then
								amt = tonumber(valObj.Value)
							end
						end
						AddVerifiedBait(
							"tool_" .. item.Name,
							StripRichText(item.Name),
							tonumber(amt) or 1,
							"TOOL:" .. item.Name,
							nil,
							nil,
							nil,
							nil,
							entry.tag,
							entry.eq
						)
					end
				end
			end
		end)

		-- 2. Scan ALL visible PlayerGui square slots (Hotbar & Open Backpack, spritesheet-aware)
		local pg = GetPlayerGui()
		if pg then
			pcall(function()
				local vp = GetViewportSize()
				local minSlotPx = math.max(24, math.floor(vp.Y * 0.028))
				local maxSlotPx = math.max(120, math.floor(vp.Y * 0.14))
				local cellMap = {}

				for _, obj in ipairs(pg:GetDescendants()) do
					if not IsOurHubUI(obj) and obj.Visible and (
						obj:IsA("GuiButton") or obj:IsA("Frame") or obj:IsA("ImageLabel") or obj:IsA("CanvasGroup")
					) then
						local w, h = obj.AbsoluteSize.X, obj.AbsoluteSize.Y
						if w >= minSlotPx and w <= maxSlotPx and h >= minSlotPx and h <= maxSlotPx then
							local aspect = w / math.max(h, 1)
							if aspect >= 0.72 and aspect <= 1.38 and IsVisibleTree(obj) then
								local vName, sCount, cLbl, isEq, slotSig, shortLbl, hasIcon, resSrc = ExtractSlotMetadata(obj)
								if vName or hasIcon then
									local cx = obj.AbsolutePosition.X + w * 0.5
									local cy = obj.AbsolutePosition.Y + h * 0.5
									-- Ignore top-left/top-right HUD icons (above 58% Y)
									if cy >= vp.Y * 0.58 and cx >= vp.X * 0.12 and cx <= vp.X * 0.88 then
										local cellKey = math.floor(cx / 22) .. "_" .. math.floor(cy / 22)
										local btn = obj:IsA("GuiButton") and obj
											or obj:FindFirstAncestorWhichIsA("GuiButton")
											or obj:FindFirstChildWhichIsA("GuiButton")

										local existing = cellMap[cellKey]
										-- Prefer outer container Frame/GuiButton that holds both icon + stack label
										if not existing or (sCount ~= nil and existing.sCount == nil) or (btn and not existing.btn) then
											cellMap[cellKey] = {
												obj = obj,
												btn = btn,
												cx = cx,
												cy = cy,
												w = w,
												h = h,
												vName = vName,
												sCount = sCount,
												cLbl = cLbl,
												isEq = isEq,
												slotSig = slotSig or ("POS_" .. cellKey),
												shortLbl = shortLbl or "Slot",
												resSrc = resSrc,
											}
										end
									end
								end
							end
						end
					end
				end

				for _, slot in pairs(cellMap) do
					table.insert(allDetectedSlots, slot)
				end
			end)
		end

		-- Group detected slots into horizontal rows (Top-most row in bottom half = Hotbar #1..#9)
		table.sort(allDetectedSlots, function(a, b)
			if math.abs(a.cy - b.cy) > 18 then
				return a.cy < b.cy
			end
			return a.cx < b.cx
		end)

		local hotbarRowY = nil
		local vpNow = GetViewportSize()
		local hotbarMinY = (MapProfile and MapProfile.UIHints and MapProfile.UIHints.HotbarMinY) or nil
		if hotbarMinY then
			-- Prefer the topmost row inside the map's hotbar band (UIHints.HotbarMinY)
			for _, slot in ipairs(allDetectedSlots) do
				if slot.cy >= vpNow.Y * hotbarMinY then
					if not hotbarRowY or slot.cy < hotbarRowY then
						hotbarRowY = slot.cy
					end
				end
			end
		end
		if not hotbarRowY and #allDetectedSlots > 0 then
			hotbarRowY = allDetectedSlots[1].cy
		end

		local hotbarCounter = 0
		for _, slot in ipairs(allDetectedSlots) do
			if hotbarRowY and math.abs(slot.cy - hotbarRowY) <= 18 then
				hotbarCounter = hotbarCounter + 1
				slot.hotbarIndex = hotbarCounter
				slot.zone = "Hotbar #" .. tostring(hotbarCounter)
			else
				slot.hotbarIndex = nil
				slot.zone = "Backpack"
			end
		end

		local seenUnverifiedSigs = {}
		for _, slot in ipairs(allDetectedSlots) do
			if slot.vName then
				local sourceTag = slot.zone or slot.resSrc or "UI Slot"
				local key = "ui_" .. string.lower(slot.vName)
				AddVerifiedBait(key, slot.vName, slot.sCount or 1, slot.slotSig, slot.hotbarIndex, slot.btn, slot.obj, slot.cLbl, sourceTag, slot.isEq)
			else
				local dedupKey = (slot.hotbarIndex and ("HB_" .. slot.hotbarIndex) or slot.slotSig)
				if not seenUnverifiedSigs[dedupKey] then
					seenUnverifiedSigs[dedupKey] = true
					table.insert(unverifiedList, {
						slotSig = slot.slotSig,
						shortLabel = slot.shortLbl,
						quantity = slot.sCount,
						zone = slot.zone,
						hotbarIndex = slot.hotbarIndex,
						slotObj = slot.obj,
						guiBtn = slot.btn,
						isEquipped = slot.isEq,
					})
				end
			end
		end

		-- Sort unverified slots: equipped/highlighted first, then Hotbar #1..#9, then Backpack
		table.sort(unverifiedList, function(a, b)
			if a.isEquipped ~= b.isEquipped then
				return a.isEquipped
			end
			local ha = a.hotbarIndex or 99
			local hb = b.hotbarIndex or 99
			if ha ~= hb then
				return ha < hb
			end
			return (a.quantity or 0) > (b.quantity or 0)
		end)

		BaitInventory.Items = foundList
		BaitInventory.UnverifiedSlots = unverifiedList
		EvaluateActiveBaitStatus()

		BaitInventory.InFlight = false
		return foundList
	end

	-- Perform real in-game equip action (Tool -> UI Slot Click -> Hotbar Key -> Bound Remote)
	local function PerformRealBaitEquip(baitItem)
		if not baitItem or (baitItem.count or 0) <= 0 then
			return false, "Bait is depleted or unavailable"
		end
		if Runtime.IsEquippingBait then
			return false, "Bait equip already in progress"
		end

		Runtime.IsEquippingBait = true
		local equippedVerified = false
		local statusMessage = "Activated bait slot"

		local ok, err = pcall(function()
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
						equippedVerified = true
						statusMessage = "Equipped tool into Character"
					end
				end
				return
			end

			if baitItem.slotFrame and baitItem.slotFrame.Parent and IsVisibleTree(baitItem.slotFrame) then
				local pos = baitItem.slotFrame.AbsolutePosition
				local sz = baitItem.slotFrame.AbsoluteSize
				local inset = GetGuiInset()
				Input.TapSpot(pos.X + sz.X * 0.5 + inset.X, pos.Y + sz.Y * 0.5 + inset.Y, baitItem.guiBtn)
				task.wait(0.08)
				equippedVerified = true
				statusMessage = "Clicked " .. tostring(baitItem.source) .. " for " .. baitItem.name
			elseif baitItem.hotbarIndex and baitItem.hotbarIndex >= 1 and baitItem.hotbarIndex <= 9 then
				if Input.PressHotbarKey(baitItem.hotbarIndex) then
					task.wait(0.08)
					equippedVerified = true
					statusMessage = string.format("Pressed Hotbar Key %d for %s", baitItem.hotbarIndex, baitItem.name)
				end
			end

			if MapProfile and MapProfile.Remotes and MapProfile.Remotes.EquipBaitPath then
				local remoteObj = MapInspector.ResolveRemoteByPath(MapProfile.Remotes.EquipBaitPath)
				if remoteObj and remoteObj:IsA("RemoteEvent") then
					pcall(function()
						remoteObj:FireServer(baitItem.name)
					end)
				end
			end

			SyncBaitInventory(true)
		end)

		Runtime.IsEquippingBait = false

		if not ok then
			return false, tostring(err)
		end

		if RefreshBaitUI then
			RefreshBaitUI(false)
		end
		return equippedVerified, statusMessage
	end

	local function EnsureBaitReadyForCast()
		SyncBaitInventory(false)

		if not Config.AutoEquipBait and not Config.AutoSwitchBait then
			return true
		end

		local items = BaitInventory.Items
		if #items == 0 then
			return true
		end

		local targetItem = nil
		if Config.SelectedBaitKey ~= "AUTO" then
			for _, it in ipairs(items) do
				if it.key == Config.SelectedBaitKey then
					targetItem = it
					break
				end
			end
		else
			local bestCount = 0
			for _, it in ipairs(items) do
				if (it.count or 0) > bestCount then
					bestCount = it.count or 0
					targetItem = it
				end
			end
		end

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
						Log(string.format("Auto Switch Bait: switched to %s (Qty: %d).", fallback.name, fallback.count))
					end
				else
					if Log then
						Log("All detected baits are depleted (0 remaining).", true)
					end
					return false
				end
			else
				if Log then
					Log(string.format("Target bait '%s' is depleted (Auto Switch is OFF).", targetItem.name), true)
				end
				return false
			end
		end

		if targetItem and Config.AutoEquipBait then
			local alreadyEq = (ActiveBaitState.Status == "EQUIPPED") and (ActiveBaitState.Key == targetItem.key)
			if not alreadyEq then
				local okEq, msg = PerformRealBaitEquip(targetItem)
				if okEq and Log then
					Log(string.format("Bait ready: %s (Qty: %d).", targetItem.name, targetItem.count or 0))
				elseif not okEq and Log then
					Log("Auto Equip: " .. tostring(msg), true)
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

	local function ScanHUD(force)
		local cOk = UICache.CastBtn and UICache.CastBtn.Parent and IsVisibleTree(UICache.CastBtn)
		local rOk = UICache.ReelBanner and UICache.ReelBanner.Parent and IsVisibleTree(UICache.ReelBanner)
		if cOk and rOk then
			return UICache.CastBtn, UICache.ReelBanner
		end

		local now = os.clock()
		if not force and (now - UICache.LastHudScanT) < 0.75 then
			-- Throttled: return whatever is still valid instead of nil (prevents false "banner lost")
			return (cOk and UICache.CastBtn or nil), (rOk and UICache.ReelBanner or nil)
		end
		UICache.LastHudScanT = now

		local pg = GetPlayerGui()
		if not pg then
			return (cOk and UICache.CastBtn or nil), (rOk and UICache.ReelBanner or nil)
		end

		-- Forced scans search the whole PlayerGui; normal scans prefer the cached fishing HUD
		local scope = (not force and UICache.FishingGui and UICache.FishingGui.Parent) and UICache.FishingGui or pg
		local castBtn, reelBanner = nil, nil

		pcall(function()
			local vp = GetViewportSize()
			for _, desc in ipairs(scope:GetDescendants()) do
				if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and desc.Visible then
					local txt = CleanText(desc.Text)
					if IsCastText(txt) and IsVisibleTree(desc) then
						local btn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
						local cyNorm = (btn.AbsolutePosition.Y + btn.AbsoluteSize.Y * 0.5) / math.max(vp.Y, 1)
						if cyNorm <= 0.85 then
							castBtn = btn
							UICache.FishingGui = btn:FindFirstAncestorWhichIsA("ScreenGui") or UICache.FishingGui
						end
					elseif IsReelText(txt) and IsVisibleTree(desc) then
						reelBanner = desc
						UICache.FishingGui = desc:FindFirstAncestorWhichIsA("ScreenGui") or UICache.FishingGui
					end
				end
			end
		end)

		-- Full scan is authoritative, but keep a still-valid cached value if the
		-- scan could not find it (scope mismatch edge cases)
		UICache.CastBtn = castBtn or (cOk and UICache.CastBtn or nil)
		UICache.ReelBanner = reelBanner or (rOk and UICache.ReelBanner or nil)
		return UICache.CastBtn, UICache.ReelBanner
	end

	local function CheckPerfectTextFast()
		if UICache.PerfectBanner and UICache.PerfectBanner.Parent then
			if UICache.PerfectBanner.Visible and IsVisibleTree(UICache.PerfectBanner) then
				if IsPerfectText(CleanText(UICache.PerfectBanner.Text)) then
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
					if IsPerfectText(CleanText(desc.Text)) and IsVisibleTree(desc) then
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
		local pg = GetPlayerGui()
		if not char and not pg then
			return false, 0, 0.88
		end

		local foundR, foundT = nil, 0.88
		local zoneFound = false
		-- Combined scope: PlayerGui (real HUD location) first, then Character fallback
		local combined = {}
		if pg then
			pcall(function()
				for _, d in ipairs(pg:GetDescendants()) do
					table.insert(combined, d)
				end
			end)
		end
		if char then
			pcall(function()
				for _, d in ipairs(char:GetDescendants()) do
					table.insert(combined, d)
				end
			end)
		end
		pcall(function()
			for _, obj in ipairs(combined) do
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
										zoneFound = true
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

		if foundR ~= nil and UICache.PowerMeter and UICache.PowerFill then
			-- Validate the candidate: accept only if a green target zone exists
			-- or the fill level actually moves (rejects static decorative bars).
			local okV, accepted = pcall(function()
				local meter, fill = UICache.PowerMeter, UICache.PowerFill
				local h = math.max(meter.AbsoluteSize.Y, 1)
				local r1 = math.clamp(fill.AbsoluteSize.Y / h, 0, 1)
				task.wait(0.18)
				if not (meter.Parent and fill.Parent and meter.Visible and fill.Visible) then
					return false
				end
				local r2 = math.clamp(fill.AbsoluteSize.Y / h, 0, 1)
				return zoneFound or math.abs(r2 - r1) > 0.008
			end)
			if okV and accepted then
				local hFinal = math.max(UICache.PowerMeter.AbsoluteSize.Y, 1)
				local ratioFinal = math.clamp(UICache.PowerFill.AbsoluteSize.Y / hFinal, 0, 1)
				return true, ratioFinal, UICache.PowerGreenY
			end
			UICache.PowerMeter = nil
			UICache.PowerFill = nil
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

			-- Prefer an action prompt ("click & hold" / "hold anywhere") over a
			-- persistent "reel in" banner: only the action prompt means the
			-- minigame is actually running (and relaxes the geometry).
			local function findPrompt(matcher)
				for _, desc in ipairs(pg:GetDescendants()) do
					if not IsOurHubUI(desc) and desc:IsA("TextLabel") and desc.Visible then
						local txt = CleanText(desc.Text)
						if matcher(txt) and IsVisibleTree(desc) then
							UICache.FishingGui = desc:FindFirstAncestorWhichIsA("ScreenGui") or UICache.FishingGui
							return desc
						end
					end
				end
				return nil
			end
			promptLbl = findPrompt(IsActionPromptText) or findPrompt(IsBiteText)

			local scope = (promptLbl and promptLbl:FindFirstAncestorWhichIsA("ScreenGui")) or searchScope
			local minCy, maxCy, minOw = 0.58, 0.95, vp.X * 0.22
			if promptLbl and IsActionPromptText(CleanText(promptLbl.Text)) then
				-- Action prompt active: relax geometry so alternate minigame layouts are accepted
				minCy, maxCy, minOw = 0.10, 0.97, vp.X * 0.15
			end

			local candidates = {}
			for _, obj in ipairs(scope:GetDescendants()) do
				if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj ~= promptLbl and obj.Visible then
					local ow, oh = obj.AbsoluteSize.X, obj.AbsoluteSize.Y
					local cy = (obj.AbsolutePosition.Y + oh * 0.5) / math.max(vp.Y, 1)
					if ow >= minOw and oh >= 12 and oh <= 90 and cy >= minCy and cy <= maxCy and IsVisibleTree(obj) then
						table.insert(candidates, obj)
					end
				end
			end

			-- Prefer candidates closest to the action prompt (the minigame track
			-- is normally rendered right around it)
			if promptLbl then
				local pCx = promptLbl.AbsolutePosition.X + promptLbl.AbsoluteSize.X * 0.5
				local pCy = promptLbl.AbsolutePosition.Y + promptLbl.AbsoluteSize.Y * 0.5
				local scored = {}
				for _, c in ipairs(candidates) do
					local cCx = c.AbsolutePosition.X + c.AbsoluteSize.X * 0.5
					local cCy = c.AbsolutePosition.Y + c.AbsoluteSize.Y * 0.5
					table.insert(scored, {
						obj = c,
						dist = (cCx - pCx) * (cCx - pCx) + (cCy - pCy) * (cCy - pCy),
					})
				end
				table.sort(scored, function(a, b)
					return a.dist < b.dist
				end)
				candidates = {}
				for _, s in ipairs(scored) do
					table.insert(candidates, s.obj)
				end
			end

			-- Try each candidate track until one yields both a line and a bar
			for _, foundTrack in ipairs(candidates) do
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
			end -- candidates loop

			return false, 0.5, 0.5, 0.2, 0
		end)

		if ok then
			return active, lineNorm, barNorm, barWidthNorm, progNorm
		end
		return false, 0.5, 0.5, 0.2, 0
	end

	-- ========================================================================
	-- 6. UI COMPONENTS (TOGGLES, SLIDERS & CARDS)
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
	PlatformTag.Size = UDim2.fromOffset(200, 22)
	PlatformTag.Position = UDim2.new(1, -200, 0, 0)
	PlatformTag.BackgroundTransparency = 1
	PlatformTag.Text = string.format("%s · v23.3 · Build %d", string.upper(ExecutorCaps.Platform), game.PlaceVersion)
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
	-- 8. SECTION 2: TARGET SPOT & MAP-SYNCED BAIT SYSTEM
	-- ========================================================================
	local SpotBaitBody = CreateCardSection(Host, 2, "2. Target Spot & Bait System")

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

	-- Active Bait Status Card
	local ActiveBaitCard = Instance.new("Frame", SpotBaitBody)
	ActiveBaitCard.LayoutOrder = 2
	ActiveBaitCard.Size = UDim2.new(1, 0, 0, 78)
	ActiveBaitCard.BackgroundColor3 = C.Input
	Instance.new("UICorner", ActiveBaitCard).CornerRadius = UDim.new(0, 8)
	local activeBaitStroke = Instance.new("UIStroke", ActiveBaitCard)
	activeBaitStroke.Color = C.Border
	activeBaitStroke.Thickness = 1

	local abHeader = Instance.new("TextLabel", ActiveBaitCard)
	abHeader.Position = UDim2.fromOffset(12, 7)
	abHeader.Size = UDim2.fromOffset(130, 15)
	abHeader.BackgroundTransparency = 1
	abHeader.Text = "ACTIVE BAIT STATUS"
	abHeader.TextColor3 = C.SubText
	abHeader.Font = Enum.Font.GothamBold
	abHeader.TextSize = 9
	abHeader.TextXAlignment = Enum.TextXAlignment.Left

	local abEquipBadge = Instance.new("TextLabel", ActiveBaitCard)
	abEquipBadge.AnchorPoint = Vector2.new(1, 0)
	abEquipBadge.Position = UDim2.new(1, -12, 0, 6)
	abEquipBadge.Size = UDim2.fromOffset(96, 17)
	abEquipBadge.BackgroundColor3 = C.Card
	abEquipBadge.Text = "UNKNOWN"
	abEquipBadge.TextColor3 = C.Warning
	abEquipBadge.Font = Enum.Font.GothamBold
	abEquipBadge.TextSize = 9
	Instance.new("UICorner", abEquipBadge).CornerRadius = UDim.new(0, 5)

	local abNameRow = Instance.new("TextLabel", ActiveBaitCard)
	abNameRow.Position = UDim2.fromOffset(12, 25)
	abNameRow.Size = UDim2.new(0.68, -12, 0, 17)
	abNameRow.BackgroundTransparency = 1
	abNameRow.Text = "Bait Name: Scanning..."
	abNameRow.TextColor3 = C.Text
	abNameRow.Font = Enum.Font.GothamBold
	abNameRow.TextSize = 11
	abNameRow.TextTruncate = Enum.TextTruncate.AtEnd
	abNameRow.TextXAlignment = Enum.TextXAlignment.Left

	local abQtyRow = Instance.new("TextLabel", ActiveBaitCard)
	abQtyRow.Position = UDim2.new(0.68, 0, 0, 25)
	abQtyRow.Size = UDim2.new(0.32, -12, 0, 17)
	abQtyRow.BackgroundTransparency = 1
	abQtyRow.Text = "Qty: N/A"
	abQtyRow.TextColor3 = C.Accent
	abQtyRow.Font = Enum.Font.GothamBold
	abQtyRow.TextSize = 11
	abQtyRow.TextXAlignment = Enum.TextXAlignment.Right

	local abDiv = Instance.new("Frame", ActiveBaitCard)
	abDiv.Position = UDim2.fromOffset(12, 47)
	abDiv.Size = UDim2.new(1, -24, 0, 1)
	abDiv.BackgroundColor3 = C.Border
	abDiv.BorderSizePixel = 0

	local abDetectRow = Instance.new("TextLabel", ActiveBaitCard)
	abDetectRow.Position = UDim2.fromOffset(12, 52)
	abDetectRow.Size = UDim2.new(1, -24, 0, 18)
	abDetectRow.BackgroundTransparency = 1
	abDetectRow.Text = "Detection: Initializing spritesheet & inventory scan..."
	abDetectRow.TextColor3 = C.SubText
	abDetectRow.Font = Enum.Font.Gotham
	abDetectRow.TextSize = 10
	abDetectRow.TextTruncate = Enum.TextTruncate.AtEnd
	abDetectRow.TextXAlignment = Enum.TextXAlignment.Left

	-- Target Bait Dropdown + Sync Bait Button
	local TargetBaitRow = Instance.new("Frame", SpotBaitBody)
	TargetBaitRow.LayoutOrder = 3
	TargetBaitRow.Size = UDim2.new(1, 0, 0, 36)
	TargetBaitRow.AutomaticSize = Enum.AutomaticSize.Y
	TargetBaitRow.BackgroundTransparency = 1

	local TargetBaitBox = Instance.new("Frame", TargetBaitRow)
	TargetBaitBox.Size = UDim2.new(1, -96, 0, 36)
	TargetBaitBox.AutomaticSize = Enum.AutomaticSize.Y
	TargetBaitBox.BackgroundColor3 = C.Input
	Instance.new("UICorner", TargetBaitBox).CornerRadius = UDim.new(0, 8)
	local tbStroke = Instance.new("UIStroke", TargetBaitBox)
	tbStroke.Color = C.Border
	tbStroke.Thickness = 1

	local BaitHeaderBtn = Instance.new("TextButton", TargetBaitBox)
	BaitHeaderBtn.Size = UDim2.new(1, 0, 0, 36)
	BaitHeaderBtn.BackgroundTransparency = 1
	BaitHeaderBtn.Text = ""

	local baitTitleLbl = Instance.new("TextLabel", BaitHeaderBtn)
	baitTitleLbl.Position = UDim2.fromOffset(12, 0)
	baitTitleLbl.Size = UDim2.fromOffset(76, 36)
	baitTitleLbl.BackgroundTransparency = 1
	baitTitleLbl.Text = "Target Bait"
	baitTitleLbl.TextColor3 = C.Text
	baitTitleLbl.Font = Enum.Font.GothamBold
	baitTitleLbl.TextSize = 11
	baitTitleLbl.TextXAlignment = Enum.TextXAlignment.Left

	local baitSelectedLbl = Instance.new("TextLabel", BaitHeaderBtn)
	baitSelectedLbl.Position = UDim2.fromOffset(90, 0)
	baitSelectedLbl.Size = UDim2.new(1, -102, 0, 36)
	baitSelectedLbl.BackgroundTransparency = 1
	baitSelectedLbl.Text = "Auto (Highest Stock)  v"
	baitSelectedLbl.TextColor3 = C.Accent
	baitSelectedLbl.Font = Enum.Font.GothamBold
	baitSelectedLbl.TextSize = 11
	baitSelectedLbl.TextTruncate = Enum.TextTruncate.AtEnd
	baitSelectedLbl.TextXAlignment = Enum.TextXAlignment.Right

	local SyncNowBtn = Instance.new("TextButton", TargetBaitRow)
	SyncNowBtn.Position = UDim2.new(1, -88, 0, 0)
	SyncNowBtn.Size = UDim2.fromOffset(88, 36)
	SyncNowBtn.BackgroundColor3 = C.SurfaceHover
	SyncNowBtn.AutoButtonColor = false
	SyncNowBtn.Text = "Sync Bait"
	SyncNowBtn.TextColor3 = C.Accent
	SyncNowBtn.Font = Enum.Font.GothamBold
	SyncNowBtn.TextSize = 11
	Instance.new("UICorner", SyncNowBtn).CornerRadius = UDim.new(0, 8)
	local syncStroke = Instance.new("UIStroke", SyncNowBtn)
	syncStroke.Color = C.Accent
	syncStroke.Thickness = 1

	local BaitOptionsList = Instance.new("Frame", TargetBaitBox)
	BaitOptionsList.Position = UDim2.fromOffset(0, 36)
	BaitOptionsList.Size = UDim2.new(1, 0, 0, 0)
	BaitOptionsList.AutomaticSize = Enum.AutomaticSize.Y
	BaitOptionsList.BackgroundTransparency = 1
	BaitOptionsList.Visible = false

	local baitListPad = Instance.new("UIPadding", BaitOptionsList)
	baitListPad.PaddingTop = UDim.new(0, 4)
	baitListPad.PaddingLeft = UDim.new(0, 8)
	baitListPad.PaddingRight = UDim.new(0, 8)
	baitListPad.PaddingBottom = UDim.new(0, 8)

	local baitListLayout = Instance.new("UIListLayout", BaitOptionsList)
	baitListLayout.Padding = UDim.new(0, 4)
	baitListLayout.SortOrder = Enum.SortOrder.LayoutOrder

	local STATUS_COLORS = {
		["EQUIPPED"] = C.Success,
		["IN INVENTORY"] = C.Accent,
		["UNEQUIPPED"] = C.Warning,
		["DEPLETED"] = C.Danger,
		["NO BAIT"] = C.SubText,
		["UNKNOWN"] = C.Warning,
	}

	local baitDropdownOpen = false
	RefreshBaitUI = function(rebuildDropdown)
		local st = ActiveBaitState.Status or "UNKNOWN"
		local badgeCol = STATUS_COLORS[st] or C.Warning

		abEquipBadge.Text = st
		abEquipBadge.TextColor3 = badgeCol
		activeBaitStroke.Color = (st == "EQUIPPED" or st == "IN INVENTORY") and Color3.fromRGB(48, 84, 130) or C.Border

		abNameRow.Text = "Bait Name: " .. tostring(ActiveBaitState.BaitName)
		abNameRow.TextColor3 = (st == "NO BAIT" or st == "UNKNOWN") and C.SubText or C.Text

		abQtyRow.Text = "Qty: " .. tostring(ActiveBaitState.QuantityText)
		abQtyRow.TextColor3 = (st == "DEPLETED") and C.Danger or C.Accent

		abDetectRow.Text = "Detection: " .. tostring(ActiveBaitState.DetectionDetail)

		local items = BaitInventory.Items
		local activeDisplay = "Auto (Highest Stock)"
		if Config.SelectedBaitKey ~= "AUTO" then
			local foundTarget = false
			for _, it in ipairs(items) do
				if it.key == Config.SelectedBaitKey then
					activeDisplay = string.format("%s (Qty: %d)", it.name, it.count or 0)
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
			activeDisplay = string.format("Auto: %s (Qty: %d)", top.name, top.count or 0)
		elseif #BaitInventory.UnverifiedSlots > 0 then
			activeDisplay = "Auto (Bind Bait Slot Below)"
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
			optBtn.TextTruncate = Enum.TextTruncate.AtEnd
			optBtn.TextXAlignment = Enum.TextXAlignment.Left
			Instance.new("UICorner", optBtn).CornerRadius = UDim.new(0, 6)

			table.insert(Conns, optBtn.MouseButton1Click:Connect(function()
				Config.SelectedBaitKey = key
				baitDropdownOpen = false
				BaitOptionsList.Visible = false
				tbStroke.Color = C.Border
				EvaluateActiveBaitStatus()
				if baitRef and Config.AutoEquipBait then
					task.spawn(function()
						local okEq, msgEq = PerformRealBaitEquip(baitRef)
						if okEq and Log then
							Log(string.format("Selected & activated: %s (Qty: %d).", baitRef.name, baitRef.count or 0))
						elseif not okEq and Log then
							Log(string.format("Selected %s — %s", baitRef.name, tostring(msgEq)), true)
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

		AddDropdownRow(1, "AUTO", "Auto (Highest Stock)", Config.SelectedBaitKey == "AUTO", nil)
		for idx, it in ipairs(items) do
			local tag = (ActiveBaitState.Status == "EQUIPPED" and ActiveBaitState.Key == it.key) and " [EQUIPPED]" or " [IN INVENTORY]"
			local txt = string.format("%s  ·  Qty: %d  ·  %s%s", it.name, it.count or 0, it.source, tag)
			AddDropdownRow(idx + 1, it.key, txt, Config.SelectedBaitKey == it.key, it)
		end

		if #items == 0 then
			local emptyLbl = Instance.new("TextLabel", BaitOptionsList)
			emptyLbl.LayoutOrder = 2
			emptyLbl.Size = UDim2.new(1, 0, 0, 28)
			emptyLbl.BackgroundTransparency = 1
			emptyLbl.TextWrapped = true
			emptyLbl.Text = "  Click your bait in the hotbar (81) and press 'Bind Active Slot' in Section 3."
			emptyLbl.TextColor3 = C.SubText
			emptyLbl.Font = Enum.Font.Gotham
			emptyLbl.TextSize = 10
			emptyLbl.TextXAlignment = Enum.TextXAlignment.Left
		end
	end

	table.insert(Conns, BaitHeaderBtn.MouseButton1Click:Connect(function()
		baitDropdownOpen = not baitDropdownOpen
		BaitOptionsList.Visible = baitDropdownOpen
		tbStroke.Color = baitDropdownOpen and C.Accent or C.Border
		if baitDropdownOpen then
			SyncBaitInventory(true)
		end
		RefreshBaitUI(true)
	end))

	CreateInteractiveToggle(
		SpotBaitBody,
		4,
		"Auto Equip Bait",
		"Equip verified target bait via UI slot, hotbar key, or remote before casting",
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
	-- 9. SECTION 3: MAP MECHANISM CALIBRATION (1-CLICK HOTBAR SLOT BINDER)
	-- ========================================================================
	local MapCalibBody = CreateCardSection(Host, 3, "3. Map Mechanism Calibration (Hotbar & Remote Sync)")

	local MapMetaRow = Instance.new("Frame", MapCalibBody)
	MapMetaRow.LayoutOrder = 1
	MapMetaRow.Size = UDim2.new(1, 0, 0, 28)
	MapMetaRow.BackgroundColor3 = C.Input
	Instance.new("UICorner", MapMetaRow).CornerRadius = UDim.new(0, 8)
	Instance.new("UIStroke", MapMetaRow).Color = C.Border

	local MapMetaLbl = Instance.new("TextLabel", MapMetaRow)
	MapMetaLbl.Position = UDim2.fromOffset(12, 0)
	MapMetaLbl.Size = UDim2.new(1, -24, 1, 0)
	MapMetaLbl.BackgroundTransparency = 1
	MapMetaLbl.TextColor3 = C.SubText
	MapMetaLbl.Font = Enum.Font.GothamSemibold
	MapMetaLbl.TextSize = 10
	MapMetaLbl.TextTruncate = Enum.TextTruncate.AtEnd
	MapMetaLbl.TextXAlignment = Enum.TextXAlignment.Left

	local function RefreshMapCalibrationStatus()
		local iconCount = 0
		if MapProfile and type(MapProfile.BaitIconMap) == "table" then
			for _ in pairs(MapProfile.BaitIconMap) do
				iconCount = iconCount + 1
			end
		end
		local remCount = (MapProfile and MapProfile.Remotes and MapProfile.Remotes.DiscoveredRemotes) and #MapProfile.Remotes.DiscoveredRemotes or 0
		MapMetaLbl.Text = string.format(
			"Map: %s  ·  Mapped Baits: %d  ·  Game Remotes: %d",
			tostring(MapProfile.DisplayName or "Own A World"),
			iconCount,
			remCount
		)
	end
	RefreshMapCalibrationStatus()

	local CalibBtnRow = Instance.new("Frame", MapCalibBody)
	CalibBtnRow.LayoutOrder = 2
	CalibBtnRow.Size = UDim2.new(1, 0, 0, 32)
	CalibBtnRow.BackgroundTransparency = 1

	local BindActiveSlotBtn = Instance.new("TextButton", CalibBtnRow)
	BindActiveSlotBtn.Size = UDim2.new(0.49, 0, 1, 0)
	BindActiveSlotBtn.Position = UDim2.new(0, 0, 0, 0)
	BindActiveSlotBtn.BackgroundColor3 = C.AccentDark
	BindActiveSlotBtn.AutoButtonColor = false
	BindActiveSlotBtn.Text = "Bind Active Slot"
	BindActiveSlotBtn.TextColor3 = C.Accent
	BindActiveSlotBtn.Font = Enum.Font.GothamBold
	BindActiveSlotBtn.TextSize = 11
	Instance.new("UICorner", BindActiveSlotBtn).CornerRadius = UDim.new(0, 8)
	Instance.new("UIStroke", BindActiveSlotBtn).Color = C.Accent

	local DiscoverRemotesBtn = Instance.new("TextButton", CalibBtnRow)
	DiscoverRemotesBtn.Size = UDim2.new(0.49, 0, 1, 0)
	DiscoverRemotesBtn.Position = UDim2.new(0.51, 0, 0, 0)
	DiscoverRemotesBtn.BackgroundColor3 = C.Input
	DiscoverRemotesBtn.AutoButtonColor = false
	DiscoverRemotesBtn.Text = "Scan Game Remotes"
	DiscoverRemotesBtn.TextColor3 = C.Text
	DiscoverRemotesBtn.Font = Enum.Font.GothamBold
	DiscoverRemotesBtn.TextSize = 11
	Instance.new("UICorner", DiscoverRemotesBtn).CornerRadius = UDim.new(0, 8)
	local discRemoteStroke = Instance.new("UIStroke", DiscoverRemotesBtn)
	discRemoteStroke.Color = C.Border
	discRemoteStroke.Thickness = 1

	local SlotBinderWrap = Instance.new("Frame", MapCalibBody)
	SlotBinderWrap.LayoutOrder = 3
	SlotBinderWrap.Size = UDim2.new(1, 0, 0, 0)
	SlotBinderWrap.AutomaticSize = Enum.AutomaticSize.Y
	SlotBinderWrap.BackgroundTransparency = 1

	local slotBinderLayout = Instance.new("UIListLayout", SlotBinderWrap)
	slotBinderLayout.Padding = UDim.new(0, 5)
	slotBinderLayout.SortOrder = Enum.SortOrder.LayoutOrder

	local RebuildUnmappedSlotBinder
	local function RegisterSlotAsBait(slot)
		if not slot then
			return
		end
		local qtyPart = slot.quantity and (" (" .. tostring(slot.quantity) .. ")") or ""
		local mappedName = string.format("%s Bait%s", slot.zone or "Hotbar", qtyPart)
		MapsLib.RegisterBaitIcon(MapProfile, slot.slotSig, mappedName, slot.zone or "User Mapped")
		MapsLib.SavePersistedCache(MapProfile)
		SyncBaitInventory(true)
		RefreshBaitUI(true)
		RefreshMapCalibrationStatus()
		if RebuildUnmappedSlotBinder then
			RebuildUnmappedSlotBinder()
		end
		if Log then
			Log(string.format("Registered %s -> %s (Saved permanently).", tostring(slot.zone), mappedName))
		end
	end

	RebuildUnmappedSlotBinder = function()
		for _, ch in ipairs(SlotBinderWrap:GetChildren()) do
			if ch:IsA("Frame") then
				ch:Destroy()
			end
		end

		local unmapped = BaitInventory.UnverifiedSlots
		if #unmapped == 0 then
			return
		end

		for idx, slot in ipairs(unmapped) do
			if idx > 6 then
				break
			end
			local row = Instance.new("Frame", SlotBinderWrap)
			row.LayoutOrder = idx
			row.Size = UDim2.new(1, 0, 0, 30)
			row.BackgroundColor3 = C.Input
			Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)
			local rowStroke = Instance.new("UIStroke", row)
			rowStroke.Color = slot.isEquipped and C.Success or C.Border

			local qtyTxt = slot.quantity and (" · Qty: " .. tostring(slot.quantity)) or ""
			local eqTxt = slot.isEquipped and " [ACTIVE]" or ""
			local lbl = Instance.new("TextLabel", row)
			lbl.Position = UDim2.fromOffset(10, 0)
			lbl.Size = UDim2.new(1, -118, 1, 0)
			lbl.BackgroundTransparency = 1
			lbl.Text = string.format("%s · %s%s%s", tostring(slot.zone), tostring(slot.shortLabel), qtyTxt, eqTxt)
			lbl.TextColor3 = slot.isEquipped and C.Success or C.SubText
			lbl.Font = Enum.Font.Code
			lbl.TextSize = 10
			lbl.TextTruncate = Enum.TextTruncate.AtEnd
			lbl.TextXAlignment = Enum.TextXAlignment.Left

			local bindBtn = Instance.new("TextButton", row)
			bindBtn.AnchorPoint = Vector2.new(1, 0.5)
			bindBtn.Position = UDim2.new(1, -6, 0.5, 0)
			bindBtn.Size = UDim2.fromOffset(102, 22)
			bindBtn.BackgroundColor3 = C.AccentDark
			bindBtn.AutoButtonColor = false
			bindBtn.Text = "Map as Bait"
			bindBtn.TextColor3 = C.Accent
			bindBtn.Font = Enum.Font.GothamBold
			bindBtn.TextSize = 10
			Instance.new("UICorner", bindBtn).CornerRadius = UDim.new(0, 5)

			table.insert(Conns, bindBtn.MouseButton1Click:Connect(function()
				RegisterSlotAsBait(slot)
			end))
		end
	end

	table.insert(Conns, BindActiveSlotBtn.MouseButton1Click:Connect(function()
		SyncBaitInventory(true)
		local targetSlot = nil
		for _, slot in ipairs(BaitInventory.UnverifiedSlots) do
			if slot.isEquipped then
				targetSlot = slot
				break
			end
		end
		if not targetSlot then
			for _, slot in ipairs(BaitInventory.UnverifiedSlots) do
				if slot.hotbarIndex and (slot.quantity or 0) > 1 then
					targetSlot = slot
					break
				end
			end
		end
		if not targetSlot then
			targetSlot = BaitInventory.UnverifiedSlots[1]
		end

		if targetSlot then
			RegisterSlotAsBait(targetSlot)
		else
			if Log then
				Log("No unmapped hotbar slots detected — click Sync Bait first.", true)
			end
		end
	end))

	table.insert(Conns, DiscoverRemotesBtn.MouseButton1Click:Connect(function()
		local list = MapInspector.DiscoverGameRemotes(MapProfile, MapsLib)
		RefreshMapCalibrationStatus()
		if #list > 0 then
			Log(string.format("Discovered %d game remote(s) safely (Top: %s).", #list, list[1].name))
		else
			Log("No RemoteEvents exposed in ReplicatedStorage.", true)
		end
	end))

	-- ========================================================================
	-- 10. SECTION 4: CAST & MINIGAME CALIBRATION (TOGGLES & DRAGGABLE SLIDERS)
	-- ========================================================================
	local CalibBody = CreateCardSection(Host, 4, "4. Cast & Minigame Calibration")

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

	CreateInteractiveToggle(
		CalibBody,
		8,
		"Pre-Cast Aim Tap",
		"Click the water spot once before charging the cast (disable if the rod double-acts)",
		Config.PreCastAimTap,
		function(v)
			Config.PreCastAimTap = v
		end
	)

	CreateInteractiveToggle(
		CalibBody,
		9,
		"Prefer Cast Button Input",
		"Press the on-screen Cast button instead of holding at the spot (use if casts never confirm)",
		Config.PreferCastButton,
		function(v)
			Config.PreferCastButton = v
			if Log then
				Log(v and "Cast input target: on-screen Cast button." or "Cast input target: hold at spot.")
			end
		end
	)

	-- ========================================================================
	-- 11. SECTION 5: LIVE TRACK & CONSOLE (SINGLE ACTIVE PANEL)
	-- ========================================================================
	local ConsoleBody = CreateCardSection(Host, 5, "5. Live Track & Console")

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

	-- Initial safe read-only catalog & spritesheet slot sync
	pcall(MapInspector.ScanReplicatedCatalog, MapProfile, MapsLib)
	SyncBaitInventory(true)
	RefreshBaitUI(true)
	RefreshMapCalibrationStatus()
	RebuildUnmappedSlotBinder()

	table.insert(Conns, SyncNowBtn.MouseButton1Click:Connect(function()
		local items = SyncBaitInventory(true)
		RefreshBaitUI(true)
		RebuildUnmappedSlotBinder()
		if #items > 0 then
			Log(string.format("Bait synced: %d verified bait item(s) active.", #items))
		elseif #BaitInventory.UnverifiedSlots > 0 then
			Log(string.format("%d slot(s) found — select bait in hotbar & click 'Bind Active Slot'.", #BaitInventory.UnverifiedSlots), true)
		else
			Log("No hotbar/inventory slots visible on screen.", true)
		end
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

		local function HookCharacterEvents(char)
			if not char then
				return
			end
			table.insert(Conns, char.ChildAdded:Connect(function()
				SyncBaitInventory(true)
				ScheduleBaitRefresh()
			end))
			table.insert(Conns, char.ChildRemoved:Connect(function()
				SyncBaitInventory(true)
				ScheduleBaitRefresh()
			end))
		end

		HookCharacterEvents(LocalPlayer.Character)
		table.insert(Conns, LocalPlayer.CharacterAdded:Connect(function(newChar)
			UICache.PowerMeter = nil
			UICache.PowerFill = nil
			HookCharacterEvents(newChar)
			SyncBaitInventory(true)
			ScheduleBaitRefresh()
		end))
	end

	-- ========================================================================
	-- 12. PIXEL-ACCURATE SPOT CAST PICKER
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
	-- 13. CORE 4-STEP FISHING LOOP (SEPARATE PERFECT / NORMAL CAST PIPELINES)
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

	local function ExecuteNormalCast(sid, sx, sy, castBtn)
		SetActiveStep(2, "Step 2 · Executing Normal Cast", "STEP 2/4", C.Accent)
		local holdOpts = {
			x = sx,
			y = sy,
			activateTool = true,
			fingerId = 3,
		}
		if castBtn and (Config.PreferCastButton or ExecutorCaps.Platform == "Mobile") then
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

		local confirmDeadline = os.clock() + 1.6
		while os.clock() < confirmDeadline do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				return false, false
			end
			Runtime.LastHeartbeatAt = os.clock()
			local _, rBanner = ScanHUD(true)
			local mNow = ScanMinigameFast()
			if rBanner or mNow then
				return true, false
			end
			task.wait(0.10)
		end

		local _, dbgBanner = ScanHUD(true)
		local dbgMini = ScanMinigameFast()
		Log(string.format(
			"Cast not confirmed (reel banner: %s, minigame: %s, cast button: %s) — retrying...",
			tostring(dbgBanner ~= nil), tostring(dbgMini ~= nil), tostring(castBtn ~= nil)
		), true)
		return false, false
	end

	local function ExecutePerfectCast(sid, sx, sy, castBtn)
		SetActiveStep(2, "Step 2 · Charging Perfect Cast", "STEP 2/4", C.Warning)
		local holdOpts = {
			x = sx,
			y = sy,
			activateTool = true,
			fingerId = 3,
		}
		if castBtn and (Config.PreferCastButton or ExecutorCaps.Platform == "Mobile") then
			local inset = GetGuiInset()
			holdOpts.x = castBtn.AbsolutePosition.X + castBtn.AbsoluteSize.X * 0.5 + inset.X
			holdOpts.y = castBtn.AbsolutePosition.Y + castBtn.AbsoluteSize.Y * 0.5 + inset.Y
			holdOpts.targetBtn = castBtn
		end

		Input.Hold("cast", holdOpts)

		local t0 = os.clock()
		local prevRatio, prevT, peakRatio = 0, t0, 0
		local meterEverFound = false
		local lastMeterProbeT = -1
		local hasPowerBar = false
		local firstRatio = nil
		local fallbackSec = math.clamp(Config.HoldCastMs / 1000, 0.25, 3.0)
		local fallbackEnd = t0 + fallbackSec

		while (os.clock() - t0) < (Config.ChargeMaxMs / 1000) do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				Input.ReleaseAll()
				return false, false
			end

			local now = os.clock()
			Runtime.LastHeartbeatAt = now

			-- Keep probing until the meter is first found (it may render a bit
			-- late); after that, a vanished meter switches to the timer fallback
			if not hasPowerBar and not meterEverFound
				and (now - t0) >= 0.08 and (now - lastMeterProbeT) >= 0.25 then
				lastMeterProbeT = now
				hasPowerBar = ReadPowerBarO1()
				if hasPowerBar then
					meterEverFound = true
				end
			end

			if hasPowerBar then
				local found, ratio, greenZone = ReadPowerBarO1()
				if found then
					if not firstRatio then
						firstRatio = ratio
					end

					-- Reject a meter that never moves (wrong element / already settled)
					local staticMeter = (now - t0) > 1.6 and math.abs(ratio - firstRatio) < 0.008
					if staticMeter then
						hasPowerBar = false
						if ratio >= 0.85 then
							break
						end
						fallbackEnd = math.max(now + 0.4, t0 + fallbackSec)
					else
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
					-- Meter vanished mid-charge: switch to timer fallback
					hasPowerBar = false
					fallbackEnd = math.max(now + 0.4, t0 + fallbackSec)
				end
			end

			if not hasPowerBar then
				local elapsed = now - t0
				if (now - Runtime.LastUiFlushT) >= 0.12 then
					ProgFill.Size = UDim2.new(math.clamp(elapsed / fallbackSec, 0, 1), 0, 1, 0)
					Runtime.DiagCast = string.format("Hold %d/%dms", math.floor(elapsed * 1000), Config.HoldCastMs)
					FlushDiagUI(true)
				end
				if now >= fallbackEnd then
					break
				end
			end
			task.wait(0.03)
		end

		Runtime.CurrentState = States.RELEASE_CAST
		Input.Release("cast")
		ProgFill.Size = UDim2.new(0, 0, 1, 0)

		local confirmDeadline = os.clock() + 1.6
		local castLanded = false
		local isPerfect = false

		while os.clock() < confirmDeadline do
			if not Runtime.Running or Runtime.SessionId ~= sid then
				return false, false
			end
			Runtime.LastHeartbeatAt = os.clock()
			local _, rBanner = ScanHUD(true)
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

		if not castLanded then
			local _, dbgBanner = ScanHUD(true)
			local dbgMini = ScanMinigameFast()
			Log(string.format(
				"Cast not confirmed (reel banner: %s, minigame: %s, cast button: %s) — retrying...",
				tostring(dbgBanner ~= nil), tostring(dbgMini ~= nil), tostring(castBtn ~= nil)
			), true)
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
					Runtime.CurrentState = States.SET_SPOT
					Runtime.StateEnteredAt = os.clock()
					SetActiveStep(1, "Step 1 · Syncing Bait & Aiming Spot", "STEP 1/4", C.Accent)

					local baitOk = EnsureBaitReadyForCast()
					if not baitOk then
						Runtime.DiagCast = "No Bait"
						FlushDiagUI(true)
						Log("No usable bait (all stacks depleted) — waiting before cast...", true)
						WaitInterruptible(1.5, sid)
						return
					end
					FaceTowardSpot()
					if Config.PreCastAimTap then
						Input.TapSpot(sx, sy, nil)
						if not WaitInterruptible(0.10, sid) then
							return
						end
					end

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
						Runtime.CastFailStreak = Runtime.CastFailStreak + 1
						Runtime.DiagCast = "Retry Cast"
						FlushDiagUI(true)
						Log("Bobber did not land in water — retrying cast...", true)
						if Runtime.CastFailStreak >= 5 then
							Log("Cast confirm failed 5x in a row — game UI may have changed. Stopping for diagnosis.", true)
							task.spawn(StopFishing)
							return
						end
						WaitInterruptible(0.55, sid)
						return
					end
					Runtime.CastFailStreak = 0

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
							if IsActionPromptText(t) or string.find(t, "bite", 1, true) then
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
					local bannerMisses = 0
					local lastBannerCheckT = 0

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

						if (os.clock() - waitT0) > 2.5 and (os.clock() - lastBannerCheckT) >= 0.4 then
							lastBannerCheckT = os.clock()
							local _, rBanner = ScanHUD(true)
							if rBanner then
								bannerMisses = 0
							else
								bannerMisses = bannerMisses + 1
								if bannerMisses >= 3 then
									CleanupBite()
									Runtime.DiagBite = "Lost"
									FlushDiagUI(true)
									Log("Reel In banner disappeared — recasting...", true)
									return
								end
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

				Runtime.CurrentState = States.MINIGAME_ACTIVE
				Runtime.StateEnteredAt = os.clock()
				SetActiveStep(4, "Step 4 · Tracking Minigame Bar", "STEP 4/4", C.Success)
				Log("Minigame active — tracking target indicator...")

				local miniT0 = os.clock()
				local prevLine, prevBar, prevT = nil, nil, os.clock()
				local missingFrames = 0
				local lastProg = 0
				local sawMinigame = false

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
						sawMinigame = true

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
						-- Give the 0.35s rescan throttle a chance before declaring it gone
						if missingFrames >= 10 and (now - miniT0) > 0.8 then
							break
						end
						-- Never seen at all: don't burn the full 38s timeout
						if not sawMinigame and (now - miniT0) > 6 then
							break
						end
					end

					task.wait(0.035)
				end

				Input.Release("minigame")

				if not sawMinigame then
					Runtime.MiniFailStreak = Runtime.MiniFailStreak + 1
					Runtime.DiagMini = "Not Detected"
					FlushDiagUI(true)
					UICache.MinigameTrack = nil
					UICache.LineObj = nil
					UICache.BarObj = nil
					UICache.ProgObj = nil
					Log(string.format(
						"Minigame bar never appeared (fail streak %d) — not counting a catch.",
						Runtime.MiniFailStreak
					), true)
					if Runtime.MiniFailStreak >= 3 then
						Log("Minigame detection failed 3x — game UI may have changed. Stopping for diagnosis.", true)
						task.spawn(StopFishing)
						return
					end
					WaitInterruptible(0.8, sid)
					return
				end
				Runtime.MiniFailStreak = 0

				Runtime.CurrentState = States.CATCH_CONFIRM
				ProgFill.Size = UDim2.new(1, 0, 1, 0)

				Stats.TotalCatch = Stats.TotalCatch + 1
				Runtime.DiagMini = "Caught (#" .. tostring(Stats.TotalCatch) .. ")"
				FlushDiagUI(true)
				Log("Fish caught! Session total: " .. tostring(Stats.TotalCatch))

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
	-- 14. LIFECYCLE CONTROLS, EVENT BINDINGS & WATCHDOG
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
		Log(string.format("Auto Fishing v23.3 started (Perfect Cast: %s).", Config.PerfectCastEnabled and "ON" or "OFF"))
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