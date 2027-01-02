--[[
    QUANTUMBLOXHUB - Universal Kaitun for My Anime Mine

    One file for every place that runs plain Roblox scripts: cloud farms (ZeroFarm, the Universal mode of W Service)
    and normal executors. It plays a fresh account from the unfinished tutorial up to the newest zone by itself.
    It does not use and is not used by main.lua, core/* or games/*.

    New zones: every price, research tree, pickaxe and miner is read from the game's own modules while it runs,
    so a zone the game adds later is played with its real numbers. The tables further down (Z1-Z17) are only used
    where a platform cannot open those modules; zones after Z17 are then learned from the server's answers.

    Light mode: on W Service the script lowers the frame rate and removes what the farm does not use (menus, effects,
    other plots, the game's own scripts), because every account there is paid by its CPU and memory.

    Optional, before the script:
        _G.KaitunConfig = {
            MaxDamageLevel = 70,   -- damage level per miner, 0 = no limit
            UsePotions = true,     -- drink the potions the account gets as rewards; false keeps them
            LightMode = true,      -- light mode on other platforms too; false turns it off everywhere
            Webhook = "https://discord.com/api/webhooks/...",  -- Track Stats: one Discord card per account
            WebhookMinutes = 5,    -- how often the card is updated, 1 to 60
        }

    Track Stats: the webhook link belongs in the config only, never in this file. This file is public, and everyone
    who has the link can post to the channel.
]]

local VERSION = "1.3.0"
local PLACE_IDS = { [79389059854988] = true }
local GAME_IDS = { [10740316645] = true }

local SHARED = _G
if type(getgenv) == "function" then
    local ok, env = pcall(getgenv)
    if ok and type(env) == "table" then
        SHARED = env
    end
end

if not (PLACE_IDS[game.PlaceId] or GAME_IDS[game.GameId]) then
    warn("[Kaitun] This script is for My Anime Mine only")
    return
end

-- Running the script again replaces the copy that is already running.
if type(SHARED.QBX_KAITUN_STOP) == "function" then
    pcall(SHARED.QBX_KAITUN_STOP)
end

local running = true
local connections = {}

local function stop()
    running = false
    for _, connection in ipairs(connections) do
        pcall(function()
            if type(connection) == "function" then
                connection()
            else
                connection:Disconnect()
            end
        end)
    end
    connections = {}
end
SHARED.QBX_KAITUN_STOP = stop

local userConfig = type(SHARED.KaitunConfig) == "table" and SHARED.KaitunConfig
    or (type(_G.KaitunConfig) == "table" and _G.KaitunConfig)
    or {}
local config = {
    MaxDamageLevel = math.clamp(math.floor(tonumber(userConfig.MaxDamageLevel) or 70), 0, 1000),
    UsePotions = userConfig.UsePotions ~= false,
    Webhook = userConfig.Webhook,
    WebhookMinutes = math.clamp(tonumber(userConfig.WebhookMinutes) or 5, 1, 60),
}

-- W Service is the only platform with this table.
local WS = type(WService) == "table" and WService or nil
local LIGHT = userConfig.LightMode == true or (userConfig.LightMode ~= false and WS ~= nil)
if LIGHT and type(setfpscap) == "function" then
    pcall(setfpscap, 15)
end

-- The boot block of v1.1.0 also removed the character and the plot, so nothing could be sold. A folder that still
-- has it joins once more without it; the note is kept for the account and the block skips itself while it is valid.
if WS and SHARED.QBX_KAITUN_BOOST == true then
    warn("[Kaitun] The old boost block stops the farm: joining again without it. Use the normal loader instead")
    pcall(function()
        WS.boost.memo("plain " .. tostring(math.floor(os.time() + 365 * 86400)))
    end)
    while running do
        pcall(function()
            game:GetService("TeleportService"):Teleport(game.PlaceId, game:GetService("Players").LocalPlayer)
        end)
        task.wait(30)
    end
    return
end

if not game:IsLoaded() then
    game.Loaded:Wait()
end

-- ============================================================================
-- Tables Z1-Z17 (from the live MineConfig, 2026-12-28), used where the game cannot be read
-- ============================================================================
local DATA = (function()
    local D = {
        -- Built-in Kaitun defaults
        KAITUN = {
            SELL_EVERY = 40,
            TAKE_EVERY = 40,
            EQUIP_EVERY = 20,
            TAP_EVERY = 0.6,
            ENCHANT_TARGET = "surging",
            MUTATION_TARGET = "unreal",
            MUTATION_SLOTS = 9,
            PICKAXE_MAX = 12,
            RESERVE_PCT = 70,
        },
        -- Potions by effect, strongest first: one of each effect runs at a time. MutLuck waits for a costly roll.
        POTIONS = {
            { family = "OreOutput", names = { "Ore Elixir III", "Ore Elixir II", "Ore Elixir I" } },
            { family = "Haste", names = { "Haste Potion II", "Haste Potion", "Miner's Coffee" } },
            { family = "Strength", names = { "Strength Potion III", "Strength Potion II", "Strength Potion" } },
            { family = "Crit", names = { "Crit Elixir II", "Crit Elixir" } },
            { family = "Sell", names = { "Haggler's Tonic II", "Haggler's Tonic", "Trader's Patience" } },
            { family = "Yield", names = { "Yield Elixir" } },
            { family = "Overkill", names = { "Overkill Serum" } },
            { family = "Soften", names = { "Softrock Solution" } },
            { family = "OreLuck", names = { "Ore Luck Potion II", "Ore Luck Potion" } },
            { family = "Unearth", names = { "Unearth Elixir II", "Unearth Elixir" } },
            { family = "CharLuck", names = { "Character Luck Potion II", "Character Luck Potion", "Evergreen Charm" } },
        },
        MUTATION_POTIONS = { "Mutation Luck Potion III", "Mutation Luck Potion II", "Mutation Luck Potion I" },
        HOURGLASSES = { "Miner's Hourglass II", "Miner's Hourglass" },
        -- Food raises the damage and speed of the whole crew for good; the number is how many count.
        FOOD = {
            ["Midnight Feast"] = 1, ["Phantom Hotpot"] = 1, ["Ghost Pepper Curry"] = 2, ["Golden Onigiri"] = 3,
            ["Hallowkeep Bento"] = 3, ["Pumpkin Ramen"] = 3, ["Candy Corn Dango"] = 3, ["Mummy Onigiri"] = 3, ["Giant Takoyaki"] = 3,
        },
        -- idx = position in the game's shop list. Pickaxes without shop stock (crate/event only) are left out.
        PICKAXES = {
            { idx = 2, name = "Stone Pickaxe", cost = 6267.13626713, zone = "Z1", mult = 2.5 },
            { idx = 3, name = "Iron Pickaxe", cost = 6267.13626713, zone = "Z1", mult = 6 },
            { idx = 4, name = "Gold Pickaxe", cost = 3241908.90473, zone = "Z2", mult = 15 },
            { idx = 5, name = "Quartz Pickaxe", cost = 28721764619.9, zone = "Z3", mult = 35 },
            { idx = 6, name = "Sapphire Pickaxe", cost = 16073393165900000, zone = "Z4", mult = 85 },
            { idx = 7, name = "Sapphire Quartz Pickaxe", cost = 409511142936000000000, zone = "Z5", mult = 210 },
            { idx = 8, name = "Tidehook Pickaxe", cost = 1.0920297145e21, zone = "Z5", mult = 500 },
            { idx = 9, name = "Emerald Pickaxe", cost = 4.31804738393e26, zone = "Z6", mult = 1200 },
            { idx = 10, name = "Ruby Pickaxe", cost = 1.1514802822e27, zone = "Z6", mult = 3000 },
            { idx = 11, name = "Sunstone Pickaxe", cost = 2.76999577652e32, zone = "Z7", mult = 7500 },
            { idx = 12, name = "Riftcleaver Pickaxe", cost = 7.38666594597e32, zone = "Z7", mult = 18000 },
            { idx = 13, name = "Topaz Pickaxe", cost = 7.38666594597e32, zone = "Z7", mult = 45000 },
            { idx = 14, name = "Dawnwing Pickaxe", cost = 7.38666594597e32, zone = "Z7", mult = 108000 },
            { idx = 15, name = "Chrysoberyl Pickaxe", cost = 3.9330243548e38, zone = "Z8", mult = 270000 },
            { idx = 16, name = "Sunwheel Pickaxe", cost = 1.04880307577e39, zone = "Z8", mult = 650000 },
            { idx = 17, name = "Zircon Pickaxe", cost = 2.61992846579e44, zone = "Z9", mult = 1600000 },
            { idx = 18, name = "Thundercoil Pickaxe", cost = 6.98647267522e44, zone = "Z9", mult = 3800000 },
            { idx = 19, name = "Rhodolite Pickaxe", cost = 1.18671544957e50, zone = "Z10", mult = 9500000 },
            { idx = 20, name = "Heartpiercer Pickaxe", cost = 3.56014634872e50, zone = "Z10", mult = 23000000 },
            { idx = 21, name = "Anvilheart Pickaxe", cost = 1.16000116e56, zone = "Z11", mult = 55000000 },
            { idx = 22, name = "Soulflare Pickaxe", cost = 3.47000347e56, zone = "Z11", mult = 135000000 },
            { idx = 23, name = "Lanternfang Pickaxe", cost = 6.90573789988e65, zone = "Z12", mult = 330000000 },
            { idx = 24, name = "Gloomwing Pickaxe", cost = 2.07225031581e66, zone = "Z12", mult = 800000000 },
            { idx = 25, name = "Koifin Pickaxe", cost = 5.88819302269e75, zone = "Z13", mult = 1960000000 },
            { idx = 26, name = "Foxfire Pickaxe", cost = 7.8826776719e75, zone = "Z13", mult = 3070000000 },
            { idx = 28, name = "Anchorfluke Pickaxe", cost = 4.5450337848e85, zone = "Z14", mult = 11800000000 },
            { idx = 29, name = "Nightcross Pickaxe", cost = 6.10298034185e85, zone = "Z14", mult = 18400000000 },
            { idx = 31, name = "Glasswing Pickaxe", cost = 3.51392164257e96, zone = "Z15", mult = 70600000000 },
            { idx = 32, name = "Snapjaw Pickaxe", cost = 4.70522718766e96, zone = "Z15", mult = 111000000000 },
            { idx = 34, name = "Floebreaker Pickaxe", cost = 1.94011889918e107, zone = "Z16", mult = 424000000000 },
            { idx = 35, name = "Rimecutter Pickaxe", cost = 2.60047098454e107, zone = "Z16", mult = 664000000000 },
            { idx = 37, name = "Hiltsplitter Pickaxe", cost = 1.89000189e121, zone = "Z17", mult = 2550000000000 },
            { idx = 38, name = "Ironhalberd Pickaxe", cost = 4.22000422e121, zone = "Z17", mult = 3990000000000 },
        },
        ZONE_COSTS = { Z1 = 0, Z2 = 100000, Z3 = 4340437500, Z4 = 2734912500000000, Z5 = 149394000000000000000, Z6 = 2.05241e26, Z7 = 1.78282e32, Z8 = 3.10478e38, Z9 = 2.07343e44, Z10 = 3.41795e49, Z11 = 6.95e55, Z12 = 5.21e62, Z13 = 3.91e72, Z14 = 2.93e82, Z15 = 2.2e92, Z16 = 1.65e103, Z17 = 1.24e114 },
        ZONE_KEYS = { "Z1", "Z2", "Z3", "Z4", "Z5", "Z6", "Z7", "Z8", "Z9", "Z10", "Z11", "Z12", "Z13", "Z14", "Z15", "Z16", "Z17" },
        -- Upgrade prices per zone (index = zone number)
        ECON = {
            dmg = { 5, 1250, 312500, 78125000, 19531250000, 4882813000000, 1220703000000000, 305175800000000000, 76293950000000000000, 1.907349e22, 4.768372e24, 1.192093e27, 2.980232e29, 7.450581e31, 1.862645e34, 4.656613e36, 1.164153e39 },
            lv = { 52.2261, 72042.35, 638261400, 357186400000000, 9100251000000000000, 9.595674e24, 6.155549e30, 8.740041e36, 5.822047e42, 5.933571e47, 5.748191e53, 1.29e64, 1.1e74, 8.25e83, 6.19e94, 4.64e105, 3.48e117 },
            grow = { 1.12, 1.12, 1.12, 1.12, 1.14, 1.16, 1.18, 1.19, 1.17, 1.32, 1.32, 1.32, 1.32, 1.32, 1.32, 1.32, 1.32 },
            knee = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 35, 35, 35, 35, 35, 35, 35, 60 },
            late = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 1.022, 1.022, 1.022, 1.022, 1.022, 1.022, 1.022, 1.1625 },
            over = { 1.1, 1.1, 1.1, 1.1, 1.1, 1.1, 1.1, 1.1, 1.1, 1.1, 1.022, 1.022, 1.022, 1.022, 1.022, 1.022, 1.1 },
            cap = { 100, 100, 100, 100, 100, 100, 100, 100, 100, 100, 200, 200, 200, 200, 200, 200, 200 },
            spd = { 2.61131, 3602.117, 31913070, 17859300000000, 455012600000000000, 4.797822e23, 3.077766e29, 4.37002e35, 2.911028e41, 5.933571e47, 5.748191e53, 1.29e64, 1.1e74, 8.25e83, 6.19e94, 4.64e105, 3.48e117 },
            mine = { 9.13957, 12607.41, 111695600, 62507690000000, 1592543000000000000, 1.679242e24, 1.077219e30, 1.529505e36, 1.018861e42, 2.373429e48, 2.299276e54, 5.17e64, 4.39e74, 3.29e84, 2.47e95, 1.85e106, 1.39e118 },
            mut = { 626.714, 864508.2, 7659120000, 4286237000000000, 109202900000000000000, 1.151482e26, 7.386643e31, 1.048804e38, 6.986466e43, 9.493714e48, 9.2e54, 2.064e65, 1.76e75, 1.32e85, 9.904e95, 7.424e106, 1.372e120 },
            mutDensity = {
                { 3.50066, 4.23502 },
                { 3.16061, 4.25316, 4.97163 },
                { 3.07223, 5.12984, 5.62747, 5.31036 },
                { 1.697746, 2.831788, 13.48915, 13.0622 },
                { 1.040304, 4.46733, 12.00423, 21.6505, 14.73438 },
                { 1, 2.811436, 5.800795, 17.5925, 20.69596 },
                { 1, 10.64606, 12.1086, 7.60796, 11.70605 },
                { 1, 2.387806, 10.7088, 12.0805, 18.98178 },
                { 1, 4.800565, 8.498637, 8.241087, 11.08269 },
                { 1.857949, 4.648758, 73.69977, 1.989643, 1.993876, 1.956151, 1.956417 },
                { 1.355, 3.185, 4.416, 5.509, 10.65, 9.048, 6.128 },
                { 1.35751, 3.19011, 4.42288, 5.51782, 10.6645, 9.0629, 6.13844 },
                { 1.35751, 3.19011, 4.42288, 5.51782, 10.6645, 9.0629, 6.13844 },
                { 1.35751, 3.19011, 4.42288, 5.51782, 10.6645, 9.0629, 6.13844 },
                { 1.35751, 3.19011, 4.42288, 5.51782, 10.6645, 9.0629, 6.13844 },
                { 1.35751, 3.19011, 4.42288, 5.51782, 10.6645, 9.0629, 6.13844 },
                { 1.763, 4.143, 5.744, 7.166, 13.85, 11.77, 7.972 },
            },
            -- rock health, and how much tougher each density level makes it (ore value rises 1.5x more than that)
            hp = { 100, 30000, 18750000, 72450200000, 56555500000000, 261154000000000000, 634789000000000000000, 3.32679e24, 1.12625e28, 1.524e31, 4.173589e34, 6.18e37, 9.27e40, 1.39e44, 2.09e47, 4.7e50, 4.7e53 },
            hpStep = {
                { 1.56, 4.25385 },
                { 1.5, 6.02875, 10.2857 },
                { 1.5, 8.22954, 10.2857, 9.77777 },
                { 3.14684, 11.2, 10.2857, 9.77778 },
                { 2.19496, 11.2, 10.2857, 9.77774, 9.45455 },
                { 2.9669, 9.6403, 8.85335, 8.41615, 8.13793 },
                { 3.63455, 11.2, 10.2857, 9.77778, 9.45453 },
                { 4.43877, 8.8509, 8.12836, 7.72698, 7.47155 },
                { 3.8331, 7.44248, 6.83488, 6.49734, 5.93701 },
                { 9.53, 3.34, 3.34, 3.34, 3.34, 3.34, 3.34 },
                { 1.55, 1.5, 2.16, 2.96, 2.63, 2.96, 2.63 },
                { 1.55, 1.5, 2.16, 2.96, 2.63, 2.96, 2.63 },
                { 1.55, 1.5, 2.16, 2.96, 2.63, 2.96, 2.63 },
                { 1.55, 1.5, 2.16, 2.96, 2.63, 2.96, 2.63 },
                { 1.55, 1.5, 2.16, 2.96, 2.63, 2.96, 2.63 },
                { 1.55, 1.5, 2.16, 2.96, 2.63, 2.96, 2.63 },
                { 1.55, 1.5, 2.16, 2.96, 2.63, 2.96, 2.63 },
            },
            -- price and damage of the first of a zone's three tap levels (x4 and x2.4 per further level)
            tapCost = { 1250, 5600060, 90679700000, 2.67475e16, 5.80709e20, 5.48555e26, 3.77428e32, 5.41169e38, 3.24328e44, 2.37343e49, 2.40425e55, 1.43e65, 1.07e75, 8.02e84, 6.02e95, 4.52e106, 3.39e118 },
            tapDmg = { 15, 2500, 1500000, 9e8, 5.5e11, 3.3e14, 2e17, 1.2e20, 7.2e22, 4.32e25, 2.592e28, 1.5552e31, 9.33e33, 5.6e36, 3.36e39, 2.02e42, 1.21e45 },
            slot = { [6] = 1620952.83141, [7] = 14360867949.1, [8] = 8036688546250000 },
            plot = 1.2e60,
        },
        SPEED_MAX = 17,
        MINE_MAX = 16,
        -- share = chance of this mutation or better per roll; Unleashed and Paradox cannot be rolled (item only)
        MUTATIONS = {
            { name = "normal", mult = 1, share = 1.000 },
            { name = "bronze", mult = 1.37, share = 1.000 },
            { name = "diamond", mult = 2.12, share = 0.3996 },
            { name = "platinum", mult = 3.23, share = 0.1594 },
            { name = "rainbow", mult = 4.72, share = 0.06339 },
            { name = "frozen", mult = 11.41, share = 0.02496 },
            { name = "inferno", mult = 22.56, share = 0.009591 },
            { name = "nightmare", mult = 40, share = 0.003443 },
            { name = "unreal", mult = 80, share = 0.0009837 },
            { name = "unleashed", mult = 120, share = 0 },
            { name = "paradox", mult = 160, share = 0 },
        },
        ACE_BONUS = {
            ["Eminent Shadow"] = 5,
            ["Destroyer Cat"] = 5,
            ["Peerless Swordsman"] = 5,
            ["Ghost of the Uchiha"] = 5,
            ["Heavenly Demon"] = 3,
            ["Azure Pride"] = 3,
            ["Infinity Witch"] = 3,
            ["Light Admiral"] = 3,
            ["Forest Founder"] = 3,
            ["Phantom Brute"] = 3,
            ["Jolly Captain"] = 3,
            ["Tremor Titan"] = 5,
            ["Straw Ronin"] = 3,
            ["Ivory Ascendant"] = 5,
            ["Six Paths Chakra"] = 3,
            ["Merged Immortal"] = 5,
            ["Hero Hunter"] = 3,
            ["Ninefold Oni"] = 5,
            ["Final Reaper"] = 3,
        },
        RARITY_ORDER = {
            Common = 1,
            Uncommon = 2,
            Rare = 3,
            Epic = 4,
            Legendary = 5,
            Mythic = 6,
            Mythical = 6,
            Exotic = 7,
            Secret = 8,
            Divine = 9,
            Limited = 9,
            Exclusive = 9,
            Scaled = 10,
        },
        MUTATION_ORDER = {
            normal = 1,
            bronze = 2,
            diamond = 3,
            platinum = 4,
            rainbow = 5,
            frozen = 6,
            inferno = 7,
            nightmare = 8,
            unreal = 9,
            unleashed = 10,
            paradox = 11,
        },
        ENCHANT_ORDER = {
            blazing = 1,
            glacial = 2,
            quaking = 3,
            surging = 4,
            radiant = 5,
            thundering = 6,
            cataclysmic = 7,
            sundering = 8,
            timeless = 9,
            sovereign = 10,
            spellbound = 10,
            eclipsing = 11,
            colossal = 12,
            worldforged = 13,
            starfall = 14,
            cosmic = 15,
        },
        BUILTIN_CODES = {
            "GEMRUSH", "PICKSTORM", "TIDEWRECK", "TOADMIRE",
            "RELEASE", "MINING", "ANIME", "1000LIKES", "10KLIKES", "50KLIKES",
            "100KLIKES", "UPDATE1", "UPDATE2", "UPDATE3", "UPDATE4",
        },
        TRIAL_THRESHOLDS = { 400, 800, 2000, 4000, 8000, 20000, 48000, 120000, 320000, 800000, 2000000, 4000000 },
            CHARS = {},
    }

    -- Characters by mine tier: rarity letter, optional damage multiplier, name.
    local RARITY = { C = "Common", U = "Uncommon", R = "Rare", E = "Epic", L = "Legendary", M = "Mythical", X = "Exotic", T = "Limited", V = "Exclusive", S = "Scaled", P = "Special" }
    local CHARS = {
        [1] = "T Moss Hair|C Warped Ninja (Kid)|C1.25 Namek Hero|S Soul King|C Black Leg|C Mind Blossom|C Shadow Strategist|C Byakugan Heiress|C Green Beast|S Copy Ninja|S Toad Sage|C Slug Princess|C Serpent Sage|C Third Fire Shadow|S Last Avenger|S Ghost of the Uchiha|C Hina Doll Apprentice|C Rosary Sister|C Moonlight Bunny|C Gothic Lace Maid|C Silver Fleet Admiral|C Cosplay Darling|C Twin-Tail Imp|C Frost Lotus|C Scythe Zealot|C Curse Tamer|C Apple Shinigami|C Chaos Majin|C Gear 4 Lufy|C Winged Rogue|C Demon Brother|C Hollow Strawberry|C Soul Sculptor|C Horned Fiend|C Red Scarf Scout|C Asgard Thunderer|C Hero's Father|C Gilded Tyrant|C Crimson Brother|C Volcano Curse|C Gorilla Core Bear|C Onigiri Voice|C Verdict Lawyer|C Amber Lightning|C Wandering Star|C Stone Pillar|C Red Mask Mentor|C Painted Scientist|C First Sword Healer|S Twin Blade Strawberry|S Jolly Captain|P Bluff Hero|C Survey Tactician|C Survey Scientist|C Armored Giant|C Crystal Warrior|C Beast Pitcher|C Potato Scout|C Time Eraser|C Halo Hunter|S Chocolate Heir|S Notebook Idol|C Scavenger Giant|C High Orc Mage|C Gear 6 Lufy|P Shadow Regent|P Untamed General",
        [2] = "U Emo Chakra|U MeeWu",
        [3] = "R Bulmy Shiny|R Namek Prince|T Cooking Theif Shiny|R Bulmy",
        [5] = "E Warped Ninja (Warped)",
        [9] = "C Cooking Theif|T Fighting Mother",
        [10] = "U Snow Sleeve Dancer",
        [11] = "T Darkness Controller Shiny|R Dough Pirates",
        [12] = "R King of Hell",
        [13] = "E1.25 Moon Fang Strawberry|E One Arm Pirates",
        [14] = "L Low",
        [15] = "M Gear 5 Lufy",
        [17] = "T Black Villain|C Thunder Slayer",
        [18] = "U Sun Slayer",
        [19] = "R Roi Mustang",
        [20] = "R Flame Pillar",
        [21] = "E Greedy|E1.25 Edward",
        [22] = "L1.25 Demon King|L Moon Swordsman",
        [23] = "M Sun Founder",
        [25] = "T Pure Knight|C Curse Equipment",
        [26] = "U Survey Leader (Serious)",
        [27] = "R Card Magician",
        [28] = "R Infinity Teacher|R1.25 Zakuna",
        [29] = "E Adult Hunter|T Limitless Teacher",
        [30] = "L Whale Island Kid|L1.25 Ant King|T Infinite Blade Hero",
        [31] = "M Honored One",
        [32] = "X Awakened Shrine King",
        [33] = "C Light Gami|V Memory Doll|T Chain Warden|V Darkness Controller",
        [34] = "U Phantom Leader",
        [35] = "R Baldy",
        [36] = "R1.25 Wrath Demon King|R Shadow King",
        [37] = "E1.25 Chainsaw Guy|T New Zino|V Dragon Emperor|E Olympus Tyrant",
        [38] = "T Violet Promise|L Makine|L1.25 Demon Cyborg",
        [39] = "T Golden Oath Knight|T Sylph Windblade|M Noon Pride",
        [40] = "T Ice Dragon Prodigy|T Snake Whip Redmane|X Serious Baldy|T Giant Serpent|T Demon Prince",
        [41] = "C Eyepatch Berserker",
        [42] = "U Bunny Mai",
        [43] = "T Star Crown Dualist|T Phantom Sniper|R Flash Fencer",
        [44] = "R Spirit Cross Archer|T Frost Bloom Knight|T Midnight Dualist",
        [45] = "T Crimson Paladin|E Sky Piercer Warlord",
        [46] = "L Petal Storm Noble|T Fairy Spear King|L Feline Healer|T Nine Tails Chakra",
        [47] = "M Hypnosis Usurper",
        [48] = "X Almighty Quincy King",
        [49] = "C Thunder Sumo",
        [50] = "U Lord of Flies",
        [51] = "R Pain Phantom|R1.25 Enlightened Rebel",
        [52] = "R Fox Immortal|R1.25 London Killer",
        [53] = "E Golden Age Ninja|E1.25 Lightning Assassin",
        [54] = "L1.25 Fieren|L Namek Hero (Future)",
        [55] = "M Zino",
        [56] = "X Perfected Instinct",
        [57] = "C1.25 Azure Demon Maid|C Returning Hero",
        [58] = "U Crimson Maid|U1.25 Mad Apostle",
        [59] = "R Counterfeit Archer|R1.25 Blue Spearman",
        [60] = "R1.25 Ignis Crimson Shiny|R Jewel Heiress",
        [61] = "E1.25 Survey Leader (Serious) Shiny|E Gorgon Rider",
        [62] = "L Witch of Greed",
        [63] = "M1.25 One Arm Pirates (Prime)|M Forbidden Librarian",
        [64] = "X Golden Gate King",
        [65] = "C1.25 Iron Chronicles|C Survey Leader",
        [66] = "U Captain Commander|U1.25 Grail Witch",
        [67] = "R1.25 Captain Commander Shiny|R Doctor Hunter",
        [68] = "R Skar|R1.25 WhirlWind",
        [69] = "E1.25 Black Villain Shiny|E Wraithful",
        [70] = "L Royal Guard|L1.25 Child The Liar Shiny",
        [71] = "M Future Hero|M1.25 Silver Spirit Princess",
        [72] = "X Pure Electro",
        [73] = "C1.25 Curse Equipment Shiny|C Budda Karate",
        [74] = "U1.25 Dough Pirates Shiny|U Cupid Angle",
        [75] = "R Namek Evil|R1.25 Totatun",
        [76] = "R1.25 Quatakuli (Prime)|R Chakra Emperor",
        [77] = "E Kido|E1.25 Gaint Fighter",
        [78] = "L Vampire Emperor|L1.25 Martial Demon",
        [79] = "M King Of Namek|M1.25 Rose King",
        [80] = "X Infinity Teacher Shiny|T4 Peerless Swordsman|T2 Infinity Witch",
        [81] = "C Anel|C1.25 Ase",
        [82] = "U Kitty Explosion|U1.25 Bowl Karate",
        [83] = "R Temple Swordsman|R1.25 Child The Liar",
        [84] = "R Namek Hero Shiny|R1.25 Namek Hero (Future) Shiny",
        [85] = "E1.25 Spikey Chakra|E Quatakuli",
        [86] = "L1.25 Iron Chronicles Shiny|L Lign",
        [87] = "M Ignis Crimson|M1.25 King Biku",
        [88] = "T2 Sandy Bag|T3 Phantom Brute|X King Biku Shiny|T5 Forest Founder",
        [89] = "C Byakugan Prodigy|C1.25 Mist Cleaver",
        [90] = "U Ten Shadows|U1.25 Boar Mask",
        [91] = "R Clay Artist|R1.25 Puppet Master",
        [92] = "R Mist Shark|R1.25 Flame Revolutionary",
        [93] = "E Bamboo Demon|E1.25 Water Pillar",
        [94] = "L Sound Pillar|L1.25 Blue Phoenix|L1.5625 Body Flicker",
        [95] = "M Heart Surgeon|M1.25 Lazy Justice|M1.5625 Cursed Ring",
        [96] = "T9 Light Admiral|X Hawk Eye Blade|T2 Sorcerer Killer|T3 Quake Captain|T18 Destroyer Cat|X1.25 Iron Fist Marine",
        [97] = "C Hammer Rose|C1.25 Topknot Hunter",
        [98] = "U Barrage Mage|U1.25 Soul Armor",
        [99] = "R Bloom Hands|R1.25 Mist Pillar",
        [100] = "R Magnet Pirate|R1.25 Wind Pillar",
        [101] = "E Clap Swap|E1.25 Insect Pillar",
        [102] = "L Tide Founder|L1.25 Wolf Guardian|L1.5625 Ratio Blade",
        [103] = "M Sixth Panther|M1.5625 Ten Tails Host|M1.25 Bounce Brawler",
        [104] = "T10 Heavenly Demon|T3 Perfect Lifeform|X2.5 Vessel King|X1.25 Beast Scholar|T20 Eminent Shadow|T15 Azure Pride|X Baryon Chakra|X2 Earring Fusion|T4 Storm Mane",
        [105] = "C1.25 Reindeer Doctor|C Rampage Sister",
        [106] = "U Sea Knight|U1.25 Gem Hunter",
        [107] = "R1.25 Buccaneer Bear|R Ice Mirror",
        [108] = "R Saw Shark|R1.25 Jackpot Brawler",
        [109] = "E Namek Mentor|E1.25 Zipper Captain",
        [110] = "L1.5625 Sand Warlord|L Dark King|L1.25 Twin Sword Samurai",
        [111] = "M1.5625 Clown Emperor|M1.25 Tea Party Queen|M Kid Fusion",
        [112] = "T10 Magma Admiral|X Cat Burglar|X2.5 Pirate King|T12 Scarlet Fury|T40 Tremor Titan|T15 Straw Ronin|X7 Revolution Leader|X3 Dance Fusion|X3 Blue Flame Fighter|X4 Marked Rival|X2 Violet Berserker|X1.25 Space Overlord",
        [113] = "C Wind Fan Kunoichi|C1.25 Strong Arm Alchemist",
        [114] = "U Butterfly Brawler|U1.25 Justice Cyclist",
        [115] = "R Bounty Banker|R1.25 Particle Samurai",
        [116] = "R Serpent Spy|R1.25 Steel Slugger",
        [117] = "E Root Commander|E1.25 Next Line Trickster",
        [118] = "L1.25 Hat and Clogs|L1.5625 Hunter Chairman|L Fiery Habanero",
        [119] = "M1.5625 Moon Empress|M1.25 Inferno Elder|M Paper Angel",
        [120] = "T40 Ivory Ascendant|T15 Six Paths Chakra|X Restriction Breaker|X4 Golden Dreamer|X2 Seven Sword Ninja|X3 Fourth Lightning Shadow|X2.5 Chief of the Leaf|T10 Strongest Mortal|X1.25 Halo Attendant|X6 Furious Prodigy|X4 Lost Brother",
        [121] = "C Needle Assassin|C1.25 Roulette Reaper",
        [122] = "U1.25 Loyal Sharpshooter|U Wrench Mechanic",
        [123] = "R1.25 Gentle Giant|R Timid Axe Warrior",
        [124] = "R1.25 Candy Majin|R Hairpin Healer",
        [125] = "E1.25 Cyborg Sister|E Dragon Assassin",
        [126] = "L1.5625 Pigeon Assassin|L Cyborg Brother|L1.25 Replica Sword Hero",
        [127] = "M1.25 Sword Saint|M1.5625 Flower Kimono Captain|M Ruins Hunter",
        [128] = "X3 Empty Heart|T15 Hero Hunter|X Fallen Lionheart|T10 Gravity Admiral|X2 Stealth Chef|X4 Time Skip Assassin|X Winter Elf|X OK Santa|X3 Father Winter|X5 Naughty List|T40 Merged Immortal|X1.25 Smiling Snake|X2.5 Lonely Wolf",
        [129] = "C Backpack Genius|C1.25 Elder Chairman",
        [130] = "U Easy Life Champion|U1.25 Timid Hunter",
        [131] = "R1.25 Flowing Fist Master|R Puzzle Heir",
        [132] = "R Lavender Cavalier|R1.25 Emerald Barrage",
        [133] = "E Pale Mentor|E Pale Captain|E1.25 Ripcord Hunter",
        [134] = "L Hero Marine|L1.5625 Human Monster|L1.25 Pompadour Healer",
        [135] = "M1.5625 Sword Dancer|M1.25 Silver Knight|M Cafe Spy",
        [136] = "X2 Hollow Princess|X Sleigh Boar|X Sweater Prince|X3 Snow Cloud|X5 Yule Hawk|T40 Ninefold Oni|T15 Final Reaper|T10 Ember Inheritor|X4 Branded Mercenary|X2.5 Glacier General|X3 Snake Pillar|X Flower Slayer|X1.25 Baldy's Rival",
    }
    for tier, text in pairs(CHARS) do
        for item in string.gmatch(text, "[^|]+") do
            local letter, mult, name = string.match(item, "^(%a)([%d%.]*) (.+)$")
            D.CHARS[name] = { r = RARITY[letter], t = tier, m = tonumber(mult) or 1 }
        end
    end

    return D
end)()

local TREES = (function()
    -- Compact on purpose: nodes are "Id:pips:parentIndexes:completionPips". Costs are one base64 digit per pip: the rise
    -- since the pip before in log10 steps of 0.01 ("~" + 2 digits = absolute
    -- value, "*" + digit = that many pips at the same price). Rounded up, so an estimate is
    -- never below the real price and at most 2.4% above it.

    local M = {}

    M.FAMILY = {
        Deposits = "NodeCount",
        Luck = "Luck",
        Density = "NodeLevel",
        Yield = "OreYield",
        Fracture = "NodeHealth",
        Unearth = "Unearth",
        Prospect = "Prospect",
        Force = "Force",
        Regrowth = "Regrowth",
        Refine = "Refine",
        Overdrive = "Crit",
        Assay = "Assay",
        Windfall = "Windfall",
        Tempo = "Tempo",
        Motherlode = "Lode",
        Awakening = "Awaken",
        Koi = "Koi",
        Kitsune = "Kitsune",
        Clam = "Clam",
        Rootlines = "Rootlines",
        Frostcarve = "Frostcarve",
        Colossus = "BigNode",
    }

    -- The other way round, for the log.
    M.TITLE = {}
    for name, fam in pairs(M.FAMILY) do
        M.TITLE[fam] = name
    end

    local RAW_TREES = {
        Z1 = "Deposits1:3 Luck1:3:1 Density1:1:1 Yield1:3:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:3:4 Deposits2:4:4 Fracture2:3:5 Unearth1:3:6 Prospect1:3:8.9 Fracture3:2:10",
        Z2 = "Luck1:3 Deposits1:3:1 Density1:2:1 Luck2:3:1 Yield1:3:1 Fracture1:3:1 Deposits2:4:2 Density2:1:3 Luck3:4:4 Yield2:3:5 Fracture2:3:6 Unearth1:3:7.9 Prospect1:3:9.10 Force1:3:11",
        Z3 = "Fracture1:3 Deposits1:3:1 Density1:2:1 Fracture2:3:1 Yield1:2:1 Luck1:3:1 Deposits2:4:2 Density2:1:3 Fracture3:4:4 Yield2:2:5 Luck2:3:6 Regrowth1:3:7 Density3:1:8 Force1:3:9 Yield3:2:10 Unearth1:3:11 Regrowth2:3:12 Force2:3:14 Prospect1:3:15 Refine1:5:16 Force3:2:18.17 Overdrive:4:18.19.20",
        Z4 = "Yield1:2 Luck1:3:1 Density1:2:1 Yield2:2:1 Deposits1:3:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield3:2:4 Deposits2:4:5 Fracture2:3:6 Unearth1:3:7 Density3:1:8 Refine1:2:9 Prospect1:3:9.10 Force1:3:11 Unearth2:3:12 Luck3:2:12 Refine2:2:14 Prospect2:3:15 Regrowth1:3:16 Refine3:1:19.17.20",
        Z5 = "Deposits1:3 Luck1:3:1 Density1:2:1 Yield1:2:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:2:3 Yield2:2:4 Unearth1:3:5.2 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:2:9 Unearth2:3:10 Fracture3:2:11 Refine1:3:15 Force1:3:14.16 Prospect1:3:14 Regrowth1:3:16 Refine2:2:17 Force2:3:18 Prospect2:3:19 Regrowth2:3:20 Overdrive:5:22.23.24",
        Z6 = "Deposits1:3 Luck1:3:1 Density1:2:1 Yield1:2:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:2:3 Yield2:2:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:1:9 Unearth2:3:10 Fracture3:4:11 Refine1:2:12 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:2:17 Force2:3:18 Prospect2:3:19 Regrowth2:3:20 Refine3:1:21 Force3:2:22 Overdrive:5:25.26 Luck4:3:12 Yield4:1:18 Unearth3:1:23 Prospect3:2:23 Force4:3:26 Overdrive2:3:27",
        Z7 = "Deposits1:3 Luck1:3:1 Density1:2:1 Yield1:2:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:2:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:1:9 Unearth2:3:10 Fracture3:4:11 Refine1:2:12 Density4:1:13 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:2:17 Force2:3:19 Prospect2:3:20 Regrowth2:3:21 Refine3:1:22 Force3:2:23 Overdrive:5:26.27 Luck4:3:17 Yield4:1:23 Unearth3:1:24 Prospect3:2:24 Force4:3:27 Overdrive2:3:28",
        Z8 = "Deposits1:5 Luck1:3:1 Density1:2:1 Yield1:3:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:3:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:4:9 Unearth2:3:10 Fracture3:4:11 Refine1:3:12 Density4:1:13 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:3:17 Force2:3:19 Prospect2:3:20 Regrowth2:3:21 Refine3:2:22 Force3:2:23 Overdrive:5:26.27",
        Z9 = "Deposits1:5 Luck1:3:1 Density1:2:1 Yield1:3:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:3:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:4:9 Unearth2:3:10 Fracture3:4:11 Refine1:3:12 Density4:1:13 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:3:17 Force2:3:19 Prospect2:3:20 Regrowth2:3:21 Refine3:2:22 Force3:2:23 Overdrive:5:26.27",
        Z10 = "Deposits1:5 Luck1:3:1 Density1:1:1 Yield1:3:1 Deposits2:4:1 Fracture1:3:1 Luck2:3:2 Density2:1:3 Yield2:3:4 Unearth1:3:5 Fracture2:3:6 Luck3:4:7 Density3:1:8 Yield3:4:9 Unearth2:3:10 Fracture3:4:11 Refine1:3:12 Density4:1:13 Force1:3:14.16 Prospect1:3:15 Regrowth1:3:16 Refine2:3:17 Density5:1:18 Force2:3:19 Prospect2:3:20 Regrowth2:3:21 Refine3:2:22 Density6:1:23 Force3:2:24 Density7:1:28 Overdrive:5:27.29",
        Z11 = "Deposits1:3 Luck1:5:1 Density1:1:1 Yield1:2:1 Deposits2:1:1 Fracture1:4:1 Prospect1:6:1 Luck2:12:2 Unearth1:2:3 Yield2:1:4 Deposits3:1:5 Fracture2:10:6 Prospect2:1:7 Assay1:3:7 Luck3:1:8 Density2:1:9 Yield3:2:10 Deposits4:1:11 Fracture3:1:12 Prospect3:12:13 Assay2:10:14 Luck4:18:15 Unearth2:8:16 Yield4:1:17 Deposits5:1:18 Fracture4:16:19 Prospect4:20:20 Assay3:1:21 Luck5:8:22 Density3:1:23 Yield5:2:24 Force1:6:25 Fracture5:6:26 Prospect5:2:27 Assay4:14:28 Luck6:24:29 Unearth3:1:30 Yield6:3:31 Force2:15:32 Fracture6:20:33 Windfall1:4:34 Assay5:5:35 Luck7:1:36 Density4:1:37 Yield7:1:38 Force3:1:39 Fracture7:2:40 Windfall2:12:41 Assay6:22:42 Luck8:15:43 Unearth4:12:44 Yield8:3:45 Force4:25:46 Windfall3:1:48 Assay7:1:49 Luck9:6:50 Density5:1:51 Yield9:1:52 Force5:8:53 Windfall4:20:54 Assay8:12:55 Luck10:30:56 Unearth5:20:57 Yield10:2:58 Force6:30:59 Windfall5:6:60 Assay9:4:61 Refine1:8:62 Density6:1:63 Overdrive1:1:64.62 Force7:1:65 Windfall6:28:66 Tempo1:10:67 Refine2:1:68 Motherlode1:1:69 Overdrive2:20:70 Force8:18:71 Windfall7:2:72 Tempo2:1:73 Refine3:16:74 Motherlode2:6:75 Overdrive3:3:76 Force9:5:77 Windfall8:10:78 Tempo3:18:79 Refine4:5:80 Motherlode3:15:81 Overdrive4:25:82 Force10:12:83 Regrowth1:6:84 Tempo4:5:85 Refine5:24:86 Motherlode4:1:87 Awakening1:1:89.88 Regrowth2:1:90 Tempo5:25:91 Refine6:1:92 Motherlode5:24:93 Awakening2:12:94 Regrowth3:15:95 Refine7:30:97 Density7:1:98 Awakening3:4:99 Regrowth4:4:100 Refine8:10:101 Awakening4:20:103 Regrowth5:20:104 Awakening5:8:106",
        Z12 = "Deposits1:2 Yield1:3:1 Prospect1:5:1 Motherlode1:1:1 Unearth1:3:1 Awakening1:1:1 Luck1:4:2 Assay1:4:2 Refine1:7:2 Density1:1:4.3.5 Fracture1:3:6 Force1:5:6 Tempo1:4:6 Luck2:10:7 Assay2:9:8 Windfall1:5:9 Prospect2:10:10 Deposits2:1:10 Regrowth1:3:10 Awakening2:6:12.11.13 Yield2:4:15.14.16 Unearth2:7:17 Motherlode2:3:18 Regrowth2:8:19 Force2:12:20 Fracture2:9:20 Overdrive1:2:20 Refine2:14:21 Luck3:8:21 Assay3:6:21 Density2:1:23.22.24 Force3:20:25 Fracture3:6:26 Tempo2:10:27 Windfall2:11:28 Luck4:16:29 Assay4:15:30 Prospect3:4:31 Unearth3:3:31 Awakening3:2:33.32.34 Yield3:5:36.35.37 Motherlode3:7:38 Deposits3:1:39 Tempo3:6:40 Force4:8:40 Fracture4:15:40 Luck5:6:41 Refine3:4:41 Windfall3:8:41 Density3:1:42.43 Awakening4:4:45.44.46 Yield4:4:48.47.49 Regrowth3:12:50 Prospect4:14:50 Fracture5:7:51 Overdrive2:10:51 Force5:28:51 Assay5:8:52 Luck6:25:52 Refine4:24:52 Unearth4:10:53 Motherlode4:1:53.54 Deposits4:1:54 Fracture6:18:55 Overdrive3:6:56 Force6:10:57 Assay6:24:58 Luck7:12:59 Refine5:10:60 Density4:1:62.61.63 Awakening5:10:65.64.66 Windfall4:22:67 Luck8:14:68 Refine6:18:69 Prospect5:8:70 Regrowth4:6:70 Force7:30:71 Tempo4:16:71 Overdrive4:16:71 Yield5:3:73.72.74 Motherlode5:3:75 Deposits5:1:75.76 Regrowth5:2:76 Awakening6:3:78.77.79 Windfall5:7:80 Assay7:5:80 Luck9:20:80 Density5:1:82.81.83 Overdrive5:4:84 Force8:14:84 Tempo5:3:84 Windfall6:26:85 Assay8:16:86 Luck10:9:87 Deposits6:1:88 Prospect6:18:88 Fracture7:5:89 Force9:24:90 Tempo6:20:91 Yield6:5:93.92.94 Regrowth6:16:95 Motherlode6:8:95.96 Unearth5:6:96 Awakening7:6:98.97.99 Refine7:28:100 Luck11:30:100 Density6:1:102.101.103 Force10:16:104 Fracture8:12:104 Overdrive6:22:104 Refine8:6:105 Windfall7:10:105.106 Unearth6:18:107 Motherlode7:12:107 Awakening8:10:109.108.110 Refine9:20:112.111 Density7:1:113.114 Awakening9:3:115",
        Z13 = "Koi1:1 Kitsune1:1:1 Motherlode1:1:1 Awakening1:1:1 Yield1:2:2 Luck1:5:2 Deposits1:1:3 Prospect1:6:3 Force1:8:4 Fracture1:4:4 Assay1:5:5.6 Density1:1:7.8 Tempo1:5:9.10 Koi2:4:12.11.13 Luck2:12:14 Refine1:6:14 Density2:1:14 Awakening2:2:14 Overdrive1:4:14 Luck3:7:15 Refine2:15:16 Unearth1:4:17 Regrowth1:5:17 Force2:15:18.19 Windfall1:6:20.21 Motherlode2:6:22.23 Fracture2:8:24 Awakening3:5:24 Kitsune2:4:25 Deposits2:2:26 Tempo2:9:27.28 Koi3:6:30.29.31 Yield2:5:32 Prospect2:12:32 Unearth2:8:32 Force3:21:32 Assay2:8:33 Luck4:18:33 Refine3:9:33 Density3:1:34.35 Overdrive2:8:36 Fracture3:11:36 Assay3:12:37.38 Kitsune3:8:39 Regrowth2:9:40 Motherlode3:2:40 Awakening4:8:41.42 Koi4:1:43.44.45.46.47 Windfall2:13:48 Luck5:11:48 Density4:1:48 Force4:13:48 Awakening5:4:48 Windfall3:10:49 Luck6:22:50 Prospect3:7:51 Deposits3:1:51 Unearth3:9:51 Force5:26:52 Tempo3:12:53 Refine4:20:54.55 Motherlode4:1:56.57 Regrowth3:11:58 Fracture4:7:59.60 Yield3:3:61 Kitsune4:5:61 Assay4:10:61 Prospect4:11:62.63 Awakening6:4:64 Koi5:8:68.65.66.67.69 Refine5:8:70 Assay5:17:70 Density5:1:70 Overdrive3:13:70 Fracture5:16:70 Luck7:9:71.72 Motherlode5:4:73 Unearth4:6:73 Overdrive4:11:74 Force6:18:74.75 Fracture6:10:75 Yield4:5:76 Kitsune5:1:76 Windfall4:19:76 Regrowth4:7:77.78 Awakening7:7:80.79.81 Koi6:6:85.82.83.84.86 Luck8:15:87 Deposits4:2:87 Prospect5:20:87 Tempo4:8:87 Awakening8:12:87 Refine6:22:88 Assay6:7:88 Density6:1:89.90 Force7:32:91.92 Refine7:12:93 Assay7:13:94 Motherlode6:6:95 Unearth5:19:95 Overdrive5:20:96 Yield5:6:97 Kitsune6:10:98 Deposits5:1:99.100 Fracture7:14:101 Koi7:10:104.102.103.105 Windfall5:9:106 Yield6:3:106 Regrowth5:14:106 Force8:22:106 Windfall6:24:107 Luck9:24:108 Motherlode7:9:109 Tempo5:18:110 Refine8:26:111.112 Density7:1:113 Awakening9:2:114 Koi8:1:116.115.117",
        Z14 = "Clam1:1 Yield1:3:1 Force1:6:2 Density1:1:3 Deposits1:3:4 Motherlode1:1:5 Clam2:8:6 Luck1:3:7 Density2:1:7 Awakening1:1:7 Yield2:4:8 Clam3:10:9 Tempo1:3:10 Luck2:14:11 Assay1:3:12 Prospect1:3:12 Awakening2:3:13 Luck3:8:14 Windfall1:4:15 Clam4:1:16 Force2:12:12 Tempo2:5:17 Yield3:5:18 Assay2:13:19 Refine1:4:20 Density3:1:20 Fracture1:5:20 Awakening3:2:22 Luck4:15:23 Windfall2:10:24 Refine2:11:25 Regrowth1:6:26 Overdrive1:5:27 Force3:14:21 Awakening4:7:28 Luck5:8:29 Assay3:7:30 Refine3:4:31 Clam5:10:32 Fracture2:9:33 Force4:22:34 Tempo3:8:35 Yield4:6:36 Windfall3:12:37 Refine4:12:38 Motherlode2:3:39 Density4:1:39 Prospect2:14:39 Overdrive2:12:40 Force5:11:41 Awakening5:8:42 Luck6:13:43 Assay4:11:44 Refine5:9:45 Regrowth2:23:46 Deposits2:1:47 Unearth1:5:48 Fracture3:12:49 Tempo4:14:51 Luck7:14:52 Windfall4:20:53 Refine6:14:54 Motherlode3:5:55 Clam6:1:56 Prospect3:8:57 Overdrive3:10:58 Force6:27:50 Awakening6:5:59 Yield5:2:60 Assay5:8:61 Refine7:11:62 Motherlode4:1:63 Density5:1:64 Unearth2:11:65 Fracture4:13:66 Force7:20:67 Awakening7:5:68 Luck8:16:69 Windfall5:10:70 Refine8:16:71 Motherlode5:8:72 Deposits3:3:73 Prospect4:20:74 Overdrive4:16:75 Force8:20:76 Tempo5:5:77 Luck9:16:78 Assay6:20:79 Refine9:6:80 Motherlode6:3:81 Density6:1:82 Unearth3:14:83 Fracture5:15:84 Awakening8:2:86 Yield6:4:87 Windfall6:25:88 Refine10:18:89 Motherlode7:10:90 Clam7:8:91 Prospect5:11:92 Overdrive5:13:93 Force9:23:85 Tempo6:17:94 Luck10:16:95 Assay7:10:96 Refine11:13:97 Regrowth3:17:98 Density7:1:99.98 Unearth4:16:100 Fracture6:16:101 Awakening9:12:103 Clam8:1:108.104.105.106.107.109.110.111",
        Z15 = "Rootlines1:1 Yield1:2:1 Density1:1:1 Force1:4:1 Windfall1:3:2 Deposits1:4:3 Force2:6:4 Luck1:4:5 Refine1:5:5 Motherlode1:1:6 Force3:8:7 Fracture1:3:7 Assay1:4:8 Yield2:3:9 Prospect1:14:10 Force4:6:11 Tempo1:2:12 Luck2:4:13 Rootlines2:6:14.15 Awakening1:1:16 Overdrive1:2:17 Assay2:8:18 Refine2:10:19 Density2:1:19 Force5:10:20 Fracture2:4:21 Luck3:7:22 Windfall2:14:23 Motherlode2:2:24 Awakening2:2:25 Tempo2:9:26 Assay3:3:27 Yield3:4:28 Unearth1:20:29 Force6:14:30 Overdrive2:10:31 Rootlines3:9:32.33 Regrowth1:20:34 Force7:5:35 Fracture3:7:36 Luck4:5:37 Refine3:5:37 Density3:1:38 Awakening3:1:39 Tempo3:4:40 Assay4:10:41 Windfall3:8:42 Motherlode3:8:43 Force8:16:44 Overdrive3:4:45 Luck5:9:46 Yield4:5:47 Prospect2:19:48 Force9:6:49 Fracture4:11:50 Luck6:11:51 Rootlines4:1:52.53 Awakening4:4:54 Tempo4:6:55 Assay5:9:56 Refine4:13:57 Density4:1:57 Force10:18:58 Fracture5:4:59 Luck7:4:60 Windfall4:12:61 Unearth2:26:62 Force11:13:63 Overdrive4:13:64 Luck8:12:65 Refine5:10:66 Motherlode4:1:67 Awakening5:6:68 Tempo5:4:69 Assay6:12:70 Yield5:3:71 Rootlines5:11:72.73 Fracture6:13:74 Luck9:5:75 Refine6:15:76 Density5:1:77 Force12:10:77 Overdrive5:5:78 Luck10:13:79 Windfall5:11:80 Motherlode5:6:81 Awakening6:6:82 Tempo6:14:83 Assay7:4:84 Refine7:12:85 Deposits2:3:86 Force13:14:87 Fracture7:10:88 Luck11:10:89 Refine8:13:90 Density6:1:91 Rootlines6:1:92.93 Luck12:8:94 Windfall6:22:95 Regrowth2:26:96 Awakening7:8:97 Overdrive6:16:97 Assay8:12:98 Refine9:7:99 Motherlode6:4:100 Force14:10:101 Tempo7:5:102 Luck13:11:103 Yield6:7:104 Prospect3:23:105 Awakening8:3:106 Fracture8:7:107 Luck14:8:108 Refine10:14:109 Rootlines7:10:110.111 Overdrive7:6:112 Assay9:10:113 Windfall7:11:114 Motherlode7:9:115 Force15:15:115 Tempo8:8:116 Luck15:12:117 Refine11:14:118 Density7:1:119 Awakening9:14:120 Fracture9:11:121 Rootlines8:1:124.122.123.125.126",
        Z16 = "Frostcarve1:1 Windfall1:8:1 Motherlode1:1:1 Overdrive1:3:1 Luck1:5:2 Refine1:6:2 Deposits1:3:3 Force1:6:4 Fracture1:2:4 Unearth1:5:5 Assay1:5:5 Yield1:5:6 Density1:1:7 Force2:4:8 Tempo1:3:9 Awakening1:1:9 Prospect1:5:11.10.12 Frostcarve2:1:13 Overdrive2:4:15.14.16 Windfall2:7:17.18 Motherlode2:4:18 Overdrive3:5:18.19 Luck2:6:20 Refine2:8:20 Regrowth1:11:21 Force3:12:22 Fracture2:6:22 Luck3:10:23 Assay2:6:23 Refine3:12:24 Deposits2:2:25 Force4:9:26 Tempo2:7:27 Fracture3:4:27 Prospect2:11:28 Luck4:8:28 Assay3:10:29 Yield2:6:30 Density2:1:31 Force5:14:32 Tempo3:6:33 Fracture4:4:34 Awakening2:4:34 Unearth2:3:37.35.36.38 Frostcarve3:4:39 Awakening3:3:41.40.42.43 Windfall3:18:44.45 Motherlode3:7:45 Overdrive4:4:45.46 Luck5:11:47 Refine4:9:47 Deposits3:2:48 Force6:5:49 Fracture5:10:49 Luck6:9:50 Assay4:8:50 Refine5:14:51 Motherlode4:1:52 Force7:15:53 Tempo4:4:54 Fracture6:4:54 Unearth3:11:55 Luck7:12:55 Assay5:11:56 Yield3:7:57 Density3:1:58 Force8:12:59 Tempo5:7:60 Fracture7:12:61 Awakening4:5:61 Prospect3:11:64.62.63.65 Frostcarve4:1:66 Overdrive5:13:68.67.69.70 Windfall4:15:71.72 Motherlode5:8:72 Overdrive6:5:72.73 Luck8:10:74 Refine6:10:74 Regrowth2:18:75 Force9:8:76 Fracture8:4:76 Luck9:14:77 Assay6:9:77 Refine7:16:78 Motherlode6:2:79 Force10:13:80 Tempo6:11:81 Fracture9:7:81 Prospect4:14:82 Luck10:11:82 Assay7:13:83 Yield4:6:84 Density4:1:85 Force11:18:86 Tempo7:8:87 Fracture10:10:88 Awakening5:9:88 Unearth4:9:91.89.90.92 Frostcarve5:7:93 Awakening6:4:95.94.96.97 Windfall5:15:98.99 Density5:1:99 Overdrive7:7:99.100 Luck11:15:101 Refine8:12:101 Regrowth3:17:102 Force12:14:103 Fracture11:7:103 Unearth5:7:104 Assay8:10:104 Refine9:18:105 Density6:1:106 Force13:10:107 Tempo8:6:108 Awakening7:7:108 Prospect5:15:110.109.111 Frostcarve6:3:112 Overdrive8:6:114.113.115 Windfall6:18:116.117 Motherlode7:8:117 Overdrive9:9:117.118 Luck12:12:119 Refine10:13:119 Density7:1:120 Force14:15:121 Awakening8:1:121 Unearth6:11:122.123 Frostcarve7:8:124 Awakening9:11:126.125 Frostcarve8:1:128.127.129",
        Z17 = "Motherlode1:1 Deposits1:2:1 Unearth1:6:2 Regrowth1:6:3 Windfall1:4:4 Luck1:4:4 Yield1:3:4 Refine1:5:4 Density1:1:4 Force1:5:4 Overdrive1:2:4 Fracture1:3:4 Awakening1:1:4 Windfall2:8:5 Luck2:7:6 Yield2:4:7 Assay1:3:8 Motherlode2:5:9.8.10 Tempo1:2:10 Overdrive2:8:11 Fracture2:3:12 Awakening2:5:13 Luck3:11:16.14.15 Refine2:9:17 Deposits2:1:18.17.19 Force2:9:19 Fracture3:10:20.21.22 Windfall3:11:23 Assay2:7:24 Unearth2:8:25.24.26 Force3:13:26 Awakening3:2:27 Luck4:9:28 Refine3:6:29 Prospect1:14:30.29.31 Tempo2:8:31 Overdrive3:6:32 Luck5:8:33 Refine4:10:34 Density2:1:35.34.36 Force4:10:36 Fracture4:8:37 Yield3:6:38 Assay3:5:39 Motherlode3:8:40.39.41 Force5:11:41 Awakening4:3:42 Luck6:11:43 Refine5:11:44 Regrowth2:8:45.44.46 Tempo3:7:46 Fracture5:4:47 Windfall4:9:48 Assay4:9:49 Motherlode4:1:50.49.51 Force6:15:51 Overdrive4:10:52 Luck7:10:53 Refine6:14:54 Deposits3:3:55.54.56 Force7:12:56 Awakening5:7:57 Luck8:11:58 Refine7:12:59 Density3:1:60.59.61 Tempo4:5:61 Fracture6:12:62 Windfall5:10:63 Assay5:8:64 Prospect2:19:65.64.66 Force8:13:66 Overdrive5:6:67 Luck9:15:68 Refine8:13:69 Unearth3:20:70.69.71 Force9:18:71 Awakening6:3:72 Windfall6:14:73 Assay6:12:74 Motherlode5:5:75.74.76 Tempo5:5:76 Fracture7:10:77 Luck10:12:78 Refine9:9:79 Density4:1:80.79.81 Force10:14:81 Overdrive6:16:82 Luck11:12:83 Refine10:14:84 Regrowth3:20:85.84.86 Tempo6:12:86 Awakening7:9:87 Windfall7:12:88 Assay7:5:89 Motherlode6:1:90.89.91 Force11:14:91 Fracture8:5:92 Assay8:11:94.93 Density5:1:95.94.96 Tempo7:6:96.97 Luck12:13:98 Prospect3:23:99.98.100 Fracture9:15:100 Yield4:4:101 Deposits4:1:102.101.103 Awakening8:2:103 Refine11:15:104 Density6:1:105.104.106 Force12:21:106 Yield5:7:107 Unearth4:12:108.107.109 Overdrive7:8:109 Windfall8:13:110 Regrowth4:12:111.110.112 Tempo8:7:112 Assay9:12:113 Motherlode7:10:114.113.115 Awakening9:13:115 Density7:1:117.116.118 Colossus:11:119:1",
    }

    local RAW_COSTS = {
        Z1 = { base = 1.25, NodeCount = "BCDb~ETDD", Luck = "KEDD~C0o", NodeLevel = "~Cvj", OreYield = "KPFD~EKD", NodeHealth = "KeFF~EfEGy", Unearth = "~De~Eqa", Prospect = "~EbxI", },
        Z2 = { base = 5.3, Luck = "BCCDjDD~DQWS", NodeCount = "IDDD~ChlD", NodeLevel = "S~CZ~Eh", OreYield = "IsE0~ELN", NodeHealth = "I~BxEF~Em4", Unearth = "~EE~FvI", Prospect = "~Ei~GBM", Force = "~Fu0I", },
        Z3 = { base = 9.2, NodeHealth = "BEDFmEF~CGIE", NodeCount = "NFDC_Ci", NodeLevel = "Y~Cn~ES~GA", OreYield = "NyD~D5R~Hb", Luck = "N3PC~ER~FT", Regrowth = "~CB~FnRV~HvP", Force = "~D3~G-ON2KG3", Unearth = "~Fm~HjG", Prospect = "~Hi_G", Refine = "~Hu~IxQHF", Crit = "~JTQGF", },
        Z4 = { base = 15.27, OreYield = "BCHlH9", Luck = "KCFC~BrC~DS~EU", NodeLevel = "V~CN~Ev~G1", NodeCount = "KvfDjDC", NodeHealth = "K~BfFFlG", Unearth = "~Bw~DBLG4G", Refine = "~B5~DXK~Eq9", Prospect = "~CH~DjDG~E6H", Force = "~DAyH", Regrowth = "~EH~FpI", },
        Z5 = { base = 19.74, NodeCount = "BBKE6CC", Luck = "QBCO~C0TQ~E-ED", NodeLevel = "a~Bx~Do~GL~Id", OreYield = "QyG~Da~Ebx", NodeHealth = "Q~BWNM~EwFIh", Unearth = "~BT~EdGJmF", Refine = "~FaRKG~IB", Force = "~FkcH~Hpl~Jg", Prospect = "~FP~HqIE~JoD", Regrowth = "~Fk~H3DD~JvD", Crit = "~J1HGGF", },
        Z6 = { base = 25.8, NodeCount = "BBDCtDD", Luck = "HEDD-DBrI~D28~KBC", NodeLevel = "T~CT~D5~GF~Iz", OreYield = "HmEmC~G-", NodeHealth = "H6GGYGR~FYLI", Unearth = "8aED~E1W~IO", Refine = "~Ey~F8K~HhJ", Force = "~F2XIpxIHmK~KNF", Prospect = "~FW~G_HHzFJ~KG", Regrowth = "~F2~HPHG0F", Crit = "~IuZqHFEYD", },
        Z7 = { base = 31.61, NodeCount = "BCED1GF", Luck = "KEED~B3~ENs~GNGG~IB~KmC", NodeLevel = "X~CI~EJ~GC~I4", OreYield = "KpJ~FuD~KK", NodeHealth = "K~BSHb~F9GI~HUJJ", Unearth = "~BN~FzCE~HFE~KO", Refine = "~Gj~H1M~JCy", Force = "~HvZHJ~J5JHDQRD", Prospect = "~HP~IZGF~KEBKb", Regrowth = "~Hv3ES~KEC", Crit = "~KRFFGDODD", },
        Z8 = { base = 37.81, NodeCount = "BCEEEE~Br~C78", Luck = "TEEE~FJCD~HNEB", NodeLevel = "e~Bx~Da~GE~H0", OreYield = "TrTX~GPbK~IJBC", NodeHealth = "T~ESlQ~HGCE~IUHF", Unearth = "~EP~G2LD~INB", Refine = "~HU6BsiEQD", Force = "~IpFB1EELC", Prospect = "~IZ9BUCC", Regrowth = "~IptBWBC", Crit = "~J8HFDF", },
        Z9 = { base = 43.68, NodeCount = "BBCDDCyEC", Luck = "MDDD~Bu50~E4IW", NodeLevel = "X~B5~DT~FV~Ih", OreYield = "MnFE~D-GJ~F-JD", NodeHealth = "M~BMFb~EmII~GVFF", Unearth = "~BH~EPBS~GNC", Refine = "~Fk~GqHEiEEV", Force = "~GlVMFYFDQ", Prospect = "~GQ8CCcC", Regrowth = "~GlrCCbC", Crit = "~IPHFQF", },
        Z10 = { base = 48.29, NodeCount = "fCBBC~CNGHG", Luck = "~BAII~DBGH~E7FFF", NodeLevel = "B~BL~CY~Dp~Ey~Gc~Hz", OreYield = "~BhJJ~DsHG~FVGFG", NodeHealth = "~CpJI~ESIJ~GPIJI", Unearth = "~D_FG~FrFF", Refine = "~GxII~ISHH~JsH", Force = "~HOII~IsHH~J-G", Prospect = "~HiEY~I-EE", Regrowth = "~IDEE~JdFE", Crit = "~KMEFDE", },
        Z11 = { base = 53.73, NodeCount = "~BFBAX~Cn~Dnr", Luck = "B*EpCBBBABCBBAC~Dj~C0ABABAABAB*DBAABA~ESBBABABA~EO*FB*FB*JCA~Hd~GOAAB*GB*Ev*DBA~GP*SB*K", NodeLevel = "X3_~DS~E9~HG~Ll", OreYield = "~BJB~C_jD~EtXCqBC~Hi~HYCB~Ii~IIC", NodeHealth = "mCDC2CBBCBBBBB~EO~C6WABABABBAABBABB~E0DCDCD~EqBACACABABBCABABCXBC~HBI", Prospect = "7DCCCD~DW~C2BABBABABABBj*EBAAB*FB*F~FgB", Unearth = "~BnV~DMBABABAB~GL~GJ*HB*DpB*MB*F", Assay = "~COCCiBBBBABBBB~Fa~EOABABAABABABAB~GABBBB~FnB*EB*DB*GBB*D~IM~GzABAABAB*EkAAB", Force = "~EYCCCBC~EdABABBABABBAABB~HX~F_CAAB*DBAABAABAABAABAACA~HKBBBCABB~Gn*FB*FB*DC*HB*EB~J0~IJ*GB*GC*D~JbAABA~JOAB*HBA", Windfall = "~FoBBBRBABABABABAA~II~GYAAB*EBAB*DB*EB~HiABBAC~Hl*DB*EB*DCAB*DB*GBA~JtC~I-BABAABAAB", Refine = "~HcBBBBDBB~J2~IZABAABBAABAABAAB~J2CBDC~JKAB*DBAB*EBAB*EBAAB~Ls~JmAB*EB*FB*DB*FB*DBAAhAAB*DBCA", Crit = "~JA~IMABABABACABAABABABAA~J8DD~I7*DBAB*EB*GB*DBAA", Tempo = "~IIAABAABAAB~KQ~Ip*GB*GB*D~J6BAAB~JI*IB*OB", Lode = "~JY~JGBAABBLABABABABABABAB~K-~JG*X", Regrowth = "~JxB*E~LT~JxAAB*L~KzBAA~J1*T", Awaken = "~K0~J6*IBAA4*D~J0*T7BBABBAC", },
        Z12 = { base = 63.75, NodeCount = "VA~CO~E7~Gi~H8~JA", OreYield = "mBB~C0CCB~FBBBAB~GECBA~IFAB~JUABAA", Prospect = "BB*D~BbAABAABAAB~EfBAAe*KBAA~HJAABABAArAB*P", Lode = "q~B4CC~DzBABBAB~GrdBB0BABBABA-*L", Unearth = "TAA~CFABABAA~EQAA~Fs*J~Iy*Fa*R", Awaken = "~BZLAABAA~E9Dl*D~Gt*J~IJBAX*F9*J~LaBB", Luck = "0*D1*J~DJAABAABB0*FB*FCDAA7*Fh*LB*Mn*L~HU*N~HL*T~Ir*I~IJ*d", Assay = "0ABA4BAABAABA~DYBCBBBZBAAB*EB*DCA~F7AAFABAB~F5B*EB*IB*DB*E~IFABBAI*EBAAB*H", Refine = "7CBBBBB~CmABBBBABBABBAC~FTBCBOABAABACAABAABAABAABAABAkABABAABABhB*EB*DB*DB*D~IY*DB*EB*FB*EB*EBAB~KMABABA~JeAB*GB*GB*D", NodeLevel = "~BG~Db~FH~Gp~H7~JL~KS", NodeHealth = "~BlAB8BABABABA~EBBBABAS*EB*DB*F~FzABACBA~Fu*HC*FB*D~JFBABAiB*DB*DBAA", Force = "~BuBABBeABBABABABAA~DVBABABABAB*DBABABAA~Ew*FBAh*EC*JB*LB2*HCAr*FB*HB*P~IOAAB*KG*QB*G~Jc*P", Tempo = "~BdABA~DwABAABABAA~E3AB*D~HF*NBA~I0AA~IM*DB*P", Windfall = "~CKBBBB~D3BBAACABABA9BBAABBA~G7AAB*DB*DB*DB*DBAAyBBABABR*FB*EB*GB*EBAA~J5AABAAB*D", Regrowth = "~B1AAT*DBABA~FE*L~HX*FcAQ*P", Crit = "~DLC~FoAD*DBBAAzAC*Dk*FB*FB*D~Im*Ds*RB*D", },
        Z13 = { base = 73.94, Koi = "B~Bb*D~DX*DBA~Fj4*H~H3B*E~I-*J~LC", Kitsune = "U~DaAAB~EbBBABCBB~GWBBAB~Icj*J", Lode = "f~DDBBBAB~FLA~HBaABC~I_*FBBABABABA", Awaken = "y~CkDoABAA~Em*H~GcABBT*D1AB*E~Hd*DB*H~LCA", OreYield = "zA~ENBACB~HGBB~IZACAA~J1ABAABGAA", Luck = "j*E~Bp*IBABtBYBABA8ABAB*N~FT*Kl*GB*O~Hr*HBU*O~JG*X", NodeCount = "1~EDB~G0~IpA~J3", Prospect = "bABABA~DzAABAABBAABA~Ga*EBAH*FB*E~H0*GB*GB*F", Force = "iBBBBBBB~C6BBABABBBAACAABe*EB*JC*F~F-AAB*EBGABA~F1*GB*JB*HB~HlAB*JB*F9AB*df*IB*M", NodeHealth = "2BAB~DeABBABAA~EkAABAB*EB~GsB*EByB*EB*EB*DBL*EB*E~JA*FB*FBA", Assay = "~BEABBA~D9AABABBA1AB*DBABABA~Gk*DB*DBAB*DB*FB*EBA~IZAB*DBjAAB*GBAA", NodeLevel = "7~CV~EQ~FY~HC~Ie~J2", Tempo = "~BfBABA~DgAB*DBBA~GI*L~IM*FBA4*EB*M", Refine = "~B4CDCCCiBBBBBBBBBBBBBB~D9BABBABBA~GEABAABBAABAABAABABAAnABABABA-B*DB*DB*EB*DBAAB~I-B*DB*DBAAGB*EB*FB*DB*HBA", Crit = "~CcDDD~EvABAABAB~HW*DB*GBAQ*FB*E~ItAAB*Q", Unearth = "~C-ABB3*DBABA~GR*I~IC*F_*S", Regrowth = "~DUBBBA~E8B*H~GY*K~IO*G4*N", Windfall = "~DeCBBBB~FDABABABBADABA~GUBBABBABAB~HvAB*DB*DBAAB*DBA~JVBABAABAA~JBAAB*EB*FB*EB*E", },
        Z14 = { base = 83.81, Clam = "C~BD*HsABBAB*DB~DZ9*J~HR~JM*EBAA~LA", OreYield = "BAB~CGABB~DoBBBC~FjABDBA~HdB~JvAAB", Force = "SCCBCC~CuBABABBABABA~EjB*DBAAB*F~Ej*GB*HB*DCAA~GEBB*EB*DP*HC*S~Hm*JB*IB~Hi*T~JGAAB*T", NodeLevel = "b~CH~Dp~Fk~HR~Id~Jz", NodeCount = "~BaAA~HA~IkBA", Lode = "~Bs~FdBA~GjABAA~Hv~HY*H8BBRBABABBABA", Luck = "~CFAA~BrBBABBBABBBABB3ABABABA~EA*FBH*DB*Dm*H~GB*FB*Gg*N_*Pe*DB*L~JG*P", Awaken = "~CFMsC~EmA~EVAAB*D~F_*DB*D7ABAB3ABAA~JtAS*IBAA", Tempo = "~CKCDtBBAA~FCAAB*DB~GPB*LB~IBAABA~JD*Q", Assay = "~C6CCNBABABABBAACA~E0BABABA~GJAB*EBBABzAAB*DB0*FB*EB*GBA~JaB*DB*E", Prospect = "~DACC~GEB*FB*EBAv*GB5*GB*M~JT*K", Windfall = "~DPDCDyAABABABAA-BABABAABBAA~GTAAB*EB*FB*EB~H2*DBAABAA6*HB*GB*FB*D", Refine = "~D0DCEMBBBABABBABiBBBJBABABABAAGB~GWABABABBA~GVAABAABAAB*DBbBAABAABABAsAAB*EBAAB*EWB*DCy*DB*EB*EB*DcAB*DB*DBAA", NodeHealth = "~EbCCBCPABABABAE~GiAABAB*DBAA-*DC*FBBA~I-B*EBBAAB*DB6B*EB*EBABAA", Regrowth = "~E9AF*D~GQ*RC*E~JaAB*O", Crit = "~E5BABD-BABAB*DBAAtBAB*G6AAB*DB*I~JM*HB*E", Unearth = "~HA*Eq*K~JB*N8*P", },
        Z15 = { base = 94.42, Rootlines = "h~CUB*DB~D8*EB*D~GZSAAB*EBAA~Js~JUAAB*G~LW", OreYield = "cB~CkCB~EnBBB~GAEBBB~HsBA~KEAABABA", NodeLevel = "B~DQ~E1~GP~Hi~Ir~KL", Force = "oDBC~AbBABBA~BnBAABABAUABABA~DWBBABBBABAiAB*EBAAB*DaAABAhB*HB*DBAAkB*EoBAABAAB*EB*FWAB*FB*DBv*GBAAk*FB*GB8*Jn*O", Windfall = "~BTBC~DrBBBBABBABBBAB~FTBABBABB~GlAB*DBABAAB~H2BAB*DBABA5*DB*DB*DB*DBD*EtB*DB*DBA", NodeCount = "~BU*D~I0BA", Luck = "~Bj*D~CjBBB~D1AC*DBn*E8AB*GR*K~G2*D~Gx*LZB*Dk*Mk*GBAAb*Ho*K~JP*Hf*L", Refine = "~BZCCBC~C0BBBBBBBBB~EfBBAB~FsAABBAABABABA~G5BABABABAB~G5ABABAAB*DBAAB~H_BAABABABAABEBABAABAABAAB3AB*DBP*DB*DB*DBAPAB*DB*EBAA", Lode = "~CJ~EQCc*H~HnLBABBA~JVBBB~JLBBABABBB", NodeHealth = "~CVBB~DnBBB~ErBABABA7*DBABAABA~G0BAAHABAAB*EBAA~IOABABBABAB_AABAAB~KlBAAB*EBB", Assay = "~CZBBBaBBBBBAB~ESBByAABAABAABwAAB*DBA-AB*DB*F~IPBAA5*EB*EBAeAB*DB*D", Prospect = "~CJBBBBBBBABBBAB~FhAAB*EB*EB*EB~JY*EB*R", Tempo = "~CxB~D8ABABABAB~FOABAcAB*D~HKAABr*HB*F~Jb*EG*H", Awaken = "~DT~EdC~FtOAAC~HA*EB~ICABABA0*DBAAB7ABTAB*GB*E", Crit = "~DIC~EQABBBABAAB~FeBAB~GqAAB*DBAB*D~H4ABAA~I6*GB*EB*DkB*E", Unearth = "~EMBAAB*DB*DBAABAABE~Gv*HB*NB*D", Regrowth = "~Eh*DE*P~JK*Z", },
        Z16 = { base = 105.31, Frostcarve = "S~DA~Eq*D~G09*G~J9AA8*HZ", Windfall = "BBBBBBAB~CiCBBCBC~EZAB*DBABABAABAABA~GOBAABAABAABAABA~HYAAB*EB*FB~JgB*EB*DB*DBAAB", Lode = "z~CcCCC~EUBABABA~FuZ*H2B~JPABBABBA", Crit = "fBB~CKCBBWBBBB~E1BAA~GB*KCAQB*D~IT*FB~JfB*E~JZ*I", Luck = "~BA*E~DGBABABKB*DBAABAp*DB*DoBAAB*DCAAU*IJ*L~GU*J~GK*NX*K~IR*O~Jr*L", Refine = "4BCBBC~C9CBBBCBBNBABBABABBAB~E1ABABBABB~EwABAABAABAABDA~GUABAABABAA~GGB*DB*DB*EBA~IbAAB*DB*DB~IQB*FB*EB*F~JnABAAB*DB*D", NodeCount = "~BaAA~ELB~FeA", Force = "~BABABBAqBAB~C7ABABCAABABAnBBABABAAg*DB*EB*EoB*DE*HB*G~F-*LG*HS*M1*KB*G~IX*DB*Ju*J~KWAAB*L", NodeHealth = "~BVB~DgBCABATABAw*DPAABAABACAdBAAm*DBB*DBAAg*D~GU*G~HmAB*DB*DwB*F", Unearth = "~Bi*E~E3AAU*HCAA~Ht*It*G~Kl*K", Assay = "~BiABAB~DsBABBCGAAB*DBAB~FGAABAABAF*DB*DBAA~GdAB*DBAA~GaAAB*GBAA~Io*DB*DBA", OreYield = "~B2BABA~EiBBBCB~F8ABCABB~HQBAABA", NodeLevel = "~Bc~ES~Fr~G9~H_~I_~KI", Tempo = "~B7BB~D4AABCBAZAB*D~FY*Dg*Gm*Kz*H~Jd*F", Awaken = "~Ct~ExAABFAA~GJABAA~HX*IjABA~JWAB*E~LQ~KjAB*I", Prospect = "~CWBBBC~D8BAABBAABAA~GFB*EBB*De*HBB*E~JV*NB", Regrowth = "~DLABABABABBA~Gc*NB*D~Ih*Q", },
        Z17 = { base = 118.01, Lode = "B~B_CBBC~D7*H~FNpBABB~Hv~I4BABBABABB", NodeCount = "VA~Db~FXAA~Ix", Unearth = "j*F~DSAAB*DB~Fn*OB*E~I_*L", Regrowth = "3*F~Ej*ECAA~G1*T~JD*L", Windfall = "~BFBCBrBCBBCBB8ABBAABADAB~EhACAABABA~FmBAABAABAA~Fn*DB*DB*EB~G7B*EB*DBA~I8AB*DB*EBA", Luck = "~BK*D5BBABABa*JBy*IPB*DBBAoC*Ja*JB*K0*OY*L~G3*L_*M", OreYield = "~BRBA~CnBCB~EvBBBAB~IvABA9ABABAB", Refine = "~BCCBCB~CrABBBBBBBVABABBSBABBBABBAuABABABABABHAB*DBAABAABAIABAABABABAB4AB*DBAAB*D~Fm*EB*D~GwAAB*DB*EBA~H4*FB*DB*E", NodeLevel = "_~D1~FH~GT~Hd~Ie~Jp", Force = "~BmBBCB~C0BAACAABBFABAAC*H-AB*FBBJ*DB*GK*FB*IQ*EB*G8*M~Fa*HB*J~Gu*NM*N~Ik*U", Crit = "~B3CfACBACBBxBABAA~Ep*EB*E-*F~GoAB*MB~Iz*H", NodeHealth = "~CICCgBBHABAABABAA~EO*DBBAAVBAA2*DB*GBg*DB*F~HJ*EpAAB*IBAA", Awaken = "~CdEABCA~DtAwAAM*G~GLABl*FBAA~ImAj*DB*I", Assay = "~CzBDdABABAB3*DBWBBB*DBA~FzBAB*DB~Fx*EB*EBA~HGABAA~HFAAB*GB~JE*EBAAB*D", Tempo = "~C0BrABAABAAq*DBAA~Fk*Ea*E8*KB_*F~I8B*F", Prospect = "~DiAABAABAAB*DB~Fv*EB*GB*EBA~H8*GB*HB*H", BigNode = "~Kx~OF~PN-xeWVVVV", },
    }

    -- MinePower the server asks for before a NodeLevel / Colossus tier can be bought.
    M.NL_REQ = {
        Z1 = { 52, 158 },
        Z2 = { 8074.21, 64593.7, 516750 },
        Z3 = { 6888560, 55108500, 440868000, 3526940000 },
        Z4 = { 75996300000, 607971000000, 4863760000000, 38910100000000 },
        Z5 = { 41379000000000, 331032000000000, 2648260000000000, 21186000000000000, 169488000000000000 },
        Z6 = { 258273000000000000, 1778450000000000000, 12246300000000000000, 84327300000000000000, 580673000000000000000 },
        Z7 = { 769057000000000000000, 6.15245e21, 4.92196e22, 3.93757e23, 3.15005e24 },
        Z8 = { 4.92228e24, 3.1119e25, 1.96736e26, 1.24378e27, 7.86328e27 },
        Z9 = { 1.43901e28, 7.64986e28, 4.06668e29, 2.16185e30, 1.08603e31 },
        Z10 = { 1.26e31, 4.2e31, 1.4e32, 4.68e32, 1.56e33, 5.21e33, 1.74e34 },
        Z11 = { 3.44e34, 6.8e34, 1.34e35, 2.65e35, 5.22e35, 1.03e36, 1.2e36 },
        Z12 = { 5.1e37, 1.01e38, 1.99e38, 3.93e38, 7.73e38, 1.53e39, 1.78e39 },
        Z13 = { 7.65e40, 1.52e41, 2.99e41, 5.9e41, 1.16e42, 2.3e42, 2.67e42 },
        Z14 = { 1.15e44, 2.28e44, 4.49e44, 8.85e44, 1.74e45, 3.45e45, 4.01e45 },
        Z15 = { 1.73e47, 3.42e47, 6.74e47, 1.33e48, 2.61e48, 5.18e48, 6.02e48 },
        Z16 = { 2.6e50, 5.13e50, 1.01e51, 2e51, 3.92e51, 7.77e51, 9.03e51 },
        Z17 = { 3.9e53, 7.7e53, 1.52e54, 3e54, 5.88e54, 1.17e55, 1.36e55 },
    }
    M.BN_REQ = {
        Z17 = { [2] = 3.14e56, [3] = 7.82e56, [4] = 2.87e57, [5] = 6.47e57, [6] = 1.01e58, [7] = 1.55e58, [8] = 2.39e58, [9] = 3.69e58, [10] = 5.75e58, [11] = 8.85e58 },
    }

    local DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    local VALUE = {}
    for i = 1, #DIGITS do
        VALUE[string.sub(DIGITS, i, i)] = i - 1
    end

    local function decodeCosts(raw)
        local out = {}
        for fam, text in pairs(raw) do
            if fam ~= "base" then
                local list = {}
                local i, v = 1, 0
                while i <= #text do
                    local c = string.sub(text, i, i)
                    if c == "~" then
                        v = VALUE[string.sub(text, i + 1, i + 1)] * 64 + VALUE[string.sub(text, i + 2, i + 2)]
                        i = i + 3
                    elseif c == "*" then
                        for _ = 2, VALUE[string.sub(text, i + 1, i + 1)] do
                            table.insert(list, 10 ^ (raw.base + v * 0.01))
                        end
                        i = i + 2
                    else
                        v = v + VALUE[c]
                        i = i + 1
                    end
                    table.insert(list, 10 ^ (raw.base + v * 0.01))
                end
                out[fam] = list
            end
        end
        return out
    end

    local function decodeTree(text)
        local nodes, offsets = {}, {}
        for token in string.gmatch(text, "%S+") do
            local id, pips, rest = string.match(token, "^([%w@]+):(%d+):?(.*)$")
            local parText, comp = string.match(rest, "^([%d%.]*):?(%d*)$")
            local fam = string.match(id, "@(%a+)$") or M.FAMILY[string.match(id, "^(%a+)")]
            id = string.match(id, "^(%w+)")
            local node = { id = id, fam = fam, pips = tonumber(pips), off = offsets[fam] or 0, par = {}, comp = tonumber(comp) }
            for p in string.gmatch(parText or "", "%d+") do
                table.insert(node.par, tonumber(p))
            end
            offsets[fam] = node.off + node.pips
            table.insert(nodes, node)
        end
        return nodes
    end

    -- Decoded on first use: an account only pays for the zone it is in.
    local zones = {}
    function M.zone(zk)
        local z = zones[zk]
        if z == nil and RAW_TREES[zk] then
            z = { nodes = decodeTree(RAW_TREES[zk]), costs = decodeCosts(RAW_COSTS[zk]), need = {} }
            for _, node in ipairs(z.nodes) do
                local must = node.comp and math.min(node.comp, node.pips) or node.pips
                z.need[node.fam] = (z.need[node.fam] or 0) + must
            end
            zones[zk] = z
        end
        return z
    end

    return M
end)()

-- ============================================================================
-- State: game data, sending events, position, saved values
-- ============================================================================
local S = (function()
    local M = { DATA = DATA }

    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local HttpService = game:GetService("HttpService")

    local lp = Players.LocalPlayer
    while not lp do
        task.wait(0.25)
        lp = Players.LocalPlayer
    end
    M.lp = lp
    M.userId = lp.UserId

    M.d2 = {}
    M.serverLoaded = false
    M.actionsCount = 0
    M.oresSoldCount = 0
    M.eventsClaimedCount = 0
    M.tapCount = 0
    M.sellTravelActive = false
    M.travelSettledAt = 0
    M.sessionStartedAt = os.clock()
    M.indexSkipPermanent = {}
    M.eventStateCache = {}
    M.cooldowns = {}
    M.stocks = {}
    M.sessionRedeemedCodes = {}
    -- "plot" or "hub": where the last trip went; nil until the first one after a join.
    M.location = nil
    -- What the bot is working towards, shown behind the zone progress.
    M.activity = ""
    -- Other scripts and dashboards can read the state of the bot here.
    M.stats = { Version = VERSION, Status = "Starting" }
    SHARED.QBX_KAITUN_STATUS = M.stats

    function M.alive()
        return running
    end

    function M.attr(instance, name)
        return instance:GetAttribute(name)
    end

    function M.unix()
        local ok, now = pcall(function()
            return workspace:GetServerTimeNow()
        end)
        return ok and tonumber(now) or os.time()
    end

    -- ------------------------------------------------------------ saved values
    -- Kept in a small file where the platform has files; otherwise only for this session.
    local savePath = "qbx_kaitun_" .. tostring(M.userId) .. ".json"
    local saved = {}
    pcall(function()
        if type(isfile) == "function" and isfile(savePath) then
            local data = HttpService:JSONDecode(readfile(savePath))
            saved = type(data) == "table" and data or {}
        end
    end)

    function M.recall(key)
        return saved[key]
    end

    function M.remember(key, value)
        if saved[key] == value and type(value) ~= "table" then
            return
        end
        saved[key] = value
        pcall(function()
            if type(writefile) == "function" then
                writefile(savePath, HttpService:JSONEncode(saved))
            end
        end)
    end

    -- ------------------------------------------------------------ log and status
    local lastLines = {}

    -- One readable line per thing the bot does. The same line is not repeated within half a minute.
    function M.log(text)
        local line = tostring(text or ""):sub(1, 220)
        local now = os.clock()
        if line == "" or (lastLines[line] and now - lastLines[line] < 30) then
            return
        end
        for old, at in pairs(lastLines) do
            if now - at >= 30 then
                lastLines[old] = nil
            end
        end
        lastLines[line] = now
        print("[Kaitun] " .. line)
    end

    function M.setStat(name, value)
        M.stats[name] = value
    end

    function M.setStatus(text)
        M.stats.Status = tostring(text or ""):sub(1, 120)
    end

    function M.bumpActions()
        M.actionsCount = M.actionsCount + 1
        M.stats.Actions = M.actionsCount
    end

    local GAME_SUFFIXES = {
        "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc",
        "Ud", "Dd", "Td", "Qad", "Qid", "Sxd", "Spd", "Ocd", "Nod", "Vg",
        "Uvg", "Tvg", "Qavg", "Qivg", "Sxvg", "Spvg", "Ocvg", "Novg", "Tg",
        "Utg", "Dtg", "Ttg", "Qatg", "Qitg", "Sxtg", "Sptg", "Octg", "Notg", "Qag",
        "Uqag", "Dqag", "Tqag", "Qaqag", "Qiqag", "Sxqag", "Spqag", "Ocqag", "Noqag", "Qig",
        "Uqig", "Dqig", "Tqig", "Qaqig", "Qiqig", "Sxqig", "Spqig", "Ocqig", "Noqig", "Sxg",
        "Usxg", "Dsxg", "Tsxg", "Qasxg", "Qisxg", "Sxsxg", "Spsxg", "Ocsxg", "Nosxg", "Spg",
        "Uspg", "Dspg", "Tspg", "Qaspg", "Qispg", "Sxspg", "Spspg", "Ocspg", "Nospg", "Ocg",
        "Uocg", "Docg", "Tocg", "Qaocg", "Qiocg", "Sxocg", "Spocg", "Ococg", "Noocg", "Nog",
        "Unog", "Dnog", "Tnog", "Qanog", "Qinog", "Sxnog", "Spnog", "Ocnog", "Nonog", "C",
        "Uc", "Dc", "Tc", "Qac", "Qic", "Sxc", "Spc", "Occ", "Noc",
    }

    function M.formatNumber(n)
        local v = tonumber(n) or 0
        if v ~= v or v == math.huge or v == -math.huge then
            return "0"
        end
        if v < 0 then
            return "-" .. M.formatNumber(-v)
        end
        if v < 1000 then
            return tostring(math.floor(v))
        end
        local idx = 1
        while v >= 1000 and idx < #GAME_SUFFIXES do
            v = v / 1000
            idx = idx + 1
        end
        if v >= 1000 and idx >= #GAME_SUFFIXES then
            return string.format("%.2e", tonumber(n) or 0)
        end
        local s = string.format("%.2f", v)
        if tonumber(s) and tonumber(s) >= 1000 and idx < #GAME_SUFFIXES then
            v = v / 1000
            idx = idx + 1
            s = string.format("%.2f", v)
        end
        s = s:gsub("(%..-)0+$", "%1"):gsub("%.$", "")
        return s .. GAME_SUFFIXES[idx]
    end

    function M.isCooling(key)
        return (M.cooldowns[key] or 0) > os.clock()
    end

    function M.setCooldown(key, sec)
        M.cooldowns[key] = os.clock() + (tonumber(sec) or 5)
    end

    -- ------------------------------------------------------------ game modules
    local modules = {}
    local moduleRetryAt = {}

    -- Opens one of the game's ModuleScripts. A failed try is repeated later, never cached.
    function M.module(name)
        if modules[name] then
            return modules[name]
        end
        if (moduleRetryAt[name] or 0) > os.clock() then
            return nil
        end
        local folder = ReplicatedStorage:FindFirstChild("Modules")
        local script = folder and folder:FindFirstChild(name)
        if not script then
            return nil
        end
        local ok, result = pcall(require, script)
        if ok and type(result) == "table" then
            modules[name] = result
            return result
        end
        moduleRetryAt[name] = os.clock() + 20
        return nil
    end

    -- ------------------------------------------------------------ account data
    -- Normal way: the game's own GameState module. Without it the same data is rebuilt from the sync remotes.
    M.remoteMode = false

    function M.refresh()
        if M.remoteMode then
            return M.d2
        end
        local gs = M.module("GameState")
        if gs and type(gs.GetData2) == "function" then
            local ok, data = pcall(gs.GetData2)
            if ok and type(data) == "table" then
                M.d2 = data
            end
        end
        return M.d2
    end

    function M.isReady()
        local d = M.refresh()
        if type(d.MineGame) ~= "table" or next(d.MineGame) == nil then
            return false
        end
        return d.ServerLoaded == true or M.serverLoaded or d.Money ~= nil
    end

    local EMPTY = {}
    function M.getMineGame()
        local mg = M.refresh().MineGame
        return type(mg) == "table" and mg or EMPTY
    end

    function M.getMoney()
        return tonumber(M.refresh().Money) or 0
    end

    function M.getStocks()
        if M.remoteMode then
            return M.stocks
        end
        local gs = M.module("GameState")
        return gs and type(gs.Stocks) == "table" and gs.Stocks or nil
    end

    function M.getZoneNum(mg)
        local cur = (mg or M.getMineGame()).CurrentZone
        local n = tonumber(cur) or tonumber(tostring(cur or ""):match("(%d+)"))
        return n and math.max(1, math.floor(n)) or 1
    end

    function M.getZoneKey(mg)
        return "Z" .. tostring(M.getZoneNum(mg))
    end

    -- Part of the cash that optional miner levels may use; the rest is kept for zones, research and pickaxes.
    function M.computeSpendableMoney(money)
        local m = tonumber(money) or M.getMoney()
        if m <= 0 or m ~= m then
            return 0
        end
        return m * (1 - DATA.KAITUN.RESERVE_PCT / 100)
    end

    -- ------------------------------------------------------------ server answers
    local function onEventsState(payload)
        if type(payload) == "table" and type(payload.Events) == "table" then
            local fresh = {}
            for _, ev in ipairs(payload.Events) do
                if type(ev) == "table" and type(ev.Id) == "string" then
                    fresh[ev.Id] = ev
                end
            end
            M.eventStateCache = fresh
        end
    end

    local function onIndexReward(res)
        if type(res) ~= "table" or res.t ~= "claim" or not (res.category and res.key and res.reward) then
            return
        end
        local sig = tostring(res.category) .. ":" .. tostring(res.key) .. ":" .. tostring(res.reward)
        local reason = string.lower(tostring(res.reason or ""))
        if res.ok == true
            or reason:find("already claimed", 1, true)
            or reason:find("does not exist", 1, true)
            or reason:find("unknown index", 1, true)
        then
            M.indexSkipPermanent[sig] = true
        elseif res.wait == true then
            M.setCooldown("idxr:" .. sig, 5)
        else
            -- Not enough characters yet: wait until a new one is discovered
            M.setCooldown("idxr:" .. sig, 300)
        end
    end

    local function onDailySpin(res)
        if type(res) ~= "table" then
            return
        end
        local nextAt = tonumber(res.nextAt or res.NextAt)
        if nextAt and nextAt > 0 then
            M.spinNextAt = nextAt
        elseif res.refused == true then
            local reason = tostring(res.reason or "")
            local secs = (tonumber(reason:match("(%d+)%s*h")) or 0) * 3600 + (tonumber(reason:match("(%d+)%s*m")) or 0) * 60
            M.setCooldown("daily_spin", secs > 0 and math.clamp(secs, 60, 600) or 300)
        end
    end

    local HANDLERS = {
        MineEventsState = onEventsState,
        MineIndexRewardView = onIndexReward,
        MineDailySpinView = onDailySpin,
    }

    -- ------------------------------------------------------------ rebuilding the data without GameState
    local IGNORED_SYNC_KEYS = {
        Leaderboards = true,
        GlobalLeaderboards = true,
        TradeHistory = true,
        RecentTrades = true,
        PurchaseHistory = true,
        ShopHistory = true,
        ClaimHistory = true,
        DailyHistory = true,
        Notifications = true,
        Logs = true,
        VisualEffects = true,
        Analytics = true,
        ChatHistory = true,
    }

    local function deepMerge(dst, src)
        if type(dst) ~= "table" or type(src) ~= "table" then
            return src
        end
        for k, v in pairs(src) do
            if not IGNORED_SYNC_KEYS[k] then
                if type(v) == "table" and type(dst[k]) == "table" then
                    deepMerge(dst[k], v)
                else
                    dst[k] = v
                end
            end
        end
        return dst
    end

    local function resolveFromRoot(pathArr)
        if type(pathArr) ~= "table" then
            return nil
        end
        local cur = M.d2
        local startIdx = 1
        if pathArr[1] == "Players" then
            if pathArr[2] ~= nil and tostring(pathArr[2]) ~= tostring(M.userId) then
                return nil, true
            end
            startIdx = 3
            if pathArr[3] == "Data" then
                startIdx = 4
            end
        elseif pathArr[1] == "Data" then
            startIdx = 2
        else
            return nil, true
        end
        for i = startIdx, #pathArr do
            local k = pathArr[i]
            if type(cur[k]) ~= "table" then
                cur[k] = {}
            end
            cur = cur[k]
        end
        return cur, false
    end

    local function unwrapWireRefs(val, depth)
        if (depth or 0) > 6 or type(val) ~= "table" then
            return val
        end
        if type(val.ServerLocalReference) == "table" then
            local resolved = resolveFromRoot(val.ServerLocalReference)
            if type(resolved) == "table" then
                return resolved
            end
            return {}
        end
        for k, v in pairs(val) do
            if type(v) == "table" then
                val[k] = unwrapWireRefs(v, (depth or 0) + 1)
            end
        end
        return val
    end

    local function setNestedPath(root, pathArg, val)
        if type(root) ~= "table" then
            return
        end
        local keys = {}
        if type(pathArg) == "table" then
            for i = 1, #pathArg do
                table.insert(keys, pathArg[i])
            end
        elseif type(pathArg) == "string" and pathArg ~= "" then
            for seg in pathArg:gmatch("[^%.]+") do
                table.insert(keys, seg)
            end
        end
        if #keys == 0 then
            if type(val) == "table" then
                deepMerge(root, val)
            end
            return
        end
        local cur = root
        for i = 1, #keys - 1 do
            local k = keys[i]
            if type(cur[k]) ~= "table" then
                cur[k] = {}
            end
            cur = cur[k]
        end
        local leaf = keys[#keys]
        if type(val) == "table" and type(cur[leaf]) == "table" then
            deepMerge(cur[leaf], val)
        else
            cur[leaf] = val
        end
    end

    local function bindRemotes(remotes, alreadyLoaded)
        M.gsEvent = remotes:WaitForChild("GamestateEvent", 60)
        if not M.gsEvent then
            return false
        end
        local function onSyncPayload(a1, a2, a3, a4)
            -- 1. Official GameState StateSync pattern: ({ ServerLocalReference = {"Players", uid, "Data", ...} }, key, wireVal, opts)
            if type(a1) == "table" and type(a1.ServerLocalReference) == "table" then
                local ref = a1.ServerLocalReference
                if ref[1] == "Players" and #ref == 1 then
                    if a2 == nil or tostring(a2) ~= tostring(M.userId) then
                        return
                    end
                    local cleanVal = unwrapWireRefs(a3, 0)
                    if type(cleanVal) == "table" then
                        local payload = (type(cleanVal.Data) == "table") and cleanVal.Data or cleanVal
                        if payload.ServerLoaded == true then
                            M.serverLoaded = true
                        end
                        deepMerge(M.d2, payload)
                    end
                    return
                elseif ref[1] == "Stocks" then
                    local sub = tostring(ref[2] or "Pickaxes")
                    M.stocks = M.stocks or {}
                    M.stocks[sub] = M.stocks[sub] or {}
                    local cleanVal = unwrapWireRefs(a3, 0)
                    if a2 ~= nil then
                        if type(cleanVal) == "table" and type(M.stocks[sub][a2]) == "table" then
                            deepMerge(M.stocks[sub][a2], cleanVal)
                        else
                            M.stocks[sub][a2] = cleanVal
                        end
                    elseif type(cleanVal) == "table" then
                        deepMerge(M.stocks[sub], cleanVal)
                    end
                    return
                end

                local targetTbl, otherPlayer = resolveFromRoot(ref)
                if otherPlayer or type(targetTbl) ~= "table" then
                    return
                end
                local cleanVal = unwrapWireRefs(a3, 0)
                if #ref == 2 and ref[1] == "Players" and a2 == "Data" and type(cleanVal) == "table" then
                    if cleanVal.ServerLoaded == true then
                        M.serverLoaded = true
                    end
                    deepMerge(M.d2, cleanVal)
                    return
                end
                if a2 ~= nil then
                    if a2 == "ServerLoaded" and cleanVal == true then
                        M.serverLoaded = true
                    end
                    if type(cleanVal) == "table" and type(targetTbl[a2]) == "table" then
                        deepMerge(targetTbl[a2], cleanVal)
                    else
                        targetTbl[a2] = cleanVal
                    end
                elseif type(cleanVal) == "table" then
                    deepMerge(targetTbl, cleanVal)
                end
                return
            end

            -- 2. Direct full snapshot / partial table
            if type(a1) == "table" and (a1.MineGame ~= nil or a1.Money ~= nil or a1.Mailbox ~= nil or a1.Codes ~= nil) then
                deepMerge(M.d2, unwrapWireRefs(a1, 0))
                return
            end
            if type(a1) == "table" and type(a2) == "table" then
                setNestedPath(M.d2, a1, unwrapWireRefs(a2, 0))
                return
            end
            if (type(a1) == "string" or type(a1) == "table") and a3 ~= nil then
                if type(a2) == "table" or type(a2) == "string" then
                    setNestedPath(M.d2, a2, unwrapWireRefs(a3, 0))
                elseif type(a1) == "string" and a2 ~= nil then
                    M.d2[a1] = unwrapWireRefs(a2, 0)
                end
                return
            end
            if type(a4) == "table" then
                deepMerge(M.d2, unwrapWireRefs(a4, 0))
            elseif type(a2) == "table" and a1 == "Full" then
                deepMerge(M.d2, unwrapWireRefs(a2, 0))
            end
        end

        local function listen(remote, handler)
            if remote then
                table.insert(connections, remote.OnClientEvent:Connect(function(...)
                    if running then
                        pcall(handler, ...)
                    end
                end))
            end
        end
        listen(M.gsEvent, function(name, ...)
            if name == "PlayerDataReloaded" then
                local snap, keyList = ...
                if type(snap) == "table" and type(keyList) == "table" then
                    for _, k in ipairs(keyList) do
                        if snap[k] ~= nil then
                            M.d2[k] = unwrapWireRefs(snap[k], 0)
                        end
                    end
                elseif type(snap) == "table" then
                    deepMerge(M.d2, unwrapWireRefs(snap, 0))
                end
            elseif HANDLERS[name] then
                HANDLERS[name](...)
            end
        end)
        listen(remotes:WaitForChild("ClientStateSync", 20), onSyncPayload)
        listen(remotes:FindFirstChild("ClientStateSyncV2"), onSyncPayload)
        if alreadyLoaded then
            return true
        end

        -- Ask for the full data like the game's own loader does, once more when nothing arrives.
        task.spawn(function()
            local request = remotes:WaitForChild("RequestData", 15)
            local canLoad = workspace:WaitForChild("CanLoad", 15)
            local deadline = os.clock() + 20
            while running and os.clock() < deadline do
                if canLoad and canLoad.Value == true and request and request:GetAttribute("JoinHandlerReady") == true then
                    break
                end
                task.wait(0.25)
            end
            for _ = 1, 2 do
                if request and not M.isReady() then
                    pcall(function() request:FireServer() end)
                    local waitUntil = os.clock() + 5
                    while running and not M.isReady() and os.clock() < waitUntil do
                        task.wait(0.25)
                    end
                end
            end
            local confirm = remotes:FindFirstChild("ConfirmLoad")
            if confirm then
                pcall(function() confirm:FireServer() end)
            end
        end)
        return true
    end

    -- ------------------------------------------------------------ connecting
    function M.connect()
        local deadline = os.clock() + 75
        local remotes
        while running and os.clock() < deadline do
            local folder = ReplicatedStorage:FindFirstChild("Modules")
            remotes = ReplicatedStorage:FindFirstChild("Remotes")
            if folder and folder:FindFirstChild("GameState") and folder:FindFirstChild("MineConfig") and remotes then
                break
            end
            task.wait(0.25)
        end
        local gs
        for _ = 1, 3 do
            gs = M.module("GameState")
            if gs then
                break
            end
            moduleRetryAt.GameState = nil
            task.wait(1.5)
        end
        if gs and type(gs.GetData2) == "function" and type(gs.SendEvent) == "function" then
            if type(gs.ListenToEvent) == "function" then
                for name, handler in pairs(HANDLERS) do
                    local ok, connection = pcall(gs.ListenToEvent, name, function(...)
                        if running then
                            pcall(handler, ...)
                        end
                    end)
                    if ok and connection ~= nil then
                        table.insert(connections, connection)
                    end
                end
            end
            return true
        end
        if not remotes then
            return false
        end
        M.log("The game's modules cannot be opened here, reading the account data from the sync events")
        M.remoteMode = true
        return bindRemotes(remotes)
    end

    -- GameState stops receiving once the game's own scripts are stopped. This listens in its place, starting from
    -- what GameState knows now.
    function M.takeOver()
        if M.remoteMode then
            return true
        end
        local gs = M.module("GameState")
        local remotes = ReplicatedStorage:FindFirstChild("Remotes")
        if not (gs and remotes and remotes:FindFirstChild("ClientStateSync") and M.isReady()) then
            return false
        end
        M.stocks = type(gs.Stocks) == "table" and gs.Stocks or {}
        if not bindRemotes(remotes, true) then
            return false
        end
        M.refresh()
        M.remoteMode = true
        return true
    end

    -- ------------------------------------------------------------ sending
    local CRITICAL_EVENTS = { MineSellItems = true, MineTeleport = true }
    local nextSlotAt = 0

    -- One event about every 0.23 seconds, never a burst. Trips to the Sell Stand go first.
    function M.sendGameEvent(eventName, ...)
        if not running then
            return false
        end
        if not CRITICAL_EVENTS[eventName] then
            local deadline = os.clock() + 2.5
            while M.sellTravelActive and os.clock() < deadline do
                task.wait(0.15)
            end
            local now = os.clock()
            local slotAt = math.max(now, nextSlotAt)
            nextSlotAt = slotAt + 0.22 + math.random() * 0.03
            if slotAt - now > 0.01 then
                task.wait(slotAt - now)
            end
            if not running then
                return false
            end
        end
        local ok
        if M.remoteMode then
            ok = pcall(function(...)
                M.gsEvent:FireServer(...)
            end, eventName, ...)
        else
            local gs = M.module("GameState")
            ok = gs ~= nil and pcall(gs.SendEvent, eventName, ...)
        end
        if ok then
            M.bumpActions()
        end
        return ok
    end

    -- ------------------------------------------------------------ character, stand and plot
    local function rootPart()
        local character = lp.Character
        return character and character:FindFirstChild("HumanoidRootPart"), character
    end

    function M.position()
        local root = rootPart()
        return root and root.Position or nil
    end

    function M.place(position)
        local root, character = rootPart()
        if not root then
            return false
        end
        return (pcall(function()
            local humanoid = character:FindFirstChildOfClass("Humanoid")
            if humanoid and humanoid.Sit then
                humanoid.Sit = false
            end
            character:PivotTo(CFrame.new(position))
            root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
        end))
    end

    -- Executors disagree about the optional arguments: Real refuses (detector, 0). Keep the first form that works.
    local TAP_FORMS = {
        function(detector)
            fireclickdetector(detector)
        end,
        function(detector)
            fireclickdetector(detector, 0)
        end,
        function(detector)
            fireclickdetector(detector, 0, "MouseClick")
        end,
    }
    local tapForm, tapFailedAt = 1, nil

    function M.tap(detector)
        if type(fireclickdetector) ~= "function" then
            return false
        end
        for step = 0, #TAP_FORMS - 1 do
            local form = (tapForm - 1 + step) % #TAP_FORMS + 1
            if pcall(TAP_FORMS[form], detector) then
                tapForm = form
                return true
            end
        end
        if not tapFailedAt or os.clock() - tapFailedAt > 600 then
            tapFailedAt = os.clock()
            M.log("This platform refuses to tap rocks")
        end
        return false
    end

    function M.getSellStandInfo()
        local stand = workspace:FindFirstChild("SellStand")
        if not stand then
            return nil
        end
        local keeper = stand:FindFirstChild("GingerbreadKeeper")
        local root = keeper and keeper:FindFirstChild("HumanoidRootPart")
        local prompt = stand:FindFirstChild("SellPrompt", true)
        local anchorPos, standPos
        pcall(function()
            if root then
                anchorPos = root.Position
                local look = root.CFrame.LookVector
                local flat = Vector3.new(look.X, 0, look.Z)
                if flat.Magnitude > 0.1 then
                    standPos = anchorPos + flat.Unit * 5.5
                end
            else
                anchorPos = stand:GetPivot().Position
            end
        end)
        if not anchorPos then
            return nil
        end
        local range = 14
        pcall(function()
            range = math.max(6, tonumber(prompt.MaxActivationDistance) or 14)
        end)
        return { standPos = standPos or anchorPos + Vector3.new(-5, 0, 0), anchorPos = anchorPos, range = range }
    end

    function M.isNearSellStand(info)
        local pos = M.position()
        if not info or not pos then
            return false
        end
        return (pos - info.anchorPos).Magnitude <= math.max(4, info.range - 4)
    end

    local nodesFolder = nil

    function M.getMyPlotNodes()
        if nodesFolder and nodesFolder.Parent then
            return nodesFolder:GetChildren()
        end
        nodesFolder = nil
        local world = workspace:FindFirstChild("MineWorld")
        local plots = world and world:FindFirstChild("Plots")
        if not plots then
            return {}
        end
        for _, plot in ipairs(plots:GetChildren()) do
            if plot:GetAttribute("OwnerUserId") == M.userId then
                nodesFolder = plot:FindFirstChild("Nodes")
                return nodesFolder and nodesFolder:GetChildren() or {}
            end
        end
        return {}
    end

    -- The rocks of the own plot, nil while the plot is not there yet.
    function M.getNodesFolder()
        M.getMyPlotNodes()
        return nodesFolder
    end

    -- ------------------------------------------------------------ miners
    function M.parseCharStack(key)
        if type(key) ~= "string" then
            return "", 1, nil, 1, 1
        end
        local parts = {}
        for seg in (key .. "|"):gmatch("([^|]*)|") do
            table.insert(parts, seg)
        end
        local variant = parts[3]
        if variant == "" or variant == "Normal" then
            variant = nil
        end
        return parts[1] or key, tonumber(parts[2]) or 1, variant, tonumber(parts[4]) or 1, tonumber(parts[5]) or 1
    end

    -- Tier, rarity and damage multiplier of a character: from the game when it can be asked, else from the table.
    local charCache = {}
    function M.charInfo(name)
        local info = charCache[name]
        if info then
            return info
        end
        local known = DATA.CHARS[name]
        local items = M.module("Items")
        local live = nil
        if items and type(items.GetItemData) == "function" then
            local ok, data = pcall(items.GetItemData, name)
            live = ok and type(data) == "table" and data or nil
        end
        local tier = live and tonumber(live.MineTier) or nil
        if tier then
            local rarity = live.Rarity
            if type(rarity) == "table" then
                rarity = rarity.Rarity or rarity.Name
            end
            info = {
                t = tier,
                r = type(rarity) == "string" and rarity or known and known.r or "Unknown",
                m = tonumber(live.MineDamageMult) or 1,
                ace = live.MineRole == "Ace",
            }
        elseif known then
            info = known
        else
            return nil
        end
        if items or known then
            charCache[name] = info
        end
        return info
    end

    function M.isAce(name)
        local info = M.charInfo(name)
        return DATA.ACE_BONUS[name] ~= nil or (info ~= nil and info.ace == true)
    end

    -- A character nobody knows yet is "Unknown" and is never sold.
    function M.getCharRarity(name)
        local info = M.charInfo(name)
        return info and info.r or "Unknown"
    end

    -- Base damage of a character (before level, mutation and pickaxe), its tier and rarity.
    function M.getCharBase(name)
        local info = M.charInfo(name)
        local curZ = M.getZoneNum()
        local tier = info and info.t or curZ * 8
        local rarity = info and info.r or "Unknown"
        if rarity == "Scaled" or rarity == "Special" then
            -- These follow the player's best miner
            tier = math.max(tier, curZ * 8)
        end
        local zone = math.clamp(math.ceil(tier / 8), 1, #DATA.ECON.dmg)
        return DATA.ECON.dmg[zone] * 2.5 ^ ((tier - 1) % 8) * (info and info.m or 1), tier, rarity
    end

    -- Real damage on a log scale, so miners of every zone compare correctly.
    function M.getCharScore(name, lv, var, mspd)
        local base = M.getCharBase(name)
        local mult = 1
        local wanted = string.lower(tostring(var or "normal"))
        for _, m in ipairs(DATA.MUTATIONS) do
            if m.name == wanted then
                mult = m.mult
            end
        end
        local level = 1 + 0.25 * (math.max(1, tonumber(lv) or 1) - 1)
        local speed = 1 + 0.1 * (math.max(1, tonumber(mspd) or 1) - 1)
        return math.log10(base * mult * level * speed) * 1000
    end

    -- The game marks every live zone on its MineConfig module (Zone17Active = true, ...).
    -- Boost of one potion effect that is running now, or nil.
    function M.boost(family)
        local boosts = M.getMineGame().Boosts
        local b = type(boosts) == "table" and boosts[family]
        if type(b) ~= "table" or (b.Until ~= nil and (tonumber(b.Until) or 0) <= M.unix()) then
            return nil
        end
        return b
    end

    function M.potionCount(name)
        local owned = M.getMineGame().Potions
        return type(owned) == "table" and tonumber(owned[name]) or 0
    end

    -- Uses one potion and checks that the server took it. A refused one is left alone for 10 minutes.
    function M.usePotion(name)
        local before = M.potionCount(name)
        if not config.UsePotions or before < 1 or M.isCooling("potion:" .. name) then
            return false
        end
        M.sendGameEvent("MineUsePotion", name, 1)
        local deadline = os.clock() + 1.5
        while os.clock() < deadline do
            task.wait(0.1)
            if M.potionCount(name) < before then
                M.log("Used " .. name)
                return true
            end
        end
        M.setCooldown("potion:" .. name, 600)
        return false
    end

    function M.isZoneActive(n)
        local folder = ReplicatedStorage:FindFirstChild("Modules")
        local script = folder and folder:FindFirstChild("MineConfig")
        return script ~= nil and script:GetAttribute("Zone" .. tostring(n) .. "Active") == true
    end

    return M
end)()

-- ============================================================================
-- Live: replaces the tables above with the numbers of the running game
-- ============================================================================
local Live = (function()
    local L = { zones = {}, count = 0 }
    local ECON = DATA.ECON
    local STATIC_ZONES = #DATA.ZONE_KEYS

    local PER_ZONE_GROWING = { "dmg", "lv", "spd", "mine", "mut", "hp", "tapCost", "tapDmg" }
    local PER_ZONE_SAME = { "grow", "knee", "late", "over", "cap", "mutDensity", "hpStep" }

    -- Adds the next zone with estimated numbers: the step between the last two zones is repeated.
    function L.addZone(n)
        local zk, prev, prev2 = "Z" .. n, "Z" .. (n - 1), "Z" .. (n - 2)
        local costs = DATA.ZONE_COSTS
        DATA.ZONE_KEYS[n] = zk
        costs[zk] = costs[prev] * (costs[prev] / costs[prev2])
        for _, key in ipairs(PER_ZONE_GROWING) do
            local list = ECON[key]
            list[n] = list[n - 1] * (list[n - 1] / list[n - 2])
        end
        for _, key in ipairs(PER_ZONE_SAME) do
            ECON[key][n] = ECON[key][n - 1]
        end
    end

    -- Every number is read on its own: one renamed field in a game update costs that field, not the whole script.
    local function put(list, key, read)
        local ok, value = pcall(read)
        if ok and type(value) == "number" and value == value and value >= 0 and value < math.huge then
            list[key] = value
        end
    end

    local function readZone(cfg, n, zk)
        local tier = { MineTier = n * 8 }
        put(DATA.ZONE_COSTS, zk, function() return cfg.Zones[zk].UnlockCost end)
        put(ECON.dmg, n, function() return cfg.ZoneBase[n] end)
        put(ECON.lv, n, function() return cfg.CharLevelCostZoneBase[n] end)
        put(ECON.spd, n, function() return cfg.CharSpeedCostZoneBase[n] end)
        put(ECON.mine, n, function() return cfg.CharMineSpeedCostZoneBase[n] end)
        put(ECON.mut, n, function() return cfg.MutationRollCostZoneBase[n] * (cfg.MutationRollPriceScale or 1) end)
        put(ECON.grow, n, function() return cfg.CharLevelCostGrowthByZone[zk] or cfg.CharLevelCostGrowth end)
        put(ECON.knee, n, function()
            local curve = cfg.CharLevelCostCurveByZone[zk]
            return curve and curve.KneeLevel or 0
        end)
        put(ECON.late, n, function()
            local curve = cfg.CharLevelCostCurveByZone[zk]
            return curve and curve.LateGrowth or 0
        end)
        put(ECON.over, n, function()
            return cfg.GetCharacterUpgradeCost(110, tier) / cfg.GetCharacterUpgradeCost(109, tier)
        end)
        put(ECON.cap, n, function() return cfg.GetCharLevelCap(nil, nil, nil, tier, nil) end)
        put(ECON.hp, n, function() return cfg.Zones[zk].NodeBaseHealth end)
        put(ECON.tapCost, n, function() return cfg.TapZoneCost[n] end)
        put(ECON.tapDmg, n, function() return cfg.TapZoneDamage[n] end)
        pcall(function()
            local steps = cfg.MutationDensityCostSteps[zk]
            if type(steps) == "table" and type(steps[1]) == "number" then
                ECON.mutDensity[n] = steps
            end
        end)
        pcall(function()
            local steps = {}
            for i = 1, cfg.GetSkillMax(zk, "NodeLevel") do
                steps[i] = cfg.GetNodeLevelHealthMult(i, zk) / cfg.GetNodeLevelHealthMult(i - 1, zk)
            end
            if #steps > 0 then
                ECON.hpStep[n] = steps
            end
        end)
    end

    -- Research tree of one zone in the format the planner uses; nil when anything about it looks different.
    local function readTree(cfg, zk)
        local list = cfg.ZoneSkillNodes[zk]
        local indexOf = {}
        for i, node in ipairs(list) do
            indexOf[node.Id] = i
        end
        local zone = { nodes = {}, costs = {}, need = {}, power = {} }
        for i, node in ipairs(list) do
            local fam, pips = node.Family, node.Pips
            assert(type(fam) == "string" and type(pips) == "number" and type(node.FamilyOffset) == "number")
            local entry = { id = node.Id, fam = fam, pips = pips, off = node.FamilyOffset, par = {}, comp = node.CompletionPips }
            for _, id in ipairs(node.Parents or {}) do
                table.insert(entry.par, (assert(indexOf[id])))
            end
            zone.nodes[i] = entry
            zone.need[fam] = (zone.need[fam] or 0) + math.min(tonumber(node.CompletionPips) or pips, pips)
            TREES.TITLE[fam] = TREES.TITLE[fam] or tostring(node.Id):match("^(%a+)")
        end
        for fam in pairs(zone.need) do
            local costs, power = {}, {}
            for lv = 1, cfg.GetSkillMax(zk, fam) do
                costs[lv] = assert(tonumber((cfg.GetSkillCost(zk, lv - 1, fam))))
                local ok, req = pcall(cfg.GetSkillPowerReq, zk, fam, lv)
                power[lv] = ok and tonumber(req) or nil
            end
            zone.costs[fam], zone.power[fam] = costs, power
        end
        assert(#zone.nodes > 0)
        return zone
    end

    local trees = {}

    function L.tree(zk)
        if trees[zk] == nil and L.zones[zk] then
            local ok, zone = pcall(readTree, S.module("MineConfig"), zk)
            trees[zk] = ok and zone or false
        end
        return trees[zk] or nil
    end

    function L.isResearchDone(mg, zk)
        if not L.zones[zk] then
            return nil
        end
        local ok, done = pcall(S.module("MineConfig").IsZoneResearchComplete, mg.Skills or {}, zk)
        if ok and type(done) == "boolean" then
            return done
        end
        return nil
    end

    local function readPickaxes(cfg)
        local list = {}
        for i, p in ipairs(cfg.Pickaxes) do
            local cost, mult = tonumber(p.Cost), tonumber(p.Multiplier)
            if type(p.Stock) == "table" and cost and cost > 1 and mult and type(p.Name) == "string" then
                table.insert(list, { idx = i, name = p.Name, cost = cost, zone = p.ZoneReq or "Z1", mult = mult })
            end
        end
        if #list >= 10 then
            table.sort(list, function(a, b) return a.mult < b.mult end)
            DATA.PICKAXES = list
        end
    end

    local function readMutations()
        local ladder = S.module("AscenderOdds").Data
        local total = 0
        for _, rung in ipairs(ladder) do
            total = total + (rung.SetterOnly and 0 or tonumber(rung.Chance) or 0)
        end
        assert(total > 0)
        local list, share = {}, 0
        for i = #ladder, 1, -1 do
            local rung = ladder[i]
            local chance = rung.SetterOnly and 0 or tonumber(rung.Chance) or 0
            share = share + chance / total
            table.insert(list, 1, {
                name = string.lower(rung.VariantName), mult = tonumber(rung.Mult) or 1,
                share = (chance > 0 or i == 1) and share or 0,
            })
        end
        if #list >= 2 and list[1].name == "normal" then
            for _, old in ipairs(DATA.MUTATIONS) do
                local found = false
                for _, m in ipairs(list) do
                    found = found or m.name == old.name
                end
                if not found then
                    table.insert(list, { name = old.name, mult = old.mult, share = 0 })
                end
            end
            table.clear(DATA.MUTATIONS)
            for i, m in ipairs(list) do
                DATA.MUTATIONS[i] = m
            end
        end
    end

    -- Reads the running game again. Returns true when a zone was added that was not known before.
    function L.refresh()
        local cfg = S.module("MineConfig")
        local keys = cfg and cfg.ZoneKeys
        if type(keys) ~= "table" or #keys < 1 or type(cfg.Zones) ~= "table" then
            return false
        end
        local before = L.count
        for n, zk in ipairs(keys) do
            if zk ~= "Z" .. n or type(cfg.Zones[zk]) ~= "table" then
                break
            end
            if not DATA.ZONE_KEYS[n] then
                L.addZone(n)
            end
            readZone(cfg, n, zk)
            L.zones[zk] = true
            L.count = math.max(L.count, n)
        end
        table.clear(trees)
        put(DATA, "SPEED_MAX", function() return cfg.CharSpeedMaxLevel end)
        put(DATA, "MINE_MAX", function() return cfg.CharMineSpeedMaxLevel end)
        put(ECON, "plot", function() return cfg.AnnexCost end)
        pcall(function()
            for slot, cost in pairs(cfg.MinerSlotCosts) do
                if type(slot) == "number" and type(cost) == "number" and cost > 0 then
                    ECON.slot[slot] = cost
                end
            end
        end)
        pcall(readPickaxes, cfg)
        pcall(readMutations)
        pcall(function()
            for name, bonus in pairs(S.module("MineAceConfig").Bonus) do
                DATA.ACE_BONUS[name] = bonus * 100
            end
        end)
        return L.count > math.max(before, STATIC_ZONES)
    end

    -- Cheap check for a zone that opened while the bot is running.
    function L.changed()
        local cfg = S.module("MineConfig")
        return cfg ~= nil and type(cfg.ZoneKeys) == "table" and #cfg.ZoneKeys ~= L.count
    end

    return L
end)()

-- ============================================================================
-- Planner: decides what every bit of cash is spent on
-- ============================================================================
--
-- Income is modelled from the game's own rules: hits needed per rock, rocks on the plot, respawn time, ore value.
-- With income I and R still to pay before the next zone opens, a purchase of cost c that raises income by g saves
-- time only when c < R * g / (1 + g). Every option gets the index c * (1 + g) / g: the lowest index is bought
-- first, and an optional purchase (level, slot, pickaxe, mutation) is skipped once its index is above R.
-- A MinePower gate counts as one option: its own price plus the cheapest way to reach the power it asks for.
local P = (function()
    local ECON = DATA.ECON

    local P = {}

    P.powerBlocked = false
    P.incomeRate = nil

    local MAX_AHEAD = 12
    local KAITUN = DATA.KAITUN
    local ROLL_SECONDS = 0.35

    -- ---------------------------------------------------------------- zones

    local STATIC_ZONES = #DATA.ZONE_KEYS

    -- Research tree of a zone: from the running game, else from the tables; nil for a zone neither of them knows.
    local function treeOf(zk)
        return Live.tree(zk) or TREES.zone(zk)
    end

    -- True while the numbers of a zone are only estimated from the zones before it.
    local function isEstimated(zk)
        return not Live.zones[zk] and (tonumber(zk:match("%d+")) or 1) > STATIC_ZONES
    end

    -- The game lowers a zone's prices when the next zone opens, so prices from the tables become upper bounds then.
    local function isStale(zk)
        local n = tonumber(zk:match("%d+")) or 1
        return not Live.zones[zk] and n >= STATIC_ZONES and #DATA.ZONE_KEYS > n
    end

    function P.detectZones(mg)
        -- A zone that opened a moment ago: read its real numbers before anything is bought there.
        if Live.changed() and Live.refresh() then
            S.log("New zone read from the game: Zone " .. tostring(Live.count))
        end
        local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
        for _ = 1, MAX_AHEAD do
            local n = #DATA.ZONE_KEYS + 1
            local open = unlocked["Z" .. tostring(n)] == true or S.getZoneNum(mg) >= n or S.isZoneActive(n)
            if not open then
                return
            end
            Live.addZone(n)
            S.log("New zone found in the game: Zone " .. tostring(n))
        end
    end

    function P.highestZone(mg)
        local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
        local best = 1
        for i, zk in ipairs(DATA.ZONE_KEYS) do
            if unlocked[zk] == true or unlocked[i] == true then
                best = i
            end
        end
        return best
    end

    local function zoneSkills(mg, zk)
        local skills = type(mg.Skills) == "table" and mg.Skills[zk]
        return type(skills) == "table" and skills or {}
    end

    local function famLevel(skills, fam)
        return math.floor(tonumber(skills[fam]) or 0)
    end

    function P.isLearned(zk)
        return treeOf(zk) == nil
    end

    -- Research still required in a zone: cost, finished levels, all levels.
    function P.researchLeft(mg, zk)
        local zone = treeOf(zk)
        if not zone then
            return 0, 0, 0
        end
        local skills = zoneSkills(mg, zk)
        local left, done, total = 0, 0, 0
        for fam, need in pairs(zone.need) do
            -- The Colossus moves on to the newest zone, so it stops counting in the zone before it.
            if not (isStale(zk) and fam == "BigNode") then
                local have = math.min(famLevel(skills, fam), need)
                done = done + have
                total = total + need
                local costs = zone.costs[fam] or {}
                for i = have + 1, need do
                    left = left + (costs[i] or 0)
                end
            end
        end
        if isStale(zk) then
            left = left * 0.4
        end
        return left, done, total
    end

    function P.isResearchDone(mg, zk)
        local done = Live.isResearchDone(mg, zk)
        if done ~= nil then
            return done
        end
        if treeOf(zk) == nil then
            -- Unknown tree: only the server can tell, so the next unlock is simply tried.
            return true
        end
        local _, have, total = P.researchLeft(mg, zk)
        return have >= total
    end

    -- ---------------------------------------------------------------- crew

    -- Position of every mutation on the ladder, and the highest one that can be rolled.
    local MUTATION_RANK = {}
    local topRoll = 1
    local function readLadder()
        table.clear(MUTATION_RANK)
        for i, m in ipairs(DATA.MUTATIONS) do
            MUTATION_RANK[m.name] = i
            if m.share > 0 then
                topRoll = i
            end
        end
    end

    local function levelMult(lv)
        local mult = 1 + 0.25 * (math.min(lv, 150) - 1)
        if lv > 150 then
            mult = mult + 0.5 * (lv - 150)
        end
        return mult
    end

    local function pickMult(name)
        for _, p in ipairs(DATA.PICKAXES) do
            if p.name == name then
                return p.mult
            end
        end
        return 1
    end

    -- Highest mutation a miner may be rolled to; the payback time picks the goal below it.
    local function mutationLimit(m, lifted)
        if lifted then
            return topRoll
        end
        local slot = tonumber(m.key:match("%d+")) or 99
        return slot <= KAITUN.MUTATION_SLOTS and math.min(MUTATION_RANK[KAITUN.MUTATION_TARGET] or 0, topRoll) or 0
    end

    -- Chance of a mutation or better per roll. Mutation luck multiplies the chances from Platinum on.
    local LUCK_FROM = 4
    local luck = 1 -- read once per plan
    local function shareOf(rank)
        local share = DATA.MUTATIONS[rank].share
        local rare = DATA.MUTATIONS[LUCK_FROM] and DATA.MUTATIONS[LUCK_FROM].share or 0
        if luck <= 1 or share <= 0 then
            return share
        end
        local extra = (luck - 1) * rare
        return (rank >= LUCK_FROM and share * luck or share + extra) / (1 + extra)
    end

    local function readCrew(mg)
        readLadder()
        local boost = S.boost("MutLuck")
        luck = boost and tonumber(boost.Mult) or 1
        local crew, total = {}, 0
        if type(mg.Holders) ~= "table" then
            return crew, 0
        end
        for key, hv in pairs(mg.Holders) do
            if type(key) == "string" and key:sub(1, 1) == "M" and type(hv) == "table"
                and type(hv.CharName) == "string" and hv.CharName ~= ""
            then
                local base, tier, rarity = S.getCharBase(hv.CharName)
                local variant = string.lower(tostring(hv.CharVariant or hv.Variant or "normal"))
                local rank = MUTATION_RANK[variant]
                local miner = {
                    key = key,
                    name = hv.CharName,
                    tier = tier,
                    zone = math.clamp(math.ceil(tier / 8), 1, #DATA.ZONE_KEYS),
                    fixed = rarity == "Scaled" or rarity == "Special",
                    rank = rank or 1,
                    knownRank = rank ~= nil,
                    lv = math.max(1, tonumber(hv.CharLevel or hv.Level) or 1),
                    spd = math.max(1, tonumber(hv.CharSpeedLevel) or 1),
                    mine = math.max(1, tonumber(hv.CharMineSpeedLevel) or 1),
                    pick = pickMult(hv.Pickaxe),
                }
                miner.power = base * levelMult(miner.lv) * DATA.MUTATIONS[miner.rank].mult * miner.pick
                total = total + miner.power
                table.insert(crew, miner)
            end
        end
        table.sort(crew, function(a, b) return a.power > b.power end)
        for _, m in ipairs(crew) do
            m.share = total > 0 and m.power / total or 0
        end
        return crew, total
    end

    function P.levelCost(miner, stat, lv)
        local z = miner.zone
        local off = (miner.tier - 1) % 8
        if stat == "Speed" then
            return ECON.spd[z] * 3 ^ off * 1.3 ^ (lv - 1)
        elseif stat == "MineSpeed" then
            return ECON.mine[z] * 3 ^ off * 1.35 ^ (lv - 1)
        end
        if lv == 1 and z == 1 then
            return 100
        end
        local step = math.min(lv, 99) - 1
        local cost = ECON.lv[z] * 2 ^ off
        if ECON.knee[z] > 0 then
            cost = cost * ECON.grow[z] ^ math.min(step, ECON.knee[z] - 1) * ECON.late[z] ^ math.max(0, step - ECON.knee[z] + 1)
        else
            cost = cost * ECON.grow[z] ^ step
        end
        if lv > 99 then
            cost = cost * ECON.over[z] ^ (math.min(lv, 149) - 99)
        end
        return cost
    end

    function P.rollCost(mg, miner)
        local z = miner.zone
        local cost = ECON.mut[z] * 2.2 ^ ((miner.tier - 1) % 8)
        local density = famLevel(zoneSkills(mg, "Z" .. tostring(z)), "NodeLevel")
        for i = 1, math.min(density, #ECON.mutDensity[z]) do
            cost = cost * ECON.mutDensity[z][i]
        end
        return cost
    end

    -- ---------------------------------------------------------------- income model

    -- From Z11 on a family has many small pips that add up to the same full effect.
    local FULL_EFFECT = {
        Luck = 24, OreYield = 24, NodeHealth = 15, Prospect = 12, Unearth = 10, Assay = 16, Force = 24, Windfall = 16,
        Refine = 20, Crit = 10, Tempo = 10, Lode = 6, Regrowth = 10, Awaken = 10,
    }
    local ROCKS = { { hp = 1, loot = 1, weight = 45 }, { hp = 5, loot = 6, weight = 40 }, { hp = 20, loot = 26, weight = 15 } }

    local function effectScale(zk)
        local scale = {}
        local zone = treeOf(zk) or TREES.zone("Z17")
        if (tonumber(zk:match("%d+")) or 1) >= 11 then
            for fam, full in pairs(FULL_EFFECT) do
                scale[fam] = full / math.max(1, zone.need[fam] or full)
            end
        end
        return scale
    end

    -- Zone side of the model for the given family levels (powerScale covers enchants, gear and boosts).
    local function zoneModel(w)
        local lv, scale = w.lv, w.scale
        local function eff(fam)
            return (lv[fam] or 0) * (scale[fam] or 1)
        end
        local hp, value = w.hp, 1
        for i = 1, lv.NodeLevel or 0 do
            local step = w.hpStep[i] or 2.6
            hp = hp * step
            value = value * step * 1.5
        end
        hp = hp * (1 - 0.05 * eff("NodeHealth"))
        local harder = 1 + 0.2 * eff("Prospect")
        local shares, sum, loot = {}, 0, 0
        for i, rock in ipairs(ROCKS) do
            shares[i] = rock.weight * (i > 1 and harder or 1)
            sum = sum + shares[i]
            loot = loot + shares[i] * rock.loot
        end
        for i = 1, #shares do
            shares[i] = shares[i] / sum
        end
        return {
            rockHp = hp,
            hp = hp / (w.powerScale * (1 + 0.1 * eff("Force")) * (1 + 0.12 * eff("Crit")) * (1 + 0.015 * eff("Awaken"))),
            shares = shares,
            swing = 1.2 / (1 + 0.04 * eff("Tempo")),
            supply = (3 + (lv.NodeCount or 0)) / (math.max(1.05, 3.5 - 0.25 * eff("Regrowth")) + 1),
            value = value * (loot / sum) * (5 + eff("OreYield")) * (1 + 0.1 * eff("Refine")) * (1 + 0.06 * eff("Windfall"))
                * (1 + 0.02 * eff("Assay")) * (1 + 0.004 * eff("Luck")) * (1 + 0.03 * eff("Lode")) * (1 + 0.01 * eff("Unearth"))
                * (1 + ((lv.BigNode or 0) > 0 and 0.2 or 0) + 0.08 * (lv.BigNode or 0)),
        }
    end

    -- Rocks a miner breaks per second: hits per rock, swing time, settling and walking.
    local function minerRate(z, power, mine, spd)
        local hits = 0
        for i, rock in ipairs(ROCKS) do
            local x = z.hp * rock.hp / power
            hits = hits + z.shares[i] * math.sqrt(1 + x * x)
        end
        return 1 / (hits * z.swing / (1 + 0.1 * (mine - 1)) + 0.6 + 12 / (15 + spd))
    end

    -- Rocks per second from the bot's own taps (it taps the weakest rock; about 6 of 40 seconds go to the sell trip).
    local function tapRate(z, level)
        if level < 1 then
            return 0
        end
        local n = math.min(#ECON.tapDmg, math.floor((level - 1) / 3) + 1)
        local damage = ECON.tapDmg[n] * 2.4 ^ ((level - 1) % 3)
        local hits = 0
        for i, rock in ipairs(ROCKS) do
            hits = hits + z.shares[i] * math.max(1, z.rockHp * rock.hp / damage)
        end
        return 0.85 / (hits * KAITUN.TAP_EVERY)
    end

    local function crewRate(z, crew, tapLevel)
        local rate = tapRate(z, tapLevel)
        for _, m in ipairs(crew) do
            m.rate = minerRate(z, m.power, m.mine, m.spd)
            rate = rate + m.rate
        end
        return rate
    end

    local function incomeOf(z, rate)
        return (rate ^ -3 + z.supply ^ -3) ^ (-1 / 3) * z.value
    end

    local function readPower()
        local ok, raw = pcall(S.attr, S.lp, "MinePower")
        return ok and tonumber(raw) or 0
    end

    local function readWorld(mg, zk, total)
        local lv = {}
        for fam, n in pairs(zoneSkills(mg, zk)) do
            lv[fam] = tonumber(n) or 0
        end
        local n = tonumber(zk:match("%d+")) or 1
        local power = readPower()
        return {
            zk = zk, lv = lv, scale = effectScale(zk), hp = ECON.hp[n], hpStep = ECON.hpStep[n], power = power > 0 and power or total,
            powerScale = (power > 0 and total > 0) and math.clamp(power / total, 0.5, 50) or 1,
        }
    end

    -- ---------------------------------------------------------------- options

    local MIN_GAIN = 0.004

    local function indexOf(cost, gain)
        gain = math.max(gain, 1e-9)
        return cost * (1 + gain) / gain
    end

    local function damageLimit(miner, lifted)
        local cap = ECON.cap[miner.zone]
        local user = math.floor(tonumber(config.MaxDamageLevel) or 70)
        if user <= 0 or lifted then
            return cap
        end
        return math.min(cap, user)
    end

    -- Income gain when one miner changes.
    local function gainOf(w, miner, power, mine, spd)
        local rate = w.rate - miner.rate + minerRate(w.zone, power, mine, spd)
        return incomeOf(w.zone, rate) / w.income - 1
    end

    local function researchOptions(mg, w, crew, options)
        local zk = w.zk
        local zone = treeOf(zk)
        if not zone then
            return
        end
        local scale = isStale(zk) and 0.4 or 1
        local gains = {}
        for _, node in ipairs(zone.nodes) do
            local lv = math.floor(w.lv[node.fam] or 0)
            local costs = zone.costs[node.fam] or {}
            if lv >= node.off and lv < node.off + node.pips and costs[lv + 1] then
                local open = true
                for _, pi in ipairs(node.par) do
                    local parent = zone.nodes[pi]
                    if (w.lv[parent.fam] or 0) < parent.off + parent.pips then
                        open = false
                        break
                    end
                end
                local coolKey = "res:" .. zk .. ":" .. node.id
                if open and not S.isCooling(coolKey) then
                    if not gains[node.fam] then
                        w.lv[node.fam] = lv + 1
                        local z = zoneModel(w)
                        local rate = tapRate(z, w.tapLevel)
                        for _, m in ipairs(crew) do
                            rate = rate + minerRate(z, m.power, m.mine, m.spd)
                        end
                        gains[node.fam] = math.max(MIN_GAIN, incomeOf(z, rate) / w.income - 1)
                        w.lv[node.fam] = lv
                    end
                    local reqs = zone.power and zone.power[node.fam]
                        or (node.fam == "NodeLevel" and TREES.NL_REQ[zk]) or (node.fam == "BigNode" and TREES.BN_REQ[zk]) or nil
                    local req = reqs and reqs[lv + 1]
                    table.insert(options, {
                        kind = "research", cost = costs[lv + 1] * scale, gain = gains[node.fam],
                        index = indexOf(costs[lv + 1] * scale, gains[node.fam]),
                        required = lv < (zone.need[node.fam] or 0) and not (isStale(zk) and node.fam == "BigNode"),
                        needPower = req and w.power < req and req or nil,
                        zk = zk, node = node, lv = lv, costs = costs, scale = scale, coolKey = coolKey,
                    })
                end
            end
        end
    end

    local function levelOption(w, crew, m, stat, lv, limit)
        local coolKey = "upg:" .. m.key .. ":" .. stat
        if m.fixed or lv >= limit or S.isCooling(coolKey) then
            return nil
        end
        local cost = P.levelCost(m, stat, lv)
        local gain
        if stat == "Damage" then
            gain = gainOf(w, m, m.power * levelMult(lv + 1) / levelMult(lv), m.mine, m.spd)
        elseif stat == "Speed" then
            gain = gainOf(w, m, m.power, m.mine, lv + 1)
        else
            gain = gainOf(w, m, m.power, lv + 1, m.spd)
        end
        return { kind = "level", cost = cost, gain = gain, index = indexOf(cost, gain), miner = m, stat = stat, lv = lv, limit = limit, coolKey = coolKey }
    end

    local function levelOptions(w, crew, options)
        for _, m in ipairs(crew) do
            table.insert(options, levelOption(w, crew, m, "Damage", m.lv, damageLimit(m, false)))
            table.insert(options, levelOption(w, crew, m, "MineSpeed", m.mine, DATA.MINE_MAX))
            table.insert(options, levelOption(w, crew, m, "Speed", m.spd, DATA.SPEED_MAX))
        end
    end

    -- A roll replaces the old mutation, so a miner is rolled towards one goal: the one that pays back best.
    local function mutationOptions(mg, w, crew, seconds, options)
        for _, m in ipairs(crew) do
            if not m.fixed and m.knownRank and not S.isCooling("mut:" .. m.key) then
                local price = P.rollCost(mg, m)
                local best = nil
                for rank = m.rank + 1, mutationLimit(m, false) do
                    local goal = DATA.MUTATIONS[rank]
                    local rolls = 1 / shareOf(rank)
                    if rolls * ROLL_SECONDS <= seconds * 0.25 then
                        local mult = goal.mult / DATA.MUTATIONS[m.rank].mult
                        local cost = rolls * price
                        local gain = gainOf(w, m, m.power * mult, m.mine, m.spd)
                        local index = indexOf(cost, gain)
                        if not best or index < best.index then
                            best = { kind = "mutation", cost = price, total = cost, gain = gain, index = index, miner = m, goal = rank, mult = mult, coolKey = "mut:" .. m.key }
                        end
                    end
                end
                table.insert(options, best)
            end
        end
    end

    -- Shop stock left for this account; nil when the stock is not known.
    local function stockLeft(name)
        local stocks = S.getStocks()
        local shop = stocks and stocks.Pickaxes
        local entry = type(shop) == "table" and type(shop.CurrentStock) == "table" and shop.CurrentStock[name]
        if type(entry) ~= "table" then
            return nil
        end
        local override = type(S.d2.MineAdminStockOverrides) == "table" and S.d2.MineAdminStockOverrides[name]
        if type(override) == "table" and override.Window == shop.BeginningTimestamp then
            return math.max(0, tonumber(override.Remaining) or 0)
        end
        local bought = 0
        local mine = type(S.d2.StockPurchases) == "table" and S.d2.StockPurchases.Pickaxes
        if type(mine) == "table" and mine.Timestamp == shop.BeginningTimestamp and type(mine.Purchases) == "table" then
            bought = tonumber(mine.Purchases[name]) or 0
        end
        return math.max(0, (tonumber(entry.Stock) or 0) - bought)
    end

    local function pickaxeOptions(mg, w, crew, options)
        local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
        local owned = type(mg.Pickaxes) == "table" and mg.Pickaxes or {}
        for i = #DATA.PICKAXES, 1, -1 do
            local p = DATA.PICKAXES[i]
            if p.zone == "Z1" or unlocked[p.zone] == true then
                local asGood = 0
                for _, other in ipairs(DATA.PICKAXES) do
                    if other.mult >= p.mult then
                        asGood = asGood + (tonumber(owned[other.name]) or 0)
                    end
                end
                if asGood >= #crew then
                    return
                end
                local full = (tonumber(owned[p.name]) or 0) >= KAITUN.PICKAXE_MAX
                local left = full and 0 or stockLeft(p.name)
                local coolKey = "buy:" .. p.name
                if (left == nil or left > 0) and not S.isCooling(coolKey) then
                    -- The new pickaxe goes to the strongest miner that holds a weaker one.
                    for _, m in ipairs(crew) do
                        if m.pick < p.mult then
                            local cost = p.cost * (isStale(p.zone) and 0.01 or 1)
                            local gain = gainOf(w, m, m.power * p.mult / m.pick, m.mine, m.spd)
                            table.insert(options, {
                                kind = "pickaxe", cost = cost, gain = gain, index = indexOf(cost, math.max(gain, 0.01)),
                                miner = m, mult = p.mult / m.pick, pick = p, coolKey = coolKey,
                            })
                            break
                        end
                    end
                end
            end
        end
    end

    local function slotOptions(mg, w, crew, options)
        local slots = tonumber(mg.MinerSlots) or 5
        local price = ECON.slot[slots + 1]
        local weakest = crew[#crew]
        if weakest and price and not S.isCooling("buy_slot") then
            local gain = incomeOf(w.zone, w.rate + weakest.rate) / w.income - 1
            table.insert(options, { kind = "slot", cost = price, gain = gain, index = indexOf(price, math.max(gain, 0.05)), coolKey = "buy_slot" })
        end
        -- Tap power: worth it while the bot's own taps still matter, and always when it is pocket money.
        local n = math.floor((w.tapLevel - 1) / 3) + 1
        if n <= P.highestZone(mg) and ECON.tapCost[n] and not S.isCooling("buy_tap") then
            local cost = ECON.tapCost[n] * 4 ^ ((w.tapLevel - 1) % 3)
            local gain = incomeOf(w.zone, w.rate - tapRate(w.zone, w.tapLevel) + tapRate(w.zone, w.tapLevel + 1)) / w.income - 1
            if cost <= S.getMoney() * 0.002 then
                gain = math.max(gain, 0.01)
            end
            table.insert(options, { kind = "tap", cost = cost, gain = gain, index = indexOf(cost, gain), lv = w.tapLevel, coolKey = "buy_tap" })
        end
        if mg.PlotExpanded ~= true and P.highestZone(mg) >= 11 and not S.isCooling("expand_plot") then
            table.insert(options, { kind = "plot", cost = ECON.plot, gain = 0.1, index = indexOf(ECON.plot, 0.1), coolKey = "expand_plot" })
        end
    end

    -- Cheapest way to the MinePower a research gate asks for: returns its cost and its first purchase.
    -- Stage 1 keeps the damage level limit and the mutation target, 2 rolls past the target, 3 passes the level limit too.
    local function planPower(mg, w, crew, options, need, stage)
        local power, spent, first = w.power, 0, nil
        if power <= 0 then
            return nil
        end
        local sim = {}
        for _, m in ipairs(crew) do
            sim[m.key] = {
                power = m.power * w.powerScale, lv = m.lv, rank = m.rank, limit = damageLimit(m, stage >= 3), top = mutationLimit(m, stage >= 2),
                canLevel = not m.fixed and not S.isCooling("upg:" .. m.key .. ":Damage"),
                roll = not m.fixed and m.knownRank and mg.TutorialDone == true and not S.isCooling("mut:" .. m.key) and P.rollCost(mg, m) or nil,
            }
        end
        local used = {}
        for _ = 1, 600 do
            if power >= need then
                return spent, first
            end
            local best, ratio = nil, math.huge
            local function try(o, cost, gain)
                if gain > 0 and cost / gain < ratio then
                    best, ratio = o, cost / gain
                    o.planCost, o.planGain = cost, gain
                end
            end
            for _, o in ipairs(options) do
                if o.kind == "pickaxe" and not used[o] then
                    try(o, o.cost, sim[o.miner.key].power * (o.mult - 1))
                end
            end
            for _, m in ipairs(crew) do
                local s = sim[m.key]
                if s.canLevel and s.lv < s.limit then
                    local cost = P.levelCost(m, "Damage", s.lv)
                    local gain = s.power * (levelMult(s.lv + 1) / levelMult(s.lv) - 1)
                    if cost / gain < ratio then
                        try({ kind = "level", cost = cost, miner = m, stat = "Damage", lv = s.lv, limit = s.limit, coolKey = "upg:" .. m.key .. ":Damage" }, cost, gain)
                    end
                end
                if s.roll then
                    for rank = stage >= 2 and math.max(s.rank + 1, MUTATION_RANK.diamond or 3) or s.rank + 1, s.top do
                        local goal = DATA.MUTATIONS[rank]
                        -- Rolling also takes time, worth the income of those seconds.
                        local cost = (s.roll + ROLL_SECONDS * (P.incomeRate or 0)) / shareOf(rank)
                        local gain = s.power * (goal.mult / DATA.MUTATIONS[s.rank].mult - 1)
                        if cost / gain < ratio then
                            try({ kind = "mutation", cost = s.roll, total = cost, miner = m, goal = rank, coolKey = "mut:" .. m.key }, cost, gain)
                        end
                    end
                end
            end
            if not best then
                return nil
            end
            local s = sim[best.miner.key]
            if best.kind == "level" then
                s.lv = s.lv + 1
            elseif best.kind == "mutation" then
                s.rank = best.goal
            else
                used[best] = true
            end
            s.power = s.power + best.planGain
            first = first or best
            power = power + best.planGain
            spent = spent + best.planCost
        end
        return nil
    end

    local function resolveGates(mg, w, crew, options)
        P.powerBlocked = false
        local waiting, free = false, false
        for i = #options, 1, -1 do
            local o = options[i]
            if o.needPower then
                local cost, first
                for stage = 1, 3 do
                    local stageCost, stageFirst = planPower(mg, w, crew, options, o.needPower, stage)
                    if stageFirst and (not cost or stageCost < cost) then
                        cost, first = stageCost, stageFirst
                    end
                end
                if first then
                    o.first = first
                    o.gate = cost
                    o.index = indexOf(o.cost + cost, o.gain)
                else
                    table.remove(options, i)
                end
                waiting = waiting or o.required
            elseif o.kind == "research" and o.required then
                free = true
            end
        end
        P.powerBlocked = waiting and not free
    end

    -- ---------------------------------------------------------------- buying

    -- Purchases are collected and written to the log as one line every few seconds.
    local journal = {}
    local journalOrder = {}
    local journalAt = 0

    local function note(key, from, to, text)
        local e = journal[key]
        if not e then
            e = { from = from }
            journal[key] = e
            table.insert(journalOrder, key)
        end
        e.to = to
        e.count = (e.count or 0) + 1
        e.text = text
    end

    local function flushJournal()
        if #journalOrder == 0 or os.clock() - journalAt < 12 then
            return
        end
        journalAt = os.clock()
        local parts = {}
        for i, key in ipairs(journalOrder) do
            if i > 6 then
                table.insert(parts, "+" .. tostring(#journalOrder - 6) .. " more")
                break
            end
            local e = journal[key]
            table.insert(parts, e.text(e))
        end
        journal, journalOrder = {}, {}
        S.log("Upgraded: " .. table.concat(parts, ", "))
    end

    local function levelText(name)
        return function(e)
            return string.format("%s %d->%d", name, e.from, e.to)
        end
    end

    local STAT_NAME = { Damage = "damage", Speed = "speed", MineSpeed = "mining" }

    local function title(name)
        return (name:gsub("^%l", string.upper))
    end

    local function optionName(o)
        if o.kind == "research" then
            return string.format("%s research %s %d", o.zk, TREES.TITLE[o.node.fam] or o.node.fam, o.lv + 1)
        elseif o.kind == "level" then
            return string.format("%s %s level %d", o.miner.key, STAT_NAME[o.stat], o.lv + 1)
        elseif o.kind == "pickaxe" then
            return o.pick.name
        elseif o.kind == "mutation" then
            return string.format("%s mutation %s", o.miner.key, title(DATA.MUTATIONS[o.goal].name))
        elseif o.kind == "slot" then
            return "a new miner slot"
        elseif o.kind == "tap" then
            return string.format("tap level %d", o.lv + 1)
        end
        return "the plot expansion"
    end

    -- Tells the log and the status column what the cash is being saved for.
    local goalAt = -math.huge
    local goalName = ""
    local function noteGoal(name, cost)
        local now = os.clock()
        S.activity = "Saving for " .. name
        if name == goalName and now - goalAt < 120 or now - goalAt < 20 then
            return
        end
        local cash = S.getMoney()
        if cash >= cost then
            return
        end
        goalName, goalAt = name, now
        local eta = ""
        if P.incomeRate and P.incomeRate > 0 and cost > cash then
            local minutes = (cost - cash) / P.incomeRate / 60
            eta = minutes < 1 and ", under 1 min" or minutes < 600 and string.format(", about %d min", math.ceil(minutes)) or ""
        end
        S.log(string.format("Saving for %s: $%s / $%s%s", name, S.formatNumber(cash), S.formatNumber(cost), eta))
    end

    local function waitFor(check, seconds)
        local deadline = os.clock() + seconds
        while os.clock() < deadline do
            if check() then
                return true
            end
            task.wait(0.05)
        end
        return check()
    end

    -- Buys several levels of one thing in a row (the game's own button does 8 a second), then checks once.
    local function buyResearch(o)
        local spent, count = 0, 0
        local last = o.node.off + o.node.pips
        local cash = S.getMoney()
        for lv = o.lv, math.min(last, o.lv + 8) - 1 do
            local cost = (o.costs[lv + 1] or math.huge) * o.scale
            if count > 0 and (spent + cost > cash or (cost > o.cost * 2 and cost > cash * 0.02)) then
                break
            end
            local reqs = (o.node.fam == "NodeLevel" or o.node.fam == "BigNode")
            S.sendGameEvent("MineBuySkill", o.zk, o.node.fam, o.node.id)
            spent = spent + cost
            count = count + 1
            if reqs then
                break
            end
        end
        local function level()
            return famLevel(zoneSkills(S.getMineGame(), o.zk), o.node.fam)
        end
        local ok = waitFor(function() return level() >= o.lv + count end, 1.2) or level() > o.lv
        if ok then
            local name = TREES.TITLE[o.node.fam] or o.node.fam
            note("res:" .. o.zk .. o.node.fam, o.lv, level(), levelText(o.zk .. " research " .. name))
        else
            S.setCooldown(o.coolKey, 15)
        end
        return ok
    end

    local LEVEL_FIELD = { Damage = "CharLevel", Speed = "CharSpeedLevel", MineSpeed = "CharMineSpeedLevel" }

    local function buyLevels(o, budgetIndex)
        local cash = S.getMoney()
        local spent, count = 0, 0
        -- Prices of a zone newer than this script are estimates: one level at a time there.
        local batch = isEstimated("Z" .. tostring(o.miner.zone)) and 1 or 8
        for lv = o.lv, math.min(o.limit, o.lv + batch) - 1 do
            local cost = P.levelCost(o.miner, o.stat, lv)
            if count > 0 and (spent + cost > cash or (o.index and o.index * cost / o.cost > budgetIndex)) then
                break
            end
            S.sendGameEvent("MineUpgradeCharacter", o.miner.key, o.stat, true)
            spent = spent + cost
            count = count + 1
        end
        local function level()
            local holders = S.getMineGame().Holders
            local hv = type(holders) == "table" and holders[o.miner.key]
            return type(hv) == "table" and tonumber(hv[LEVEL_FIELD[o.stat]]) or 0
        end
        local ok = waitFor(function() return level() >= o.lv + count end, 1.2) or level() > o.lv
        if ok then
            note(o.coolKey, o.lv, level(), levelText(o.miner.key .. " " .. STAT_NAME[o.stat]))
        else
            S.setCooldown(o.coolKey, 45)
        end
        return ok
    end

    local function buyPickaxe(o)
        local function have()
            local owned = S.getMineGame().Pickaxes
            return type(owned) == "table" and tonumber(owned[o.pick.name]) or 0
        end
        local before = have()
        S.sendGameEvent("MineBuyPickaxe", o.pick.idx)
        local ok = waitFor(function() return have() > before end, 1.2)
        S.setCooldown(o.coolKey, ok and 0 or 45)
        if ok then
            note(o.coolKey, before, have(), function(e)
                return string.format("%dx %s", e.count, o.pick.name)
            end)
            S.cooldowns["equip_pickaxes"] = nil
        end
        return ok
    end

    local function buyOnce(o, event, changed)
        S.sendGameEvent(event)
        local ok = waitFor(changed, 1.2)
        S.setCooldown(o.coolKey, ok and 2 or 120)
        if ok then
            S.log(string.format("Bought %s for $%s", optionName(o), S.formatNumber(o.cost)))
            S.cooldowns["equip_best"] = nil
        end
        return ok
    end

    -- Rolls until the goal is reached, a few at a time so cheaper options get their turn.
    local function rollMutation(o)
        local m = o.miner
        local name = DATA.MUTATIONS[m.rank].name
        -- A luck potion lasts 5 to 10 minutes: only for a goal that needs many rolls, with the cash for them.
        local rolls = 1 / shareOf(o.goal)
        if rolls >= 20 and P.highestZone(S.getMineGame()) >= 7 and S.getMoney() >= o.cost * math.min(rolls, 100) and not S.boost("MutLuck") then
            for _, potion in ipairs(DATA.MUTATION_POTIONS) do
                if S.usePotion(potion) then
                    return true
                end
            end
        end
        for _ = 1, 8 do
            local cash = S.getMoney()
            if cash < o.cost then
                break
            end
            S.sendGameEvent("MineRollMutation", m.key)
            local now = name
            local ok = waitFor(function()
                local holders = S.getMineGame().Holders
                local hv = type(holders) == "table" and holders[m.key]
                now = type(hv) == "table" and string.lower(tostring(hv.CharVariant or "normal")) or ""
                return S.getMoney() <= cash - o.cost * 0.2 or now ~= name
            end, 0.8)
            if not ok then
                S.setCooldown(o.coolKey, 30)
                return false
            end
            note(o.coolKey, name, now, function(e)
                return string.format("%s mutation %s->%s (%d roll%s)", m.key, title(e.from), title(e.to), e.count, e.count == 1 and "" or "s")
            end)
            name = now
            if (MUTATION_RANK[now] or 99) > m.rank then
                break
            end
        end
        return true
    end

    local function buy(o, budgetIndex)
        if o.kind == "mutation" then
            return rollMutation(o)
        end
        if o.kind == "research" then
            return buyResearch(o)
        elseif o.kind == "level" then
            return buyLevels(o, budgetIndex)
        elseif o.kind == "pickaxe" then
            return buyPickaxe(o)
        elseif o.kind == "slot" then
            local before = tonumber(S.getMineGame().MinerSlots) or 5
            return buyOnce(o, "MineBuyMinerSlot", function() return (tonumber(S.getMineGame().MinerSlots) or 5) > before end)
        end
        if o.kind == "tap" then
            S.sendGameEvent("MineUpgradeTap")
            local function level()
                return tonumber(S.getMineGame().TapLevel) or 1
            end
            local ok = waitFor(function() return level() > o.lv end, 1.2)
            if ok then
                note("tap", o.lv, level(), levelText("tap power"))
            else
                S.setCooldown(o.coolKey, 120)
            end
            return ok
        end
        return buyOnce(o, "MineExpandPlot", function() return S.getMineGame().PlotExpanded == true end)
    end

    -- Cash still missing before the next zone opens; math.huge once the newest zone is finished.
    function P.remainingCost(mg)
        local top = P.highestZone(mg)
        local zk = DATA.ZONE_KEYS[top]
        local left = P.researchLeft(mg, zk)
        local nextKey = DATA.ZONE_KEYS[top + 1]
        if nextKey then
            left = left + DATA.ZONE_COSTS[nextKey]
        elseif left <= 0 then
            return math.huge
        end
        return math.max(0, left - S.getMoney())
    end

    function P.secondsLeft(mg)
        local left = P.remainingCost(mg)
        if left == math.huge then
            return math.huge
        end
        if not P.incomeRate or P.incomeRate <= 0 then
            return 1800
        end
        return left / P.incomeRate
    end

    local lastIncomeAt = nil
    function P.noteIncome(amount)
        local now = os.clock()
        if amount > 0 and lastIncomeAt and now > lastIncomeAt then
            local rate = amount / math.max(1, now - lastIncomeAt)
            P.incomeRate = P.incomeRate and (P.incomeRate * 0.7 + rate * 0.3) or rate
        end
        lastIncomeAt = now
    end

    local function spendPass()
        local deadline = os.clock() + 10
        local failures = 0
        while os.clock() < deadline and failures < 4 do
            local mg = S.getMineGame()
            local crew, total = readCrew(mg)
            if #crew == 0 then
                return
            end
            local w = readWorld(mg, DATA.ZONE_KEYS[P.highestZone(mg)], total)
            w.zone = zoneModel(w)
            w.tapLevel = math.max(1, math.floor(tonumber(mg.TapLevel) or 1))
            w.rate = crewRate(w.zone, crew, w.tapLevel)
            w.income = incomeOf(w.zone, w.rate)
            local options = {}
            researchOptions(mg, w, crew, options)
            levelOptions(w, crew, options)
            pickaxeOptions(mg, w, crew, options)
            slotOptions(mg, w, crew, options)
            if mg.TutorialDone == true then
                mutationOptions(mg, w, crew, P.powerBlocked and 14400 or P.secondsLeft(mg), options)
            end
            resolveGates(mg, w, crew, options)

            local cash = S.getMoney()
            local remaining = P.remainingCost(mg)
            local function allowed(o)
                if o.required then
                    return true
                end
                if o.kind == "level" and o.cost > S.computeSpendableMoney(cash) then
                    return false
                end
                if remaining == math.huge then
                    return o.gain ~= nil and o.gain > 0.001 and o.cost <= cash * 0.2
                end
                return o.index <= remaining
            end
            local best = nil
            for _, o in ipairs(options) do
                if allowed(o) and (not best or o.index < best.index) then
                    best = o
                end
            end
            if not best then
                local nextKey = DATA.ZONE_KEYS[P.highestZone(mg) + 1]
                if nextKey and P.isResearchDone(mg, DATA.ZONE_KEYS[P.highestZone(mg)]) then
                    noteGoal("Zone " .. nextKey:sub(2), DATA.ZONE_COSTS[nextKey])
                elseif not nextKey then
                    S.activity = "Newest zone, farming cash"
                end
                return
            end
            local limit = remaining
            if best.first then
                limit = math.huge
            end
            local pick = best.first or best
            if pick.cost > cash then
                -- Saving for the best option: only small change may be spent meanwhile.
                local goal = pick.cost
                noteGoal(optionName(pick), goal)
                pick = nil
                for _, o in ipairs(options) do
                    if not o.first and o.cost <= cash and (o.total or o.cost) <= goal * 0.25 and allowed(o) and (not pick or o.index < pick.index) then
                        pick = o
                    end
                end
            end
            if not pick then
                return
            end
            if not buy(pick, limit) then
                failures = failures + 1
            end
        end
    end

    function P.spend()
        spendPass()
        flushJournal()
    end

    -- ---------------------------------------------------------------- zones: unlocking and learning

    local unlockTries = {}

    function P.unlockZones()
        for _ = 1, 4 do
            local mg = S.getMineGame()
            P.detectZones(mg)
            local top = P.highestZone(mg)
            local nextKey = DATA.ZONE_KEYS[top + 1]
            local coolKey = "zone_buy:" .. tostring(nextKey)
            if not nextKey or S.isCooling(coolKey) or not P.isResearchDone(mg, DATA.ZONE_KEYS[top]) then
                break
            end
            -- The price of a new zone is only an estimate, so there the server decides.
            if not isEstimated(nextKey) and S.getMoney() < DATA.ZONE_COSTS[nextKey] then
                break
            end
            unlockTries[nextKey] = (unlockTries[nextKey] or 0) + 1
            S.setCooldown(coolKey, math.min(120, (isEstimated(nextKey) and 30 or 12) * unlockTries[nextKey]))
            S.sendGameEvent("MineSelectZone", nextKey)
            local opened = waitFor(function()
                local unlocked = S.getMineGame().UnlockedZones
                return type(unlocked) == "table" and unlocked[nextKey] == true
            end, 1.5)
            if not opened then
                break
            end
            S.log("Unlocked Zone " .. nextKey:sub(2) .. "!")
            for _, key in ipairs({ "buy_slot", "expand_plot", "equip_pickaxes", "equip_best" }) do
                S.cooldowns[key] = nil
            end
        end
        local mg = S.getMineGame()
        local top = P.highestZone(mg)
        if top > S.getZoneNum(mg) and not S.isCooling("zone_go") then
            S.setCooldown("zone_go", 8)
            S.sendGameEvent("MineSelectZone", DATA.ZONE_KEYS[top])
        end
    end

    -- A zone without a known tree: node ids are always <Name><number>, so each family is climbed by asking the server.
    local LEARN_ORDER = {
        "Deposits", "Density", "Yield", "Force", "Refine", "Overdrive", "Windfall", "Fracture", "Unearth", "Motherlode",
        "Awakening", "Tempo", "Assay", "Regrowth", "Luck", "Prospect",
    }
    local climb = {}

    function P.learnZone()
        local mg = S.getMineGame()
        local top = P.highestZone(mg)
        local zk = DATA.ZONE_KEYS[top]
        if treeOf(zk) ~= nil then
            return
        end
        local steps = climb[zk]
        if not steps then
            steps = {}
            local saved = S.recall("climb_" .. zk)
            for name, n in pairs(type(saved) == "table" and saved or {}) do
                steps[name] = tonumber(n)
            end
            climb[zk] = steps
        end
        local deadline = os.clock() + 8
        local changed = false
        for _, name in ipairs(LEARN_ORDER) do
            local fam = TREES.FAMILY[name]
            local coolKey = "learn:" .. zk .. ":" .. name
            while os.clock() < deadline and not S.isCooling(coolKey) do
                local lv = famLevel(zoneSkills(S.getMineGame(), zk), fam)
                local n = steps[name] or 1
                local bought = false
                for try = n, n + 1 do
                    S.sendGameEvent("MineBuySkill", zk, fam, name .. tostring(try))
                    if waitFor(function() return famLevel(zoneSkills(S.getMineGame(), zk), fam) > lv end, 0.6) then
                        bought = true
                        if steps[name] ~= try then
                            steps[name] = try
                            changed = true
                        end
                        break
                    end
                end
                if not bought then
                    S.setCooldown(coolKey, 60)
                end
            end
        end
        if changed then
            S.remember("climb_" .. zk, steps)
        end

        -- New pickaxes are inserted after the last known ones, three per zone (the third is never in the shop).
        -- Without the game's shop list the new ones are found by asking.
        if not Live.zones[zk] and not S.isCooling("learn_pick") then
            S.setCooldown("learn_pick", 60)
            local first = 37 + 3 * (top - 17)
            local lastKnown = DATA.PICKAXES[#DATA.PICKAXES]
            for i = 1, 0, -1 do
                local before = {}
                for name in pairs(S.getMineGame().Pickaxes or {}) do
                    before[name] = true
                end
                local known = false
                for _, p in ipairs(DATA.PICKAXES) do
                    known = known or p.idx == first + i
                end
                if not known then
                    local cash = S.getMoney()
                    S.sendGameEvent("MineBuyPickaxe", first + i)
                    task.wait(0.8)
                    for name in pairs(S.getMineGame().Pickaxes or {}) do
                        if not before[name] then
                            table.insert(DATA.PICKAXES, {
                                idx = first + i, name = name, zone = zk,
                                cost = math.max(lastKnown.cost, cash - S.getMoney()), mult = lastKnown.mult * (i == 1 and 6 or 4),
                            })
                        end
                    end
                end
            end
            table.sort(DATA.PICKAXES, function(a, b) return a.mult < b.mult end)
            S.cooldowns["equip_pickaxes"] = nil
        end
    end

    return P
end)()

-- ============================================================================
-- Features: tutorial, selling, equipping, rewards, taps
-- ============================================================================
local F = (function()
    local KAITUN = DATA.KAITUN

    local F = {}

    -- Progress to the next zone: half of it is the research of this zone, half the cash for the next one.
    function F.zoneProgress(mg)
        local g = mg or S.getMineGame()
        local zone = P.highestZone(g)
        local key = DATA.ZONE_KEYS[zone]
        if P.isLearned(key) then
            return { zone = zone, learning = true }
        end
        local _, done, total = P.researchLeft(g, key)
        local research = (total > 0) and math.clamp(done / total, 0, 1) or 1
        local nextKey = DATA.ZONE_KEYS[zone + 1]
        if not nextKey then
            return { zone = zone, research = research, percent = math.floor(research * 100 + 0.0001) }
        end
        local cash = math.clamp(S.getMoney() / DATA.ZONE_COSTS[nextKey], 0, 1)
        local percent = math.clamp(math.floor(research * 50 + cash * 50 + 0.0001), 0, 100)
        if percent >= 100 and (research < 1 or cash < 1) then
            percent = 99
        end
        return { zone = zone, next = zone + 1, research = research, cash = cash, percent = percent }
    end

    function F.formatZoneProgressStatus(mg)
        local p = F.zoneProgress(mg)
        if p.learning then
            return string.format("Z%d · New zone, learning", p.zone), "New zone"
        end
        local percent = string.format("%d%%", p.percent)
        if p.next then
            return string.format("Z%d → Z%d · PRG %s", p.zone, p.next, percent), percent
        elseif p.percent >= 100 then
            return string.format("Z%d Newest zone complete", p.zone), percent
        end
        return string.format("Z%d Newest zone · PRG %s", p.zone, percent), percent
    end

    function F.withActivity(text)
        return S.activity ~= "" and (text .. " | " .. S.activity) or text
    end

    local function isSpecialRock(node)
        local function attr(k)
            local ok, v = pcall(S.attr, node, k)
            return ok and v or nil
        end
        if attr("Motherlode") == true or attr("SuperBlock") == true or attr("Giant") == true or attr("Unreal") == true or attr("ColossusTitleProposal") ~= nil then
            return true
        end
        local title = string.lower(tostring(attr("NodeTitle") or ""))
        return title:find("colossus", 1, true) ~= nil
            or title:find("motherlode", 1, true) ~= nil
            or title:find("meteor", 1, true) ~= nil
            or title:find("giant", 1, true) ~= nil
            or title:find("geode", 1, true) ~= nil
    end

    local function pickRockNode(mode)
        local nodes = S.getMyPlotNodes()
        local bestNode, bestScore, bestIdx = nil, nil, nil
        local fallbackNode, fallbackScore, fallbackIdx = nil, nil, nil
        for _, node in ipairs(nodes) do
            local okHp, rawHp = pcall(S.attr, node, "NodeHP")
            local hp = okHp and tonumber(rawHp) or 0
            local idx = tonumber(node.Name:match("^Node(%d+)$"))
            if idx and hp > 0 then
                if mode == "special" then
                    if isSpecialRock(node) then
                        return node, idx
                    end
                    local fbSc = -hp
                    if fallbackScore == nil or fbSc > fallbackScore then
                        fallbackScore = fbSc
                        fallbackNode = node
                        fallbackIdx = idx
                    end
                else
                    local sc = (mode == "highest_hp") and hp or (-hp)
                    if bestScore == nil or sc > bestScore then
                        bestScore = sc
                        bestNode = node
                        bestIdx = idx
                    end
                end
            end
        end
        if bestNode then
            return bestNode, bestIdx
        end
        return fallbackNode, fallbackIdx
    end

    local function hasEquippedMiners(mg)
        if type(mg) ~= "table" or type(mg.Holders) ~= "table" then
            return false
        end
        for _, hv in pairs(mg.Holders) do
            if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                return true
            end
        end
        return false
    end

    local function isFreshBootstrapNeeded(mg)
        local g = mg or S.getMineGame()
        if S.getZoneNum(g) > 1 then
            return false
        end
        local okPow, rawPow = pcall(S.attr, S.lp, "MinePower")
        local myPow = (okPow and tonumber(rawPow)) or 0
        if myPow <= 0 and not hasEquippedMiners(g) then
            return true
        end
        if S.getMoney() <= 0 and (S.oresSoldCount or 0) == 0 then
            return true
        end
        return false
    end

    F.isFreshBootstrapNeeded = isFreshBootstrapNeeded

    local function hasChestLoot(mg)
        if type(mg.Chest) ~= "table" or next(mg.Chest) == nil then
            return false
        end
        for _, v in pairs(mg.Chest) do
            if (type(v) == "number" and v > 0) or (type(v) == "table" and next(v) ~= nil) then
                return true
            end
        end
        return false
    end

    local HUB_SELL_STAND_FALLBACK = Vector3.new(-5982.7, 503.4, -5999.9)
    local HUB_SELL_ANCHOR_FALLBACK = Vector3.new(-5977.7, 503.4, -5999.9)

    local function isParkedAtSellStand()
        local info = S.getSellStandInfo()
        if info and S.isNearSellStand(info) then
            return true
        end
        local curPos = S.position()
        if curPos and (curPos - HUB_SELL_ANCHOR_FALLBACK).Magnitude <= 16 then
            return true
        end
        return false
    end

    local function isInsideHubRegion()
        local curPos = S.position()
        if curPos and (curPos - HUB_SELL_ANCHOR_FALLBACK).Magnitude <= 450 then
            return true
        end
        local okInHub, attrInHub = pcall(S.attr, S.lp, "MineInTradeHub")
        return okInHub and attrInHub == true
    end

    local function travelToSellStand()
        if isParkedAtSellStand() then
            return true
        end
        -- Only fire MineTeleport("Hub") when actually away from Hub (avoid re-streaming Hub from Hub Spawn!)
        if not isInsideHubRegion() then
            S.sendGameEvent("MineTeleport", "Hub")
            task.wait(1.8)
        end
        local info = S.getSellStandInfo()
        local targetStandPos = (info and info.standPos) or HUB_SELL_STAND_FALLBACK
        local targetAnchorPos = (info and info.anchorPos) or HUB_SELL_ANCHOR_FALLBACK
        local targetRange = (info and info.range) or 16

        local function nearTarget()
            local pos = S.position()
            if not pos then return false end
            return (pos - targetAnchorPos).Magnitude <= math.max(6, targetRange - 1)
        end

        if nearTarget() then
            return true
        end

        S.place(targetStandPos)
        task.wait(0.75)
        if not nearTarget() then
            -- Retry once in case late Hub teleport snapped position back to Hub Spawn
            info = S.getSellStandInfo()
            targetStandPos = (info and info.standPos) or HUB_SELL_STAND_FALLBACK
            targetAnchorPos = (info and info.anchorPos) or HUB_SELL_ANCHOR_FALLBACK
            S.place(targetStandPos)
            task.wait(0.75)
        end
        return nearTarget()
    end

    -- The plots stand right beside the Hub, so the distance to the Hub cannot tell them apart.
    -- The last trip decides instead; standing at the Sell Stand means the way back did not work.
    local function isOnPlot()
        if S.location ~= "plot" or isParkedAtSellStand() then
            return false
        end
        local ok, inHub = pcall(S.attr, S.lp, "MineInTradeHub")
        return not (ok and inHub == true)
    end

    function F.goToPlot()
        S.setCooldown("go_plot", 20)
        S.location = "plot"
        S.sendGameEvent("MineTeleport", "Plot")
        S.travelSettledAt = os.clock() + 1.5
    end

    local SELL_RARITIES = { Common = true, Uncommon = true, Rare = true }

    local function runSellPass()
        if S.sellTravelActive then
            return
        end
        local mg = S.getMineGame()

        -- Equip-Before-Sell Guarantee: if any unearthed/summoned characters are in bag, let the server equip
        -- any stronger miners/aces FIRST so current-zone Common/Uncommon/Rare upgrades are NEVER sold prematurely!
        if type(mg.Characters) == "table" and next(mg.Characters) ~= nil and mg.TutorialDone == true then
            S.sendGameEvent("MineEquipBest")
            task.wait(0.35)
            mg = S.getMineGame()
            if mg.AcesUnlocked == true then
                pcall(function()
                    local openAce = math.max(0, math.floor(tonumber(mg.AceSlotsOpen) or 0))
                    if openAce > 0 then
                        local acesArr = type(mg.Aces) == "table" and mg.Aces or {}
                        for i = 1, openAce do
                            if type(acesArr[i]) ~= "string" or acesArr[i] == "" then
                                for rk, rc in pairs(mg.Characters or {}) do
                                    if (tonumber(rc) or 0) > 0 and type(rk) == "string" then
                                        local cn = S.parseCharStack(rk)
                                        if S.isAce(cn) then
                                            S.sendGameEvent("MineAceSet", i, rk, "bag")
                                            task.wait(0.25)
                                            break
                                        end
                                    end
                                end
                            end
                        end
                    end
                end)
                mg = S.getMineGame()
            end
        end

        local acesSet = {}
        for _, key in pairs(type(mg.Aces) == "table" and mg.Aces or {}) do
            acesSet[key] = true
        end
        local function sellable(key)
            local name, lv, var, spd, mspd = S.parseCharStack(key)
            local upgraded = lv > 1 or var ~= nil or spd > 1 or mspd > 1
            return SELL_RARITIES[S.getCharRarity(name)] == true and not upgraded and not acesSet[key] and not S.isAce(name)
        end
        -- Everything the item buyer takes: all ores and crate junk, and plain low-rarity miners.
        local function collect(g)
            local keys, count = {}, 0
            for _, list in ipairs({ g.Ores or {}, g.CrateJunk or {}, g.Characters or {} }) do
                for key, amount in pairs(list) do
                    local qty = math.floor(tonumber(amount) or 0)
                    if type(key) == "string" and qty > 0 and (list ~= g.Characters or sellable(key)) then
                        table.insert(keys, key)
                        count = count + qty
                    end
                end
            end
            return keys, count
        end

        local batch, totalBefore = collect(mg)
        if #batch == 0 then
            return
        end

        S.sellTravelActive = true
        S.setStatus("Selling Ores & Bag")
        S.log(string.format("Going to the Sell Stand with %s items", S.formatNumber(totalBefore)))
        S.location = "hub"
        local okReach = travelToSellStand()
        if okReach then
            local cashBefore = S.getMoney()
            local cashAfter, remAfter = cashBefore, totalBefore
            for attempt = 1, 4 do
                for i = 1, #batch, 60 do
                    S.sendGameEvent("MineSellItems", { table.unpack(batch, i, math.min(#batch, i + 59)) })
                    task.wait(0.35)
                end
                local waitUntil = os.clock() + 1
                repeat
                    task.wait(0.15)
                    cashAfter = S.getMoney()
                    remAfter = select(2, collect(S.getMineGame()))
                until cashAfter > cashBefore or remAfter < totalBefore or os.clock() >= waitUntil
                if cashAfter > cashBefore or remAfter < totalBefore then
                    break
                end
                if attempt == 2 then
                    -- Come in through the game's own Hub teleport, then stand at the buyer again
                    S.sendGameEvent("MineTeleport", "Hub")
                    task.wait(1.5)
                    if not travelToSellStand() then
                        break
                    end
                end
            end
            if cashAfter > cashBefore or remAfter < totalBefore then
                -- The bag can empty a moment before the money arrives
                local cashUntil = os.clock() + 4
                while cashAfter <= cashBefore and os.clock() < cashUntil do
                    task.wait(0.15)
                    cashAfter = S.getMoney()
                end
                P.noteIncome(cashAfter - cashBefore)
                local soldDelta = math.max(#batch, totalBefore - remAfter)
                S.oresSoldCount = S.oresSoldCount + soldDelta
                S.lastSellSuccessAt = os.clock()
                S.remember("last_sell_ts", tostring(math.floor(S.unix())))
                S.setStat("OresSold", S.oresSoldCount)
                if cashAfter > cashBefore then
                    S.log(string.format("Sold everything for $%s, cash $%s. Back to the plot", S.formatNumber(cashAfter - cashBefore), S.formatNumber(cashAfter)))
                else
                    S.log("The Sell Stand took the items, the money is still on its way. Back to the plot")
                end
            else
                S.log("The Sell Stand did not take the items, trying again later")
            end
        else
            S.log("Could not reach the Sell Stand, trying again later")
        end
        F.goToPlot()
        S.sellTravelActive = false
        S.setStatus(F.withActivity((F.formatZoneProgressStatus())))
    end

    -- Logs who joined the crew since the last look.
    local lastCrew = nil
    local function logCrewChanges(mg)
        if type(mg.Holders) ~= "table" then
            return
        end
        local crew = {}
        for key, hv in pairs(mg.Holders) do
            if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                crew[key] = hv.CharName
            end
        end
        if lastCrew then
            local changes = {}
            for key, name in pairs(crew) do
                if lastCrew[key] ~= name then
                    table.insert(changes, tostring(key) .. " " .. name)
                end
            end
            if #changes > 0 then
                table.sort(changes)
                S.log("New miners equipped: " .. table.concat(changes, ", "))
            end
        end
        if next(crew) ~= nil then
            lastCrew = crew
        end
    end

    local function hasBetterMinerAvailable(mg)
        if type(mg.Holders) ~= "table" or type(mg.Characters) ~= "table" then
            return false
        end
        local slots = math.max(1, math.min(13, tonumber(mg.MinerSlots) or 5))
        local weakest = nil
        local hasOpen = false
        for i = 1, slots do
            local hv = mg.Holders["M" .. i]
            if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                if not S.isAce(hv.CharName) then
                    local sc = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant or hv.Variant, hv.CharMineSpeedLevel)
                    if weakest == nil or sc < weakest then
                        weakest = sc
                    end
                end
            else
                hasOpen = true
            end
        end
        for rawKey, cnt in pairs(mg.Characters) do
            if (tonumber(cnt) or 0) > 0 then
                local cname, lv, var, _, mspd = S.parseCharStack(tostring(rawKey))
                if not S.isAce(cname) then
                    if hasOpen then
                        return true
                    end
                    local sc = S.getCharScore(cname, lv, var, mspd)
                    if weakest ~= nil and sc > weakest then
                        return true
                    end
                end
            end
        end
        return false
    end

    local function runEquipAcesPass(mg)
        if mg.AcesUnlocked ~= true or type(mg.Characters) ~= "table" then
            return
        end
        local openSlots = math.max(0, math.floor(tonumber(mg.AceSlotsOpen) or 0))
        if openSlots <= 0 then
            return
        end
        local acesArr = type(mg.Aces) == "table" and mg.Aces or {}
        local equipped = {}
        for i = 1, openSlots do
            if type(acesArr[i]) == "string" and acesArr[i] ~= "" then
                equipped[acesArr[i]] = true
            end
        end
        local candidates = {}
        for rawKey, cnt in pairs(mg.Characters) do
            if (tonumber(cnt) or 0) > 0 and type(rawKey) == "string" and not equipped[rawKey] then
                local cname, lv, var, _, mspd = S.parseCharStack(rawKey)
                local bonus = S.isAce(cname) and (DATA.ACE_BONUS[cname] or 3)
                if bonus then
                    table.insert(candidates, {
                        key = rawKey,
                        score = bonus * 100000 + S.getCharScore(cname, lv, var, mspd),
                    })
                end
            end
        end
        if #candidates == 0 then
            return
        end
        table.sort(candidates, function(a, b) return a.score > b.score end)
        local idx = 1
        for slotIdx = 1, openSlots do
            local cand = candidates[idx]
            if not cand then break end
            local curKey = acesArr[slotIdx]
            local curSc = -1
            if type(curKey) == "string" and curKey ~= "" then
                local cn, clv, cvar, _, cm = S.parseCharStack(curKey)
                curSc = (DATA.ACE_BONUS[cn] or 0) * 100000 + S.getCharScore(cn, clv, cvar, cm)
            end
            if cand.score > curSc then
                S.sendGameEvent("MineAceSet", slotIdx, cand.key, "bag")
                S.log(string.format("Equipped ace %s in slot %d", (S.parseCharStack(cand.key)), slotIdx))
                idx = idx + 1
                task.wait(0.25)
            end
        end
    end

    local function runEquipPickaxesPass()
        local mg = S.getMineGame()
        if type(mg.Holders) ~= "table" or type(mg.Pickaxes) ~= "table" then
            return
        end
        local multByName = {}
        for _, p in ipairs(DATA.PICKAXES) do
            multByName[p.name] = p.mult
        end
        local ownedPool = {}
        for name, cnt in pairs(mg.Pickaxes) do
            local n = math.floor(tonumber(cnt) or 0)
            if n > 0 and multByName[name] then
                table.insert(ownedPool, { name = name, count = n, mult = multByName[name] })
            end
        end
        table.sort(ownedPool, function(a, b) return a.mult > b.mult end)
        if #ownedPool == 0 then
            return
        end

        local worn = {}
        if type(mg.Hotbar) == "table" then
            for _, slotVal in pairs(mg.Hotbar) do
                if type(slotVal) == "string" and multByName[slotVal] then
                    worn[slotVal] = (worn[slotVal] or 0) + 1
                end
            end
        end
        local holders = {}
        for hk, hv in pairs(mg.Holders) do
            if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                local cur = type(hv.Pickaxe) == "string" and hv.Pickaxe or "Wooden Pickaxe"
                worn[cur] = (worn[cur] or 0) + 1
                table.insert(holders, {
                    key = hk,
                    cur = cur,
                    mult = multByName[cur] or 1,
                    power = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant, hv.CharMineSpeedLevel),
                })
            end
        end
        table.sort(holders, function(a, b)
            if a.power ~= b.power then return a.power > b.power end
            return tostring(a.key) < tostring(b.key)
        end)

        local rem = {}
        for _, op in ipairs(ownedPool) do
            rem[op.name] = op.count
        end
        local equippedAny = 0
        local given = {}
        for _, h in ipairs(holders) do
            local best = nil
            for _, op in ipairs(ownedPool) do
                if (rem[op.name] or 0) > 0 then
                    best = op
                    rem[op.name] = rem[op.name] - 1
                    break
                end
            end
            if best and h.cur ~= best.name and best.mult > h.mult and ((mg.Pickaxes[best.name] or 0) - (worn[best.name] or 0)) > 0 then
                if not S.isCooling("epick:" .. h.key) then
                    S.setCooldown("epick:" .. h.key, 10)
                    worn[h.cur] = math.max(0, (worn[h.cur] or 1) - 1)
                    worn[best.name] = (worn[best.name] or 0) + 1
                    S.sendGameEvent("MineEquipPickaxe", h.key, best.name)
                    given[best.name] = (given[best.name] or 0) + 1
                    equippedAny = equippedAny + 1
                    if equippedAny >= 8 then break end
                    task.wait(0.16)
                end
            end
        end
        for name, count in pairs(given) do
            S.log(string.format("Equipped %s on %d miner%s", name, count, count == 1 and "" or "s"))
        end
    end

    local function runEquipEnchantsPass(mg)
        if type(mg.Holders) ~= "table" or type(mg.EnchantItems) ~= "table" then
            return
        end
        local spares = {}
        for eName, cnt in pairs(mg.EnchantItems) do
            local n = math.floor(tonumber(cnt) or 0)
            if type(eName) == "string" and eName ~= "" and n > 0 then
                local tier = DATA.ENCHANT_ORDER[string.lower(eName)] or 1
                table.insert(spares, { name = eName, count = n, tier = tier })
            end
        end
        if #spares == 0 then return end
        table.sort(spares, function(a, b) return a.tier > b.tier end)
        local worn = type(mg.Enchants) == "table" and mg.Enchants or {}
        local holders = {}
        for hk, hv in pairs(mg.Holders) do
            if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                table.insert(holders, {
                    key = hk,
                    power = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant, hv.CharMineSpeedLevel),
                })
            end
        end
        table.sort(holders, function(a, b) return a.power > b.power end)
        local enchEquipped = 0
        for _, h in ipairs(holders) do
            local hk = h.key
            local cur = type(worn[hk]) == "string" and worn[hk] or ""
            local curTier = DATA.ENCHANT_ORDER[string.lower(cur)] or 0
            local best = nil
            for _, sp in ipairs(spares) do
                if sp.count > 0 then
                    best = sp
                    break
                end
            end
            if best and best.tier > curTier and not S.isCooling("eench:" .. hk) then
                S.setCooldown("eench:" .. hk, 10)
                S.sendGameEvent("MineEquipEnchant", hk, best.name)
                S.log(string.format("Equipped enchant %s on %s", best.name, tostring(hk)))
                best.count = best.count - 1
                enchEquipped = enchEquipped + 1
                if enchEquipped >= 4 then break end
                task.wait(0.16)
            end
        end
    end

    local function runEquipGearPass(mg)
        if type(mg.Holders) ~= "table" or type(mg.GearItems) ~= "table" then
            return
        end
        local gearPool = {}
        for gName, cnt in pairs(mg.GearItems) do
            local n = math.floor(tonumber(cnt) or 0)
            if type(gName) == "string" and n > 0 then
                table.insert(gearPool, { name = gName, count = n })
            end
        end
        if #gearPool == 0 then return end
        local wornAll = type(mg.Gear) == "table" and mg.Gear or {}
        local slotLimit = math.max(1, tonumber(mg.GearSlots) or 1)
        local holders = {}
        for hk, hv in pairs(mg.Holders) do
            if type(hk) == "string" and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                table.insert(holders, {
                    key = hk,
                    power = S.getCharScore(hv.CharName, hv.CharLevel or hv.Level, hv.CharVariant, hv.CharMineSpeedLevel),
                })
            end
        end
        table.sort(holders, function(a, b) return a.power > b.power end)
        local gearEquipped = 0
        for _, h in ipairs(holders) do
            local hk = h.key
            local worn = type(wornAll[hk]) == "table" and wornAll[hk] or {}
            for sIdx = 1, slotLimit do
                if worn[sIdx] == nil then
                    for _, sg in ipairs(gearPool) do
                        if sg.count > 0 then
                            S.sendGameEvent("MineEquipGear", hk, sIdx, sg.name)
                            S.log(string.format("Equipped gear %s on %s", sg.name, tostring(hk)))
                            sg.count = sg.count - 1
                            gearEquipped = gearEquipped + 1
                            if gearEquipped >= 4 then return end
                            task.wait(0.16)
                            break
                        end
                    end
                end
            end
        end
    end

    local function runEventsClaimPass(mg)
        local cacheEmpty = (type(S.eventStateCache) ~= "table") or (next(S.eventStateCache) == nil)
        if not S.isCooling("event_open") then
            S.setCooldown("event_open", cacheEmpty and 25 or 300)
            S.sendGameEvent("MineEventsOpen")
            task.wait(0.75)
            if type(S.eventStateCache) == "table" and next(S.eventStateCache) ~= nil then
                S.setCooldown("event_open", 300)
            end
        end
        local evRecs = type(mg.Events) == "table" and type(mg.Events.Recs) == "table" and mg.Events.Recs or {}
        local claimedAny = false
        -- Only claim live events returned in MineEventsState (zero ended-event or wrong-threshold toast spam)
        for evId, srvEv in pairs(S.eventStateCache) do
            local rec = evRecs[evId]
            if type(srvEv) == "table" and (not rec or rec.Done ~= true) then
                local pts = tonumber(srvEv.Points) or (type(rec) == "table" and tonumber(rec.P)) or 0
                local thresholds = type(srvEv.Thresholds) == "table" and srvEv.Thresholds or nil
                if pts > 0 and thresholds then
                    local srvClaimed = type(srvEv.Claimed) == "table" and srvEv.Claimed or {}
                    local srvGot = type(srvEv.Got) == "table" and srvEv.Got or {}
                    local recC = (type(rec) == "table" and type(rec.C) == "table") and rec.C or {}
                    local recCM = (type(rec) == "table" and type(rec.CM) == "table") and rec.CM or {}
                    for tierIdx, reqPts in ipairs(thresholds) do
                        local need = tonumber(reqPts) or 0
                        local fullClaimed = srvClaimed[tierIdx] == true or recC[tierIdx] == true or recC[tostring(tierIdx)] == true
                        if need > 0 and pts >= need and not fullClaimed then
                            local mask = tonumber(srvGot[tierIdx]) or tonumber(recCM[tierIdx] or recCM[tostring(tierIdx)]) or 0
                            for rIdx = 1, 4 do
                                local bitSet = mask > 0 and bit32.btest(mask, bit32.lshift(1, rIdx - 1))
                                local cdKey = "ev:" .. tostring(evId) .. ":" .. tostring(tierIdx) .. ":" .. tostring(rIdx)
                                if not bitSet and not S.isCooling(cdKey) then
                                    S.setCooldown(cdKey, 45)
                                    S.sendGameEvent("MineEventsClaim", evId, tierIdx, rIdx)
                                    S.eventsClaimedCount = S.eventsClaimedCount + 1
                                    S.setStat("EventsClaimed", S.eventsClaimedCount)
                                    claimedAny = true
                                    task.wait(0.28)
                                end
                            end
                        end
                    end
                end
            end
        end
        if claimedAny then
            S.log("Claiming event rewards")
            -- Refresh MineEventsState shortly after claiming so Claimed/Got flags stay authoritative
            S.setCooldown("event_open", 8)
        end
        return claimedAny
    end

    local function runRewardsPass()
        local mg = S.getMineGame()
        local d2 = S.d2

        -- 1. Auto Claim Mailbox (checks both d2.Mailbox and mg.Mailbox; supports array & dictionary Messages/Rewards)
        if not S.isCooling("claim_mail") then
            local claimedMail = false
            local function processMailboxContainer(mb)
                if type(mb) ~= "table" then return end
                local msgs = type(mb.Messages) == "table" and mb.Messages or mb
                for mKey, msg in pairs(msgs) do
                    if type(msg) == "table" and msg.Claimed ~= true then
                        local mailId = msg.Id or msg.id or msg.MailId or (type(mKey) == "string" and mKey or nil)
                        if mailId ~= nil then
                            local claimedFlags = type(msg.ClaimedRewards) == "table" and msg.ClaimedRewards or {}
                            if type(msg.Rewards) == "table" then
                                local triedAny = false
                                for rKey, _ in pairs(msg.Rewards) do
                                    local rIdx = tonumber(rKey) or rKey
                                    if claimedFlags[rIdx] ~= true and claimedFlags[tostring(rIdx)] ~= true then
                                        local cdKey = "mail:" .. tostring(mailId) .. ":" .. tostring(rIdx)
                                        if not S.isCooling(cdKey) then
                                            S.setCooldown(cdKey, 30)
                                            S.sendGameEvent("ClaimMailboxReward", mailId, rIdx)
                                            claimedMail = true
                                            triedAny = true
                                            task.wait(0.28)
                                        end
                                    end
                                end
                                if not triedAny and #msg.Rewards == 0 then
                                    local cdKey = "mail:" .. tostring(mailId) .. ":1"
                                    if not S.isCooling(cdKey) then
                                        S.setCooldown(cdKey, 60)
                                        S.sendGameEvent("ClaimMailboxReward", mailId, 1)
                                        claimedMail = true
                                        task.wait(0.28)
                                    end
                                end
                            else
                                local cdKey = "mail:" .. tostring(mailId) .. ":1"
                                if not S.isCooling(cdKey) then
                                    S.setCooldown(cdKey, 60)
                                    S.sendGameEvent("ClaimMailboxReward", mailId, 1)
                                    claimedMail = true
                                    task.wait(0.28)
                                end
                            end
                        end
                    end
                end
            end
            processMailboxContainer(d2.Mailbox)
            if mg.Mailbox ~= d2.Mailbox then
                processMailboxContainer(mg.Mailbox)
            end
            if claimedMail then
                S.log("Claiming mailbox rewards")
            end
            S.setCooldown("claim_mail", claimedMail and 8 or 90)
        end
        if not S.isCooling("claim_dq") then
            local dq = type(mg.DailyQuests) == "table" and mg.DailyQuests or nil
            local claimedDq = false
            if dq then
                local slots = type(dq.Slots) == "table" and dq.Slots
                    or (type(dq.Quests) == "table" and dq.Quests)
                    or (type(dq.Tasks) == "table" and dq.Tasks)
                    or dq
                for slotKey, entry in pairs(slots) do
                    if type(entry) == "table" and entry.Claimed ~= true and entry.C ~= true then
                        local prog = tonumber(entry.Progress or entry.P or entry.Current or entry.Count) or 0
                        local goal = tonumber(entry.Goal or entry.G or entry.Target or entry.Required) or 0
                        local isDone = entry.Done == true or entry.Completed == true or (goal > 0 and prog >= goal)
                        if isDone and not S.isCooling("dq:" .. tostring(slotKey)) then
                            S.setCooldown("dq:" .. tostring(slotKey), 30)
                            S.sendGameEvent("MineDailyQuestClaim", slotKey)
                            claimedDq = true
                            task.wait(0.35)
                        end
                    end
                end
            end
            if claimedDq then
                S.log("Claiming daily quest rewards")
            end
            S.setCooldown("claim_dq", claimedDq and 8 or 90)
        end
        if not S.isCooling("daily_spin") then
            local ds = type(mg.DailySpin) == "table" and mg.DailySpin or {}
            local nextAt = math.max(tonumber(ds.NextAt or ds.nextAt) or 0, S.spinNextAt or 0)
            local extraSpins = tonumber(ds.Spins or ds.FreeSpins or ds.Available or ds.Count or ds.ExtraSpins) or 0
            local nowUnix = S.unix()
            if nextAt <= nowUnix or extraSpins > 0 then
                S.sendGameEvent("MineDailySpin")
                S.setCooldown("daily_spin", extraSpins > 1 and 4 or 90)
                task.wait(0.6)
                local after = type(S.getMineGame().DailySpin) == "table" and S.getMineGame().DailySpin or {}
                if (tonumber(after.NextAt or after.nextAt) or 0) > nextAt then
                    S.log("Used the free daily spin")
                end
            else
                S.setCooldown("daily_spin", math.min(600, math.max(30, nextAt - nowUnix + 5)))
            end
        end
        -- 2. Auto Claim Index Rewards (game tiers: Z1-Z3 {"1"}, Z4-Z6 {"0.75","1"}, Z7-Z9 {"0.6","0.85","1"}, Z10 and later {"0.5","0.7","0.85","1"} + R1..R4, 0.85s spacing)
        if not S.isCooling("claim_index") then
            local discMap = (type(mg.Found) == "table" and next(mg.Found) ~= nil and mg.Found)
                or (type(mg.CharacterIndex) == "table" and next(mg.CharacterIndex) ~= nil and mg.CharacterIndex)
                or (type(mg.Index) == "table" and next(mg.Index) ~= nil and mg.Index)
                or nil
            local claimedMap = type(mg.IndexRewards) == "table" and mg.IndexRewards
                or (type(mg.IndexClaimed) == "table" and mg.IndexClaimed)
                or {}
            local function countClaimed(tbl)
                local n = 0
                for _, v in pairs(type(tbl) == "table" and tbl or {}) do
                    n = n + (v == true and 1 or type(v) == "table" and countClaimed(v) or 0)
                end
                return n
            end
            local claimedBefore = countClaimed(mg.IndexRewards)
            local sentIdx = 0
            if type(discMap) == "table" then
                local totalFound = 0
                for _, val in pairs(discMap) do
                    if val == true or (tonumber(val) or 0) > 0 then
                        totalFound = totalFound + 1
                    end
                end
                -- Clear non-permanent index cooldowns immediately whenever a new character is discovered
                if S.lastIndexFoundCount ~= nil and totalFound > S.lastIndexFoundCount then
                    for ck in pairs(S.cooldowns) do
                        if type(ck) == "string" and ck:sub(1, 5) == "idxr:" then
                            S.cooldowns[ck] = nil
                        end
                    end
                end
                S.lastIndexFoundCount = totalFound

                local unlocked = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or { Z1 = true }
                local highestZ = S.getZoneNum(mg)
                for i = 1, #DATA.ZONE_KEYS do
                    local zk = DATA.ZONE_KEYS[i]
                    if unlocked[zk] == true or unlocked[i] == true then
                        if i > highestZ then highestZ = i end
                    end
                end
                local categories = {}
                for i = 1, math.max(1, highestZ) do
                    local zTiers, maxR
                    if i <= 3 then
                        zTiers, maxR = { "1" }, 2
                    elseif i <= 6 then
                        zTiers, maxR = { "0.75", "1" }, 2
                    elseif i <= 9 then
                        zTiers, maxR = { "0.6", "0.85", "1" }, 2
                    else
                        zTiers, maxR = { "0.5", "0.7", "0.85", "1" }, 4
                    end
                    table.insert(categories, { key = "Z" .. tostring(i), tiers = zTiers, maxR = maxR })
                end
                table.insert(categories, { key = "Limited", tiers = { "1" }, maxR = 2 })
                table.insert(categories, { key = "Exclusive", tiers = { "1" }, maxR = 2 })
                table.insert(categories, { key = "Scaled", tiers = { "1" }, maxR = 2 })

                for _, cat in ipairs(categories) do
                    if sentIdx >= 10 then break end
                    local catKey = cat.key
                    local catClaimed = type(claimedMap[catKey]) == "table" and claimedMap[catKey] or nil
                    for _, tKey in ipairs(cat.tiers) do
                        if sentIdx >= 10 then break end
                        local tierTbl = catClaimed and (catClaimed[tKey] or catClaimed[tonumber(tKey)]) or nil
                        if tierTbl ~= true then
                            local rLimit = cat.maxR or 2
                            for rIdx = 1, rLimit do
                                if sentIdx >= 10 then break end
                                local rKey = "R" .. tostring(rIdx)
                                local already = type(tierTbl) == "table"
                                    and (tierTbl[rKey] == true or tierTbl[rIdx] == true or tierTbl[tostring(rIdx)] == true)
                                local sig = catKey .. ":" .. tKey .. ":" .. tostring(rIdx)
                                local cdKey = "idxr:" .. sig
                                if not already and not (S.indexSkipPermanent and S.indexSkipPermanent[sig]) and not S.isCooling(cdKey) then
                                    S.setCooldown(cdKey, 180)
                                    S.sendGameEvent("MineIndexClaim", catKey, tKey, rIdx)
                                    sentIdx = sentIdx + 1
                                    -- Server enforces "One claim at a time." -> wait 0.85s so every claim succeeds cleanly
                                    task.wait(0.85)
                                end
                            end
                        end
                    end
                end
            end
            local newClaims = countClaimed(S.getMineGame().IndexRewards) - claimedBefore
            if newClaims > 0 then
                S.log(string.format("Claimed %d index reward%s", newClaims, newClaims == 1 and "" or "s"))
            end
            S.setCooldown("claim_index", sentIdx > 0 and 4 or 60)
        end
        if not S.isCooling("event_claim") then
            local did = runEventsClaimPass(mg)
            S.setCooldown("event_claim", did and 12 or 35)
        end
        if not S.isCooling("trial_claim") then
            local trial = type(mg.Trial) == "table" and mg.Trial or nil
            local unlockedMap = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
            local isTrialOpen = unlockedMap.Z10 == true or S.getZoneNum(mg) >= 10
            local claimedAny = false
            if isTrialOpen and trial then
                local ladderKey = tostring(trial.Ladder or ("Z" .. tostring(math.max(10, S.getZoneNum(mg)))))
                local ladder = { prefix = (ladderKey == "Z10") and "T" or (ladderKey .. "T") }
                local bestPts = tonumber(trial.BestPoints or trial.Points or trial.DayBest) or 0
                local claimedMap = type(trial.Claimed) == "table" and trial.Claimed or {}
                local thresholds = DATA.TRIAL_THRESHOLDS or {}
                for tIdx, need in ipairs(thresholds) do
                    local cKey = ladder.prefix .. tostring(tIdx)
                    local already = claimedMap[cKey] == true or claimedMap[tIdx] == true or claimedMap[tostring(tIdx)] == true
                    if bestPts >= need and not already and not S.isCooling("trial_c:" .. cKey) then
                        S.setCooldown("trial_c:" .. cKey, 35)
                        S.sendGameEvent("MineTrialClaim", cKey)
                        claimedAny = true
                        task.wait(0.3)
                    end
                end
            end
            if claimedAny then
                S.log("Claiming Infinity Trial rewards")
            end
            S.setCooldown("trial_claim", claimedAny and 8 or 25)
        end
        if not S.isCooling("trial_start") then
            local unlockedMap = type(mg.UnlockedZones) == "table" and mg.UnlockedZones or {}
            local isTrialOpen = unlockedMap.Z10 == true or S.getZoneNum(mg) >= 10
            if not isTrialOpen then
                S.setCooldown("trial_start", 60)
            else
                local nowUnix = S.unix()
                local dayIdx = math.floor(nowUnix / 86400)
                local secsToReset = 86400 - (nowUnix % 86400)
                local trial = type(mg.Trial) == "table" and mg.Trial or {}
                local attempt = type(trial.Attempt) == "table" and trial.Attempt or nil
                local endsAt = attempt and tonumber(attempt.EndsAt) or 0
                local attemptDay = attempt and tonumber(attempt.Day or attempt.DayIndex) or nil
                local trialDay = tonumber(trial.Day or trial.DayIndex or trial.LastDay)
                local dayBest = tonumber(trial.DayBest) or 0
                local dayRuns = tonumber(trial.DayRuns) or 0
                local rememberedDay = tonumber(S.recall("trial_done_day"))
                local alreadyRanToday = (S.smartTrialDoneDay == dayIdx)
                    or (rememberedDay == dayIdx)
                    or (attemptDay == dayIdx)
                    or (dayRuns > 0 and (trialDay == nil or trialDay == dayIdx))
                    or (dayBest > 0 and (trialDay == nil or trialDay == dayIdx))

                if endsAt > nowUnix then
                    S.smartTrialDoneDay = dayIdx
                    S.remember("trial_done_day", tostring(dayIdx))
                    S.setCooldown("trial_start", math.min(60, math.max(12, endsAt - nowUnix + 3)))
                elseif alreadyRanToday then
                    S.smartTrialDoneDay = dayIdx
                    S.remember("trial_done_day", tostring(dayIdx))
                    S.setCooldown("trial_start", math.min(300, math.max(15, secsToReset + 2)))
                else
                    S.sendGameEvent("MineTrialStart")
                    S.log("Started today's Infinity Trial")
                    S.smartTrialDoneDay = dayIdx
                    S.remember("trial_done_day", tostring(dayIdx))
                    S.setCooldown("trial_start", 120)
                end
            end
        end
        if not S.isCooling("codes") then
            S.setCooldown("codes", 300)
            local codesSent = 0
            local redeemed = type(d2.RedeemedCodes) == "table" and d2.RedeemedCodes or {}
            if type(d2.Codes) == "table" then
                for k, v in pairs(d2.Codes) do
                    local cname = type(v) == "string" and v or (type(v) == "table" and (v.Code or k)) or (type(k) == "string" and k or nil)
                    if type(cname) == "string" and cname ~= "" and not redeemed[cname] and not S.sessionRedeemedCodes[string.lower(cname)] then
                        S.sessionRedeemedCodes[string.lower(cname)] = true
                        codesSent = codesSent + 1
                        S.sendGameEvent("UseCode", cname)
                        task.wait(0.45)
                    end
                end
            end
            local nowCodes = S.unix()
            local lastBuiltinCodesTs = tonumber(S.recall("codes_v1_ts")) or 0
            if (nowCodes - lastBuiltinCodesTs) >= 21600 then
                S.remember("codes_v1_ts", tostring(math.floor(nowCodes)))
                for _, cname in ipairs(DATA.BUILTIN_CODES) do
                    if not redeemed[cname] and not S.sessionRedeemedCodes[string.lower(cname)] then
                        S.sessionRedeemedCodes[string.lower(cname)] = true
                        codesSent = codesSent + 1
                        S.sendGameEvent("UseCode", cname)
                        task.wait(0.45)
                    end
                end
            end
            if codesSent > 0 then
                S.log(string.format("Tried %d reward code%s", codesSent, codesSent == 1 and "" or "s"))
            end
        end
    end

    local lastFocusIdx = nil
    local lastFocusAt = 0

    -- Sends the whole crew to a Colossus, motherlode or other special rock while one stands on the plot.
    local function focusSpecialRock(mg)
        local node, idx = pickRockNode("special")
        if not node or not isSpecialRock(node) then
            lastFocusIdx = nil
            return
        end
        local now = os.clock()
        if idx == lastFocusIdx and now - lastFocusAt < 4 then
            return
        end
        local keys = {}
        for key, hv in pairs(type(mg.Holders) == "table" and mg.Holders or {}) do
            if type(key) == "string" and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                table.insert(keys, key)
            end
        end
        if #keys == 0 then
            return
        end
        table.sort(keys)
        if idx ~= lastFocusIdx then
            S.log("Special rock on the plot, the whole crew is mining it")
        end
        lastFocusIdx, lastFocusAt = idx, now
        S.sendGameEvent("MineFocusMany", keys, idx)
    end

    local nextFocusCheck = 0

    -- Taps the rock with the lowest health; only possible on the own plot.
    function F.stepFast()
        if S.sellTravelActive then
            return
        end
        if (S.travelSettledAt or 0) > os.clock() or not isOnPlot() then
            return
        end
        local mg = S.getMineGame()
        if mg.TutorialDone == true and os.clock() >= nextFocusCheck then
            nextFocusCheck = os.clock() + 1.5
            focusSpecialRock(mg)
        end
        local node = pickRockNode("lowest_hp")
        local detector = node and node:FindFirstChild("NodeClick")
        if detector then
            if S.tap(detector) then
                S.tapCount = S.tapCount + 1
                S.bumpActions()
            end
        end
    end

    -- Rewards bring potions: from Zone 4 on they are used at once, one per effect.
    function F.usePotions(mg)
        if not config.UsePotions or mg.TutorialDone ~= true or P.highestZone(mg) < 4 or S.sellTravelActive or S.isCooling("potions") then
            return
        end
        S.setCooldown("potions", 20)
        for _, effect in ipairs(DATA.POTIONS) do
            if not S.boost(effect.family) then
                for _, name in ipairs(effect.names) do
                    if S.usePotion(name) then
                        break
                    end
                end
            end
        end
        for _, name in ipairs(DATA.HOURGLASSES) do
            S.usePotion(name)
        end
        local eaten = type(mg.FoodEaten) == "table" and mg.FoodEaten or {}
        for name, most in pairs(DATA.FOOD) do
            if (tonumber(eaten[name]) or 0) < most then
                S.usePotion(name)
            end
        end
    end

    function F.stepSlow()
        local mg = S.getMineGame()
        local zKey = S.getZoneKey(mg)
        local freshBoot = isFreshBootstrapNeeded(mg)

        -- The tutorial is only a story: the server marks it as done when the client says so.
        if mg.TutorialDone == true and tonumber(mg.TutorialGoals) == 1 and not S.isCooling("tutorial_goals") then
            S.setCooldown("tutorial_goals", 120)
            S.sendGameEvent("MineTutorialGoalsDone")
        end
        if mg.TutorialDone ~= true and not S.isCooling("tutorial") then
            S.setCooldown("tutorial", freshBoot and 8 or 20)
            S.log("Finishing the tutorial")
            S.sendGameEvent("MineTutorialDone", "complete")
            task.wait(0.35)
            S.sendGameEvent("MineTutorialGoalsDone")
        end

        if not S.sellTravelActive and not S.isCooling("take_chest") then
            local sec = freshBoot and 8 or KAITUN.TAKE_EVERY
            if freshBoot or hasChestLoot(mg) or not next(mg.Pickaxes or {}) then
                if hasChestLoot(mg) then
                    S.log("Taking the loot out of the chest")
                end
                S.sendGameEvent("MineTakeChest")
                task.wait(0.35)
                mg = S.getMineGame()
                if mg.TutorialDone == true and type(mg.Characters) == "table" and next(mg.Characters) ~= nil then
                    S.sendGameEvent("MineEquipBest")
                    S.setCooldown("equip_best", 12)
                    task.wait(0.25)
                    mg = S.getMineGame()
                end
            end
            S.setCooldown("take_chest", sec)
        end

        -- Periodic 24h+ memory hygiene sweep (prune expired cooldowns & zero-count ore/junk/character delta keys)
        if not S.isCooling("gc_cooldowns") then
            local nowT = os.clock()
            for ck, exp in pairs(S.cooldowns) do
                if type(exp) == "number" and exp <= nowT then
                    S.cooldowns[ck] = nil
                end
            end
            local function pruneZeroMap(tbl)
                if type(tbl) ~= "table" then return end
                for k, v in pairs(tbl) do
                    if type(v) == "number" and v <= 0 then
                        tbl[k] = nil
                    end
                end
            end
            if S.remoteMode then
                pruneZeroMap(mg.Ores)
                pruneZeroMap(mg.CrateJunk)
                pruneZeroMap(mg.Characters)
            end
            S.setCooldown("gc_cooldowns", 120)
        end

        local tutorialBlockingSell = mg.TutorialDone ~= true
        if not tutorialBlockingSell and not S.isCooling("auto_sell") then
            -- One trip about every 40 seconds, also across rejoins. The first one after a join waits 15-30 seconds
            -- so accounts that start together do not all load the Hub at once.
            local needsCash = freshBoot or (S.getZoneNum(mg) == 1 and S.getMoney() <= 0)
            local joinGrace = 15 + (math.abs(math.floor(S.userId)) % 16)
            local lastSell = tonumber(S.recall("last_sell_ts")) or 0
            local wait = math.max(joinGrace - (os.clock() - (S.sessionStartedAt or 0)), KAITUN.SELL_EVERY - math.max(0, S.unix() - lastSell))
            if needsCash or wait <= 0 then
                S.setCooldown("auto_sell", needsCash and 15 or KAITUN.SELL_EVERY)
                local okSell, sellErr = pcall(runSellPass)
                S.sellTravelActive = false
                if not okSell then
                    S.log("Selling failed: " .. tostring(sellErr))
                end
            else
                S.setCooldown("auto_sell", math.max(1, wait))
            end
        end

        -- Mining and tapping happen on the plot: go there after a join and when a trip ended elsewhere.
        if not S.sellTravelActive and not S.isCooling("go_plot") and not isOnPlot() then
            S.log("Going to the plot")
            F.goToPlot()
        end

        F.usePotions(mg)

        -- Zone first, then research / pickaxes / levels / slots by payback time (see planner.lua)
        P.unlockZones()
        P.spend()
        P.learnZone()

        -- Roll Enchanted Dice until one enchant of the target tier or better is owned
        if mg.TutorialDone == true and not S.isCooling("roll_enchant") then
            S.setCooldown("roll_enchant", 12)
            local function bestTier(g)
                local best = 0
                for _, name in pairs(type(g.Enchants) == "table" and g.Enchants or {}) do
                    best = math.max(best, DATA.ENCHANT_ORDER[string.lower(tostring(name))] or 0)
                end
                for name, qty in pairs(type(g.EnchantItems) == "table" and g.EnchantItems or {}) do
                    if (tonumber(qty) or 0) > 0 then
                        best = math.max(best, DATA.ENCHANT_ORDER[string.lower(tostring(name))] or 0)
                    end
                end
                return best
            end
            local dice = tonumber(mg.EnchantDice) or 0
            if dice >= 1 and bestTier(mg) < DATA.ENCHANT_ORDER[KAITUN.ENCHANT_TARGET] then
                S.sendGameEvent("MineRollEnchant", 1, nil)
                task.wait(0.8)
                local left = tonumber(S.getMineGame().EnchantDice) or 0
                if left < dice then
                    S.log(string.format("Rolled an enchant for Surging or better, %d dice left", left))
                    S.setCooldown("roll_enchant", 4.5)
                    S.cooldowns["equip_enchants"] = nil
                else
                    S.setCooldown("roll_enchant", 120)
                end
            end
        end

        -- 1x Group/Like Buff Claim check (persisted 6h cooldown when ineligible -> zero spam)
        if mg.TutorialDone == true and mg.BuffModeClaimed ~= true and not S.isCooling("buff_mode") then
            local lastIneligTs = tonumber(S.recall("buff_inelig_ts")) or 0
            if (S.unix() - lastIneligTs) >= 21600 then
                S.sendGameEvent("MineBuffModeClaim")
                task.wait(0.8)
                if S.getMineGame().BuffModeClaimed == true then
                    S.setCooldown("buff_mode", 180)
                else
                    S.remember("buff_inelig_ts", tostring(math.floor(S.unix())))
                    S.setCooldown("buff_mode", 600)
                end
            else
                S.setCooldown("buff_mode", 600)
            end
        end

        if not S.sellTravelActive and not S.isCooling("equip_best") then
            local iv = freshBoot and 5 or KAITUN.EQUIP_EVERY
            S.setCooldown("equip_best", iv)
            -- Always run authoritative server MineEquipBest whenever bag has characters or during fresh bootstrap
            if freshBoot or (type(mg.Characters) == "table" and next(mg.Characters) ~= nil) or hasBetterMinerAvailable(mg) then
                S.sendGameEvent("MineEquipBest")
            end
        end

        if (mg.AcesUnlocked == true or S.getZoneNum(mg) >= 13) and not S.sellTravelActive and not S.isCooling("equip_aces") then
            S.setCooldown("equip_aces", 10)
            runEquipAcesPass(mg)
        end

        if not S.isCooling("equip_pickaxes") then
            S.setCooldown("equip_pickaxes", 5)
            runEquipPickaxesPass()
        end

        if not S.isCooling("equip_enchants") then
            S.setCooldown("equip_enchants", 8)
            runEquipEnchantsPass(mg)
        end

        if not S.isCooling("equip_gear") then
            S.setCooldown("equip_gear", 10)
            runEquipGearPass(mg)
        end

        if not S.isCooling("colossus") then
            local zSkills = type(mg.Skills) == "table" and type(mg.Skills[zKey]) == "table" and mg.Skills[zKey] or {}
            local ownedLv = math.max(
                tonumber(mg.BigNodeLevel or mg.ColossusLevel) or 0,
                tonumber(zSkills.BigNode) or 0
            )
            local runLv = tonumber(mg.BigNodeRunLevel) or 0
            if ownedLv > 0 and runLv < ownedLv then
                S.sendGameEvent("MineBigNodeToggle", ownedLv)
            end
            S.setCooldown("colossus", 12)
        end

        logCrewChanges(S.getMineGame())
        runRewardsPass()

        if not S.isCooling("log_summary") then
            S.setCooldown("log_summary", 60)
            local g = S.getMineGame()
            local miners = 0
            for _, hv in pairs(type(g.Holders) == "table" and g.Holders or {}) do
                if type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                    miners = miners + 1
                end
            end
            local _, progress = F.formatZoneProgressStatus(g)
            local rate = P.incomeRate and P.incomeRate > 0 and string.format(" (+$%s/min)", S.formatNumber(P.incomeRate * 60)) or ""
            if miners == 0 then
                S.log(string.format("No miners yet: tapping rocks by hand (%d rocks on the plot)", #S.getMyPlotNodes()))
            end
            S.log(string.format("Mining Zone %d with %d miners | progress %s | cash $%s%s | %d taps", P.highestZone(g), miners, progress, S.formatNumber(S.getMoney()), rate, S.tapCount))
        end
    end

    return F
end)()

-- ============================================================================
-- Light: the game without everything the farm does not use (cloud farms pay for CPU and memory)
-- ============================================================================
local Light = (function()
    local L = { active = false }

    local Players = game:GetService("Players")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local boost = LIGHT and WS and type(WS.boost) == "table" and WS.boost or nil

    local VISUALS = {
        "ParticleEmitter", "Trail", "Beam", "Smoke", "Fire", "Sparkles", "Highlight", "Decal", "Texture", "Sound",
        "PointLight", "SpotLight", "SurfaceLight", "SurfaceGui", "BillboardGui", "SurfaceAppearance",
        "Accessory", "Shirt", "Pants", "ShirtGraphic", "Explosion",
    }
    local IS_VISUAL = {}
    for _, class in ipairs(VISUALS) do
        IS_VISUAL[class] = true
    end

    -- Runs a W Service boost function when this platform has it; nothing here depends on the answer.
    local function call(group, name, ...)
        local fn = boost and (group and type(boost[group]) == "table" and boost[group][name] or not group and boost[name])
        if type(fn) ~= "function" then
            return false
        end
        return pcall(fn, ...)
    end

    -- Every game step costs CPU. Tapping by hand needs a few more of them than watching miners.
    local fps = 0
    function L.setFps(value)
        if LIGHT and value ~= fps and type(setfpscap) == "function" then
            fps = value
            pcall(setfpscap, value)
        end
    end

    local function destroy(instance)
        return (pcall(function()
            instance:Destroy()
        end))
    end

    local function inside(instance, keep)
        for _, parent in ipairs(keep) do
            if instance == parent or instance:IsDescendantOf(parent) then
                return true
            end
        end
        return false
    end

    -- Big solid parts stay, so the character never falls out of the map.
    local function isGround(part)
        if not part.CanCollide then
            return false
        end
        local size = part.Size
        local x, y, z = size.X, size.Y, size.Z
        return x * y * z / math.min(x, y, z) >= 150
    end

    -- Hands the engine a break now and then: a long sweep in one go would freeze the account.
    local function eachOf(list, step)
        for i, instance in ipairs(list) do
            pcall(step, instance)
            if i % 400 == 0 then
                task.wait()
                if not running then
                    return
                end
            end
        end
    end

    local stopped, silenced = {}, {}
    local removed = 0

    local function stopScripts(root)
        for _, item in ipairs(root and root:GetDescendants() or {}) do
            pcall(function()
                if item:IsA("LocalScript") and not item.Disabled then
                    item.Disabled = true
                    table.insert(stopped, item)
                end
            end)
        end
    end

    -- What other players bring along comes back when they respawn or join, so this runs again every minute.
    local function dropOthers()
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= S.lp and player.Character then
                removed = removed + (destroy(player.Character) and 1 or 0)
            end
        end
        local nodes = S.getNodesFolder()
        local mine = nodes and nodes.Parent
        if mine and mine.Parent then
            for _, plot in ipairs(mine.Parent:GetChildren()) do
                if plot ~= mine then
                    removed = removed + (destroy(plot) and 1 or 0)
                end
            end
        end
    end

    local function dropWorld()
        local keep = {}
        for _, item in pairs({ a = workspace:FindFirstChild("SellStand"), b = S.lp.Character, c = S.getNodesFolder() }) do
            table.insert(keep, item)
        end
        eachOf(workspace:GetDescendants(), function(item)
            if IS_VISUAL[item.ClassName] then
                removed = removed + (destroy(item) and 1 or 0)
            elseif item:IsA("BasePart") and not item:IsA("Terrain") and not isGround(item) and not inside(item, keep) then
                removed = removed + (destroy(item) and 1 or 0)
            end
        end)
    end

    local CODE = { "LuaSourceContainer", "RemoteEvent", "RemoteFunction", "BindableEvent", "BindableFunction" }
    local function holdsCode(item)
        for _, class in ipairs(CODE) do
            if item:FindFirstChildWhichIsA(class, true) then
                return true
            end
        end
        return false
    end

    -- Models, animations and sounds wait here to be shown; the farm only needs the modules and the remotes.
    local function dropStorage()
        eachOf(ReplicatedStorage:GetDescendants(), function(item)
            local useless = IS_VISUAL[item.ClassName] or item:IsA("PVInstance") or item:IsA("Animation")
                or item:IsA("GuiObject") or item:IsA("LayerCollector")
            if useless and item.Parent and not holdsCode(item) then
                removed = removed + (destroy(item) and 1 or 0)
            end
        end)
    end

    local function clearMenus()
        local menus = S.lp:FindFirstChildOfClass("PlayerGui")
        for _, item in ipairs(menus and menus:GetChildren() or {}) do
            removed = removed + (destroy(item) and 1 or 0)
        end
        for _, name in ipairs({ "StarterGui", "Lighting", "SoundService" }) do
            for _, item in ipairs(game:GetService(name):GetChildren()) do
                removed = removed + (destroy(item) and 1 or 0)
            end
        end
    end

    -- Modules of the game keep running every frame after their scripts are stopped. Only handlers from the game's own
    -- modules and player scripts are switched off, nothing else that runs here. Only on W Service.
    local function silenceFrames()
        if not WS or type(getconnections) ~= "function" then
            return
        end
        local RunService = game:GetService("RunService")
        for _, name in ipairs({ "RenderStepped", "Heartbeat", "Stepped", "PreRender", "PreAnimation", "PreSimulation", "PostSimulation" }) do
            pcall(function()
                for _, connection in ipairs(getconnections(RunService[name])) do
                    local known, source = pcall(debug.info, connection.Function, "s")
                    source = known and tostring(source) or ""
                    if source:find("^ReplicatedStorage%.Modules%.") or source:find("%.PlayerScripts%.") then
                        if pcall(function() connection:Disable() end) then
                            table.insert(silenced, connection)
                        end
                    end
                end
            end)
        end
    end

    -- Gives the game its scripts back. What was removed from the world stays away until the next join.
    local function restore()
        for _, connection in ipairs(silenced) do
            pcall(function() connection:Enable() end)
        end
        for _, item in ipairs(stopped) do
            pcall(function() item.Disabled = false end)
        end
        stopped, silenced = {}, {}
    end

    local lastMoney, moneyAt = nil, os.clock()

    -- Selling changes the cash about every 40 seconds. When it stands still for long, something needed is missing.
    local function stuckFor()
        local money = S.getMoney()
        if money ~= lastMoney then
            lastMoney, moneyAt = money, os.clock()
        end
        return os.clock() - moneyAt
    end

    local function report()
        local parts = {}
        pcall(function()
            table.insert(parts, string.format("Lua memory %d MB", math.floor(gcinfo() / 1024)))
        end)
        local ok, stats = call(nil, "stats")
        if ok and type(stats) == "table" then
            table.insert(parts, string.format("CPU %.1f%% of a core", tonumber(stats.sessionCpu) or 0))
            table.insert(parts, string.format("%d objects", tonumber(stats.nodes) or 0))
        end
        if #parts > 0 then
            S.log("Light mode: " .. table.concat(parts, ", "))
        end
    end

    function L.start()
        if not LIGHT then
            return
        end
        task.spawn(function()
            -- The game finishes loading first, and the plot has to be known before anything is removed.
            local deadline = os.clock() + 60
            task.wait(15)
            while running and not S.getNodesFolder() and os.clock() < deadline do
                task.wait(1)
            end
            if not running then
                return
            end
            S.module("MineConfig")
            -- An account that once stood still without the game's scripts keeps them for a day.
            local keepScripts = S.unix() - (tonumber(S.recall("light_failed_at")) or 0) < 86400
            if not keepScripts and S.takeOver() then
                for _, root in ipairs({ S.lp, S.lp.Character or workspace, workspace }) do
                    pcall(stopScripts, root)
                end
                silenceFrames()
            end
            call("world", "drop", { classes = VISUALS })
            call("remotes", "mute", true)
            for _, step in ipairs({ dropOthers, dropWorld, dropStorage, clearMenus }) do
                if running then
                    pcall(step)
                    task.wait(0.2)
                end
            end
            S.log(string.format("Light mode: removed %d objects, stopped %d game scripts", removed, #stopped))
            call(nil, "gc")
            L.active = true
            lastMoney, moneyAt = nil, os.clock()
            task.wait(60)
            local nextReport = 0
            while running do
                if os.clock() >= nextReport then
                    nextReport = os.clock() + 600
                    report()
                end
                if stuckFor() > 300 and #stopped > 0 then
                    S.remember("light_failed_at", tostring(math.floor(S.unix())))
                    S.log("No income for 5 minutes, starting the game's own scripts again")
                    restore()
                end
                pcall(dropOthers)
                if #stopped > 0 and S.lp.Character then
                    pcall(stopScripts, S.lp.Character)
                end
                task.wait(60)
            end
        end)
    end

    return L
end)()

-- ============================================================================
-- Track Stats: one Discord card per account, updated in place
-- ============================================================================
local Track = (function()
    local T = {}

    local HttpService = game:GetService("HttpService")
    local HOSTS = { ["discord.com"] = true, ["discordapp.com"] = true, ["ptb.discord.com"] = true, ["canary.discord.com"] = true }
    local BLUE, GOLD = 3718648, 16096779
    local BAR_STEPS = 14
    -- Where a card cannot be edited every update is a new message, so there are fewer of them.
    local NO_EDIT_MINUTES = 30

    -- Only an official Discord webhook link is accepted. Returns the clean link and the webhook id.
    function T.parseUrl(raw)
        local text = type(raw) == "string" and raw:gsub("%s+", ""):gsub("%?.*$", ""):gsub("/+$", "") or ""
        local host, path = text:match("^https://([%w%.]+)/api/(.+)$")
        if not host or not HOSTS[host] then
            return nil
        end
        local id, token = path:gsub("^v%d+/", ""):match("^webhooks/(%d+)/([%w_%-]+)$")
        if not id then
            return nil
        end
        return "https://discord.com/api/webhooks/" .. id .. "/" .. token, id
    end

    local function findRequest()
        local places = {
            function() return request end,
            function() return http_request end,
            function() return http.request end,
            function() return syn.request end,
            function() return fluxus.request end,
        }
        for _, place in ipairs(places) do
            local ok, fn = pcall(place)
            if ok and type(fn) == "function" then
                return fn
            end
        end
        return nil
    end

    -- Status code (0 = no answer) and the decoded body. Errors are never logged: they can contain the link.
    local function send(method, url, body)
        local ok, result = pcall(T.http, {
            Url = url,
            Method = method,
            Headers = body and { ["Content-Type"] = "application/json" } or nil,
            Body = body and HttpService:JSONEncode(body) or nil,
        })
        if not ok or type(result) ~= "table" then
            return 0, {}
        end
        local read, data = pcall(function()
            return HttpService:JSONDecode(result.Body)
        end)
        return tonumber(result.StatusCode) or 0, read and type(data) == "table" and data or {}
    end

    -- The avatar picture of the account, nil where this cannot be asked. A new picture can take a few seconds.
    local function findAvatar()
        for _ = 1, 3 do
            local _, data = send("GET", string.format(
                "https://thumbnails.roblox.com/v1/users/avatar-headshot?userIds=%d&size=420x420&format=Png&isCircular=false", S.userId))
            local entry = type(data.data) == "table" and data.data[1]
            local url = type(entry) == "table" and entry.imageUrl
            if type(url) == "string" and url:match("^https://") then
                return url
            end
            task.wait(3)
        end
        return nil
    end

    local function bar(percent)
        local full = math.clamp(math.floor(percent / 100 * BAR_STEPS + 0.5), 0, BAR_STEPS)
        if percent < 100 then
            full = math.min(full, BAR_STEPS - 1)
        end
        return string.rep("▰", full) .. string.rep("▱", BAR_STEPS - full)
    end

    local function share(value)
        return math.floor((value or 0) * 100 + 0.0001)
    end

    local startedAt = os.time()

    function T.card()
        local mg = S.getMineGame()
        local p = F.zoneProgress(mg)
        local title, text = string.format("Zone %d", p.zone), nil
        if p.learning then
            text = "New zone, its research is still being learned"
        elseif p.next then
            title = string.format("Zone %d  ➜  Zone %d", p.zone, p.next)
            text = string.format("%s  **%d%%**\nResearch **%d%%**  ·  Zone cash **%d%%**", bar(p.percent), p.percent, share(p.research), share(p.cash))
        else
            title = title .. "  ·  Newest zone"
            text = string.format("%s  **%d%%**\nResearch **%d%%**", bar(p.percent), p.percent, share(p.research))
        end

        local miners = 0
        for key, hv in pairs(type(mg.Holders) == "table" and mg.Holders or {}) do
            if type(key) == "string" and key:sub(1, 1) == "M" and type(hv) == "table" and type(hv.CharName) == "string" and hv.CharName ~= "" then
                miners = miners + 1
            end
        end
        local income = P.incomeRate and P.incomeRate > 0 and string.format("$%s / min", S.formatNumber(P.incomeRate * 60)) or "Measuring"
        local function field(name, value, wide)
            return { name = name, value = value, inline = not wide }
        end
        return {
            author = { name = S.lp.Name, url = string.format("https://www.roblox.com/users/%d/profile", S.userId) },
            title = title,
            description = text,
            color = p.next and BLUE or GOLD,
            thumbnail = T.avatar and { url = T.avatar } or nil,
            fields = {
                field("💎 Gems", "**" .. S.formatNumber(mg.Gems) .. "**"),
                field("🎲 Enchant Dice", "**" .. S.formatNumber(mg.EnchantDice) .. "**"),
                field("📜 Summon Scrolls", "**" .. S.formatNumber(mg.SummonScrolls) .. "**"),
                field("💰 Cash", "$" .. S.formatNumber(S.getMoney())),
                field("📈 Income", income),
                field("⛏️ Miners", string.format("%d / %d", miners, math.max(miners, tonumber(mg.MinerSlots) or 5))),
                field("🎯 Working On", S.activity ~= "" and S.activity or string.format("Mining Zone %d", p.zone), true),
                -- Discord counts these times itself, so an account that stopped shows an old update.
                field("🕒 Last Update", string.format("<t:%d:R>", os.time())),
                field("🟢 Session Started", string.format("<t:%d:R>", startedAt)),
            },
            footer = { text = "QUANTUMBLOXHUB  ·  My Anime Mine  ·  Universal Kaitun v" .. VERSION },
        }
    end

    local plainName = false
    local messageId, editFails, editDoubt, canEdit, sentOnce = nil, 0, false, true, false

    -- Sends or updates the card. Returns "ok", "invalid", "failed", or "wait" and the seconds Discord asks for.
    function T.push()
        local body = { allowed_mentions = { parse = {} }, embeds = { T.card() } }
        if messageId and canEdit then
            local code, data = send("PATCH", T.url .. "/messages/" .. messageId, body)
            if code >= 200 and code < 300 then
                editFails, editDoubt = 0, false
                return "ok"
            elseif code == 429 then
                return "wait", tonumber(data.retry_after) or 5
            elseif code == 401 or code == 403 or (code == 404 and tonumber(data.code) ~= 10008) then
                return "invalid"
            elseif code ~= 404 then
                -- Three failed edits in a row: try a new message. When that works but editing still does not, this
                -- platform cannot edit at all.
                editFails = editFails + 1
                if editFails < 3 then
                    return "failed"
                end
            end
        end
        -- The account is the sender, so every account is recognised at a glance. Discord refuses a few names.
        body.username = plainName and ("Roblox " .. tostring(S.userId)) or S.lp.Name
        body.avatar_url = T.avatar
        local code, data = send("POST", T.url .. "?wait=true", body)
        if code == 429 then
            return "wait", tonumber(data.retry_after) or 5
        elseif code == 401 or code == 403 or code == 404 then
            return "invalid"
        elseif code == 400 and not plainName then
            plainName = true
            return "wait", 2
        elseif code < 200 or code >= 300 then
            return "failed"
        end
        messageId = type(data.id) == "string" and data.id:match("^%d+$") or nil
        canEdit = canEdit and messageId ~= nil and not (editFails >= 3 and editDoubt)
        editDoubt = editFails >= 3
        editFails = 0
        S.remember("track_stats_card", messageId and (T.hookId .. ":" .. messageId) or "")
        return "ok"
    end

    function T.start()
        if config.Webhook == nil or config.Webhook == "" then
            return
        end
        T.url, T.hookId = T.parseUrl(config.Webhook)
        if not T.url then
            S.log("Track Stats is off: Webhook is not a Discord webhook link")
            return
        end
        T.http = findRequest()
        if not T.http then
            S.log("Track Stats is off: this platform cannot send web requests")
            return
        end
        -- The card of the last session is used again, so a rejoin does not add a second one.
        local hook, id = tostring(S.recall("track_stats_card") or ""):match("^(%d+):(%d+)$")
        messageId = hook == T.hookId and id or nil
        task.spawn(function()
            -- Accounts that start together do not all write to Discord at once.
            task.wait(20 + math.floor(S.userId) % 120)
            if not running then
                return
            end
            while running do
                -- The sender picture can only be set on a new message, so the avatar is looked up before it.
                T.avatar = T.avatar or findAvatar()
                local ok, outcome, seconds = pcall(T.push)
                outcome = ok and outcome or "failed"
                local pause = (canEdit and config.WebhookMinutes or math.max(NO_EDIT_MINUTES, config.WebhookMinutes)) * 60
                if outcome == "ok" then
                    if not sentOnce then
                        sentOnce = true
                        S.log("Track Stats sent to Discord")
                    end
                elseif outcome == "wait" then
                    pause = math.clamp(seconds, 1, 300) + math.random() * 5
                elseif outcome == "invalid" then
                    S.log("Track Stats is off: Discord does not accept this webhook any more")
                    return
                else
                    S.log("Track Stats could not be sent, trying again later")
                    pause = math.min(pause, 60)
                end
                task.wait(pause)
            end
        end)
    end

    return T
end)()

-- ============================================================================
-- Start
-- ============================================================================
S.log("Universal Kaitun v" .. VERSION .. " started")

if not S.connect() then
    S.log("The game did not load, please rejoin")
    stop()
    return
end

local readyDeadline = os.clock() + 120
while running and not S.isReady() do
    if os.clock() > readyDeadline then
        readyDeadline = os.clock() + 120
        S.log("The game has not sent the account data yet, still waiting")
    end
    task.wait(0.25)
end
if not running then
    return
end

pcall(Live.refresh)
S.log(Live.count > 0 and string.format("Zones 1-%d read from the game", Live.count)
    or string.format("Using the built-in tables for Zones 1-%d", #DATA.ZONE_KEYS))
S.log(string.format("Joined: %s, cash $%s", (F.formatZoneProgressStatus()), S.formatNumber(S.getMoney())))
if type(fireclickdetector) ~= "function" then
    S.log("This platform cannot tap rocks, the miners do all the work")
end

local function updateStats()
    local mg = S.getMineGame()
    local status, progress = F.formatZoneProgressStatus(mg)
    local stats = S.stats
    stats.Zone = P.highestZone(mg)
    stats.Progress = progress
    stats.Cash = S.getMoney()
    stats.CashText = "$" .. S.formatNumber(stats.Cash)
    stats.CashPerMinute = (P.incomeRate or 0) * 60
    stats.Gems = tonumber(mg.Gems) or 0
    stats.Scrolls = tonumber(mg.SummonScrolls) or 0
    stats.Dice = tonumber(mg.EnchantDice) or 0
    S.setStatus(F.withActivity(status))
end

local function loop(name, seconds, step)
    task.spawn(function()
        while running do
            local ok, err = pcall(step)
            if not ok then
                S.log(name .. " error: " .. tostring(err))
            end
            task.wait(seconds)
        end
    end)
end

-- The game changes prices while it runs, so all numbers are read again every 10 minutes.
-- A new zone is noticed at once by P.detectZones.
loop("Price check", 600, Live.refresh)

-- Keeps the session from being kicked for standing still.
loop("Anti idle", 60, function()
    pcall(function()
        local input = game:GetService("VirtualInputManager")
        input:SendKeyEvent(true, Enum.KeyCode.F15, false, game)
        task.wait(0.02)
        input:SendKeyEvent(false, Enum.KeyCode.F15, false, game)
    end)
end)
pcall(function()
    table.insert(connections, S.lp.Idled:Connect(function()
        pcall(function()
            local user = game:GetService("VirtualUser")
            user:CaptureController()
            user:ClickButton2(Vector2.new())
        end)
    end))
end)

Light.start()
Track.start()
loop("Status", 20, updateStats)
-- Tapping is the whole income until the five miner spots of Zone 1 are filled, so it is twice as fast there.
loop("Tap", DATA.KAITUN.TAP_EVERY / 2, function()
    local mg = S.getMineGame()
    local crew = 0
    for _ in pairs(type(mg.Holders) == "table" and mg.Holders or {}) do
        crew = crew + 1
    end
    if Light.active then
        Light.setFps(crew >= 5 and 5 or 10)
    end
    F.stepFast()
    if crew >= 5 then
        task.wait(DATA.KAITUN.TAP_EVERY / 2)
    end
end)
loop("Step", 2.5, F.stepSlow)
