-- QUANTUMBLOXHUB: Client-Side Map Database & PlaceId Router
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")

local MapDatabase = {}

-- Konfigurasi spesifik berdasarkan PlaceId / GameId
MapDatabase.Profiles = {
	-- Profil khusus map "Own A World" (otomatis cocok dengan PlaceId aktif saat dijalankan)
	DefaultOwnAWorld = {
		MapName = "Own A World",
		InputMode = "HybridTouch", -- Mendukung Android Touch + PC Mouse
		DefaultSpot = { X = 0.58, Y = 0.82 },
		DefaultHoldMs = 1250,
		Keywords = {
			Remotes = { "fish", "rod", "cast", "reel", "bite", "hook", "catch", "bait", "bobber", "minigame" },
			Water = { "water", "pond", "pool", "ocean", "sea", "lake", "river", "lava", "acid" }
		}
	}
}

-- Memindai struktur publik client-side (ReplicatedStorage & Workspace) untuk map aktif
function MapDatabase.BuildClientMap(customPlaceId)
	local placeId = customPlaceId or game.PlaceId
	local gameId = game.GameId
	local mapName = "Own A World"

	pcall(function()
		local info = MarketplaceService:GetProductInfo(placeId)
		if info and info.Name then
			mapName = info.Name
		end
	end)

	local profile = MapDatabase.Profiles[placeId] or MapDatabase.Profiles.DefaultOwnAWorld
	local mapped = {
		PlaceId = placeId,
		GameId = gameId,
		Name = mapName,
		Profile = profile,
		Remotes = {},
		Modules = {},
		WaterParts = {}
	}

	-- 1. Pemetaan Jalur Komunikasi & Modul Publik (ReplicatedStorage)
	pcall(function()
		for _, obj in ipairs(ReplicatedStorage:GetDescendants()) do
			local lowerName = string.lower(obj.Name)
			local isMatch = false
			for _, kw in ipairs(profile.Keywords.Remotes) do
				if string.find(lowerName, kw, 1, true) then
					isMatch = true
					break
				end
			end

			if isMatch then
				if obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction") then
					table.insert(mapped.Remotes, {
						Name = obj.Name,
						Class = obj.ClassName,
						Path = obj:GetFullName(),
						Instance = obj
					})
				elseif obj:IsA("ModuleScript") then
					local okMod, data = pcall(require, obj)
					table.insert(mapped.Modules, {
						Name = obj.Name,
						Path = obj:GetFullName(),
						Data = okMod and data or nil
					})
				end
			end
		end
	end)

	-- 2. Pemetaan Objek Air di Workspace di sekitar karakter
	pcall(function()
		local lp = Players.LocalPlayer
		local hrp = lp and lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
		for _, obj in ipairs(workspace:GetDescendants()) do
			if obj:IsA("BasePart") then
				local lowerName = string.lower(obj.Name)
				local isWater = (obj.Material == Enum.Material.Water)
				if not isWater then
					for _, wKw in ipairs(profile.Keywords.Water) do
						if string.find(lowerName, wKw, 1, true) then
							isWater = true
							break
						end
					end
				end

				if isWater then
					local dist = hrp and (obj.Position - hrp.Position).Magnitude or 0
					if not hrp or dist <= 65 then
						table.insert(mapped.WaterParts, {
							Part = obj,
							Position = obj.Position,
							Distance = dist
						})
					end
				end
			end
		end

		table.sort(mapped.WaterParts, function(a, b)
			return a.Distance < b.Distance
		end)
	end)

	return mapped
end

return MapDatabase
