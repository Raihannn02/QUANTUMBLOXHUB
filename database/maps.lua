-- QUANTUMBLOXHUB: Safe Map & Fishing Profile Database v2.0 (Zero-Freeze)
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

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

function MapDatabase.BuildClientMap(customPlaceId)
	local placeId = tonumber(customPlaceId) or game.PlaceId
	local gameId = game.GameId
	local profile = MapDatabase.Profiles.OwnAWorld

	local screenGuis = {}
	pcall(function()
		local lp = Players.LocalPlayer
		local pg = lp and lp:FindFirstChild("PlayerGui")
		if pg then
			for _, child in ipairs(pg:GetChildren()) do
				if child:IsA("LayerCollector") and child.Name ~= "QUANTUMBLOXHUB" then
					table.insert(screenGuis, child.Name)
				end
			end
		end
	end)

	-- Hanya membaca nama Remote di level atas ReplicatedStorage (tanpa require atau deep scan)
	local remotes = {}
	pcall(function()
		for _, child in ipairs(ReplicatedStorage:GetChildren()) do
			if child:IsA("RemoteEvent") or child:IsA("RemoteFunction") then
				table.insert(remotes, child.Name)
			end
		end
	end)

	return {
		PlaceId = placeId,
		GameId = gameId,
		Name = profile.MapName,
		Profile = profile,
		ScreenGuis = screenGuis,
		Remotes = remotes
	}
end

return MapDatabase
