--[[
    QUANTUMBLOXHUB — Map & Game Registry
    Untuk menambah dukungan map/game baru:
      1. Buat file modul terisolasi di games/<slug>.lua (export fungsi M.init(ctx)).
      2. Tambahkan 1 entri baru ke tabel GAMES di bawah ini.
      3. Tidak perlu menyentuh logic Own A World atau map lain.
]]

local Registry = {}

Registry.BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"

Registry.GAMES = {
    {
        id = "own-a-world",
        name = "Own A World",
        version = "v1.6.8",
        placeIds = { 118025312533758 },
        gameIds = { 10769657998 },
        path = "games/own-a-world.lua",
        -- url opsional: jika diisi, router memuat langsung dari URL tersebut (seperti endpoint per-map)
        -- url = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main/games/own-a-world.lua",
    },
    {
        id = "toilet-tower-defense",
        name = "Toilet Tower Defense",
        version = "v2.5.0",
        placeIds = { 13775256536 },
        gameIds = { 4778845442 },
        path = "games/toilet-tower-defense.lua",
    },
    {
        id = "my-anime-mine",
        name = "My Anime Mine",
        version = "v2.9.0",
        minimalistHud = true,
        placeIds = { 79389059854988 },
        gameIds = { 10740316645 },
        path = "games/my-anime-mine.lua",
    },
    {
        id = "anime-pixel-legends",
        name = "Anime Pixel Legends",
        version = "v1.5.0",
        minimalistHud = true,
        placeIds = { 127888232241302 },
        gameIds = { 10774764208 },
        path = "games/anime-pixel-legends.lua",
    },
    {
        id = "chop-a-tree-and-grow-an-egg",
        name = "Chop a Tree and Grow an Egg",
        version = "v2.1.0",
        minimalistHud = true,
        placeIds = { 86473586185495 },
        gameIds = { 10774649708 },
        path = "games/chop-a-tree-and-grow-an-egg.lua",
    },
    -- Contoh template untuk map baru:
    -- {
    --     id = "anime-mine",
    --     name = "Anime Mine",
    --     version = "v1.0.0",
    --     placeIds = { 123456789 },
    --     gameIds = { 987654321 },
    --     path = "games/anime-mine.lua",
    --     -- atau endpoint eksternal:
    --     -- url = "https://hiphub.cloud/api/script-roblox/anime-mine",
    -- },
}

local function containsId(list, target)
    if type(list) ~= "table" or not target or target == 0 then
        return false
    end
    for _, id in ipairs(list) do
        if id == target then
            return true
        end
    end
    return false
end

function Registry.resolve(placeId, gameId)
    placeId = placeId or game.PlaceId
    gameId = gameId or game.GameId

    -- Prioritas 1: cocokkan PlaceId secara spesifik
    for _, entry in ipairs(Registry.GAMES) do
        if containsId(entry.placeIds, placeId) then
            return entry
        end
    end

    -- Prioritas 2: cocokkan GameId (UniverseId) agar sub-place dalam game yang sama tetap terdeteksi
    for _, entry in ipairs(Registry.GAMES) do
        if containsId(entry.gameIds, gameId) then
            return entry
        end
    end

    return nil
end

function Registry.getModuleUrl(entry, baseUrl)
    if type(entry) ~= "table" then
        return nil
    end
    if type(entry.url) == "string" and entry.url ~= "" then
        return entry.url
    end
    local root = (baseUrl or Registry.BASE_URL):gsub("/+$", "")
    local rel = tostring(entry.path or ""):gsub("^/+", "")
    return root .. "/" .. rel
end

return Registry
