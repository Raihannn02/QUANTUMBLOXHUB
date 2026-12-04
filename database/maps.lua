-- QUANTUMBLOXHUB: Client-Side Map & UI Structure Inspector
local Players = game:GetService("Players")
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
			MinigamePrompt = "click & hold anywhere",
			CatchModal = "catch landed"
		}
	}
}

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

	local profile = MapDatabase.Profiles.OwnAWorld
	local mapped = {
		PlaceId = placeId,
		GameId = gameId,
		Name = resolvedName,
		Profile = profile,
		ScreenGuis = {},
		CharacterBillboards = {}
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
		local lp = Players.LocalPlayer
		local char = lp and lp.Character
		if char then
			for _, obj in ipairs(char:GetDescendants()) do
				if obj:IsA("BillboardGui") or obj:IsA("SurfaceGui") then
					table.insert(mapped.CharacterBillboards, obj.Name)
				end
			end
		end
	end)

	return mapped
end

return MapDatabase
