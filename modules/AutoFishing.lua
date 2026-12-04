-- QUANTUMBLOXHUB Module: Auto Fishing v10.0 (Map-Mapped Own A World + Dual Touch/Mouse Engine)
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local Module = {}

-- Muat database map dari GitHub (dengan fallback bawaan jika offline)
local MapDB = nil
pcall(function()
	local raw = game:HttpGet("https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/database/maps.lua?t=" .. tostring(os.time())))
	if raw and #raw > 20 then
		MapDB = loadstring(raw)()
	end
end)

function Module.Mount(container, Theme, rootGui)
	local Conns = {}
	local Threads = {}

	-- Pemetaan client-side untuk PlaceId aktif (Own A World)
	local CurrentMap = {
		PlaceId = game.PlaceId,
		Name = "Own A World",
		Remotes = {},
		WaterParts = {}
	}

	if MapDB and type(MapDB.BuildClientMap) == "function" then
		local ok, res = pcall(MapDB.BuildClientMap, game.PlaceId)
		if ok and res then
			CurrentMap = res
		end
	end

	local Config = {
		BiteMs = 28000,
		PostMs = 2200,
		ResumeMs = 240,
		MaxMiniMs = 60000,
		ChargeMax = 3800,
		FallbackHoldMs = 1250,
		LatMs = 28,
		WatchdogBeatTimeout = 25,
		WatchdogProgTimeout = 150,
		PerfectCast = true,
		SpotX = 0.58,
		SpotY = 0.82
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
	-- 1. SAFE MOBILE TOUCH + DESKTOP INPUT ENGINE (Bebas Plugin Error & Crash)
	-- ========================================================================
	local vim = nil
	pcall(function() vim = game:GetService("VirtualInputManager") end)

	local hasGetConns = (type(getconnections) == "function")
	local isLClosure = (type(islclosure) == "function") and islclosure or function() return true end

	local function GetGuiInset()
		local ok, inset = pcall(function() return GuiService:GetGuiInset() end)
		return ok and inset or Vector2.new(0, 0)
	end

	local function GetPlayerGui()
		if not LocalPlayer then return nil end
		local ok, pg = pcall(function() return LocalPlayer:FindFirstChild("PlayerGui") end)
		return ok and pg or nil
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

	-- Otomatis pasang Fishing Rod dari Character / Backpack
	local function EnsureFishingRodEquipped()
		local ok, rod = pcall(function()
			local char = LocalPlayer and LocalPlayer.Character
			if not char then return nil end

			local function isRodName(name)
				local nm = string.lower(name or "")
				return string.find(nm, "rod", 1, true)
					or string.find(nm, "fish", 1, true)
					or string.find(nm, "pole", 1, true)
					or string.find(nm, "pancing", 1, true)
			end

			local currentTool = char:FindFirstChildOfClass("Tool")
			if currentTool and isRodName(currentTool.Name) then
				return currentTool
			end

			local bp = LocalPlayer:FindFirstChildOfClass("Backpack")
			if bp then
				for _, item in ipairs(bp:GetChildren()) do
					if item:IsA("Tool") and isRodName(item.Name) then
						local hum = char:FindFirstChildOfClass("Humanoid")
						if hum then
							hum:EquipTool(item)
							task.wait(0.15)
							return item
						end
					end
				end
			end

			return currentTool
		end)
		return ok and rod or nil
	end

	-- Eksekusi sinyal LocalScript pada GuiButton spesifik di PlayerGui
	local function FireGuiButtonLocal(btn, isHeld)
		if not (IsSafeGameGui(btn) and btn:IsA("GuiButton")) then return end
		pcall(function()
			local pos = btn.AbsolutePosition + (btn.AbsoluteSize * 0.5)
			local sigs = isHeld
				and { btn.MouseButton1Down }
				or { btn.MouseButton1Up, btn.MouseButton1Click, btn.Activated }

			if hasGetConns then
				for _, sig in ipairs(sigs) do
					for _, conn in ipairs(getconnections(sig)) do
						if conn.Enabled and conn.Function and isLClosure(conn.Function) then
							task.spawn(function()
								pcall(conn.Function, pos.X, pos.Y)
							end)
						end
					end
				end
			end
		end)
	end

	-- Mengirim Sentuhan Layar (Android Touch) + Klik Pointer secara aman
	local function DispatchScreenHold(normX, normY, isDown)
		if not vim then return end
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		local inset = GetGuiInset()
		local px = (normX * vp.X) + inset.X
		local py = (normY * vp.Y) + inset.Y

		-- 1. Android / Mobile Touch Event (State 0 = Begin, 2 = End)
		pcall(function()
			vim:SendTouchEvent(1, isDown and 0 or 2, px, py)
		end)

		-- 2. Desktop / Emulator Pointer Event
		pcall(function()
			vim:SendMouseMoveEvent(px, py, game)
			vim:SendMouseButtonEvent(px, py, 0, isDown, game, 1)
		end)
	end

	-- Tahap Cast: Tekan tahan tepat pada koordinat Spot Air
	local function HoldCastAtSpot(castBtn, isHeld)
		pcall(function()
			DispatchScreenHold(Config.SpotX, Config.SpotY, isHeld)

			if IsSafeGameGui(castBtn) then
				FireGuiButtonLocal(castBtn, isHeld)
			end

			local rod = EnsureFishingRodEquipped()
			if rod then
				if isHeld then rod:Activate() else rod:Deactivate() end
			end
		end)
	end

	-- Tahap Minigame: Tekan tahan / lepas pada area minigame ("Click & Hold Anywhere!")
	local function HoldMinigameBar(miniBar, overlayButtons, isHeld)
		pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			local nx, ny = 0.50, 0.84

			if IsSafeGameGui(miniBar) and miniBar:IsA("GuiObject") then
				local absPos = miniBar.AbsolutePosition
				local absSize = miniBar.AbsoluteSize
				nx = math.clamp((absPos.X + absSize.X * 0.5) / math.max(vp.X, 1), 0.10, 0.90)
				ny = math.clamp((absPos.Y + absSize.Y * 0.5) / math.max(vp.Y, 1), 0.10, 0.95)
			end

			if type(overlayButtons) == "table" then
				for _, btn in ipairs(overlayButtons) do
					FireGuiButtonLocal(btn, isHeld)
				end
			end

			DispatchScreenHold(nx, ny, isHeld)
		end)
	end

	-- ========================================================================
	-- 2. WORKSPACE WATER & UI DETECTOR (Zero-Freeze)
	-- ========================================================================
	local CacheUI = {
		CastBtn = nil,
		ReelBtn = nil,
		MeterBg = nil,
		MiniBar = nil,
		MiniButtons = {},
		LastFullScan = 0
	}

	-- Deteksi otomatis posisi blok air terdekat di Workspace ke koordinat layar
	local function AutoDetectWaterScreenSpot()
		local cam = workspace.CurrentCamera
		local char = LocalPlayer and LocalPlayer.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not (cam and hrp) then return false end

		if MapDB and type(MapDB.BuildClientMap) == "function" then
			local ok, res = pcall(MapDB.BuildClientMap, game.PlaceId)
			if ok and res then
				CurrentMap = res
			end
		end

		local vp = cam.ViewportSize
		for _, entry in ipairs(CurrentMap.WaterParts or {}) do
			local part = entry.Part
			if part and part.Parent then
				local screenPos, onScreen = cam:WorldToViewportPoint(part.Position)
				if onScreen and screenPos.Z > 0 then
					local nx = math.clamp(screenPos.X / math.max(vp.X, 1), 0.05, 0.95)
					local ny = math.clamp(screenPos.Y / math.max(vp.Y, 1), 0.05, 0.92)
					Config.SpotX = nx
					Config.SpotY = ny
					return true
				end
			end
		end
		return false
	end

	local function ScanGameStateThrottled(force)
		local now = os.clock()
		if not force and (now - CacheUI.LastFullScan) < 0.25 then
			local cOk = CacheUI.CastBtn and CacheUI.CastBtn.Parent and IsVisibleTree(CacheUI.CastBtn)
			local rOk = CacheUI.ReelBtn and CacheUI.ReelBtn.Parent and IsVisibleTree(CacheUI.ReelBtn)
			return cOk and CacheUI.CastBtn or nil, rOk and CacheUI.ReelBtn or nil, false
		end

		CacheUI.LastFullScan = now
		local pg = GetPlayerGui()
		if not pg then return nil, nil, false end

		local castBtn, reelBtn, notWaterWarn = nil, nil, false
		pcall(function()
			for _, desc in ipairs(pg:GetDescendants()) do
				if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc) then
					local txt = string.lower(desc.Text or "")
					if txt == "cast" then
						castBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
					elseif string.find(txt, "reel", 1, true) then
						reelBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
					elseif string.find(txt, "into water", 1, true) then
						notWaterWarn = true
					end
				end
			end
		end)
		CacheUI.CastBtn = castBtn
		CacheUI.ReelBtn = reelBtn
		return castBtn, reelBtn, notWaterWarn
	end

	-- Baca Meter Vertikal Perfect Cast
	local lastMeterScanT = 0
	local function ReadCastMeterReal()
		local function extractMeter(bg)
			local ok, fillRatio, targetCenter = pcall(function()
				if not (bg and bg:IsA("GuiObject") and bg.Parent and not IsOurHubUI(bg) and IsVisibleTree(bg)) then
					return nil, nil
				end
				local bgW, bgH = bg.AbsoluteSize.X, bg.AbsoluteSize.Y
				if bgW < 3 or bgW > 65 or bgH < 28 or bgH > 300 then return nil, nil end

				local detectedFill = nil
				local greenTargetCenter = 0.89

				for _, ch in ipairs(bg:GetDescendants()) do
					if ch:IsA("GuiObject") and ch.Visible and ch ~= bg then
						local cw, chH = ch.AbsoluteSize.X, ch.AbsoluteSize.Y
						if cw >= bgW * 0.30 and cw <= bgW + 6 then
							local col = ch.BackgroundColor3
							local isGreenish = (col.G > col.R * 1.2) and (col.G > col.B * 1.2) and (col.G > 0.35)
							local relTop = ch.AbsolutePosition.Y - bg.AbsolutePosition.Y

							if isGreenish and relTop <= bgH * 0.32 and chH >= 3 and chH <= bgH * 0.35 then
								local zoneMidY = relTop + (chH * 0.5)
								greenTargetCenter = math.clamp(1 - (zoneMidY / bgH), 0.75, 0.96)
							elseif chH >= 2 and chH < bgH * 0.98 and not (relTop <= 4 and chH < bgH * 0.28) then
								local r = math.clamp(chH / bgH, 0, 1)
								if not detectedFill or r > detectedFill then
									detectedFill = r
								end
							elseif chH >= 1 and chH <= 12 then
								local needleMidY = relTop + (chH * 0.5)
								local r = math.clamp(1 - (needleMidY / bgH), 0, 1)
								if not detectedFill or r > detectedFill then
									detectedFill = r
								end
							end
						end
					end
				end
				return detectedFill, greenTargetCenter
			end)
			if ok and fillRatio ~= nil then
				return fillRatio, targetCenter
			end
			return nil, nil
		end

		if CacheUI.MeterBg then
			local r, tgt = extractMeter(CacheUI.MeterBg)
			if r ~= nil then return true, r, tgt end
		end

		local now = os.clock()
		if (now - lastMeterScanT) < 0.10 then
			return false, 0, 0.89
		end
		lastMeterScanT = now

		local roots = {}
		local pg = GetPlayerGui()
		if pg then table.insert(roots, pg) end
		if LocalPlayer and LocalPlayer.Character then table.insert(roots, LocalPlayer.Character) end

		for _, root in ipairs(roots) do
			local foundObj, foundR, foundTgt = nil, nil, nil
			pcall(function()
				for _, obj in ipairs(root:GetDescendants()) do
					if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj.Visible and obj.AbsoluteSize.X >= 3 and obj.AbsoluteSize.X <= 65 and obj.AbsoluteSize.Y >= 28 and obj.AbsoluteSize.Y <= 300 then
						local r, tgt = extractMeter(obj)
						if r ~= nil then
							foundObj, foundR, foundTgt = obj, r, tgt
							break
						end
					end
				end
			end)
			if foundObj and foundR ~= nil then
				CacheUI.MeterBg = foundObj
				return true, foundR, foundTgt
			end
		end
		return false, 0, 0.89
	end

	local function CheckPerfectTextReal()
		local roots = {}
		local pg = GetPlayerGui()
		if pg then table.insert(roots, pg) end
		if LocalPlayer and LocalPlayer.Character then table.insert(roots, LocalPlayer.Character) end

		for _, root in ipairs(roots) do
			local ok, found = pcall(function()
				for _, desc in ipairs(root:GetDescendants()) do
					if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc) then
						if string.find(string.upper(desc.Text or ""), "PERFECT", 1, true) then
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

	-- Pindai Bar Minigame ("Click & Hold Anywhere!")
	local lastMiniScanT = 0
	local function ScanMinigameReal()
		local pg = GetPlayerGui()
		if not pg then return false, 0.5, 0.5, 0.2 end

		local ok, active, mPos, zPos, zW = pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

			local barContainer = CacheUI.MiniBar
			if not (barContainer and barContainer.Parent and not IsOurHubUI(barContainer) and IsVisibleTree(barContainer) and barContainer.AbsoluteSize.X > vp.X * 0.18) then
				barContainer = nil
				local now = os.clock()
				if (now - lastMiniScanT) < 0.10 then
					return false, 0.5, 0.5, 0.2
				end
				lastMiniScanT = now

				local anchorLbl = nil
				for _, desc in ipairs(pg:GetDescendants()) do
					if not IsOurHubUI(desc) and desc:IsA("TextLabel") and IsVisibleTree(desc) then
						local txt = string.lower(desc.Text or "")
						if string.find(txt, "hold anywhere", 1, true) or string.find(txt, "click & hold", 1, true) then
							anchorLbl = desc
							break
						end
					end
				end

				local searchScope = (anchorLbl and anchorLbl.Parent) or pg
				for _, obj in ipairs(searchScope:GetDescendants()) do
					if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj ~= anchorLbl and obj.Visible and obj.AbsoluteSize.X >= vp.X * 0.18 and obj.AbsoluteSize.Y >= 10 and obj.AbsoluteSize.Y <= 75 then
						local cy = (obj.AbsolutePosition.Y + obj.AbsoluteSize.Y * 0.5) / vp.Y
						if cy >= 0.65 and cy <= 0.96 and IsVisibleTree(obj) then
							barContainer = obj
							CacheUI.MiniBar = obj

							local screenRoot = obj:FindFirstAncestorWhichIsA("ScreenGui") or obj.Parent
							local btns = {}
							if screenRoot then
								for _, b in ipairs(screenRoot:GetDescendants()) do
									if b:IsA("GuiButton") and b.Visible then
										table.insert(btns, b)
									end
								end
							end
							CacheUI.MiniButtons = btns
							break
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
					if h >= barContainer.AbsoluteSize.Y * 0.35 and w > 0 and w < barWidth * 0.95 then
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
		end)

		if ok then
			return active, mPos, zPos, zW
		end
		return false, 0.5, 0.5, 0.2
	end

	-- ========================================================================
	-- 3. UI PANEL (Embedded di Tab Fishing QUANTUMBLOXHUB)
	-- ========================================================================
	local ListLayout = Instance.new("UIListLayout", container)
	ListLayout.Padding = UDim.new(0, 6)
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

	local StatusCard = MakeCard(1, 44)
	local Stripe = Instance.new("Frame", StatusCard)
	Stripe.Size = UDim2.new(0, 4, 1, -12)
	Stripe.Position = UDim2.fromOffset(6, 6)
	Stripe.BackgroundColor3 = Theme.SubText
	Instance.new("UICorner", Stripe).CornerRadius = UDim.new(1, 0)

	local PhaseLbl = Instance.new("TextLabel", StatusCard)
	PhaseLbl.Size = UDim2.new(1, -24, 0, 18)
	PhaseLbl.Position = UDim2.fromOffset(18, 5)
	PhaseLbl.BackgroundTransparency = 1
	PhaseLbl.Text = "IDLE  ·  Map: " .. tostring(CurrentMap.Name)
	PhaseLbl.TextColor3 = Theme.Text
	PhaseLbl.Font = Enum.Font.GothamBold
	PhaseLbl.TextSize = 11
	PhaseLbl.TextXAlignment = Enum.TextXAlignment.Left

	local DiagLbl = Instance.new("TextLabel", StatusCard)
	DiagLbl.Size = UDim2.new(1, -24, 0, 14)
	DiagLbl.Position = UDim2.fromOffset(18, 24)
	DiagLbl.BackgroundTransparency = 1
	DiagLbl.Text = string.format("PlaceId: %d  ·  Remotes: %d  ·  v10.0", CurrentMap.PlaceId, #(CurrentMap.Remotes or {}))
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
	StatRow.Size = UDim2.new(1, 0, 0, 42)
	StatRow.BackgroundTransparency = 1

	local function CreateStatTile(xScale, label)
		local tile = Instance.new("Frame", StatRow)
		tile.Size = UDim2.new(0.318, 0, 1, 0)
		tile.Position = UDim2.new(xScale, 0, 0, 0)
		tile.BackgroundColor3 = Theme.Bg
		Instance.new("UICorner", tile).CornerRadius = UDim.new(0, 7)
		Instance.new("UIStroke", tile).Color = Theme.Border

		local val = Instance.new("TextLabel", tile)
		val.Size = UDim2.new(1, 0, 0, 20)
		val.Position = UDim2.fromOffset(0, 3)
		val.BackgroundTransparency = 1
		val.Text = "0"
		val.TextColor3 = Theme.Text
		val.Font = Enum.Font.GothamBold
		val.TextSize = 12

		local cap = Instance.new("TextLabel", tile)
		cap.Size = UDim2.new(1, 0, 0, 14)
		cap.Position = UDim2.fromOffset(0, 24)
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

	-- Toggle Perfect Cast
	local PerfCard = MakeCard(5, 32)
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

	-- Kalibrasi Cast Hold (ms)
	local HoldCard = MakeCard(6, 32)
	local HoldLbl = Instance.new("TextLabel", HoldCard)
	HoldLbl.Size = UDim2.new(1, -95, 1, 0)
	HoldLbl.Position = UDim2.fromOffset(10, 0)
	HoldLbl.BackgroundTransparency = 1
	HoldLbl.Text = "Cast Hold: " .. tostring(Config.FallbackHoldMs) .. " ms"
	HoldLbl.TextColor3 = Theme.Text
	HoldLbl.Font = Enum.Font.GothamSemibold
	HoldLbl.TextSize = 11
	HoldLbl.TextXAlignment = Enum.TextXAlignment.Left

	local MinusBtn = Instance.new("TextButton", HoldCard)
	MinusBtn.Size = UDim2.fromOffset(34, 22)
	MinusBtn.Position = UDim2.new(1, -78, 0.5, -11)
	MinusBtn.BackgroundColor3 = Theme.SurfaceHover
	MinusBtn.Text = "-50"
	MinusBtn.TextColor3 = Theme.Text
	MinusBtn.Font = Enum.Font.GothamBold
	MinusBtn.TextSize = 10
	Instance.new("UICorner", MinusBtn).CornerRadius = UDim.new(0, 6)

	local PlusBtn = Instance.new("TextButton", HoldCard)
	PlusBtn.Size = UDim2.fromOffset(34, 22)
	PlusBtn.Position = UDim2.new(1, -40, 0.5, -11)
	PlusBtn.BackgroundColor3 = Theme.SurfaceHover
	PlusBtn.Text = "+50"
	PlusBtn.TextColor3 = Theme.Text
	PlusBtn.Font = Enum.Font.GothamBold
	PlusBtn.TextSize = 10
	Instance.new("UICorner", PlusBtn).CornerRadius = UDim.new(0, 6)

	-- Spot Cast Picker + Auto Water
	local SpotCard = MakeCard(7, 32)
	local SpotLbl = Instance.new("TextLabel", SpotCard)
	SpotLbl.Size = UDim2.new(1, -142, 1, 0)
	SpotLbl.Position = UDim2.fromOffset(10, 0)
	SpotLbl.BackgroundTransparency = 1
	SpotLbl.Text = string.format("Spot: %.2f, %.2f", Config.SpotX, Config.SpotY)
	SpotLbl.TextColor3 = Theme.Text
	SpotLbl.Font = Enum.Font.GothamSemibold
	SpotLbl.TextSize = 11
	SpotLbl.TextXAlignment = Enum.TextXAlignment.Left

	local AutoWaterBtn = Instance.new("TextButton", SpotCard)
	AutoWaterBtn.Size = UDim2.fromOffset(60, 22)
	AutoWaterBtn.Position = UDim2.new(1, -134, 0.5, -11)
	AutoWaterBtn.BackgroundColor3 = Theme.SurfaceHover
	AutoWaterBtn.Text = "Auto Air"
	AutoWaterBtn.TextColor3 = Theme.Text
	AutoWaterBtn.Font = Enum.Font.GothamBold
	AutoWaterBtn.TextSize = 10
	Instance.new("UICorner", AutoWaterBtn).CornerRadius = UDim.new(0, 6)

	local PickBtn = Instance.new("TextButton", SpotCard)
	PickBtn.Size = UDim2.fromOffset(64, 22)
	PickBtn.Position = UDim2.new(1, -70, 0.5, -11)
	PickBtn.BackgroundColor3 = Theme.AccentDark
	PickBtn.Text = "◎ Set Spot"
	PickBtn.TextColor3 = Theme.Accent
	PickBtn.Font = Enum.Font.GothamBold
	PickBtn.TextSize = 10
	Instance.new("UICorner", PickBtn).CornerRadius = UDim.new(0, 6)

	-- Log Box
	local LogCard = MakeCard(8, 42)
	local LogLbl = Instance.new("TextLabel", LogCard)
	LogLbl.Size = UDim2.new(1, -16, 1, -8)
	LogLbl.Position = UDim2.fromOffset(8, 4)
	LogLbl.BackgroundTransparency = 1
	LogLbl.Text = "[DB] Map '" .. tostring(CurrentMap.Name) .. "' termuat. Tekan '◎ Set Spot' lalu klik air."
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

	-- Penanda visual titik Spot Cast di layar
	local SpotMarker = nil
	if rootGui then
		SpotMarker = Instance.new("Frame", rootGui)
		SpotMarker.Name = "SpotTargetMarker"
		SpotMarker.Size = UDim2.fromOffset(18, 18)
		SpotMarker.AnchorPoint = Vector2.new(0.5, 0.5)
		SpotMarker.Position = UDim2.new(Config.SpotX, 0, Config.SpotY, 0)
		SpotMarker.BackgroundColor3 = Theme.Accent
		SpotMarker.BackgroundTransparency = 0.65
		SpotMarker.ZIndex = 10
		Instance.new("UICorner", SpotMarker).CornerRadius = UDim.new(1, 0)
		local st = Instance.new("UIStroke", SpotMarker)
		st.Color = Color3.new(1, 1, 1)
		st.Thickness = 1.5
	end

	-- ========================================================================
	-- 4. MAIN 4-STAGE FISHING LOOP (CAST -> PERFECT CAST -> WAIT -> MINIGAME)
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
		pcall(function()
			if State.CastHeld then
				HoldCastAtSpot(CacheUI.CastBtn, false)
				State.CastHeld = false
			end
			if State.HoldOn then
				HoldMinigameBar(CacheUI.MiniBar, CacheUI.MiniButtons, false)
				State.HoldOn = false
			end
			ProgFill.Size = UDim2.new(0, 0, 1, 0)
		end)
	end

	local function RunCycle(g)
		while State.Aktif and State.Gen == g do
			local ok, err = pcall(function()
				local castBtn, reelBtn = ScanGameStateThrottled(true)
				local miniNow = ScanMinigameReal()

				if not miniNow then
					-- ========================================================
					-- TAHAP 1 & 2: CAST KE SPOT AIR & HOLD PERFECT CAST
					-- ========================================================
					if not reelBtn then
						PhaseLbl.Text = "1. CASTING  ·  Hold Perfect Cast di Spot"
						Stripe.BackgroundColor3 = Color3.fromRGB(251, 191, 36)
						lastBeat = os.clock()

						EnsureFishingRodEquipped()
						if not WaitMs(Config.ResumeMs, g) then return end

						castBtn = ScanGameStateThrottled(true)
						HoldCastAtSpot(castBtn, true)
						State.CastHeld = true

						local t0 = os.clock()
						local prevFt, prevT, peakFt = 0, t0, 0

						while (os.clock() - t0) < (Config.ChargeMax / 1000) do
							if not State.Aktif or State.Gen ~= g then ReleaseAll() return end
							lastBeat = os.clock()

							local found, ft, targetZone = ReadCastMeterReal()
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
								local hitZone = (vel > 0.02 and predFt >= targetZone)
								local hitPeak = (ft >= 0.94)
								local hitDrop = (peakFt >= 0.85 and ft < peakFt - 0.02)

								if hitZone or hitPeak or hitDrop then
									Log(string.format("Perfect Release %.0f%% (Target %.0f%%)", ft * 100, targetZone * 100))
									break
								end

								prevFt, prevT = ft, now
							else
								local holdTarget = Config.PerfectCast and (Config.FallbackHoldMs / 1000) or 0.45
								local elapsed = now - t0
								ProgFill.Size = UDim2.new(math.clamp(elapsed / holdTarget, 0, 1), 0, 1, 0)
								if elapsed >= holdTarget then
									Log(string.format("Cast dilepas (%d ms)", Config.FallbackHoldMs))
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
					end

					-- ========================================================
					-- TAHAP 3: MENUNGGU UMPAN DIMAKAN (REELS IN...)
					-- ========================================================
					PhaseLbl.Text = "2. WAITING  ·  Menunggu Umpan Dimakan"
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

						local _, rBtn, notWater = ScanGameStateThrottled(false)
						if notWater then
							Log("Titik Spot bukan air! Tekan 'Set Spot' atau 'Auto Air'.", true)
							WaitMs(1200, g)
							break
						end

						if (os.clock() - biteT0) > 4.5 and not rBtn and not activeMini then
							Log("Umpan terangkat / belum masuk air, mengulang cast...")
							break
						end

						task.wait(0.03)
					end

					if not gotBite then
						return
					end
				end

				-- ============================================================
				-- TAHAP 4: ADU MEKANIK MINIGAME (ZONA HIJAU VS GARIS EMAS)
				-- ============================================================
				PhaseLbl.Text = "3. MINIGAME  ·  Adu Mekanik Menarik Ikan"
				Stripe.BackgroundColor3 = Theme.Success
				Log("Ikan menyambar! Mengontrol minigame otomatis...")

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

						local lookAhead = 0.080
						local predMarker = mPos + (vm * lookAhead)
						local predZone = zPos + (vz * lookAhead)
						local predDiff = predMarker - predZone
						local deadzone = math.clamp(zWidth * 0.08, 0.01, 0.03)

						local wantHold = State.HoldOn
						if zPos >= 0.92 and mPos < 0.90 then
							wantHold = false
						elseif predDiff > deadzone then
							wantHold = true
						elseif predDiff < -deadzone then
							wantHold = false
						end

						if wantHold ~= State.HoldOn then
							HoldMinigameBar(CacheUI.MiniBar, CacheUI.MiniButtons, wantHold)
							State.HoldOn = wantHold
						end
					else
						absentFrames = absentFrames + 1
						if absentFrames > 14 then
							break
						end
					end

					task.wait(0.016)
				end

				ReleaseAll()

				-- ============================================================
				-- SELESAI 1 PUTARAN & RESET
				-- ============================================================
				PhaseLbl.Text = "4. CAUGHT  ·  Ikan Didapat! Resetting..."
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
		PhaseLbl.Text = "IDLE  ·  Map: " .. tostring(CurrentMap.Name)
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
		Log("Auto Fishing v10.0 berjalan pada " .. tostring(CurrentMap.Name))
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

	table.insert(Conns, MinusBtn.MouseButton1Click:Connect(function()
		Config.FallbackHoldMs = math.max(300, Config.FallbackHoldMs - 50)
		HoldLbl.Text = "Cast Hold: " .. tostring(Config.FallbackHoldMs) .. " ms"
	end))

	table.insert(Conns, PlusBtn.MouseButton1Click:Connect(function()
		Config.FallbackHoldMs = math.min(3500, Config.FallbackHoldMs + 50)
		HoldLbl.Text = "Cast Hold: " .. tostring(Config.FallbackHoldMs) .. " ms"
	end))

	table.insert(Conns, AutoWaterBtn.MouseButton1Click:Connect(function()
		if AutoDetectWaterScreenSpot() then
			SpotLbl.Text = string.format("Spot: %.2f, %.2f", Config.SpotX, Config.SpotY)
			if SpotMarker then
				SpotMarker.Position = UDim2.new(Config.SpotX, 0, Config.SpotY, 0)
			end
			Log(string.format("Blok air terdeteksi otomatis di (%.2f, %.2f)", Config.SpotX, Config.SpotY))
		else
			Log("Blok air belum terdeteksi di dekat karakter, gunakan '◎ Set Spot'.", true)
		end
	end))

	table.insert(Conns, PickBtn.MouseButton1Click:Connect(function()
		State.Picking = true
		PickBtn.Text = "Klik Air..."
		Log("Sentuh/klik tepat di atas blok AIR pada layar!")
	end))

	table.insert(Conns, UIS.InputBegan:Connect(function(i, gp)
		if gp or not State.Picking then return end
		if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			Config.SpotX = math.clamp(i.Position.X / math.max(vp.X, 1), 0.02, 0.98)
			Config.SpotY = math.clamp(i.Position.Y / math.max(vp.Y, 1), 0.02, 0.98)
			State.Picking = false
			PickBtn.Text = "◎ Set Spot"
			SpotLbl.Text = string.format("Spot: %.2f, %.2f", Config.SpotX, Config.SpotY)
			if SpotMarker then
				SpotMarker.Position = UDim2.new(Config.SpotX, 0, Config.SpotY, 0)
			end
			Log(string.format("Spot Air terkunci di (%.2f, %.2f)", Config.SpotX, Config.SpotY))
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
		if SpotMarker and SpotMarker.Parent then SpotMarker:Destroy() end
		for _, c in ipairs(Conns) do pcall(function() c:Disconnect() end) end
		for _, t in ipairs(Threads) do pcall(task.cancel, t) end
	end
end

return Module
