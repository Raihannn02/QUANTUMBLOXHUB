-- QUANTUMBLOXHUB Module: Safe Read-Only Map Inspector (v2.1 - Zero ModuleScript require)
local ReplicatedStorage = game:GetService("ReplicatedStorage")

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

function MapInspector.ScanReplicatedCatalog(profile, mapsLib)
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
				candidateName = StripRichText(attrName)
			elseif MapInspector.IsBaitName(profile, desc.Name) then
				candidateName = StripRichText(desc.Name)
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
				if candidateImg and mapsLib and type(mapsLib.RegisterBaitIcon) == "function" then
					if mapsLib.RegisterBaitIcon(profile, "ID:" .. candidateImg, candidateName, "ReplicatedStorage") then
						discoveredCount = discoveredCount + 1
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

function MapInspector.DiscoverGameRemotes(profile, mapsLib)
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
		if mapsLib and type(mapsLib.SavePersistedCache) == "function" then
			mapsLib.SavePersistedCache(profile)
		end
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

return MapInspector