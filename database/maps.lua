-- QUANTUMBLOXHUB Database: Map Mechanism Registry & Persistent Cache (v2.0)
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")

local MapsLib = {}

local CACHE_FILE = "QUANTUMBLOXHUB_mapcache.json"

-- Default map profiles keyed by game signature or PlaceId
local Profiles = {
	OWN_A_WORLD = {
		MapId = "OWN_A_WORLD",
		DisplayName = "Own A World",
		ExpectedPlaceVersion = 0, -- Updated dynamically on first verified scan
		Keywords = { "own a world", "ownaworld" },
		UIHints = {
			HotbarMinY = 0.78,
			HotbarMinX = 0.20,
			HotbarMaxX = 0.80,
		},
		BaitKeywords = {
			"bait", "worm", "shrimp", "minnow", "grub", "leech",
			"lure", "glow worm", "abyssal bait", "magnet bait",
			"cricket", "larva", "prawn", "squid", "krill", "roe", "maggot", "chum",
		},
		NonBaitExclusions = {
			"rod", "pole", "wrench", "lock", "door", "block", "seed",
			"tree", "gem", "coin", "xp", "level", "quest", "shop", "menu",
		},
		-- Maps numeric asset ID (e.g. "123456789") -> { name = "Glow Worm", source = "Catalog" }
		BaitIconMap = {},
		-- Stores discovered RemoteEvent / RemoteFunction paths and argument templates
		Remotes = {
			EquipBaitPath = nil,
			EquipBaitArgs = nil,
		},
	},
}

local function NormalizeAssetId(rawImage)
	if type(rawImage) ~= "string" or rawImage == "" then
		return nil
	end
	local digits = string.match(rawImage, "(%d+)")
	return digits
end

local function DetectGameTitle()
	local ok, info = pcall(function()
		return MarketplaceService:GetProductInfo(game.PlaceId)
	end)
	if ok and type(info) == "table" and type(info.Name) == "string" then
		return info.Name
	end
	return "Unknown Experience"
end

local function LoadPersistedCache(profile)
	if type(isfile) ~= "function" or type(readfile) ~= "function" then
		return
	end
	pcall(function()
		if not isfile(CACHE_FILE) then
			return
		end
		local raw = readfile(CACHE_FILE)
		local decoded = HttpService:JSONDecode(raw)
		if type(decoded) ~= "table" then
			return
		end
		local entry = decoded[tostring(game.PlaceId)] or decoded[profile.MapId]
		if type(entry) ~= "table" then
			return
		end
		if type(entry.BaitIconMap) == "table" then
			for assetId, meta in pairs(entry.BaitIconMap) do
				if type(meta) == "table" and type(meta.name) == "string" then
					profile.BaitIconMap[tostring(assetId)] = meta
				end
			end
		end
		if type(entry.Remotes) == "table" then
			if type(entry.Remotes.EquipBaitPath) == "string" then
				profile.Remotes.EquipBaitPath = entry.Remotes.EquipBaitPath
			end
			if type(entry.Remotes.EquipBaitArgs) == "table" then
				profile.Remotes.EquipBaitArgs = entry.Remotes.EquipBaitArgs
			end
		end
		if type(entry.ExpectedPlaceVersion) == "number" and entry.ExpectedPlaceVersion > 0 then
			profile.ExpectedPlaceVersion = entry.ExpectedPlaceVersion
		end
	end)
end

function MapsLib.SavePersistedCache(profile)
	if not profile or type(writefile) ~= "function" then
		return false
	end
	local ok = pcall(function()
		local rootData = {}
		if type(isfile) == "function" and type(readfile) == "function" and isfile(CACHE_FILE) then
			local okRead, existing = pcall(readfile, CACHE_FILE)
			if okRead and type(existing) == "string" then
				local okDec, dec = pcall(function()
					return HttpService:JSONDecode(existing)
				end)
				if okDec and type(dec) == "table" then
					rootData = dec
				end
			end
		end

		local payload = {
			MapId = profile.MapId,
			DisplayName = profile.DisplayName,
			PlaceId = game.PlaceId,
			ExpectedPlaceVersion = game.PlaceVersion,
			BaitIconMap = profile.BaitIconMap,
			Remotes = profile.Remotes,
			UpdatedAt = os.time(),
		}

		rootData[tostring(game.PlaceId)] = payload
		rootData[profile.MapId] = payload
		writefile(CACHE_FILE, HttpService:JSONEncode(rootData))
	end)
	return ok
end

function MapsLib.RegisterBaitIcon(profile, rawImage, baitName, sourceTag)
	if not profile or type(baitName) ~= "string" or baitName == "" then
		return false
	end
	local assetId = NormalizeAssetId(rawImage)
	if not assetId then
		return false
	end
	profile.BaitIconMap[assetId] = {
		name = baitName,
		source = sourceTag or "Verified",
	}
	return true
end

function MapsLib.LookupBaitByIcon(profile, rawImage)
	if not profile or type(profile.BaitIconMap) ~= "table" then
		return nil
	end
	local assetId = NormalizeAssetId(rawImage)
	if not assetId then
		return nil
	end
	return profile.BaitIconMap[assetId]
end

function MapsLib.BuildClientMap(placeId)
	local title = DetectGameTitle()
	local lowerTitle = string.lower(title)
	local chosen = Profiles.OWN_A_WORLD

	if not string.find(lowerTitle, "own a world", 1, true) then
		chosen = {
			MapId = "PLACE_" .. tostring(placeId or game.PlaceId),
			DisplayName = title,
			ExpectedPlaceVersion = game.PlaceVersion,
			Keywords = {},
			UIHints = Profiles.OWN_A_WORLD.UIHints,
			BaitKeywords = Profiles.OWN_A_WORLD.BaitKeywords,
			NonBaitExclusions = Profiles.OWN_A_WORLD.NonBaitExclusions,
			BaitIconMap = {},
			Remotes = {
				EquipBaitPath = nil,
				EquipBaitArgs = nil,
			},
		}
	end

	LoadPersistedCache(chosen)

	local versionDrifted = false
	if chosen.ExpectedPlaceVersion and chosen.ExpectedPlaceVersion > 0 and game.PlaceVersion ~= chosen.ExpectedPlaceVersion then
		versionDrifted = true
	elseif not chosen.ExpectedPlaceVersion or chosen.ExpectedPlaceVersion == 0 then
		chosen.ExpectedPlaceVersion = game.PlaceVersion
	end

	chosen.ActivePlaceId = placeId or game.PlaceId
	chosen.CurrentPlaceVersion = game.PlaceVersion
	chosen.VersionDrifted = versionDrifted

	return chosen
end

return MapsLib
