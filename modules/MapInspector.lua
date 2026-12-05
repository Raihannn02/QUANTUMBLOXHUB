-- QUANTUMBLOXHUB Module: Client Map Inspector & Remote Capture (v1.0)
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local LocalPlayer = Players.LocalPlayer
local MapInspector = {}

local function StripRichText(str)
	local s = tostring(str or "")
	s = string.gsub(s, "<[^>]+>", "")
	s = string.gsub(s, "&amp;", "&")
	return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

function MapInspector.IsBaitName(profile, rawStr)
	local lower = string.lower(StripRichText(rawStr))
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

-- Recursively inspect client ModuleScript data tables in ReplicatedStorage for Bait Name + Asset ID pairs
function MapInspector.ScanReplicatedCatalog(profile, mapsLib)
	if not profile then
		return 0
	end

	local discoveredCount = 0
	local visitedTables = setmetatable({}, { __mode = "k" })

	local function ExtractFromTable(tbl, keyHint, depth)
		if type(tbl) ~= "table" or depth > 6 or visitedTables[tbl] then
			return
		end
		visitedTables[tbl] = true

		local candidateName = nil
		local candidateImage = nil
		local isBaitCategory = false

		local catVal = tbl.Category or tbl.Type or tbl.ItemType or tbl.Tag or tbl.Group
		if type(catVal) == "string" and string.find(string.lower(catVal), "bait", 1, true) then
			isBaitCategory = true
		end

		local nameFields = { "DisplayName", "Name", "Title", "ItemName", "Label" }
		for _, f in ipairs(nameFields) do
			if type(tbl[f]) == "string" and tbl[f] ~= "" then
				candidateName = StripRichText(tbl[f])
				break
			end
		end
		if not candidateName and type(keyHint) == "string" and keyHint ~= "" then
			candidateName = StripRichText(keyHint)
		end

		local iconFields = { "Image", "Icon", "ImageId", "IconId", "Texture", "AssetId", "Sprite" }
		for _, f in ipairs(iconFields) do
			local v = tbl[f]
			if type(v) == "string" and string.find(v, "%d+") then
				candidateImage = v
				break
			elseif type(v) == "number" and v > 10000 then
				candidateImage = "rbxassetid://" .. tostring(math.floor(v))
				break
			end
		end

		if candidateName and candidateImage and (isBaitCategory or MapInspector.IsBaitName(profile, candidateName)) then
			if mapsLib and type(mapsLib.RegisterBaitIcon) == "function" then
				if mapsLib.RegisterBaitIcon(profile, candidateImage, candidateName, "ReplicatedStorage") then
					discoveredCount = discoveredCount + 1
				end
			else
				local digits = string.match(candidateImage, "(%d+)")
				if digits then
					profile.BaitIconMap[digits] = { name = candidateName, source = "ReplicatedStorage" }
					discoveredCount = discoveredCount + 1
				end
			end
		end

		local childIter = 0
		for k, v in pairs(tbl) do
			childIter = childIter + 1
			if childIter > 400 then
				break
			end
			if type(v) == "table" then
				ExtractFromTable(v, type(k) == "string" and k or nil, depth + 1)
			end
		end
	end

	local catalogHints = { "item", "bait", "fish", "catalog", "data", "config", "database", "inventory", "registry" }
	pcall(function()
		for _, desc in ipairs(ReplicatedStorage:GetDescendants()) do
			if desc:IsA("ModuleScript") then
				local mLower = string.lower(desc.Name)
				local relevant = false
				for _, hint in ipairs(catalogHints) do
					if string.find(mLower, hint, 1, true) then
						relevant = true
						break
					end
				end
				if relevant then
					local okReq, modData = pcall(require, desc)
					if okReq and type(modData) == "table" then
						ExtractFromTable(modData, desc.Name, 1)
					end
				end
			end
		end
	end)

	if discoveredCount > 0 and mapsLib and type(mapsLib.SavePersistedCache) == "function" then
		mapsLib.SavePersistedCache(profile)
	end

	return discoveredCount
end

