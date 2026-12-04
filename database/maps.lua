-- QUANTUMBLOXHUB: Own A World Live Database, Item & UI Extractor
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")

local MapDatabase = {}

MapDatabase.Profiles = {
	OwnAWorld = {
		MapName = "Own A World",
		DefaultHoldMs = 1050,
		TargetFill = 0.88,
		UIKeywords = {
			CastButton = "cast",
			ReelBanner = "reel in",
			PerfectText = "perfect cast",
			MinigamePrompt = "click & hold",
			CatchModal = "catch landed",
			GotItBtn = "got it"
		}
	}
}

-- Mengekstrak daftar item, ikan, dan rod dari ModuleScript di ReplicatedStorage
function MapDatabase.ExtractGameItems()
	local extracted = {
		Items = {},
		FishingData = {},
		ModuleCount = 0,
		TotalEntries = 0
	}

	local keywords = { "fish", "rod", "bait", "item", "catch", "loot", "rarity", "ocean", "sea" }

	pcall(function()
		for _, desc in ipairs(ReplicatedStorage:GetDescendants()) do
			if desc:IsA("ModuleScript") then
				local fullLower = string.lower(desc:GetFullName())
				local matched = false
				for _, kw in ipairs(keywords) do
					if string.find(fullLower, kw, 1, true) then
						matched = true
						break
					end
				end

				if matched then
					local okReq, modData = pcall(require, desc)
					if okReq and type(modData) == "table" then
						extracted.ModuleCount = extracted.ModuleCount + 1
						extracted.FishingData[desc.Name] = modData

						for key, val in pairs(modData) do
							if type(val) == "table" then
								local itemName = val.Name or val.DisplayName or val.Title or tostring(key)
								local rarity = val.Rarity or val.Tier or "Common"
								local price = val.Price or val.Value or val.SellPrice or 0
								table.insert(extracted.Items, {
									Id = tostring(key),
									Name = tostring(itemName),
									Rarity = tostring(rarity),
									Price = tonumber(price) or 0,
									Source = desc.Name
								})
								extracted.TotalEntries = extracted.TotalEntries + 1
							end
						end
					end
				end
			end
		end
	end)

	return extracted
end

function MapDatabase.BuildClientMap(customPlaceId)
	local placeId = customPlaceId or game.PlaceId
	local gameId = game.GameId
	local resolvedName = "Own A World"

	pcall(function()
		local info = MarketplaceService:GetProductInfo(placeId)
		if info and info.Name and #info.Name > 0 then
			resolvedName = info.Name
		end
	end)

	local itemDB = MapDatabase.ExtractGameItems()
	local mapped = {
		PlaceId = placeId,
		GameId = gameId,
		Name = resolvedName,
		Profile = MapDatabase.Profiles.OwnAWorld,
		Database = itemDB,
		ScreenGuis = {},
		Remotes = {}
	}

	pcall(function()
		local lp = Players.LocalPlayer
		local pg = lp and lp:FindFirstChild("PlayerGui")
		if pg then
			for _, gui in ipairs(pg:GetChildren()) do
				if gui:IsA("LayerCollector") and gui.Name ~= "QUANTUMBLOXHUB" then
					table.insert(mapped.ScreenGuis, gui.Name)
				end
			end
		end
	end)

	pcall(function()
		for _, desc in ipairs(ReplicatedStorage:GetDescendants()) do
			if desc:IsA("RemoteEvent") or desc:IsA("RemoteFunction") then
				local n = string.lower(desc.Name)
				if string.find(n, "fish") or string.find(n, "cast") or string.find(n, "reel") or string.find(n, "catch") then
					table.insert(mapped.Remotes, desc.Name)
				end
			end
		end
	end)

	return mapped
end

return MapDatabase
