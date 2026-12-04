-- QUANTUMBLOXHUB Module: Auto Fishing v12.0 (Own A World - True Hold Perfect Cast & Full Minigame Fix)
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local Module = {}

function Module.Mount(container, Theme, rootGui)
	local Conns = {}
	local Threads = {}

	local MapInfo = {
		PlaceId = game.PlaceId,
		Name = "Own A World"
	}

	local Config = {
		BiteMs = 28000,
		PostMs = 2000,
		ResumeMs = 220,
		MaxMiniMs = 60000,
		ChargeMax = 3800,
		HoldCastMs = 1150, -- Waktu tahan cadangan jika bar meter tidak terbaca (bisa diatur -50/+50 ms)
		LatMs = 30,
		WatchdogBeatTimeout = 25,
		WatchdogProgTimeout = 150,
		PerfectCast = true,
		CastDir = "Right"
	}

	local State = {
		Aktif = false,
		Gen = 0,
		HoldOn = false,
		CastHeld = false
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
	-- 1. TRUE-HOLD INPUT ENGINE (Bebas Konflik Touch/Mouse & Bebas Plugin Error)
	-- ========================================================================
	local vim = nil
	pcall(function() vim = game:GetService("VirtualInputManager") end)

	local isTouchDevice = false
	pcall(function() isTouchDevice = UIS.TouchEnabled end)

	local hasGetConns = (type(getconnections) == "function")
	local isLClosure = (type(islclosure) == "function") and islclosure or function() return true end

	-- Filter ketat: hanya jalankan fungsi LocalScript game (tolak CoreGui / Plugin)
	local function IsGameLocalClosure(fn)
		if type(fn) ~= "function" then return false end
		if not isLClosure(fn) then return false end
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

	local function InvokeSafeSignal(sig, ...)
		if not (sig and hasGetConns) then return end
		local args = { ... }
		pcall(function()
			for _, conn in ipairs(getconnections(sig)) do
				if conn.Enabled and IsGameLocalClosure(conn.Function) then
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

	local function ApplyFacingDirection()
		pcall(function()
			local char = LocalPlayer and LocalPlayer.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			if not hrp then return end
			local dirX = (Config.CastDir == "Left") and -10 or 10
			hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + Vector3.new(dirX, 0, 0))
		end)
	end

	-- Kirim sinyal InputBegan / InputEnded + MouseButton1Down / Up ke GuiObject target
	local function FireGuiHoldSignals(guiObj, px, py, isHeld)
		if not IsSafeGameGui(guiObj) then return end
		local inputType = isTouchDevice and Enum.UserInputType.Touch or Enum.UserInputType.MouseButton1
		local inputState = isHeld and Enum.UserInputState.Begin or Enum.UserInputState.End
		local mockInput = {
			UserInputType = inputType,
			UserInputState = inputState,
			Position = Vector3.new(px, py, 0),
			Delta = Vector3.zero,
			KeyCode = Enum.KeyCode.Unknown
		}

		if isHeld then
			InvokeSafeSignal(guiObj.InputBegan, mockInput)
			if guiObj:IsA("GuiButton") then
				InvokeSafeSignal(guiObj.MouseButton1Down, px, py)
			end
		else
			InvokeSafeSignal(guiObj.InputEnded, mockInput)
			if guiObj:IsA("GuiButton") then
				InvokeSafeSignal(guiObj.MouseButton1Up, px, py)
				InvokeSafeSignal(guiObj.MouseButton1Click)
				InvokeSafeSignal(guiObj.Activated)
			end
		end
	end

	-- Kirim sinyal InputBegan / InputEnded ke listener LocalScript pada UserInputService
	local function FireGlobalHoldSignals(px, py, isHeld)
		local inputType = isTouchDevice and Enum.UserInputType.Touch or Enum.UserInputType.MouseButton1
		local inputState = isHeld and Enum.UserInputState.Begin or Enum.UserInputState.End
		local mockInput = {
			UserInputType = inputType,
			UserInputState = inputState,
			Position = Vector3.new(px, py, 0),
			Delta = Vector3.zero,
			KeyCode = Enum.KeyCode.Unknown
		}

		if isHeld then
			InvokeSafeSignal(UIS.InputBegan, mockInput, false)
		else
			InvokeSafeSignal(UIS.InputEnded, mockInput, false)
		end
	end

	-- Single-mode hardware dispatch (tidak mencampur Touch & Mouse agar Hold tidak terputus)
	local function DispatchHardwareHold(fingerId, px, py, isHeld)
		if not vim then return end
		local inset = GetGuiInset()
		local ix = px + inset.X
		local iy = py + inset.Y

		if isTouchDevice then
			pcall(function()
				vim:SendTouchEvent(fingerId, isHeld and 0 or 2, ix, iy)
			end)
		else
			pcall(function()
				vim:SendMouseMoveEvent(ix, iy, game)
				vim:SendMouseButtonEvent(ix, iy, 0, isHeld, game, 1)
			end)
		end
	end

	-- Tahan / Lepas Tombol CAST (hanya di posisi tombol CAST, aman dari tombol Punch)
	local function SetCastHold(castBtn, isHeld)
		if not (IsSafeGameGui(castBtn) and castBtn:IsA("GuiObject")) then
			return false
		end

		local ok = pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			local cx = castBtn.AbsolutePosition.X + (castBtn.AbsoluteSize.X * 0.5)
			local cy = castBtn.AbsolutePosition.Y + (castBtn.AbsoluteSize.Y * 0.5)

			-- Proteksi area tombol Punch (Y > 85%)
			if (cy / math.max(vp.Y, 1)) > 0.85 then
				return
			end

			FireGuiHoldSignals(castBtn, cx, cy, isHeld)
			DispatchHardwareHold(1, cx, cy, isHeld)

			local char = LocalPlayer and LocalPlayer.Character
			local tool = char and char:FindFirstChildOfClass("Tool")
			if tool then
				if isHeld then tool:Activate() else tool:Deactivate() end
			end
		end)
		return ok
	end

	-- Tahan / Lepas Minigame ("Click & Hold Anywhere!")
	local function SetMinigameHold(miniBar, overlayObjs, isHeld)
		pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
			local cx = vp.X * 0.50
			local cy = vp.Y * 0.25

			if IsSafeGameGui(miniBar) and miniBar:IsA("GuiObject") then
				cx = miniBar.AbsolutePosition.X + (miniBar.AbsoluteSize.X * 0.5)
				cy = miniBar.AbsolutePosition.Y + (miniBar.AbsoluteSize.Y * 0.5)
			end

			if type(overlayObjs) == "table" then
				for _, obj in ipairs(overlayObjs) do
					FireGuiHoldSignals(obj, cx, cy, isHeld)
				end
			end

			FireGlobalHoldSignals(cx, cy, isHeld)
			DispatchHardwareHold(2, cx, cy, isHeld)
		end)
	end

	-- ========================================================================
	-- 2. DETEKTOR UI (Tombol CAST, Cast Power Meter, & Minigame Bar)
	-- ========================================================================
	local CacheUI = {
		CastBtn = nil,
		ReelBtn = nil,
		MeterBg = nil,
		MiniBar = nil,
		MiniOverlays = {},
		LastScanT = 0
	}

	local function StripRichText(str)
		local s = tostring(str or "")
		s = string.gsub(s, "<[^>]+>", "")
		s = string.gsub(s, "&amp;", "&")
		return string.lower((string.gsub(s, "^%s*(.-)%s*$", "%1")))
	end

	local function FindCastAndReelButtons(force)
		local now = os.clock()
		if not force and (now - CacheUI.LastScanT) < 0.25 then
			local cValid = CacheUI.CastBtn and CacheUI.CastBtn.Parent and IsVisibleTree(CacheUI.CastBtn)
			local rValid = CacheUI.ReelBtn and CacheUI.ReelBtn.Parent and IsVisibleTree(CacheUI.ReelBtn)
			return cValid and CacheUI.CastBtn or nil, rValid and CacheUI.ReelBtn or nil
		end

		CacheUI.LastScanT = now
		local pg = GetPlayerGui()
		if not pg then return nil, nil end

		local castBtn, reelBtn = nil, nil
		pcall(function()
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)

			for _, desc in ipairs(pg:GetDescendants()) do
				if not IsOurHubUI(desc) and (desc:IsA("TextLabel") or desc:IsA("TextButton")) and IsVisibleTree(desc) then
					local cleanTxt = StripRichText(desc.Text)
					if cleanTxt == "cast" then
						local btn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
						local cyNorm = (btn.AbsolutePosition.Y + btn.AbsoluteSize.Y * 0.5) / math.max(vp.Y, 1)
						if cyNorm <= 0.85 then
							castBtn = btn
						end
					elseif string.find(cleanTxt, "reel", 1, true) then
						reelBtn = desc:IsA("GuiButton") and desc or desc:FindFirstAncestorWhichIsA("GuiButton") or desc
					end
				end
			end
		end)

		CacheUI.CastBtn = castBtn
		CacheUI.ReelBtn = reelBtn
		return castBtn, reelBtn
	end

	local function IsGreenColor(col)
		if typeof(col) ~= "Color3" then return false end
		return (col.G > col.R * 1.15) and (col.G > col.B * 1.15) and (col.G > 0.30)
	end

	-- Baca Meter Perfect Cast (Vertikal maupun Horizontal, PlayerGui & Character)
	local lastMeterScanT = 0
	local function ReadCastMeterReal()
		local function extractMeter(bg)
			local ok, fillRatio, targetCenter = pcall(function()
				if not (bg and bg:IsA("GuiObject") and bg.Parent and not IsOurHubUI(bg) and IsVisibleTree(bg)) then
					return nil, nil
				end
				local bgW, bgH = bg.AbsoluteSize.X, bg.AbsoluteSize.Y
				local isVertical = (bgH >= bgW * 1.6) and (bgW >= 3 and bgW <= 70) and (bgH >= 28 and bgH <= 320)
				local isHorizontal = (bgW >= bgH * 1.6) and (bgH >= 3 and bgH <= 50) and (bgW >= 35 and bgW <= 260)
				if not (isVertical or isHorizontal) then return nil, nil end

				-- Abaikan bar minigame lebar di bawah layar
				local cam = workspace.CurrentCamera
				local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
				if isHorizontal and bgW > vp.X * 0.22 then return nil, nil end

				local detectedFill = nil
				local greenTargetCenter = 0.88

				for _, ch in ipairs(bg:GetDescendants()) do
					if ch:IsA("GuiObject") and ch.Visible and ch ~= bg then
						local cw, chH = ch.AbsoluteSize.X, ch.AbsoluteSize.Y
						local green = IsGreenColor(ch.BackgroundColor3) or (ch:IsA("ImageLabel") and IsGreenColor(ch.ImageColor3))

						if isVertical and cw >= bgW * 0.28 and cw <= bgW + 8 then
							local relTop = ch.AbsolutePosition.Y - bg.AbsolutePosition.Y
							if green and relTop <= bgH * 0.35 and chH >= 3 and chH <= bgH * 0.38 then
								local zoneMidY = relTop + (chH * 0.5)
								greenTargetCenter = math.clamp(1 - (zoneMidY / bgH), 0.72, 0.96)
							elseif chH >= 2 and chH < bgH * 0.98 and not (relTop <= 4 and chH < bgH * 0.30) then
								local r = math.clamp(chH / bgH, 0, 1)
								if not detectedFill or r > detectedFill then detectedFill = r end
							elseif chH >= 1 and chH <= 14 then
								local needleMidY = relTop + (chH * 0.5)
								local r = math.clamp(1 - (needleMidY / bgH), 0, 1)
								if not detectedFill or r > detectedFill then detectedFill = r end
							end
						elseif isHorizontal and chH >= bgH * 0.28 and chH <= bgH + 8 then
							local relLeft = ch.AbsolutePosition.X - bg.AbsolutePosition.X
							if green and relLeft >= bgW * 0.55 and cw >= 3 and cw <= bgW * 0.38 then
								local zoneMidX = relLeft + (cw * 0.5)
								greenTargetCenter = math.clamp(zoneMidX / bgW, 0.72, 0.96)
							elseif cw >= 2 and cw < bgW * 0.98 and not (relLeft >= bgW * 0.65 and cw < bgW * 0.30) then
								local r = math.clamp(cw / bgW, 0, 1)
								if not detectedFill or r > detectedFill then detectedFill = r end
							elseif cw >= 1 and cw <= 14 then
								local needleMidX = relLeft + (cw * 0.5)
								local r = math.clamp(needleMidX / bgW, 0, 1)
								if not detectedFill or r > detectedFill then detectedFill = r end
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
		if (now - lastMeterScanT) < 0.08 then
			return false, 0, 0.88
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
					if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj.Visible then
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
		return false, 0, 0.88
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
						if string.find(string.upper(StripRichText(desc.Text)), "PERFECT", 1, true) then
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

	-- Detektor Minigame yang Fleksibel (RichText-Safe, Color & Dynamic-Width Aware)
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
				if (now - lastMiniScanT) < 0.08 then
					return false, 0.5, 0.5, 0.2
				end
				lastMiniScanT = now

				local anchorLbl = nil
				for _, desc in ipairs(pg:GetDescendants()) do
					if not IsOurHubUI(desc) and desc:IsA("TextLabel") and IsVisibleTree(desc) then
						local txt = StripRichText(desc.Text)
						if string.find(txt, "hold anywhere", 1, true)
							or string.find(txt, "click & hold", 1, true)
							or string.find(txt, "tap & hold", 1, true)
							or string.find(txt, "hold to", 1, true) then
							anchorLbl = desc
							break
						end
					end
				end

				local searchScope = (anchorLbl and anchorLbl.Parent) or pg
				for _, obj in ipairs(searchScope:GetDescendants()) do
					if not IsOurHubUI(obj) and obj:IsA("GuiObject") and obj ~= anchorLbl and obj.Visible then
						local ow, oh = obj.AbsoluteSize.X, obj.AbsoluteSize.Y
						local cy = (obj.AbsolutePosition.Y + oh * 0.5) / math.max(vp.Y, 1)
						if ow >= vp.X * 0.20 and oh >= 10 and oh <= 85 and cy >= 0.55 and cy <= 0.96 and IsVisibleTree(obj) then
							-- Pastikan di dalamnya ada minimal 2 elemen anak bergerak
							local childCount = 0
							for _, ch in ipairs(obj:GetDescendants()) do
								if ch:IsA("GuiObject") and ch.Visible and ch ~= obj and ch.AbsoluteSize.X > 0 and ch.AbsoluteSize.X < ow * 0.88 then
									childCount = childCount + 1
								end
							end
							if childCount >= 2 then
								barContainer = obj
								CacheUI.MiniBar = obj

								local screenRoot = obj:FindFirstAncestorWhichIsA("ScreenGui") or obj.Parent
								local overlays = {}
								if screenRoot then
									for _, b in ipairs(screenRoot:GetDescendants()) do
										if b:IsA("GuiButton") and b.Visible then
											table.insert(overlays, b)
										end
									end
								end
								table.insert(overlays, obj)
								if obj.Parent and obj.Parent:IsA("GuiObject") then
									table.insert(overlays, obj.Parent)
								end
								CacheUI.MiniOverlays = overlays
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
			local barHeight = math.max(barContainer.AbsoluteSize.Y, 1)

			-- Kumpulkan seluruh elemen anak di dalam barContainer (kecuali track background >= 88%)
			local candidates = {}
			for _, ch in ipairs(barContainer:GetDescendants()) do
				if ch:IsA("GuiObject") and ch.Visible and ch ~= barContainer then
					local w = ch.AbsoluteSize.X
					local h = ch.AbsoluteSize.Y
					if h >= barHeight * 0.28 and w >= 1 and w < barWidth * 0.88 then
						local centerNorm = math.clamp(((ch.AbsolutePosition.X + w * 0.5) - barLeft) / barWidth, 0, 1)
						local green = IsGreenColor(ch.BackgroundColor3) or (ch:IsA("ImageLabel") and IsGreenColor(ch.ImageColor3))
						table.insert(candidates, {
							w = w,
							center = centerNorm,
							green = green
						})
					end
				end
			end

			if #candidates < 2 then
				return false, 0.5, 0.5, 0.2
			end

			-- Urutkan dari yang paling lebar ke paling sempit
			table.sort(candidates, function(a, b)
				return a.w > b.w
			end)

			-- Zona Hijau = elemen hijau atau elemen terlebar pertama
			local zoneItem = candidates[1]
			for _, item in ipairs(candidates) do
				if item.green and item.w >= barWidth * 0.08 then
					zoneItem = item
					break
				end
			end

			-- Ikan / Garis Target = elemen tersempit yang berbeda dari zoneItem
			local markerItem = candidates[#candidates]
			if markerItem == zoneItem then
				return false, 0.5, 0.5, 0.2
			end

			return true, markerItem.center, zoneItem.center, (zoneItem.w / barWidth)
		end)

		if ok then
			return active, mPos, zPos, zW
		end
		return false, 0.5, 0.5, 0.2
	end

	-- ========================================================================
	-- 3. UI PANEL (Tab Fishing QUANTUMBLOXHUB)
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
	PhaseLbl.Text = "IDLE  ·  " .. MapInfo.Name
	PhaseLbl.TextColor3 = Theme.Text
	PhaseLbl.Font = Enum.Font.GothamBold
	PhaseLbl.TextSize = 11
	PhaseLbl.TextXAlignment = Enum.TextXAlignment.Left

	local DiagLbl = Instance.new("TextLabel", StatusCard)
	DiagLbl.Size = UDim2.new(1, -24, 0, 14)
	DiagLbl.Position = UDim2.fromOffset(18, 24)
	DiagLbl.BackgroundTransparency = 1
	DiagLbl.Text = "Engine v12.0  ·  True-Hold Perfect + PD Minigame"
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
	HoldLbl.Text = "Cast Hold: " .. tostring(Config.HoldCastMs) .. " ms"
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

	-- Arah Lemparan (Kiri / Kanan)
	local DirCard = MakeCard(7, 32)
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
	DirBtn.Size = UDim2.fromOffset(80, 22)
	DirBtn.Position = UDim2.new(1, -86, 0.5, -11)
	DirBtn.BackgroundColor3 = Theme.AccentDark
	DirBtn.Text = "⇄ Ganti Arah"
	DirBtn.TextColor3 = Theme.Accent
	DirBtn.Font = Enum.Font.GothamBold
	DirBtn.TextSize = 10
	Instance.new("UICorner", DirBtn).CornerRadius = UDim.new(0, 6)

	-- Log Box
	local LogCard = MakeCard(8, 42)
	local LogLbl = Instance.new("TextLabel", LogCard)
	LogLbl.Size = UDim2.new(1, -16, 1, -8)
	LogLbl.Position = UDim2.fromOffset(8, 4)
	LogLbl.BackgroundTransparency = 1
	LogLbl.Text = "[SYSTEM] v12.0 siap. True-Hold Perfect Cast & Minigame aktif."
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
				SetCastHold(CacheUI.CastBtn, false)
				State.CastHeld = false
			end
			if State.HoldOn then
				SetMinigameHold(CacheUI.MiniBar, CacheUI.MiniOverlays, false)
				State.HoldOn = false
			end
			ProgFill.Size = UDim2.new(0, 0, 1, 0)
		end)
	end

	local function RunCycle(g)
		while State.Aktif and State.Gen == g do
			local ok, err = pcall(function()
				local castBtn, reelBtn = FindCastAndReelButtons(true)
				local miniNow = ScanMinigameReal()

				if not miniNow then
					-- ========================================================
					-- TAHAP 1 & 2: TAHAN CAST SAMPAI PERFECT CAST
					-- ========================================================
					if not reelBtn then
						if not castBtn then
							PhaseLbl.Text = "WAITING ROD  ·  Pasang Joran Dulu"
							Stripe.BackgroundColor3 = Theme.Danger
							Log("Pasang Fishing Rod agar tombol CAST muncul di kanan bawah.", true)
							WaitMs(1000, g)
							return
						end

						PhaseLbl.Text = "1. CASTING  ·  Menahan Perfect Cast"
						Stripe.BackgroundColor3 = Color3.fromRGB(251, 191, 36)
						lastBeat = os.clock()

						ApplyFacingDirection()
						if not WaitMs(Config.ResumeMs, g) then return end

						SetCastHold(castBtn, true)
						State.CastHeld = true

						local t0 = os.clock()
						local prevFt, prevT, peakFt = 0, t0, 0
						local meterEverSeen = false

						while (os.clock() - t0) < (Config.ChargeMax / 1000) do
							if not State.Aktif or State.Gen ~= g then ReleaseAll() return end
							lastBeat = os.clock()

							local found, ft, targetZone = ReadCastMeterReal()
							local now = os.clock()

							if found then
								meterEverSeen = true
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
									Log(string.format("Meter %.0f%% -> Lepas Perfect Cast!", ft * 100))
									break
								end

								prevFt, prevT = ft, now
							elseif not meterEverSeen then
								local holdTarget = Config.PerfectCast and (Config.HoldCastMs / 1000) or 0.45
								local elapsed = now - t0
								ProgFill.Size = UDim2.new(math.clamp(elapsed / holdTarget, 0, 1), 0, 1, 0)
								if elapsed >= holdTarget then
									Log(string.format("Timer Hold %d ms -> Lepas Cast!", Config.HoldCastMs))
									break
								end
							end

							task.wait(0.016)
						end

						ReleaseAll()
						if not WaitMs(320, g) then return end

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

						local cBtn, rBtn = FindCastAndReelButtons(false)
						if (os.clock() - biteT0) > 4.5 and cBtn and not rBtn and not activeMini then
							Log("Umpan kembali ke CAST, mengulang lemparan...")
							break
						end

						task.wait(0.03)
					end

					if not gotBite then
						return
					end
				end

				-- ============================================================
				-- TAHAP 4: ADU MEKANIK MINIGAME (ZONA HIJAU VS IKAN/GARIS EMAS)
				-- ============================================================
				PhaseLbl.Text = "3. MINIGAME  ·  Adu Mekanik Menarik Ikan"
				Stripe.BackgroundColor3 = Theme.Success
				Log("Minigame terdeteksi! Mengontrol zona hijau otomatis...")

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

						local lookAhead = 0.085
						local predMarker = mPos + (vm * lookAhead)
						local predZone = zPos + (vz * lookAhead)
						local predDiff = predMarker - predZone
						local deadzone = math.clamp(zWidth * 0.08, 0.01, 0.028)

						local wantHold = State.HoldOn
						if zPos >= 0.92 and mPos < 0.90 then
							wantHold = false
						elseif predDiff > deadzone then
							wantHold = true
						elseif predDiff < -deadzone then
							wantHold = false
						end

						if wantHold ~= State.HoldOn then
							SetMinigameHold(CacheUI.MiniBar, CacheUI.MiniOverlays, wantHold)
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
		PhaseLbl.Text = "IDLE  ·  " .. MapInfo.Name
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
		Log("Auto Fishing v12.0 aktif.")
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
		Config.HoldCastMs = math.max(300, Config.HoldCastMs - 50)
		HoldLbl.Text = "Cast Hold: " .. tostring(Config.HoldCastMs) .. " ms"
	end))

	table.insert(Conns, PlusBtn.MouseButton1Click:Connect(function()
		Config.HoldCastMs = math.min(3500, Config.HoldCastMs + 50)
		HoldLbl.Text = "Cast Hold: " .. tostring(Config.HoldCastMs) .. " ms"
	end))

	table.insert(Conns, DirBtn.MouseButton1Click:Connect(function()
		Config.CastDir = (Config.CastDir == "Right") and "Left" or "Right"
		DirLbl.Text = "Arah Lemparan: " .. Config.CastDir
		ApplyFacingDirection()
		Log("Arah lemparan diubah ke: " .. Config.CastDir)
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