-- Inspect visible Hotbar/Inventory slots and return structured metadata (including rbxassetid icons)
function MapInspector.InspectVisibleSlots(isOurHubFn)
	local results = {}
	local pg = LocalPlayer and LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then
		return results
	end

	local cam = workspace.CurrentCamera
	local vp = (cam and cam.ViewportSize) or Vector2.new(1280, 720)
	local seenSlots = {}

	pcall(function()
		for _, obj in ipairs(pg:GetDescendants()) do
			if (not isOurHubFn or not isOurHubFn(obj)) and obj.Visible and (
				obj:IsA("GuiButton") or obj:IsA("Frame") or obj:IsA("ImageLabel") or obj:IsA("CanvasGroup")
			) then
				local w, h = obj.AbsoluteSize.X, obj.AbsoluteSize.Y
				if w >= 24 and w <= 125 and h >= 24 and h <= 125 then
					local aspect = w / math.max(h, 1)
					if aspect >= 0.72 and aspect <= 1.38 then
						local imageId = nil
						local stackQty = nil

						if (obj:IsA("ImageLabel") or obj:IsA("ImageButton")) and obj.Image ~= "" then
							imageId = string.match(obj.Image, "(%d+)")
						end

						for _, ch in ipairs(obj:GetDescendants()) do
							if (ch:IsA("ImageLabel") or ch:IsA("ImageButton")) and ch.Visible and ch.Image ~= "" and not imageId then
								imageId = string.match(ch.Image, "(%d+)")
							elseif ch:IsA("TextLabel") and ch.Visible and ch.Text ~= "" then
								local numStr = string.match(string.lower(StripRichText(ch.Text)), "^[x×]?(%d+)$")
								if numStr and not stackQty then
									stackQty = tonumber(numStr)
								end
							end
						end

						local posKey = math.floor(obj.AbsolutePosition.X / 12) .. "_" .. math.floor(obj.AbsolutePosition.Y / 12)
						if imageId and stackQty and stackQty > 0 and not seenSlots[posKey] then
							seenSlots[posKey] = true
							local cy = (obj.AbsolutePosition.Y + h * 0.5) / math.max(vp.Y, 1)
							table.insert(results, {
								slotObj = obj,
								imageId = imageId,
								quantity = stackQty,
								zone = (cy >= 0.78) and "Hotbar" or "Inventory",
								path = obj:GetFullName(),
							})
						end
					end
				end
			end
		end
	end)

	table.sort(results, function(a, b)
		return a.slotObj.AbsolutePosition.X < b.slotObj.AbsolutePosition.X
	end)
	return results
end

-- Resolve a stored RemoteEvent/RemoteFunction path safely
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
	if cur and (cur:IsA("RemoteEvent") or cur:IsA("RemoteFunction")) then
		return cur
	end
	return nil
end

-- Short-lived (10s) Remote Spy capture for manual bait equip action; automatically unhooks afterward
function MapInspector.CaptureEquipRemoteOnce(timeoutSec, onCaptured, onTimeout)
	if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" or type(checkcaller) ~= "function" then
		if onTimeout then
			onTimeout("Executor does not support hookmetamethod for Remote Capture")
		end
		return false
	end

	local active = true
	local oldNamecall = nil

	local function RestoreHook()
		if not active then
			return
		end
		active = false
		if oldNamecall then
			pcall(function()
				hookmetamethod(game, "__namecall", oldNamecall)
			end)
			oldNamecall = nil
		end
	end

	local okHook = pcall(function()
		oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
			local method = getnamecallmethod()
			if active and not checkcaller() and (method == "FireServer" or method == "InvokeServer") then
				if typeof(self) == "Instance" and (self:IsA("RemoteEvent") or self:IsA("RemoteFunction")) then
					local rName = string.lower(self.Name)
					local args = { ... }
					local looksRelevant = string.find(rName, "bait", 1, true)
						or string.find(rName, "equip", 1, true)
						or string.find(rName, "item", 1, true)
						or string.find(rName, "slot", 1, true)
						or string.find(rName, "inv", 1, true)
						or string.find(rName, "fish", 1, true)

					if not looksRelevant then
						for _, a in ipairs(args) do
							if type(a) == "string" and (
								string.find(string.lower(a), "bait", 1, true)
								or string.find(string.lower(a), "worm", 1, true)
								or string.find(string.lower(a), "equip", 1, true)
							) then
								looksRelevant = true
								break
							end
						end
					end

					if looksRelevant then
						local pathStr = self:GetFullName()
						task.defer(function()
							RestoreHook()
							if onCaptured then
								onCaptured(pathStr, method, args)
							end
						end)
					end
				end
			end
			return oldNamecall(self, ...)
		end)
	end)

	if not okHook then
		RestoreHook()
		if onTimeout then
			onTimeout("Failed to initialize temporary namecall hook")
		end
		return false
	end

	task.delay(timeoutSec or 10, function()
		if active then
			RestoreHook()
			if onTimeout then
				onTimeout("Remote capture timed out (10s) — no equip remote detected")
			end
		end
	end)

	return true
end

return MapInspector
