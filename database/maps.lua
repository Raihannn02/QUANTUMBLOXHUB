-- QUANTUMBLOXHUB Database: Map Mechanism Registry & Persistent Cache (v2.1)
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")

local MapsLib = {}
local CACHE_FILE = "QUANTUMBLOXHUB_mapcache.json"
local LEGACY_CACHE_FILE = "QUANTUMBLOXHUB_mapcache_v2.json"

local function ReadCacheTable(fileName)
	if type(isfile) ~= "function" or type(readfile) ~= "function" then
		return nil
	end
	local ok, decoded = pcall(function()
		if not isfile(fileName) then
			return nil
		end
		local raw = readfile(fileName)
		return HttpService:JSONDecode(raw)
	end)
	if ok and type(decoded) == "table" then
		return decoded
	end
	return nil
end

local Profiles = {
	OWN_A_WORLD = {
		MapId = "OWN_A_WORLD",
		DisplayName = "Own A World",
		ExpectedPlaceVersion = 0,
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
		BaitIconMap = {},
		Remotes = {
			EquipBaitPath = nil,
			EquipBaitArgs = nil,
			DiscoveredRemotes = {},
		},
	},
}

local function NormalizeSlotSignature(rawSig)
	-- Full spritesheet signature (ID + rect + color) so different cells of a
	-- shared spritesheet never collide. Matches AutoFishing's BuildImageSignature.
	if type(rawSig) ~= "string" or rawSig == "" then
		return nil
	end
	return rawSig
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
	for _, fileName in ipairs({ CACHE_FILE, LEGACY_CACHE_FILE }) do
		local decoded = ReadCacheTable(fileName)
		if decoded then
			local entry = decoded[tostring(game.PlaceId)] or decoded[profile.MapId]
			if type(entry) == "table" then
				pcall(function()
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
						if type(entry.Remotes.DiscoveredRemotes) == "table" then
							profile.Remotes.DiscoveredRemotes = entry.Remotes.DiscoveredRemotes
						end
					end
					if type(entry.ExpectedPlaceVersion) == "number" and entry.ExpectedPlaceVersion > 0 then
						profile.ExpectedPlaceVersion = entry.ExpectedPlaceVersion
					end
				end)
				return
			end
		end
	end
end

function MapsLib.SavePersistedCache(profile)
	if not profile or type(writefile) ~= "function" then
		return false
	end
	local ok = pcall(function()
		-- Merge legacy cache first so old mappings are preserved, then overlay current file
		local rootData = ReadCacheTable(LEGACY_CACHE_FILE) or {}
		local primary = ReadCacheTable(CACHE_FILE)
		if primary then
			for k, v in pairs(primary) do
				rootData[k] = v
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

function MapsLib.RegisterBaitIcon(profile, rawSig, baitName, sourceTag)
	if not profile or type(baitName) ~= "string" or baitName == "" then
		return false
	end
	local sig = NormalizeSlotSignature(rawSig)
	if not sig then
		return false
	end
	profile.BaitIconMap[sig] = {
		name = baitName,
		source = sourceTag or "Verified",
	}
	return true
end

function MapsLib.LookupBaitByIcon(profile, rawSig)
	if not profile or type(profile.BaitIconMap) ~= "table" then
		return nil
	end
	local sig = NormalizeSlotSignature(rawSig)
	if not sig then
		return nil
	end
	return profile.BaitIconMap[sig]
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
				DiscoveredRemotes = {},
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