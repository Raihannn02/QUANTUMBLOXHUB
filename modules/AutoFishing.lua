-- QUANTUMBLOXHUB Module: Auto Fishing v8.0 (Full Fix: Cast, Perfect Cast & PD Minigame)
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
		PostMs = 2200,
		ResumeMs = 200,
		MaxMiniMs = 60000,
		ChargeMax = 3600,
		FallbackHoldMs = 1350, -- Dipakai jika bar meter tersembunyi (bisa diatur di UI)
		LatMs = 28,
		WatchdogBeatTimeout = 20,
		WatchdogProgTimeout = 150,
		PerfectCast = true,
		SpotX = 0.56,
		SpotY = 0.52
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
	-- 1. SAFE & CRASH-FREE INPUT ENGINE (Zero Global Service Hook)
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

	local function GetEquippedRod()
		local ok, rod = pcall(function()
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
								hum:EquipTool(item)
								return item
							end
						end
					end
				end
			end
			return nil
		end)
		return ok and rod or nil
	end

	local function FaceCharacterToSpot()
		pcall(function()
			local cam = workspace.CurrentCamera
			local char = LocalPlayer and LocalPlayer.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			if not (cam and hrp) then return end

			local vp = cam.ViewportSize
			local ray = cam:ViewportPointToRay(Config.SpotX * vp.X, Config.SpotY * vp.Y)
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { char }

			local res = workspace:Raycast(ray.Origin, ray.Direction * 400, params)
			local targetPos = res and res.Position or (ray.Origin + ray.Direction * 35)
			local lookAt = Vector3.new(targetPos.X, hrp.Position.Y, targetPos.Z)
			if (lookAt - hrp.Position).Magnitude > 0.5 then
				hrp.CFrame = CFrame.lookAt(hrp.Position, lookAt)
			end
		end)
	end

	-- Hanya memanggil koneksi LocalScript milik GuiButton spesifik di PlayerGui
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

	-- Mengirim klik tahan/lepas tanpa menggeser kursor mouse (tanpa SendMouseMoveEvent)
	local function SendScreenButton(normX, normY, isDown)
		if not vim then return end
		pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			local inset = GetGuiInset()
			local px = (normX * vp.X) + inset.X
			local py = (normY * vp.Y) + inset.Y
			vim:SendMouseButtonEvent(px, py, 0, isDown, game, 1)
		end)
	end

	local function TriggerCastHold(castBtn, isHeld)
		pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			local nx, ny = 0.90, 0.78 -- Posisi default tombol CAST kanan bawah

			if IsSafeGameGui(castBtn) and castBtn:IsA("GuiObject") then
				local absPos = castBtn.AbsolutePosition
				local absSize = castBtn.AbsoluteSize
				nx = math.clamp((absPos.X + absSize.X * 0.5) / math.max(vp.X, 1), 0.02, 0.98)
				ny = math.clamp((absPos.Y + absSize.Y * 0.5) / math.max(vp.Y, 1), 0.02, 0.98)
				FireGuiButtonLocal(castBtn, isHeld)
			end

			SendScreenButton(nx, ny, isHeld)

			local rod = GetEquippedRod()
			if rod then
				if isHeld then rod:Activate() else rod:Deactivate() end
			end
		end)
	end

	local function TriggerMinigameHold(overlayButtons, isHeld)
		pcall(function()
			if type(overlayButtons) == "table" then
				for _, btn in ipairs(overlayButtons) do
					FireGuiButtonLocal(btn, isHeld)
				end
			end
			-- Sentuh area langit atas-tengah (0.50, 0.22) yang kosong agar "Click & Hold Anywhere!" terpicu bersih
			SendScreenButton(0.50, 0.22, isHeld)
		end)
	end

	-- ========================================================================
	-- 2. EVENT-CACHED UI DETECTOR (Zero-Freeze Architecture)
	-- ========================================================================
	local CacheUI = {
		CastBtn = nil,
		ReelBtn = nil,
		MeterBg = nil,
		MiniBar = nil,
		MiniButtons = {},
		LastFullScan = 0
	}

	-- Klasifikasi node UI secara instan tanpa iterasi berulang
	local function InspectGuiNode(obj)
		if not obj or IsOurHubUI(obj) then return end
		pcall(function()
			if obj:IsA("TextLabel") or obj:IsA("TextButton") then
				local txt = string.lower(obj.Text or "")
				if txt == "cast" then
					CacheUI.CastBtn = obj:IsA("GuiButton") and obj or obj:FindFirstAncestorWhichIsA("GuiButton") or obj
				elseif string.find(txt, "reel", 1, true) then
					CacheUI.ReelBtn = obj:IsA("GuiButton") and obj or obj:FindFirstAncestorWhichIsA("GuiButton") or obj
				elseif string.find(txt, "hold anywhere", 1, true) or string.find(txt, "click & hold", 1, true) then
					local rootScreen = obj:FindFirstAncestorWhichIsA("ScreenGui") or obj.Parent
					if rootScreen then
						local btns = {}
						for _, d in ipairs(rootScreen:GetDescendants()) do
							if d:IsA("GuiButton") and d.Visible then
								table.insert(btns, d)
							end
						end
						CacheUI.MiniButtons = btns
					end
				end
			end
		end)
	end

	-- Pasang listener DescendantAdded pada PlayerGui & Character agar UI baru langsung terdeteksi
	local function HookDescendantWatcher(target)
		if not target then return end
		table.insert(Conns, target.DescendantAdded:Connect(function(desc)
			task.defer(InspectGuiNode, desc)
		end))
	end

	HookDescendantWatcher(GetPlayerGui())
	if LocalPlayer and LocalPlayer.Character then
		HookDescendantWatcher(LocalPlayer.Character)
	end
	if LocalPlayer then
		table.insert(Conns, LocalPlayer.CharacterAdded:Connect(function(char)
			CacheUI.MeterBg = nil
			HookDescendantWatcher(char)
		end))
	end

	-- Scan penuh hanya dijalankan maksimal sekali setiap 0.30 detik (anti-freeze)
	local function ScanActionButtonsThrottled(force)
		local now = os.clock()
		if not force and (now - CacheUI.LastFullScan) < 0.30 then
			local cValid = CacheUI.CastBtn and CacheUI.CastBtn.Parent and IsVisibleTree(CacheUI.CastBtn)
			local rValid = CacheUI.ReelBtn and CacheUI.ReelBtn.Parent and IsVisibleTree(CacheUI.ReelBtn)
			if cValid or rValid then
				return cValid and CacheUI.CastBtn or nil, rValid and CacheUI.ReelBtn or nil
			end
		end

		CacheUI.LastFullScan = now
		local pg = GetPlayerGui()
		if not pg then return nil, nil end

		local castBtn, reelBtn = nil, nil
		pcall(function()
			for _, desc in ipairs(pg:GetDescendants()) do
				if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc) then
					local txt = string.lower(desc.Text or "")
					if txt == "cast" then
						castBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
					elseif string.find(txt, "reel", 1, true) then
						reelBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
					end
				end
			end
		end)
		CacheUI.CastBtn = castBtn
		CacheUI.ReelBtn = reelBtn
		return castBtn, reelBtn
	end

	-- Baca Meter Perfect Cast + Deteksi Posisi Zona Hijau Secara Dinamis
	local lastMeterScanT = 0
	local function ReadCastMeterReal()
		local function extractMeter(bg)
			local ok, fillRatio, targetCenter = pcall(function()
				if not (bg and bg:IsA("GuiObject") and bg.Parent and not IsOurHubUI(bg) and IsVisibleTree(bg)) then
					return nil, nil
				end
				local bgW, bgH = bg.AbsoluteSize.X, bg.AbsoluteSize.Y
				if bgW < 4 or bgW > 50 or bgH < 45 or bgH > 260 then return nil, nil end

				local detectedFill = nil
				local greenTargetCenter = 0.90

				for _, ch in ipairs(bg:GetDescendants()) do
					if ch:IsA("GuiObject") and ch.Visible and ch ~= bg then
						local cw, chH = ch.AbsoluteSize.X, ch.AbsoluteSize.Y
						if cw >= bgW * 0.35 and cw <= bgW + 4 then
							local col = ch.BackgroundColor3
							local isGreenish = (col.G > col.R * 1.25) and (col.G > col.B * 1.25) and (col.G > 0.35)
							local relTop = ch.AbsolutePosition.Y - bg.AbsolutePosition.Y

							-- Deteksi zona target hijau statis di bagian atas bar
							if isGreenish and relTop <= bgH * 0.30 and chH >= 4 and chH <= bgH * 0.35 then
								local zoneMidY = relTop + (chH * 0.5)
								greenTargetCenter = math.clamp(1 - (zoneMidY / bgH), 0.75, 0.96)
							-- Tipe A: Bar pengisi yang memanjang dari bawah
							elseif chH >= 3 and chH < bgH * 0.98 and not (relTop <= 4 and chH < bgH * 0.28) then
								local r = math.clamp(chH / bgH, 0, 1)
								if not detectedFill or r > detectedFill then
									detectedFill = r
								end
							-- Tipe B: Garis jarum horizontal yang bergerak naik-turun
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

		-- Throttle pencarian meter baru setiap 0.12 detik agar tidak freeze
		local now = os.clock()
		if (now - lastMeterScanT) < 0.12 then
			return false, 0, 0.90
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
					if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj.Visible and obj.AbsoluteSize.X >= 5 and obj.AbsoluteSize.X <= 46 and obj.AbsoluteSize.Y >= 50 and obj.AbsoluteSize.Y <= 250 then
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
		return false, 0, 0.90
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

	-- Pindai Bar Minigame + Kumpulkan Semua GuiButton di ScreenGui Minigame
	local lastMiniScanT = 0
	local function ScanMinigameReal()
		local pg = GetPlayerGui()
		if not pg then return false, 0.5, 0.5, 0.2 end

		local ok, active, mPos, zPos, zW = pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

			local barContainer = CacheUI.MiniBar
			if not (barContainer and barContainer.Parent and not IsOurHubUI(barContainer) and IsVisibleTree(barContainer) and barContainer.AbsoluteSize.X > vp.X * 0.20) then
				barContainer = nil
				local now = os.clock()
				if (now - lastMiniScanT) < 0.12 then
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
					if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj ~= anchorLbl and obj.Visible and obj.AbsoluteSize.X >= vp.X * 0.20 and obj.AbsoluteSize.Y >= 12 and obj.AbsoluteSize.Y <= 72 then
						local cy = (obj.AbsolutePosition.Y + obj.AbsoluteSize.Y * 0.5) / vp.Y
						if cy >= 0.65 and cy <= 0.96 and IsVisibleTree(obj) then
							barContainer = obj
							CacheUI.MiniBar = obj

							-- Kumpulkan semua GuiButton di dalam ScreenGui minigame untuk sinyal klik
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
	PhaseLbl.Text = "IDLE  ·  Anti-Freeze Ready"
	PhaseLbl.TextColor3 = Theme.Text
	PhaseLbl.Font = Enum.Font.GothamBold
	PhaseLbl.TextSize = 11
	PhaseLbl.TextXAlignment = Enum.TextXAlignment.Left

	local DiagLbl = Instance.new("TextLabel", StatusCard)
	DiagLbl.Size = UDim2.new(1, -24, 0, 14)
	DiagLbl.Position = UDim2.fromOffset(18, 24)
	DiagLbl.BackgroundTransparency = 1
	DiagLbl.Text = "Engine v8.0  ·  Dynamic Meter + PD Control"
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

	-- Kalibrasi Fallback Cast Hold (ms)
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

	-- Spot Cast Picker
	local SpotCard = MakeCard(7, 32)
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

	-- Log Box
	local LogCard = MakeCard(8, 40)
	local LogLbl = Instance.new("TextLabel", LogCard)
	LogLbl.Size = UDim2.new(1, -16, 1, -8)
	LogLbl.Position = UDim2.fromOffset(8, 4)
	LogLbl.BackgroundTransparency = 1
	LogLbl.Text = "[SYSTEM] v8.0 siap. Anti-freeze, anti-crash & PD control aktif."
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
	-- 4. MAIN FISHING LOOP (CAST + PERFECT CAST + PD MINIGAME)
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
				TriggerCastHold(CacheUI.CastBtn, false)
				State.CastHeld = false
			end
			if State.HoldOn then
				TriggerMinigameHold(CacheUI.MiniButtons, false)
				State.HoldOn = false
			end
			ProgFill.Size = UDim2.new(0, 0, 1, 0)
		end)
	end

	local function RunCycle(g)
		while State.Aktif and State.Gen == g do
			local ok, err = pcall(function()
				local castBtn, reelBtn = ScanActionButtonsThrottled(true)
				local miniNow = ScanMinigameReal()

				if not miniNow then
					-- Jika masih dalam status Reel In (umpan sudah di air), langsung tunggu gigitan
					if not reelBtn then
						PhaseLbl.Text = "AIMING  ·  Mengunci Target Air"
						Stripe.BackgroundColor3 = Theme.Accent
						lastBeat = os.clock()

						GetEquippedRod()
						FaceCharacterToSpot()
						if not WaitMs(Config.ResumeMs, g) then return end

						PhaseLbl.Text = "CASTING  ·  Mengisi Power Meter"
						Stripe.BackgroundColor3 = Color3.fromRGB(251, 191, 36)
						castBtn = ScanActionButtonsThrottled(true)

						TriggerCastHold(castBtn, true)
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

						local _, rBtn = ScanActionButtonsThrottled(false)
						if (os.clock() - biteT0) > 4.0 and not rBtn and not activeMini then
							Log("Umpan belum mendarat, mengulang cast...")
							break
						end

						task.wait(0.04)
					end

					if not gotBite then
						return
					end
				end

				-- FASE 4: PD MINIGAME CONTROLLER (Zona Hijau Mengejar Garis Emas)
				PhaseLbl.Text = "MINIGAME  ·  PD Auto Reeling"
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

						-- Prediksi posisi 85ms ke depan untuk meredam kelembaman bar
						local lookAhead = 0.085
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
							TriggerMinigameHold(CacheUI.MiniButtons, wantHold)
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

				-- FASE 5: Selesai & Reset
				PhaseLbl.Text = "CAUGHT  ·  Siklus Selesai"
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
		PhaseLbl.Text = "IDLE  ·  Anti-Freeze Ready"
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
		Log("Auto Fishing v8.0 berjalan.")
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

	table.insert(Conns, PickBtn.MouseButton1Click:Connect(function()
		State.Picking = true
		PickBtn.Text = "Tap Air..."
		Log("Klik/sentuh area air sekali untuk mengunci arah lemparan.")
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
