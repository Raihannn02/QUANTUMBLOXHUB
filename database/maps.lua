-- QUANTUMBLOXHUB: Client-Side Map Database & PlaceId Inspector
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")

local MapDatabase = {}

MapDatabase.Profiles = {
	OwnAWorld = {
		MapName = "Own A World",
		DefaultHoldMs = 1100,
		TargetFill = 0.88,
		Keywords = {
			Remotes = { "fish", "rod", "cast", "reel", "bite", "hook", "catch", "bait", "bobber", "net" },
			Guis = { "fish", "cast", "reel", "minigame", "rod", "hud", "main" }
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
		Remotes = {},
		ScreenGuis = {},
		CharacterGuis = {}
	}

	-- 1. Pemetaan RemoteEvent / RemoteFunction di ReplicatedStorage
	pcall(function()
		for _, obj in ipairs(ReplicatedStorage:GetDescendants()) do
			if obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction") then
				local lowerName = string.lower(obj.Name)
				for _, kw in ipairs(profile.Keywords.Remotes) do
					if string.find(lowerName, kw, 1, true) then
						table.insert(mapped.Remotes, {
							Name = obj.Name,
							Class = obj.ClassName,
							Path = obj:GetFullName()
						})
						break
					end
				end
			end
		end
	end)

	-- 2. Pemetaan Layer UI di PlayerGui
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

	-- 3. Pemetaan BillboardGui / SurfaceGui pada Character
	pcall(function()
		local lp = Players.LocalPlayer
		local char = lp and lp.Character
		if char then
			for _, obj in ipairs(char:GetDescendants()) do
				if obj:IsA("BillboardGui") or obj:IsA("SurfaceGui") then
					table.insert(mapped.CharacterGuis, obj.Name)
				end
			end
		end
	end)

	return mapped
end

return MapDatabase
