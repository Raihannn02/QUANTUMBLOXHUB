--[[
    QUANTUMBLOXHUB - Chop a Tree and Grow an Egg Module
    Terisolasi penuh untuk map ini (PlaceId: 86473586185495 / GameId: 10774649708).
    Fitur: Auto Trade (Points, Choco, Fruits), Auto Accept, Auto Sell Market, Auto Delete Fruits,
    notifikasi Discord, simpan/muat/reset konfigurasi, Anti AFK.
    Mendukung pemanggilan via router main.lua (M.init(ctx)) maupun standalone loadstring.

    Catatan protokol (dibaca dari kode client game):
      - Trade : EggGame.Remotes.Trade (RemoteEvent). Tidak ada tombol Confirm; setelah kedua
                pihak Ready, server menghitung mundur 5 detik lalu trade selesai.
      - Market: EggGame.Remotes.Market (RemoteFunction). Fee listing 2% dibayar di muka.
      - Hapus : EggGame.Remotes.Inventory (RemoteEvent), sama dengan tombol Delete di inventory game.
                Penghapusan terakhir bisa dibatalkan selama 10 detik.
    Fungsi setup dipecah per fitur agar tidak melewati batas 200 register Luau.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local GAME_KEY = "chop-a-tree-and-grow-an-egg"
local NO_MUTATION = "No Mutation"

-- Konstanta dari Shared.Config (Trade dan Market)
local TRADE_MAX_ITEMS = 8
local TRADE_DISTANCE = 12
local TRADE_REQUEST_SECONDS = 15
local TRADE_OFFER_GAP = 0.3
local MARKET_MAX_LISTINGS = 10
local MARKET_MIN_PRICE = 10
local MARKET_MAX_PRICE = 1e12
local MARKET_LISTING_SECONDS = 72 * 3600
local MARKET_FEE_RATE = 0.02
local MARKET_READ_GAP = 2.1
local MARKET_READ_BURST = 4
local MARKET_WRITE_GAP = 0.5
local MARKET_BOOK_SIZE = 200
local MARKET_SPOT = Vector3.new(-158, 0.35, 0)

local SEND_KINDS = { "points", "choco", "fruits" }
local LABELS = { points = "Points", choco = "Choco", fruits = "Fruits" }

-- Daftar cadangan jika Config game tidak bisa dibaca
local FALLBACK_FRUITS = {
    "Apple", "Banana", "Strawberry", "Grapes", "Blackberry", "Pear", "Mango", "Pepper", "Pineapple",
    "Watermelon", "Dragonfruit", "Golden Apple", "Golden Pepper", "Starfruit", "Durian",
    "Crystal Pomegranate", "Spirit Plum", "Storm Cherry", "Coral Kiwi", "Ember Fig", "Frost Peach",
    "Star Coconut", "Brass Acorn", "Neon Avocado", "Iron Pinecone", "Plasma Lemon", "Zero-G Melon",
    "Quantum Berry", "Gravity Papaya",
}
local FALLBACK_CODES = {
    Shiny = "a", Wet = "b", Electric = "c", Chocolate = "d", Gold = "e", Toxic = "f", Diamond = "g",
    Rainbow = "h", Volcanic = "i", ["Dark Matter"] = "j", Frozen = "k", Void = "l", Astral = "m",
    Divine = "n", Glitched = "o", ["Candy Cane"] = "p", Bloom = "q", Nebula = "r", Jolly = "s",
    Aurora = "t", Gingerbread = "u", Sugarplum = "v",
}

local M = {}

-- ============================================================
-- Logika murni (tanpa akses game, bisa diuji terpisah)
-- ============================================================
local Logic = {}
M.Logic = Logic

function Logic.trim(text)
    return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- "1500", "1,500", "1.5K", "2M" -> bilangan bulat; selain itu nil + alasan
function Logic.parseAmount(raw, allowZero)
    local text = Logic.trim(raw):upper()
    if text == "" then
        return nil, "Amount is empty"
    end
    if text:find(",", 1, true) then
        if not text:match("^%d%d?%d?,%d%d%d") then
            return nil, "Invalid amount"
        end
        local rest = text:gsub("^%d%d?%d?", "", 1)
        while rest:match("^,%d%d%d") do
            rest = rest:sub(5)
        end
        if rest ~= "" then
            return nil, "Invalid amount"
        end
        text = text:gsub(",", "")
    end
    local digits, suffix = text:match("^(%d+%.?%d*)([KMBT]?)$")
    local number = digits and tonumber(digits)
    if not number then
        return nil, "Invalid amount"
    end
    local scale = ({ K = 1e3, M = 1e6, B = 1e9, T = 1e12 })[suffix] or 1
    local value = number * scale
    local rounded = math.floor(value + 0.5)
    if math.abs(value - rounded) > 1e-4 then
        return nil, "Amount must be a whole number"
    end
    if rounded > 1e15 then
        return nil, "Amount is too large"
    end
    if rounded == 0 and not allowZero then
        return nil, "Amount must be above zero"
    end
    return rounded
end

function Logic.format(value)
    local number = tonumber(value)
    if not number then
        return "-"
    end
    local text = string.format("%.0f", math.abs(number))
    local out = text:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (number < 0 and "-" or "") .. out
end

-- "Shiny+Wet" -> {"Shiny","Wet"} terurut; "Normal"/kosong -> {}
function Logic.splitMutations(raw)
    local list, seen = {}, {}
    for part in tostring(raw or ""):gmatch("[^%+]+") do
        local name = Logic.trim(part)
        if name ~= "" and name ~= "Normal" and name ~= "nil" and not seen[name] then
            seen[name] = true
            table.insert(list, name)
        end
    end
    table.sort(list)
    return list
end

-- types/mutations berupa set {[nama]=true}. Set kosong selalu berarti tidak ada yang cocok.
-- filter.keep membalik artinya: nama di dalam set disimpan, sisanya cocok.
function Logic.matches(fruit, mutations, filter)
    if filter.keep then
        for _, name in ipairs(mutations) do
            if filter.mutations[name] then
                return false
            end
        end
        return not filter.types[fruit] and not (#mutations == 0 and filter.mutations[NO_MUTATION])
    end
    if not filter.types[fruit] then
        return false
    end
    if #mutations == 0 then
        return filter.mutations[NO_MUTATION] == true
    end
    if filter.mode == "Contains Any" then
        for _, name in ipairs(mutations) do
            if filter.mutations[name] then
                return true
            end
        end
        return false
    end
    for _, name in ipairs(mutations) do
        if not filter.mutations[name] then
            return false
        end
    end
    return true
end

function Logic.comboKey(fruit, mutations)
    return fruit .. "|" .. (#mutations == 0 and NO_MUTATION or table.concat(mutations, "+"))
end

function Logic.comboLabel(fruit, mutations, giant)
    local label = fruit .. " [" .. (#mutations == 0 and NO_MUTATION or table.concat(mutations, "+")) .. "]"
    if (tonumber(giant) or 0) > 0 then
        label = label .. " +" .. tostring(giant) .. "%"
    end
    return label
end

-- Kunci grup market: kode mutasi terurut + "." + Giant 4 digit. nil jika ada mutasi tanpa kode.
function Logic.marketKey(mutations, giant, codes)
    local parts = {}
    for _, name in ipairs(mutations) do
        local code = codes[name]
        if type(code) ~= "string" or code == "" then
            return nil
        end
        table.insert(parts, code)
    end
    table.sort(parts)
    local prefix = #parts == 0 and "0" or table.concat(parts)
    return prefix .. "." .. string.format("%04d", math.floor(tonumber(giant) or 0))
end

function Logic.listingFee(price)
    return math.max(1, math.ceil(price * MARKET_FEE_RATE - 1e-6))
end

-- Ringkasan market hanya memuat 200 grup termurah. Hasil: harga pesaing untuk grup ini (nil jika tidak ada),
-- dan apakah ringkasan itu lengkap. Grup yang tidak ada di ringkasan penuh bisa saja jauh lebih mahal.
function Logic.bookPrice(groups, key)
    for _, group in ipairs(groups) do
        if group.Key == key and (tonumber(group.Mine) or 0) == 0 then
            return tonumber(group.Lowest), true
        end
    end
    return nil, #groups < MARKET_BOOK_SIZE
end

function Logic.median(list)
    if #list == 0 then
        return nil
    end
    local sorted = table.clone(list)
    table.sort(sorted)
    return sorted[math.ceil(#sorted / 2)]
end

-- Penurunan harga makin besar jika tetap tidak laku, paling banyak 35% sekali turun
function Logic.dropRate(times, first)
    return math.min(0.35, (first or 0.1) * 1.5 ^ (times or 0))
end

-- Nilai sebuah slot: jenis yang baru saja laku didahulukan, yang berkali-kali turun harga tapi tidak laku dibelakangkan.
-- place = urutan salinan jenis yang sama (1 = pertama); pembeli mengambil yang termurah dulu.
function Logic.slotScore(price, hot, drops, place)
    return price * (hot and 3 or math.max(0.3, 0.8 ^ (drops or 0))) / place
end

-- Memilih listing yang layak ditarik demi fruit bernilai `score`. dead = kalah harga dan tidak boleh lebih murah.
function Logic.pickVictim(listings, score)
    local best, bestRank = nil, nil
    for index, entry in ipairs(listings) do
        local rank = nil
        if entry.dead then
            rank = entry.score - 1e14
        elseif entry.age >= 60 and entry.score * 1.5 <= score then
            rank = entry.score
        end
        if rank and (not bestRank or rank < bestRank) then
            best, bestRank = index, rank
        end
    end
    return best
end

-- Harga listing baru. competitor/own = listing termurah yang persis sama.
function Logic.salePrice(info)
    local price
    if info.own and (not info.competitor or info.own <= info.competitor) then
        price = info.own
    elseif info.competitor then
        price = info.competitor - math.max(1, math.floor(info.competitor * (info.undercut or 0)))
        -- Satu listing asal mahal bukan harga pasar: jangan ikut jauh di atas harga yang sudah dikenal
        local known = info.sold or (info.memo and info.memo.price)
        if known and price > known * 3 then
            price = known * 1.5
        end
    else
        price = (info.memo and info.memo.price) or info.reference
    end
    if not price then
        return nil, "Some fruits have no market price yet and stay in your backpack"
    end
    if info.memo and info.memo.stale then
        price = math.min(price, info.memo.price)
    end
    price = math.min(MARKET_MAX_PRICE, math.max(info.floor, math.floor(price)))
    if info.competitor and price > info.competitor then
        return nil, "Some fruits wait because the market is below your Lowest Price"
    end
    return price
end

-- Harga baru untuk listing yang kalah murah atau terlalu lama tidak laku; nil berarti biarkan.
function Logic.lowerPrice(info)
    local target, stale
    if info.competitor and info.competitor <= info.price then
        target = info.competitor - math.max(1, math.floor(info.competitor * (info.undercut or 0.01)))
    elseif info.expired then
        target, stale = math.min(info.price - 1, math.floor(info.price * (1 - Logic.dropRate(info.drops, info.firstDrop)))), true
    else
        return nil
    end
    target = math.max(info.floor, target)
    if target >= info.price or (info.competitor and target > info.competitor) then
        return nil
    end
    return target, stale == true
end

-- Hanya menerima alamat webhook Discord resmi; selain itu nil
function Logic.webhookUrl(raw)
    local text = Logic.trim(raw):gsub("%?.*$", ""):gsub("/+$", "")
    local host, path = text:match("^https://([%w%.]+)/api/(.+)$")
    if not host or not ({
        ["discord.com"] = true, ["discordapp.com"] = true, ["ptb.discord.com"] = true, ["canary.discord.com"] = true,
    })[host] then
        return nil
    end
    local id, token = path:gsub("^v%d+/", ""):match("^webhooks/(%d+)/([%w_%-]+)$")
    if not id then
        return nil
    end
    return "https://discord.com/api/webhooks/" .. id .. "/" .. token
end

-- Fruit langka: ukuran Giant atau salah satu mutasi di daftar rare
function Logic.isRare(mutations, giant, rare)
    if (tonumber(giant) or 0) > 0 then
        return true
    end
    for _, name in ipairs(mutations) do
        if rare[name] then
            return true
        end
    end
    return false
end

function Logic.copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for key, entry in pairs(value) do
        out[key] = Logic.copy(entry)
    end
    return out
end

-- Mengganti isi tabel di tempat, supaya referensi yang sudah dipegang fitur lain tetap berlaku
function Logic.replace(into, from)
    for key in pairs(into) do
        if from[key] == nil then
            into[key] = nil
        end
    end
    for key, value in pairs(from) do
        if type(into[key]) == "table" and type(value) == "table" then
            Logic.replace(into[key], value)
        else
            into[key] = Logic.copy(value)
        end
    end
end

-- Isi trade dalam satu baris: "3 fruits, 1,500 Points"
function Logic.contents(fruits, points, choco)
    local parts = {}
    if fruits > 0 then
        table.insert(parts, fruits .. (fruits == 1 and " fruit" or " fruits"))
    end
    if points > 0 then
        table.insert(parts, Logic.format(points) .. " Points")
    end
    if choco > 0 then
        table.insert(parts, Logic.format(choco) .. " Choco")
    end
    return #parts > 0 and table.concat(parts, ", ") or "Nothing"
end

-- Tanda tangan isi satu sisi trade, dipakai untuk mendeteksi perubahan
function Logic.sideSignature(side)
    side = type(side) == "table" and side or {}
    local parts = {}
    for _, pet in ipairs(side.pets or {}) do
        table.insert(parts, "p" .. tostring(pet.Id))
    end
    for _, egg in ipairs(side.eggs or {}) do
        table.insert(parts, "e" .. tostring(egg.Id))
    end
    for _, fruit in ipairs(side.fruits or {}) do
        table.insert(parts, "f" .. tostring(fruit.Fruit) .. ":" .. tostring(fruit.Mutation) .. ":" .. tostring(fruit.Giant))
    end
    table.sort(parts)
    table.insert(parts, "P" .. tostring(tonumber(side.points) or 0))
    table.insert(parts, "C" .. tostring(tonumber(side.chocolate) or 0))
    return table.concat(parts, "|")
end

function Logic.sideCount(side)
    side = type(side) == "table" and side or {}
    return #(side.pets or {}) + #(side.eggs or {}) + #(side.fruits or {})
end

function Logic.sideEmpty(side)
    side = type(side) == "table" and side or {}
    return Logic.sideCount(side) == 0
        and (tonumber(side.points) or 0) == 0
        and (tonumber(side.chocolate) or 0) == 0
end

-- ============================================================
-- Konfigurasi (tersimpan lokal per akun, tanpa status toggle otomatis)
-- ============================================================
local function setupConfig(A)
    local FOLDER = "QUANTUMBLOXHUB"
    local path = FOLDER .. "/" .. GAME_KEY .. "-" .. tostring(LocalPlayer.UserId) .. ".json"
    local savedPath = FOLDER .. "/" .. GAME_KEY .. "-" .. tostring(LocalPlayer.UserId) .. "-saved.json"

    local cfg = {
        targetMode = "Select Player",
        targetSelected = "",
        targetManual = "",
        targetUserId = 0,
        send = {},
        points = { mode = "Amount", amount = "", keep = "" },
        choco = { mode = "Amount", amount = "", keep = "" },
        trade = { types = {}, mutations = {}, match = "Exact", quantity = "1", custom = "" },
        sell = { keepTypes = {}, keepMutations = {}, lowest = MARKET_MIN_PRICE, dropAfter = 30, walk = false, fast = false },
        delete = { types = {}, mutations = {}, match = "Exact", protect = true },
        webhook = { enabled = true, url = "" },
        autoReady = true,
        resume = false,
        active = { sell = false, accept = false },
        tradeTimeout = 60,
        antiAfk = false,
        barX = 0,
        barY = 8,
    }
    local defaults = Logic.copy(cfg)

    local function merge(into, from)
        for key, value in pairs(from) do
            local current = into[key]
            if type(current) == "table" and type(value) == "table" and next(current) ~= nil then
                merge(current, value)
            elseif current == nil or type(current) == type(value) then
                into[key] = value
            end
        end
    end

    local function readJson(file)
        if type(isfile) ~= "function" or type(readfile) ~= "function" then
            return nil
        end
        local ok, data = pcall(function()
            return isfile(file) and HttpService:JSONDecode(readfile(file)) or nil
        end)
        return ok and type(data) == "table" and data or nil
    end
    local function writeJson(file, data)
        if type(writefile) ~= "function" then
            return false
        end
        return (pcall(function()
            if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder(FOLDER) then
                makefolder(FOLDER)
            end
            writefile(file, HttpService:JSONEncode(data))
        end))
    end

    local stored = readJson(path)
    if stored then
        pcall(merge, cfg, stored)
    end

    local dirty = false
    function A.save()
        dirty = true
    end

    local function flush()
        if dirty then
            dirty = false
            A.saveFailed = not writeJson(path, cfg)
        end
    end

    A.STATE.onCleanup(flush)
    A.STATE.spawn(function()
        while A.STATE.alive() do
            task.wait(1)
            flush()
        end
    end)

    A.cfg = cfg

    -- ---------- Save / Load / Reset ----------
    -- Pengaturan aktif selalu tersimpan otomatis. "Save Config" menyimpan satu salinan terpisah
    -- yang bisa dimuat kembali. Webhook, posisi bar, dan status aktif tidak ikut disalin.
    local PRIVATE = { "webhook", "barX", "barY", "active" }
    A.binds = {}
    function A.bind(apply)
        table.insert(A.binds, apply)
    end

    local slot = readJson(savedPath)
    A.savedAt = slot and type(slot.config) == "table" and tonumber(slot.savedAt) or nil

    local function apply(data)
        A.stopFeatures()
        for _, key in ipairs(PRIVATE) do
            data[key] = Logic.copy(cfg[key])
        end
        Logic.replace(cfg, data)
        cfg.sell.version = 2
        for _, refresh in ipairs(A.binds) do
            local ok, err = pcall(refresh)
            if not ok then
                A.fail("Config: " .. tostring(err))
            end
        end
        A.save()
    end

    function A.saveConfig()
        local config = Logic.copy(cfg)
        for _, key in ipairs(PRIVATE) do
            config[key] = nil
        end
        local now = os.time()
        if not writeJson(savedPath, { savedAt = now, config = config }) then
            return false
        end
        A.savedAt = now
        return true
    end
    function A.loadConfig()
        local found = readJson(savedPath)
        if not found or type(found.config) ~= "table" then
            return false
        end
        local data = Logic.copy(defaults)
        merge(data, found.config)
        apply(data)
        return true
    end
    function A.resetConfig()
        apply(Logic.copy(defaults))
    end
end

-- ============================================================
-- Data game: saldo, inventory, filter, target
-- ============================================================
local function setupData(A)
    local STATE, cfg = A.STATE, A.cfg

    -- Jalankan fungsi milik game di thread terpisah agar identity thread script tidak turun.
    function A.isolated(timeout, fn, ...)
        local args = table.pack(...)
        local done, ok, result = false, false, nil
        task.spawn(function()
            ok, result = pcall(fn, table.unpack(args, 1, args.n))
            done = true
        end)
        local deadline = os.clock() + timeout
        while not done and os.clock() < deadline do
            task.wait()
        end
        if not done then
            return false, "Timeout", true
        end
        return ok, result, false
    end

    local EggGame = ReplicatedStorage:WaitForChild("EggGame", 15)
    local Remotes = EggGame and EggGame:WaitForChild("Remotes", 15)
    A.TradeRemote = Remotes and Remotes:WaitForChild("Trade", 10)
    A.MarketRemote = Remotes and Remotes:WaitForChild("Market", 10)

    A.fruits = table.clone(FALLBACK_FRUITS)
    A.codes = table.clone(FALLBACK_CODES)
    A.marketFruits = {}

    -- Baca Config game supaya fruit dan mutasi baru dari update langsung dikenali
    local configModule = EggGame and EggGame:FindFirstChild("Config")
    if configModule then
        local ok, found = A.isolated(5, function()
            local config = require(configModule)
            local names, codes = {}, {}
            for key, info in pairs(config.Fruits or {}) do
                local name = type(info) == "table" and info.Name or key
                if type(name) == "string" and name ~= "Meteor Fruit" then
                    table.insert(names, name)
                end
            end
            for key, info in pairs(config.Mutations or {}) do
                if type(info) == "table" and type(info.MarketCode) == "string" then
                    local name = type(info.Name) == "string" and info.Name or key
                    if type(name) == "string" and name ~= "Normal" then
                        codes[name] = info.MarketCode
                    end
                end
            end
            return { names = names, codes = codes }
        end)
        if ok and type(found) == "table" then
            local known = {}
            for _, name in ipairs(A.fruits) do
                known[name] = true
            end
            for _, name in ipairs(found.names) do
                if not known[name] then
                    known[name] = true
                    table.insert(A.fruits, name)
                end
            end
            for name, code in pairs(found.codes) do
                A.codes[name] = code
            end
        end
    end
    for _, name in ipairs(A.fruits) do
        A.marketFruits[name] = true
    end

    A.mutationNames = {}
    for name in pairs(A.codes) do
        table.insert(A.mutationNames, name)
    end
    table.sort(A.mutationNames)
    table.insert(A.mutationNames, 1, NO_MUTATION)

    function A.balance(currency)
        return tonumber(LocalPlayer:GetAttribute(currency == "choco" and "Chocolate" or "TimePoints")) or 0
    end

    -- Catatan setiap perubahan saldo, dipakai untuk memastikan currency benar-benar terkirim
    A.deltas = { points = {}, choco = {} }
    for currency, attribute in pairs({ points = "TimePoints", choco = "Chocolate" }) do
        local last = A.balance(currency)
        STATE.connect(LocalPlayer:GetAttributeChangedSignal(attribute), function()
            local now = A.balance(currency)
            local list = A.deltas[currency]
            table.insert(list, { t = os.clock(), d = now - last })
            last = now
            if #list > 400 then
                table.remove(list, 1)
            end
        end)
    end

    function A.sawDelta(currency, since, expected)
        local slack = math.max(2, math.ceil(math.abs(expected) * 0.02))
        for _, entry in ipairs(A.deltas[currency]) do
            if entry.t >= since and (entry.d < 0) == (expected < 0) and math.abs(entry.d - expected) <= slack then
                return true
            end
        end
        return false
    end

    -- Kunci per Uid agar Auto Trade dan Auto Sell tidak memproses fruit yang sama
    A.locks = {}
    function A.lock(uid, owner, seconds)
        A.locks[uid] = { owner = owner, untilTime = os.clock() + (seconds or 120) }
    end
    function A.unlock(uid, owner)
        local lock = A.locks[uid]
        if lock and lock.owner == owner then
            A.locks[uid] = nil
        end
    end
    function A.lockedByOther(uid, owner)
        local lock = A.locks[uid]
        if not lock then
            return false
        end
        if os.clock() > lock.untilTime then
            A.locks[uid] = nil
            return false
        end
        return lock.owner ~= owner
    end

    function A.describe(tool)
        if typeof(tool) ~= "Instance" or not tool:IsA("Tool") then
            return nil
        end
        local fruit, uid = tool:GetAttribute("Fruit"), tool:GetAttribute("Uid")
        if type(fruit) ~= "string" or uid == nil then
            return nil
        end
        return {
            tool = tool,
            uid = tostring(uid),
            fruit = fruit,
            mutations = Logic.splitMutations(tool:GetAttribute("Mutation")),
            giant = tonumber(tool:GetAttribute("Giant")) or 0,
            secured = tool:GetAttribute("Secured") == true,
            locked = tool:GetAttribute("Locked") == true,
            quest = tool:GetAttribute("GiantEggId") ~= nil,
        }
    end

    -- Set Uid yang masih dimiliki (Backpack + yang sedang dipegang)
    function A.ownedUids()
        local owned = {}
        local containers = {}
        table.insert(containers, LocalPlayer:FindFirstChildOfClass("Backpack"))
        table.insert(containers, LocalPlayer.Character)
        for _, container in ipairs(containers) do
            for _, child in ipairs(container:GetChildren()) do
                local uid = child:IsA("Tool") and child:GetAttribute("Uid")
                if uid ~= nil and uid ~= false then
                    owned[tostring(uid)] = child
                end
            end
        end
        return owned
    end

    function A.usable(item, filter, owner)
        return item ~= nil
            and item.secured and not item.locked and not item.quest
            and item.fruit ~= "Meteor Fruit"
            and Logic.matches(item.fruit, item.mutations, filter)
            and not A.lockedByOther(item.uid, owner)
    end

    -- Hanya Backpack: fruit yang sedang dipegang (equipped) selalu dilewati
    function A.collect(filter, owner)
        local list = {}
        local backpack = LocalPlayer:FindFirstChildOfClass("Backpack")
        if backpack then
            for _, tool in ipairs(backpack:GetChildren()) do
                local item = A.describe(tool)
                if item and A.usable(item, filter, owner) then
                    table.insert(list, item)
                end
            end
        end
        table.sort(list, function(a, b)
            local ka = Logic.comboLabel(a.fruit, a.mutations, a.giant)
            local kb = Logic.comboLabel(b.fruit, b.mutations, b.giant)
            if ka == kb then
                return a.uid < b.uid
            end
            return ka < kb
        end)
        return list
    end

    local function toSet(list)
        local set = {}
        for _, name in ipairs(list or {}) do
            set[name] = true
        end
        return set
    end
    function A.filterOf(section)
        return { types = toSet(section.types), mutations = toSet(section.mutations), mode = section.match }
    end
    function A.filterEmpty(section)
        return #section.types == 0 or #section.mutations == 0
    end

    -- Fruit yang ada di inventory tetapi tidak ada di Config (contoh: Sugarplum) tetap bisa di-trade
    A.tradeFruits = table.clone(A.fruits)
    local listed = toSet(A.tradeFruits)
    local backpack = LocalPlayer:FindFirstChildOfClass("Backpack")
    for _, tool in ipairs(backpack and backpack:GetChildren() or {}) do
        local item = A.describe(tool)
        if item and not listed[item.fruit] and item.fruit ~= "Meteor Fruit" then
            listed[item.fruit] = true
            table.insert(A.tradeFruits, item.fruit)
        end
    end
    for _, name in ipairs({ "Sugarplum" }) do
        if not listed[name] then
            table.insert(A.tradeFruits, name)
        end
    end
    table.sort(A.tradeFruits)
    table.sort(A.fruits)

    -- ---------- Target ----------
    function A.targetName()
        return Logic.trim(cfg.targetMode == "Manual Input" and cfg.targetManual or cfg.targetSelected)
    end

    -- Mengembalikan player, status. Username dicocokkan persis tanpa membedakan huruf besar/kecil.
    function A.resolveTarget()
        local name = A.targetName()
        if name == "" then
            return nil, "No target selected"
        end
        if name:lower() == LocalPlayer.Name:lower() then
            return nil, "Target cannot be your own account"
        end
        local saved = cfg.targetUserId
        if saved ~= 0 then
            local player = Players:GetPlayerByUserId(saved)
            if player then
                return player, "In server"
            end
            return nil, "Waiting for " .. name .. " to join this server"
        end
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and player.Name:lower() == name:lower() then
                cfg.targetUserId = player.UserId
                A.save()
                return player, "In server"
            end
        end
        return nil, "Waiting for " .. name .. " to join this server"
    end

    function A.setTarget(mode, name)
        local before = A.targetName():lower()
        if mode then
            cfg.targetMode = mode
        end
        if name then
            if cfg.targetMode == "Manual Input" then
                cfg.targetManual = Logic.trim(name)
            else
                cfg.targetSelected = Logic.trim(name)
            end
        end
        if A.targetName():lower() ~= before then
            cfg.targetUserId = 0
        end
        A.save()
    end

    -- ---------- Syarat trade ----------
    local zones = nil
    local zonesModule = EggGame and EggGame:FindFirstChild("Zones")
    if zonesModule then
        local ok, loaded = A.isolated(5, require, zonesModule)
        zones = ok and type(loaded) == "table" and loaded or nil
    end

    function A.rootOf(player)
        local character = player and player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        return root and root:IsA("BasePart") and root or nil
    end

    function A.canTrade(player)
        local who = player == LocalPlayer and "You are" or "Target is"
        local root = A.rootOf(player)
        if not root then
            -- StreamingEnabled: karakter yang jauh bisa tidak dimuat di client ini
            return false, player == LocalPlayer and "You are not spawned" or "Target is too far away or not spawned"
        end
        if player:GetAttribute("TutorialStep") ~= nil then
            return false, who .. " still in the tutorial"
        end
        if player:GetAttribute("CarriedFruit") ~= nil then
            return false, who .. " carrying a fruit"
        end
        if zones and type(zones.isPvP) == "function" then
            local ok, inside = A.isolated(1, zones.isPvP, root.Position)
            if ok and inside then
                return false, who .. " inside the tree zone"
            end
        end
        return true
    end

    function A.distanceTo(player)
        local mine, theirs = A.rootOf(LocalPlayer), A.rootOf(player)
        return mine and theirs and (mine.Position - theirs.Position).Magnitude or math.huge
    end
end

-- ============================================================
-- Sesi trade: menerima state dari server
-- ============================================================
local function setupSession(A)
    local STATE = A.STATE

    A.session = nil
    A.closedSessions = 0
    A.incoming = nil
    A.role = nil
    A.tradeStatus = "Idle"
    A.acceptStatus = "Idle"
    A.lastError = "None"
    A.stats = { points = 0, choco = 0, fruits = 0, trades = 0, received = 0, batch = 0, batches = 0,
        gotPoints = 0, gotChoco = 0, gotFruits = 0 }

    -- Riwayat singkat sesi ini (terbaru di atas) untuk daftar di UI
    A.history = { sent = {}, received = {}, deleted = {} }
    function A.log(kind, title, note, value)
        local list = A.history[kind]
        table.insert(list, 1, { title = title, note = note, value = value, tag = os.date("%H:%M") })
        list[7] = nil
    end
    function A.playerName(userId)
        local player = tonumber(userId) and Players:GetPlayerByUserId(tonumber(userId) :: number)
        return player and player.Name or A.targetName()
    end

    function A.fail(message)
        A.lastError = tostring(message)
        A.lastErrorAt = os.clock()
    end

    function A.fire(...)
        if A.TradeRemote then
            A.TradeRemote:FireServer(...)
        end
    end

    if not A.TradeRemote then
        A.fail("Trade remote not found")
        return
    end

    STATE.connect(A.TradeRemote.OnClientEvent, function(kind, data, extra)
        if kind == "state" and type(data) == "table" then
            local session = A.session
            if not session or session.partner ~= data.partner then
                session = { partner = data.partner, started = os.clock(), changed = os.clock(), countdownSeen = false }
                A.session = session
            end
            local signature = Logic.sideSignature(data.mine) .. "//" .. Logic.sideSignature(data.theirs)
            if signature ~= session.signature then
                session.signature = signature
                session.changed = os.clock()
            end
            session.state = data
            session.mine = data.mine
            session.theirs = data.theirs
            if data.countdown ~= nil then
                session.countdownSeen = true
            end
            A.incoming = nil
        elseif kind == "requested" then
            A.incoming = { userId = tonumber(data), expires = os.clock() + (tonumber(extra) or TRADE_REQUEST_SECONDS) }
        elseif kind == "closed" then
            local session = A.session
            if session then
                session.closed = os.clock()
            end
            A.session = nil
            A.incoming = nil
            A.closedSessions = A.closedSessions + 1
        end
    end)

    STATE.onCleanup(function()
        -- Jangan tinggalkan trade yang dibuat script saat script dihentikan
        if A.session and (A.role == "send" or A.session.readiedByScript) then
            A.fire("cancel")
        end
    end)
end

-- ============================================================
-- Auto Trade (mengirim)
-- ============================================================
local function setupSender(A)
    local STATE, cfg = A.STATE, A.cfg

    A.jobs = {}
    A.tokens = { points = 0, choco = 0, fruits = 0 }
    A.caps = { points = math.huge, choco = math.huge }
    A.toggles = A.toggles or {}
    local workerRunning = false

    local function active(job)
        return job ~= nil and A.jobs[job.kind] == job and A.tokens[job.kind] == job.token
    end

    local function anyJob()
        return next(A.jobs) ~= nil
    end

    function A.stopJob(kind, message, isError)
        A.tokens[kind] = A.tokens[kind] + 1
        A.jobs[kind] = nil
        if message then
            A.tradeStatus = LABELS[kind] .. ": " .. message
            if isError then
                A.fail(LABELS[kind] .. ": " .. message)
            end
            STATE.notify("Auto Trade", LABELS[kind] .. ": " .. message, 4)
        end
        if not anyJob() then
            A.switchOff("trade", function() return not anyJob() end)
        end
    end

    local function stopAll(message, isError)
        for _, kind in ipairs(SEND_KINDS) do
            if A.jobs[kind] then
                A.stopJob(kind, message, isError)
            end
        end
    end

    -- Mematikan tampilan toggle tanpa memanggil callback-nya
    function A.switchOff(name, condition)
        task.delay(0.15, function()
            local toggle = A.toggles[name]
            if toggle and STATE.alive() and (not condition or condition()) then
                pcall(function() toggle:Set(false, false) end)
            end
        end)
    end

    local function keepAmount(kind)
        if Logic.trim(cfg[kind].keep) == "" then
            return 0
        end
        local value, why = Logic.parseAmount(cfg[kind].keep, true)
        if not value then
            return nil, "Keep Minimum: " .. why
        end
        return value
    end

    -- Memvalidasi input dan mengembalikan jumlah total yang akan dikirim
    function A.planCurrency(kind)
        local keep, why = keepAmount(kind)
        if not keep then
            return nil, why
        end
        local balance = A.balance(kind)
        if cfg[kind].mode == "All" then
            local total = math.floor(balance - keep)
            if total <= 0 then
                return nil, "Nothing to send above Keep Minimum"
            end
            return total, nil, keep
        end
        local total, bad = Logic.parseAmount(cfg[kind].amount)
        if not total then
            return nil, bad
        end
        if balance - keep < total then
            return nil, string.format("Insufficient balance (%s available, %s requested)",
                Logic.format(math.max(0, balance - keep)), Logic.format(total))
        end
        return total, nil, keep
    end

    function A.planFruits()
        if #cfg.trade.types == 0 then
            return nil, "Select at least one Fruit Type"
        end
        if #cfg.trade.mutations == 0 then
            return nil, "Select at least one Mutation"
        end
        local available = #A.collect(A.filterOf(cfg.trade), "trade")
        if available == 0 then
            return nil, "No matching fruits"
        end
        if cfg.trade.quantity == "All" then
            return available
        end
        local wanted = 1
        if cfg.trade.quantity == "Custom" then
            local value, bad = Logic.parseAmount(cfg.trade.custom)
            if not value then
                return nil, bad
            end
            wanted = value
        end
        if available < wanted then
            return nil, string.format("Only %d matching fruits, %d requested", available, wanted)
        end
        return wanted
    end

    -- ---------- Batch ----------
    local function buildBatch()
        local batch = { points = 0, choco = 0, fruits = {}, jobs = {} }
        for _, kind in ipairs({ "points", "choco" }) do
            local job = A.jobs[kind]
            if job then
                local amount = math.min(job.total - job.sent, A.caps[kind])
                if A.balance(kind) - job.keep < amount then
                    A.stopJob(kind, "Insufficient balance", true)
                else
                    batch[kind] = amount
                    batch.jobs[kind] = job
                end
            end
        end
        local job = A.jobs.fruits
        if job then
            local list = A.collect(A.filterOf(cfg.trade), "trade")
            local need = math.min(TRADE_MAX_ITEMS, job.total - job.sent)
            if #list < need then
                if job.all and #list == 0 then
                    A.stopJob("fruits", "Finished, " .. job.sent .. " fruits sent")
                elseif not job.all then
                    A.stopJob("fruits", string.format("Not enough matching fruits (%d of %d sent)", job.sent, job.total), true)
                end
            end
            if A.jobs.fruits then
                for index = 1, math.min(need, #list) do
                    table.insert(batch.fruits, list[index])
                end
                batch.jobs.fruits = job
            end
        end
        if batch.points == 0 and batch.choco == 0 and #batch.fruits == 0 then
            return nil
        end
        return batch
    end

    local function batchAlive(batch)
        for _, job in pairs(batch.jobs) do
            if not active(job) then
                return false
            end
        end
        return STATE.alive()
    end

    local function release(batch)
        for _, item in ipairs(batch.fruits) do
            A.unlock(item.uid, "trade")
        end
    end

    local function sendOffer(batch)
        local tools = {}
        for _, item in ipairs(batch.fruits) do
            table.insert(tools, item.tool)
        end
        A.fire("offer", { pets = {}, eggs = {}, fruits = tools, points = batch.points, chocolate = batch.choco })
    end

    -- Membaca ulang sisi kita. Hasil: "ok", "wait" (belum lengkap), atau "bad" (ada isi di luar rencana)
    local function checkMine(batch, mine)
        mine = type(mine) == "table" and mine or {}
        if #(mine.pets or {}) > 0 or #(mine.eggs or {}) > 0 then
            return "bad", "Unexpected pet or egg in the trade"
        end
        local expected = {}
        for _, item in ipairs(batch.fruits) do
            expected[item.tool] = item
        end
        local filter = A.filterOf(cfg.trade)
        local count = 0
        for _, entry in ipairs(mine.fruits or {}) do
            local item = entry.Tool and expected[entry.Tool]
            if not item then
                return "bad", "Unexpected fruit in the trade"
            end
            local live = A.describe(entry.Tool)
            if not live or live.uid ~= item.uid or not A.usable(live, filter, "trade")
                or entry.Fruit ~= item.fruit
                or table.concat(Logic.splitMutations(entry.Mutation), "+") ~= table.concat(item.mutations, "+") then
                return "bad", "A fruit no longer matches the filter"
            end
            count = count + 1
        end
        local points, choco = tonumber(mine.points) or 0, tonumber(mine.chocolate) or 0
        if points > batch.points or choco > batch.choco then
            return "bad", "Currency amount is higher than planned"
        end
        if count == #batch.fruits and points == batch.points and choco == batch.choco then
            return "ok"
        end
        return "wait", string.format("%d/%d fruits, %s Points, %s Choco in trade", count, #batch.fruits,
            Logic.format(points), Logic.format(choco)), { count = count, points = points, choco = choco }
    end

    -- Memastikan hasil dari inventory/saldo: "sent", "none", atau "partial"
    local function verify(batch, session)
        local theirs = session.theirs or {}
        local gain = { points = tonumber(theirs.points) or 0, choco = tonumber(theirs.chocolate) or 0 }
        local deadline = os.clock() + (session.countdownSeen and 12 or 2)
        local gone, paid, needed = 0, 0, 0
        local completeSince = nil
        repeat
            local owned = A.ownedUids()
            gone, paid, needed = 0, 0, 0
            for _, item in ipairs(batch.fruits) do
                if not owned[item.uid] then
                    gone = gone + 1
                end
            end
            for _, kind in ipairs({ "points", "choco" }) do
                if batch[kind] > 0 then
                    needed = needed + 1
                    local net = gain[kind] - batch[kind]
                    if A.sawDelta(kind, session.started, -batch[kind])
                        or (net ~= 0 and A.sawDelta(kind, session.started, net)) then
                        paid = paid + 1
                    end
                end
            end
            -- Harus bertahan 1 detik agar respawn (Backpack kosong sesaat) tidak dihitung terkirim
            if gone == #batch.fruits and paid == needed and session.countdownSeen
                and A.rootOf(LocalPlayer) and LocalPlayer:FindFirstChildOfClass("Backpack") then
                completeSince = completeSince or os.clock()
                if os.clock() - completeSince >= 1 then
                    return "sent"
                end
            else
                completeSince = nil
            end
            task.wait(0.25)
        until os.clock() > deadline or not STATE.alive()
        if gone == 0 and paid == 0 then
            return "none"
        end
        return "partial"
    end

    local function commit(batch)
        A.log("sent", Logic.contents(#batch.fruits, batch.points, batch.choco), "To " .. A.targetName(), "Sent")
        A.stats.trades = A.stats.trades + 1
        A.stats.points = A.stats.points + batch.points
        A.stats.choco = A.stats.choco + batch.choco
        A.stats.fruits = A.stats.fruits + #batch.fruits
        A.stats.batch = A.stats.batch + 1
        for kind, job in pairs(batch.jobs) do
            job.sent = job.sent + (kind == "fruits" and #batch.fruits or batch[kind])
            if active(job) and job.sent >= job.total then
                A.stopJob(kind, "Finished, " .. Logic.format(job.sent) .. " sent")
            end
        end
        if not anyJob() then
            A.tradeStatus = "Finished"
        end
    end

    -- Menjalankan satu trade yang sudah terbuka. Hasil: "sent", "none", "partial"
    local function runTrade(batch, session)
        local lastOffer, lastReady, cancelled = -math.huge, -math.huge, false
        local shortSince = nil
        local function cancel(reason)
            if not cancelled then
                cancelled = true
                A.fail(reason)
            end
            A.fire("cancel")
        end
        while A.session == session and STATE.alive() do
            local state = session.state
            if cancelled then
                A.fire("cancel")
                task.wait(1)
            elseif not batchAlive(batch) then
                cancel("Auto Trade was turned off, trade cancelled")
            elseif cfg.targetUserId ~= session.partner then
                cancel("Target was changed, trade cancelled")
            elseif os.clock() - session.changed > cfg.tradeTimeout then
                cancel("Trade timed out and was cancelled")
            else
                local result, why, seen = checkMine(batch, state.mine)
                if result == "bad" then
                    cancel(why)
                elseif state.countdown ~= nil then
                    if result ~= "ok" then
                        cancel("Trade contents changed during the countdown")
                    else
                        A.tradeStatus = "Countdown running, contents verified"
                    end
                elseif result == "wait" then
                    A.tradeStatus = "Filling trade: " .. tostring(why)
                    if state.readyMine then
                        A.fire("ready", false)
                    end
                    if os.clock() - lastOffer > 2 then
                        lastOffer = os.clock()
                        sendOffer(batch)
                    end
                    -- Server menahan nominal lebih rendah: pakai nilai itu sebagai batas per trade
                    local short = seen and seen.count == #batch.fruits
                        and (batch.points == 0 or seen.points > 0) and (batch.choco == 0 or seen.choco > 0)
                    shortSince = short and (shortSince or os.clock()) or nil
                    if shortSince and os.clock() - shortSince > 4 then
                        if seen.points < batch.points then
                            A.caps.points = seen.points
                            batch.points = seen.points
                        end
                        if seen.choco < batch.choco then
                            A.caps.choco = seen.choco
                            batch.choco = seen.choco
                        end
                        shortSince = nil
                    end
                else
                    shortSince = nil
                    if state.readyMine then
                        A.tradeStatus = "Ready, waiting for the target"
                    elseif os.clock() - lastReady > 1.5 and os.clock() - session.changed > 0.6 then
                        lastReady = os.clock()
                        A.fire("ready", true, { points = batch.points, chocolate = batch.choco })
                    end
                end
            end
            task.wait(0.1)
        end
        if not STATE.alive() then
            return "none"
        end
        A.tradeStatus = "Checking inventory and balance"
        return verify(batch, session)
    end

    local function waitWhile(seconds, status)
        local deadline = os.clock() + seconds
        while os.clock() < deadline and anyJob() and STATE.alive() do
            A.tradeStatus = status .. " (" .. math.ceil(deadline - os.clock()) .. "s)"
            task.wait(0.25)
        end
    end

    local function gate()
        local target, status = A.resolveTarget()
        if not target then
            return nil, status
        end
        if A.session then
            return nil, "Waiting for the current trade to close"
        end
        if A.marketBusy then
            return nil, "Waiting for Auto Sell to finish"
        end
        local ok, why = A.canTrade(LocalPlayer)
        if ok then
            ok, why = A.canTrade(target)
        end
        if not ok then
            return nil, why
        end
        local distance = A.distanceTo(target)
        if distance > TRADE_DISTANCE then
            return nil, string.format("Move closer to target (%d studs, need %d)", math.floor(distance + 0.5), TRADE_DISTANCE)
        end
        return target
    end

    -- Mengirim permintaan dan menunggu trade terbuka dengan target yang sama
    local function openTrade(target, batch)
        local userId = target.UserId
        A.fire("request", userId)
        local deadline = os.clock() + TRADE_REQUEST_SECONDS + 1
        while os.clock() < deadline and STATE.alive() do
            local session = A.session
            if session then
                if session.partner == userId then
                    return session
                end
                return nil, "Another trade was opened"
            end
            if not batchAlive(batch) then
                return nil, "Stopped"
            end
            if not Players:GetPlayerByUserId(userId) then
                return nil, "Target left the server"
            end
            A.tradeStatus = "Request sent, waiting for the target"
            task.wait(0.1)
        end
        return nil, "Request was not accepted"
    end

    local function worker()
        local failures = 0
        while anyJob() and STATE.alive() do
            local target, why = gate()
            if not target then
                A.tradeStatus = why
                task.wait(0.5)
            else
                local batch = buildBatch()
                if not batch then
                    task.wait(0.3)
                else
                    for _, item in ipairs(batch.fruits) do
                        A.lock(item.uid, "trade", 180)
                    end
                    A.role = "send"
                    local session, reason = openTrade(target, batch)
                    local result = "none"
                    if session then
                        task.wait(TRADE_OFFER_GAP)
                        result = runTrade(batch, session)
                    end
                    A.role = nil
                    release(batch)
                    if result == "sent" then
                        failures = 0
                        commit(batch)
                        waitWhile(3, "Next batch")
                    elseif result == "partial" then
                        -- Jangan ulangi: bisa berakibat kirim dua kali
                        stopAll("Result could not be verified, check your inventory", true)
                    elseif anyJob() then
                        failures = failures + 1
                        if reason and reason ~= "Stopped" then
                            A.fail(reason)
                        end
                        waitWhile(math.min(60, 4 * 2 ^ math.min(failures - 1, 4)), "Not completed, retrying")
                    end
                end
            end
        end
    end

    -- Jenis yang dipilih di "What to Send", dalam urutan tetap
    function A.sendKinds()
        local chosen, kinds = {}, {}
        for _, name in ipairs(cfg.send) do
            chosen[name] = true
        end
        for _, kind in ipairs(SEND_KINDS) do
            if chosen[LABELS[kind]] then
                table.insert(kinds, kind)
            end
        end
        return kinds
    end

    function A.stopTrade()
        if anyJob() then
            stopAll()
            A.tradeStatus = "Stopped"
        end
    end

    -- Satu toggle untuk semua: tidak ada yang mulai jika salah satu pilihan belum benar
    function A.startTrade()
        if anyJob() then
            return
        end
        local function refuse(why)
            A.tradeStatus = "Not started"
            A.fail(why)
            STATE.notify("Auto Trade", why, 4)
            A.switchOff("trade", function() return not anyJob() end)
        end
        local kinds, plans = A.sendKinds(), {}
        if not A.TradeRemote then
            refuse("Trade remote not found")
            return
        elseif A.targetName() == "" then
            refuse("Select a target player first")
            return
        elseif #kinds == 0 then
            refuse("Choose what to send first")
            return
        end
        for _, kind in ipairs(kinds) do
            local total, why, keep
            if kind == "fruits" then
                total, why = A.planFruits()
            else
                total, why, keep = A.planCurrency(kind)
            end
            if not total then
                refuse(LABELS[kind] .. ": " .. tostring(why))
                return
            end
            plans[kind] = { total = total, keep = keep or 0 }
        end
        A.stats.batch, A.stats.batches = 0, 1
        A.tradeStatus = "Starting"
        for kind, plan in pairs(plans) do
            A.tokens[kind] = A.tokens[kind] + 1
            A.jobs[kind] = {
                kind = kind, token = A.tokens[kind], total = plan.total, sent = 0, keep = plan.keep,
                all = kind == "fruits" and cfg.trade.quantity == "All",
            }
            if kind == "fruits" then
                A.stats.batches = math.max(1, math.ceil(plan.total / TRADE_MAX_ITEMS))
            end
        end
        if not workerRunning then
            workerRunning = true
            STATE.spawn(function()
                local ok, err = pcall(worker)
                workerRunning = false
                A.role = nil
                if not ok then
                    A.fail(err)
                    stopAll("Stopped by an internal error", true)
                elseif not anyJob() and not A.tradeStatus:find("Finished", 1, true) then
                    A.tradeStatus = "Idle"
                end
            end)
        end
    end
end

-- ============================================================
-- Auto Accept, Auto Ready, Auto Confirm (hanya menerima)
-- ============================================================
local function setupReceiver(A)
    local STATE, cfg = A.STATE, A.cfg
    A.accept = { request = false, ready = false }
    local accept = A.accept

    -- Satu toggle: terima permintaan, dan Ready sendiri jika Auto Ready menyala.
    -- Game tidak punya tombol Confirm; Ready langsung memulai hitung mundur 5 detik.
    function A.setAccept(on)
        accept.request = on == true
        accept.ready = accept.request and cfg.autoReady == true
    end

    local function targetId()
        local player = A.resolveTarget()
        return player and player.UserId or nil
    end

    -- Memastikan fruit/currency yang ditawarkan benar-benar masuk
    local function verifyReceived(session, before)
        local theirs = session.theirs or {}
        local fruits = #(theirs.fruits or {})
        local points, choco = tonumber(theirs.points) or 0, tonumber(theirs.chocolate) or 0
        local deadline = os.clock() + 12
        repeat
            local added = 0
            for uid in pairs(A.ownedUids()) do
                if not before[uid] then
                    added = added + 1
                end
            end
            if added >= fruits
                and (points == 0 or A.sawDelta("points", session.started, points))
                and (choco == 0 or A.sawDelta("choco", session.started, choco)) then
                A.stats.received = A.stats.received + 1
                A.stats.gotFruits = A.stats.gotFruits + fruits
                A.stats.gotPoints = A.stats.gotPoints + points
                A.stats.gotChoco = A.stats.gotChoco + choco
                A.log("received", Logic.contents(fruits, points, choco), "From " .. A.playerName(session.partner), "Received")
                A.acceptStatus = string.format("Received %d fruits, %s Points, %s Choco", fruits, Logic.format(points), Logic.format(choco))
                return
            end
            task.wait(0.25)
        until os.clock() > deadline or not STATE.alive()
        A.fail("Trade closed but the received items could not be verified")
    end

    local current, readySignature, lastReady, before = nil, nil, 0, nil

    local function cancelTrade(session, message)
        if os.clock() - (session.lastCancel or 0) > 0.5 then
            session.lastCancel = os.clock()
            session.cancelledByScript = true
            A.fail(message)
            A.acceptStatus = "Cancelling the trade"
            A.fire("cancel")
        end
    end

    local function tickTrade(session, isTarget)
        if session ~= current then
            current, readySignature, lastReady = session, nil, 0
            before = A.ownedUids()
        end
        local state = session.state
        local mineEmpty = Logic.sideEmpty(state.mine)

        if session.readiedByScript then
            local changed = session.signature ~= readySignature
            local disabled = not (accept.ready and isTarget)
            if changed or disabled or not mineEmpty then
                if state.countdown ~= nil then
                    cancelTrade(session, disabled and "Auto Accept was turned off or the target changed, trade cancelled"
                        or "Trade contents changed during the countdown, trade cancelled")
                else
                    A.fire("ready", false)
                    session.readiedByScript = false
                    session.lastRevoke = os.clock()
                end
                return
            end
        end

        -- Ready dari script sudah dicabut tetapi server masih menganggapnya aktif: jangan biarkan lolos
        if session.everReadied and not session.readiedByScript and (state.countdown ~= nil or state.readyMine) then
            if state.countdown ~= nil then
                cancelTrade(session, "Trade contents changed after Ready, trade cancelled")
                return
            end
            if os.clock() - (session.lastRevoke or 0) > 0.5 then
                session.lastRevoke = os.clock()
                A.fire("ready", false)
            end
            A.acceptStatus = "Contents changed, removing Ready"
            return
        end

        if not isTarget then
            A.acceptStatus = "This trade is not with the target, ignored"
            return
        end
        if state.countdown ~= nil then
            A.acceptStatus = session.readiedByScript and "Countdown running, contents verified" or "Countdown running, started manually"
            return
        end
        if (accept.ready or session.acceptedByScript) and os.clock() - session.changed > cfg.tradeTimeout then
            cancelTrade(session, "Incoming trade timed out and was cancelled")
            return
        end
        if not accept.ready then
            A.acceptStatus = "Trade open, press Ready yourself"
        elseif not mineEmpty then
            A.acceptStatus = "Your side is not empty, Ready is blocked"
        elseif Logic.sideEmpty(state.theirs) then
            A.acceptStatus = "Waiting for the target to add items"
        elseif state.readyMine then
            A.acceptStatus = "Ready, waiting for the target"
        else
            local stable = os.clock() - session.changed
            A.acceptStatus = "Checking the target's offer"
            if stable >= (state.readyTheirs and 0.8 or 3) and os.clock() - lastReady > 1.5 then
                lastReady = os.clock()
                readySignature = session.signature
                session.readiedByScript = true
                session.everReadied = true
                A.fire("ready", true, { points = 0, chocolate = 0 })
                A.acceptStatus = "Contents verified, Ready sent"
            end
        end
    end

    STATE.spawn(function()
        while STATE.alive() do
            task.wait(0.1)
            local enabled = accept.request or accept.ready
            local session = A.session
            local id = (enabled or current) and targetId() or nil

            if current and current ~= session then
                local finished, snapshot = current, before
                current = nil
                if finished.countdownSeen and finished.readiedByScript and not finished.cancelledByScript then
                    A.acceptStatus = "Checking received items"
                    verifyReceived(finished, snapshot)
                elseif enabled then
                    A.acceptStatus = "Trade closed without completing"
                end
            end

            if session and A.role ~= "send" then
                if session == current or (enabled and id and session.partner == id) then
                    tickTrade(session, id ~= nil and session.partner == id)
                elseif enabled then
                    A.acceptStatus = "Trade with another player is open, ignored"
                end
            elseif not session and accept.request then
                local incoming = A.incoming
                if incoming and os.clock() > incoming.expires then
                    A.incoming, incoming = nil, nil
                end
                if not id then
                    local _, status = A.resolveTarget()
                    A.acceptStatus = status
                elseif incoming and incoming.userId ~= id then
                    A.acceptStatus = "Ignored a request from a player who is not the target"
                elseif incoming and A.marketBusy then
                    A.acceptStatus = "Waiting for Auto Sell to finish"
                elseif incoming and not incoming.answered then
                    incoming.answered = true
                    A.fire("answer", id, true)
                    A.acceptStatus = "Request accepted"
                    -- Tandai trade yang terbuka dari jawaban ini agar timeout berlaku
                    STATE.spawn(function()
                        local deadline = os.clock() + 5
                        while os.clock() < deadline and STATE.alive() do
                            if A.session and A.session.partner == id then
                                A.session.acceptedByScript = true
                                return
                            end
                            task.wait(0.1)
                        end
                    end)
                elseif not incoming and A.acceptStatus == "Idle" then
                    A.acceptStatus = "Waiting for a request from the target"
                end
            elseif not enabled and not session then
                A.acceptStatus = "Idle"
            end
        end
    end)
end

-- ============================================================
-- Auto Sell Market
-- ============================================================
local function setupSeller(A)
    local STATE, cfg = A.STATE, A.cfg
    local sell = cfg.sell

    A.sellToken = 0
    A.sellOn = false
    A.marketBusy = false
    A.saleSignal = false
    A.sellStatus = "Off"
    A.sellDetail = "Turn on Auto Sell to start"
    A.listings = {}
    A.inboxCount = 0
    A.rivals = {}
    A.sellStats = { listed = 0, fees = 0, earned = 0, sold = 0, relists = 0, swaps = 0 }

    local MESSAGES = {
        Full = "All market slots are in use",
        Pending = "Market is finishing the previous action",
        Price = "Price was rejected by the market",
        Trading = "Market is blocked while a trade is open",
        Locked = "Fruit is locked",
        Later = "Market is busy, trying again shortly",
        Saving = "The game is still saving this fruit",
        Timeout = "Market did not respond",
        NoRemote = "Market is not available",
    }
    local function explain(code)
        return MESSAGES[code] or ("Market error: " .. tostring(code))
    end

    -- Filter lama (pilih yang dijual) diubah sekali menjadi daftar yang disimpan
    if sell.version ~= 2 then
        local function rest(all, picked)
            local chosen, keep = {}, {}
            for _, name in ipairs(picked) do
                chosen[name] = true
            end
            for _, name in ipairs(all) do
                if not chosen[name] then
                    table.insert(keep, name)
                end
            end
            return keep
        end
        if type(sell.types) == "table" and type(sell.mutations) == "table" and #sell.types > 0 and #sell.mutations > 0 then
            sell.keepTypes = rest(A.fruits, sell.types)
            sell.keepMutations = rest(A.mutationNames, sell.mutations)
        end
        if type(sell.minimum) == "number" then
            sell.lowest = math.max(MARKET_MIN_PRICE, sell.minimum)
        end
        for _, key in ipairs({ "types", "mutations", "match", "priceMode", "undercut", "customMinimum", "useFallback", "fallback", "minimum", "repriceCooldown" }) do
            sell[key] = nil
        end
        sell.version = 2
        A.save()
    end

    local function filter()
        local types, mutations = {}, {}
        for _, name in ipairs(sell.keepTypes) do
            types[name] = true
        end
        for _, name in ipairs(sell.keepMutations) do
            mutations[name] = true
        end
        return { keep = true, types = types, mutations = mutations }
    end
    A.sellFilter = filter
    -- Fast Sell: laku secepatnya lebih penting daripada harga, jadi Lowest Price tidak dipakai
    local function floorPrice()
        if sell.fast then
            return MARKET_MIN_PRICE
        end
        return math.max(MARKET_MIN_PRICE, tonumber(sell.lowest) or MARKET_MIN_PRICE)
    end

    -- ---------- Akses market: semua panggilan antre dan mengulang saat server sibuk ----------
    -- Game mengizinkan beberapa panggilan beruntun, lalu satu tiap 2 detik
    local tokens, refilled, nextWrite = MARKET_READ_BURST, os.clock(), 0
    local function invoke(...)
        if not A.MarketRemote then
            return { ok = false, code = "NoRemote" }
        end
        local args = table.pack(...)
        local ok, result, timedOut = A.isolated(15, function()
            return A.MarketRemote:InvokeServer(table.unpack(args, 1, args.n))
        end)
        if timedOut then
            return { ok = false, code = "Timeout" }
        end
        if not ok or type(result) ~= "table" then
            return { ok = false, code = "Error" }
        end
        return result
    end

    -- "Later" berarti server menolak tanpa memproses, jadi aman diulang (juga untuk sell/cancel).
    -- ready() diperiksa tepat sebelum dikirim, karena antrean bisa memakan beberapa detik.
    local function market(ready, action, ...)
        local writes = action == "sell" or action == "cancel" or action == "collect"
        local busy, saving = 0, 0
        while busy < 4 and saving < 14 do
            local now = os.clock()
            local slot
            if writes then
                -- Batas baca tidak berlaku untuk listing/cancel, jadi slot bisa diisi beruntun
                slot = math.max(now, nextWrite)
                nextWrite = slot + MARKET_WRITE_GAP
            else
                tokens = math.min(MARKET_READ_BURST, tokens + (now - refilled) / MARKET_READ_GAP) - 1
                refilled = now
                slot = now + math.max(0, -tokens) * MARKET_READ_GAP
            end
            while os.clock() < slot do
                task.wait(0.05)
            end
            if not STATE.alive() or (ready and not ready()) then
                return { ok = false, code = "Stopped" }
            end
            if writes then
                A.marketBusy = true
            end
            local result = invoke(action, ...)
            if writes then
                A.marketBusy = false
            end
            -- "Saving": fruit yang baru ditarik masih disimpan server beberapa detik, belum ada yang diproses
            if result.code == "Saving" then
                saving = saving + 1
                nextWrite = os.clock() + 0.7
            elseif result.code ~= "Later" then
                return result
            else
                busy = busy + 1
                if writes then
                    nextWrite = os.clock() + 1.1 * busy
                else
                    tokens = math.min(tokens, -0.6 * busy)
                end
            end
        end
        return { ok = false, code = saving >= 14 and "Saving" or "Later" }
    end

    local function labelOf(view)
        return Logic.comboLabel(tostring(view.Name), Logic.splitMutations(view.Mutation), view.Giant)
    end

    -- memo: harga terakhir per jenis. stale = harga sengaja diturunkan karena tidak laku.
    local memo, relists, coolUntil, awaiting = {}, {}, {}, {}
    local soldAt, drops, values, hotUntil = {}, {}, {}, {}
    local function isHot(label)
        return os.clock() < (hotUntil[label] or 0)
    end
    -- Jenis yang ramai cukup 1 Point lebih murah; yang sepi butuh selisih yang terasa
    local function undercut(label)
        return sell.fast and not isHot(label) and 0.03 or nil
    end
    local seenSales, startedAt = {}, nil

    local function recordSale(entry)
        local label, amount = labelOf(entry), tonumber(entry.Amount) or 0
        A.sellStats.sold = A.sellStats.sold + 1
        A.sellStats.earned = A.sellStats.earned + amount
        memo[label] = { price = sell.fast and amount or math.ceil(amount * 1.1) }
        soldAt[label], hotUntil[label] = amount, os.clock() + 1800
        relists[label], coolUntil[label], drops[label], values[label] = nil, nil, nil, nil
        if A.onSale then
            A.onSale(label, amount)
        end
    end

    function A.refreshListings()
        local result = market(nil, "mine", true)
        if not result.ok then
            return false, explain(result.code)
        end
        A.listings = type(result.listings) == "table" and result.listings or {}
        local inbox = type(result.inbox) == "table" and result.inbox or {}
        A.inboxCount = #inbox
        A.marketClock = (tonumber(result.now) or os.time()) - os.clock()
        if not startedAt then
            startedAt = tonumber(result.now) or os.time()
            -- Penjualan sebelum script jalan (terbaru lebih dulu) dipakai sebagai patokan harga
            for _, entry in ipairs(result.history or {}) do
                local label, amount = labelOf(entry), tonumber(entry.Amount)
                if entry.What == "Sold" and entry.Currency == "Points" and amount and not soldAt[label] then
                    soldAt[label] = amount
                    memo[label] = { price = sell.fast and amount or math.ceil(amount * 1.1) }
                    hotUntil[label] = os.clock() + 1800 - (startedAt - (tonumber(entry.At) or 0))
                end
            end
        end
        local counts = {}
        for _, entry in ipairs(result.history or {}) do
            if entry.What == "Sold" and entry.Currency == "Points" and (tonumber(entry.At) or 0) >= startedAt then
                local key = table.concat({ tostring(entry.At), labelOf(entry), tostring(entry.Amount) }, "|")
                counts[key] = (counts[key] or 0) + 1
                if counts[key] > (seenSales[key] or 0) then
                    seenSales[key] = counts[key]
                    recordSale(entry)
                end
            end
        end
        return true, nil, result.pending == true, inbox
    end

    -- Harga terendah untuk fruit, mutasi, dan ukuran Giant yang persis sama
    function A.lookup(fruit, mutations, giant, ready)
        local key = Logic.marketKey(mutations, giant, A.codes)
        if not key then
            return nil, "Mutation has no market code"
        end
        local result = market(ready, "offers", "Fruit", "Points", fruit, key, 1)
        if not result.ok then
            return nil, explain(result.code), result.code
        end
        local now = workspace:GetServerTimeNow()
        local found = {}
        for _, entry in ipairs(result.entries or {}) do
            local price, ends = tonumber(entry.Price), tonumber(entry.EndsAt)
            if price and price >= MARKET_MIN_PRICE and (not ends or ends > now) then
                local slot = entry.Mine and "own" or "competitor"
                found[slot] = math.min(found[slot] or math.huge, price)
            end
        end
        return found
    end

    -- Ringkasan harga satu fruit (semua mutasi dan ukuran) dalam satu panggilan
    local books = {}
    local function bookOf(fruit, ready)
        local book = books[fruit]
        if book and os.clock() - book.at < 240 then
            return book.groups
        end
        local result = market(ready, "groups", "Fruit", "Points", fruit, true)
        if not result.ok then
            return nil, explain(result.code)
        end
        local groups = type(result.groups) == "table" and result.groups or {}
        books[fruit] = { at = os.clock(), groups = groups }
        return groups
    end

    -- Perkiraan untuk fruit yang belum dijual siapa pun, dari harga nyata fruit yang nilainya di bawahnya.
    -- Setiap mutasinya harus punya harga pembanding; jika tidak, fruit tidak dijual daripada dijual terlalu murah.
    -- Hasil: harga awal, alasan, gagal (true = market sedang tidak menjawab).
    local probed = {}
    local function estimate(item, ready)
        local failure = nil
        local function priceOf(fruit, mutations, giant)
            local key = fruit .. "|" .. tostring(Logic.marketKey(mutations, giant, A.codes))
            local saved = probed[key]
            if saved and os.clock() - saved.at < 900 then
                return saved.price
            end
            local found, why, code = A.lookup(fruit, mutations, giant, ready)
            if not found and code then
                failure = why
                return nil
            end
            local price = found and (found.competitor or found.own) or nil
            probed[key] = { at = os.clock(), price = price }
            return price
        end
        -- Mutasi pada fruit ini, atau median dari fruit lain (minimal dua harga supaya tidak tertipu satu listing)
        local function mutationPrice(name)
            local price = priceOf(item.fruit, { name }, 0)
            if price or failure then
                return price
            end
            local prices, tried = {}, 0
            for _, fruit in ipairs(A.fruits) do
                if fruit ~= item.fruit and tried < 6 and #prices < 3 then
                    tried = tried + 1
                    local other = priceOf(fruit, { name }, 0)
                    if failure then
                        return nil
                    end
                    if other then
                        table.insert(prices, other)
                    end
                end
            end
            return #prices >= 2 and Logic.median(prices) or nil
        end

        local anchor = 0
        for _, name in ipairs(item.mutations) do
            local price = mutationPrice(name)
            if failure then
                return nil, failure, true
            elseif not price then
                return nil, nil, false
            end
            anchor = math.max(anchor, price)
        end
        if item.giant > 0 then
            anchor = math.max(anchor, priceOf(item.fruit, {}, item.giant) or 0)
        end
        if #item.mutations > 1 and item.giant > 0 and not failure then
            anchor = math.max(anchor, priceOf(item.fruit, item.mutations, 0) or 0)
        end
        if failure then
            return nil, failure, true
        end
        return anchor > 0 and math.floor(anchor * 1.25) or nil, nil, false
    end

    -- Harga jual terbaik satu jenis fruit. exact = wajib baca market sekarang (dipakai tepat sebelum listing).
    -- Hasil: { price, reason, at }, atau nil + alasan jika market tidak menjawab.
    local dumps = {}
    local function appraise(item, ready, exact)
        local floor = floorPrice()
        local known = values[item.label]
        if not exact then
            local key = Logic.marketKey(item.mutations, item.giant, A.codes)
            local book, why = bookOf(item.fruit, ready)
            if not book then
                return nil, why
            end
            -- Sudah pasti di bawah batas user: tidak perlu membaca harga persisnya
            local cheap = key and Logic.bookPrice(book, key)
            if cheap and cheap < floor then
                local value = { at = os.clock(), floor = floor, reason = "Some fruits wait because the market is below your Lowest Price" }
                values[item.label] = value
                return value
            end
        end
        local found, why, code = A.lookup(item.fruit, item.mutations, item.giant, ready)
        if not found and code then
            return nil, why
        end
        found = found or {}
        -- Listing sendiri bisa terlambat muncul di market, jadi harganya diambil juga dari daftar sendiri
        for _, listing in ipairs(A.listings) do
            local price = tonumber(listing.Price)
            if price and listing.Currency == "Points" and type(listing.Item) == "table" and labelOf(listing.Item) == item.label then
                found.own = math.min(found.own or math.huge, price)
            end
        end
        local value = { at = os.clock(), floor = floor }
        values[item.label] = value
        local sold = soldAt[item.label]
        if found.competitor and sold and found.competitor < sold * 0.4 then
            dumps[item.label] = dumps[item.label] or os.clock()
            if os.clock() - dumps[item.label] < (sell.fast and 120 or 600) then
                value.reason = "Waiting for an unusually cheap listing to sell first"
                return value
            end
        else
            dumps[item.label] = nil
        end
        local reference = nil
        if not found.competitor and not found.own and not memo[item.label] then
            reference = known and known.reference
            if not reference then
                local guess, reason, failed = estimate(item, ready)
                if failed then
                    values[item.label] = known
                    return nil, reason
                end
                reference = guess
            end
            value.reference = reference
        end
        value.price, value.reason = Logic.salePrice({
            competitor = found.competitor, own = found.own, memo = memo[item.label],
            reference = reference, sold = sold, floor = floor, undercut = undercut(item.label),
        })
        return value
    end

    local function tradeOpen()
        return A.session ~= nil or A.role ~= nil or next(A.jobs) ~= nil
    end
    A.tradeOpen = tradeOpen

    -- ---------- Memasang satu fruit. Hasil: "listed", "skip", "full", "retry" ----------
    local strikes = {}
    local function listOne(item, price, alive)
        local function ready()
            local live = A.describe(item.tool)
            return alive() and not tradeOpen() and live ~= nil and live.uid == item.uid
                and item.tool.Parent == LocalPlayer:FindFirstChildOfClass("Backpack")
                and A.usable(live, filter(), "sell") and price >= floorPrice()
        end
        local fee = Logic.listingFee(price)
        if A.balance("points") < fee then
            return "retry", "Not enough Points for the listing fee"
        end
        A.lock(item.uid, "sell", 60)
        local result = market(ready, "sell", item.tool, "Fruit", "Points", price)
        if result.code == "Listed" then
            A.sellStats.listed = A.sellStats.listed + 1
            A.sellStats.fees = A.sellStats.fees + fee
            local last = memo[item.label]
            memo[item.label] = { price = price, stale = last and last.stale }
            return "listed"
        end
        -- Timeout/Pending/Error: hasil belum pasti, kunci dipegang agar tidak dipasang dua kali
        if result.code ~= "Timeout" and result.code ~= "Pending" and result.code ~= "Error" then
            A.unlock(item.uid, "sell")
        end
        if result.code == "Stopped" then
            return "skip", "Fruit is no longer available"
        elseif result.code == "Full" then
            return "full", explain("Full")
        elseif result.code ~= "Later" and result.code ~= "Saving" and result.code ~= "Trading" then
            strikes[item.uid] = (strikes[item.uid] or 0) + 1
        end
        return "retry", explain(result.code)
    end

    -- ---------- Menarik listing. Hasil: berhasil, alasan, fruit yang kembali ke Backpack (nil jika masuk inbox) ----------
    local function pullBack(listing, label, alive)
        local before = A.ownedUids()
        local result = market(function() return alive() and not tradeOpen() end, "cancel", listing.Id)
        if result.code ~= "Returned" then
            return result.code == "Sold" or result.code == "Gone", explain(result.code)
        end
        local deadline = os.clock() + 6
        while os.clock() < deadline and alive() do
            task.wait(0.25)
            for uid, tool in pairs(A.ownedUids()) do
                local info = not before[uid] and A.describe(tool)
                if info and Logic.comboLabel(info.fruit, info.mutations, info.giant) == label then
                    info.label = label
                    return true, nil, info
                end
            end
        end
        awaiting[label] = true
        return true
    end

    local relistAt = {}
    local function relist(listing, label, target, stale, alive)
        A.sellStatus = "Lowering price"
        A.sellDetail = string.format("%s: %s to %s", label, Logic.format(listing.Price), Logic.format(target))
        local ok, why, item = pullBack(listing, label, alive)
        if not ok or not item then
            return ok, why
        end
        memo[label] = { price = target, stale = stale or (memo[label] and memo[label].stale) }
        if stale then
            drops[label] = (drops[label] or 0) + 1
        end
        -- Jeda antar relist membatasi biaya 2% saat penjual lain terus menurunkan harga
        if os.clock() - (relistAt[label] or 0) > 3600 then
            relists[label] = nil
        end
        relistAt[label] = os.clock()
        relists[label] = (relists[label] or 0) + 1
        coolUntil[label] = os.clock() + (sell.fast and 45 or math.min(600, 60 * 2 ^ relists[label]))
        values[label] = nil
        if listOne(item, target, alive) == "listed" then
            A.sellStats.relists = A.sellStats.relists + 1
        end
        return true
    end

    -- Listing terbuka milik fitur ini. front = yang termurah per jenis, yang pertama diambil pembeli.
    local function openListings()
        local rules, rows, places = filter(), {}, {}
        local now = (A.marketClock or 0) + os.clock()
        for _, listing in ipairs(A.listings) do
            local view = type(listing.Item) == "table" and listing.Item or {}
            local mutations, price = Logic.splitMutations(view.Mutation), tonumber(listing.Price)
            if view.Kind == "Fruit" and listing.Currency == "Points" and listing.Step == "Open" and price
                and Logic.matches(view.Name, mutations, rules) then
                local row = {
                    listing = listing, label = labelOf(view), fruit = view.Name, mutations = mutations,
                    giant = tonumber(view.Giant) or 0, price = price,
                    age = now - ((tonumber(listing.EndsAt) or now) - MARKET_LISTING_SECONDS),
                }
                table.insert(rows, row)
            end
        end
        table.sort(rows, function(a, b)
            if a.price == b.price then
                return a.age > b.age
            end
            return a.price < b.price
        end)
        for _, row in ipairs(rows) do
            places[row.label] = (places[row.label] or 0) + 1
            row.front = places[row.label] == 1
            row.score = Logic.slotScore(row.price, isHot(row.label), drops[row.label], places[row.label])
            local rival = A.rivals[row.label]
            local cheapest = rival and os.clock() - rival.at < 300 and rival.price
            row.dead = cheapest and cheapest <= row.price and cheapest - 1 < floorPrice() and row.age >= 60 or false
        end
        return rows
    end

    -- "Shown" belum tentu berarti paling murah, jadi pesaing dibaca langsung, sekali per jenis tiap RIVAL_KEEP detik.
    -- Hanya listing terdepan per jenis yang diturunkan; salinannya menunggu giliran, jadi biayanya sia-sia.
    -- Tiap putaran hanya beberapa jenis yang dibaca, supaya slot yang baru kosong cepat terisi lagi.
    local RIVAL_READS = 3
    local suspects = {}
    local function maintain(alive)
        local rows, reads = openListings(), 0
        local function urgency(row)
            local rival = A.rivals[row.label]
            return (rival and os.clock() - rival.at or 1e6) * (isHot(row.label) and 3 or 1)
        end
        for _, row in ipairs(rows) do
            row.urgency = urgency(row)
        end
        table.sort(rows, function(a, b)
            return a.urgency > b.urgency
        end)
        for _, row in ipairs(rows) do
            if not alive() or tradeOpen() or A.saleSignal then
                return nil
            end
            local listing, label, price, age = row.listing, row.label, row.price, row.age
            if row.front and age >= (sell.fast and 20 or 60) and os.clock() >= (coolUntil[label] or 0) then
                local rival = A.rivals[label]
                if not rival or os.clock() - rival.at >= (sell.fast and 15 or 45) then
                    if reads >= RIVAL_READS then
                        return nil
                    end
                    reads = reads + 1
                    A.sellDetail = "Comparing " .. label
                    local found, why, code = A.lookup(row.fruit, row.mutations, row.giant, alive)
                    if not found and code then
                        return why
                    end
                    rival = { at = os.clock(), price = found and found.competitor }
                    A.rivals[label] = rival
                end
                local competitor = rival.price
                local target, stale = Logic.lowerPrice({
                    price = price, competitor = competitor, floor = floorPrice(),
                    expired = age >= (sell.fast and 180 or sell.dropAfter * 60), drops = drops[label],
                    firstDrop = sell.fast and 0.15 or 0.1, undercut = undercut(label),
                })
                -- Harga yang tiba-tiba sangat rendah harus bertahan beberapa menit dulu, supaya tidak terpancing
                if target and competitor and competitor < price * 0.4 then
                    suspects[label] = suspects[label] or os.clock()
                    if os.clock() - suspects[label] < (sell.fast and 90 or 180) then
                        target = nil
                    end
                else
                    suspects[label] = nil
                end
                if target and A.balance("points") >= Logic.listingFee(target) then
                    local ok, why = relist(listing, label, target, stale, alive)
                    if not ok then
                        return why
                    end
                end
            end
        end
        return nil
    end

    -- ---------- Mengisi slot: nilai slot tertinggi lebih dulu (harga, laris atau tidak, dan jumlah salinan yang sudah dijual) ----------
    local VALUE_KEEP, VALUE_MAX = 300, 900
    local function fillSlots(alive)
        local rows, onSale = openListings(), {}
        for _, listing in ipairs(A.listings) do
            local label = labelOf(type(listing.Item) == "table" and listing.Item or {})
            onSale[label] = (onSale[label] or 0) + 1
        end
        local groups, byLabel = {}, {}
        for _, item in ipairs(A.collect(filter(), "sell")) do
            item.label = Logic.comboLabel(item.fruit, item.mutations, item.giant)
            if A.marketFruits[item.fruit] and (strikes[item.uid] or 0) < 3 then
                local group = byLabel[item.label]
                if not group then
                    group = { label = item.label, items = {} }
                    byLabel[item.label] = group
                    table.insert(groups, group)
                end
                table.insert(group.items, item)
            end
        end
        if #groups == 0 then
            return 0, nil, 0
        end
        -- Nilai yang sudah lama dibaca ulang sedikit demi sedikit supaya listing tetap terpantau
        local reasonLeft, refresh = nil, 6
        for index, group in ipairs(groups) do
            local value = values[group.label]
            local age = value and os.clock() - value.at or math.huge
            if not value or value.floor ~= floorPrice() or age >= VALUE_MAX or (age >= VALUE_KEEP and refresh > 0) then
                refresh = refresh - 1
                A.sellStatus = "Checking market prices"
                A.sellDetail = string.format("%d of %d fruit types", index, #groups)
                local why
                value, why = appraise(group.items[1], alive, false)
                if not alive() then
                    return 0, nil, #groups
                elseif not value then
                    return 0, why, #groups
                end
            end
            group.price = value.price
            reasonLeft = value.reason or reasonLeft
        end

        local listed, swaps = 0, 0
        local free = MARKET_MAX_LISTINGS - #A.listings
        while alive() and not tradeOpen() do
            local best, score = nil, 0
            local function scoreOf(group)
                return Logic.slotScore(group.price, isHot(group.label), drops[group.label], (onSale[group.label] or 0) + 1)
            end
            for _, group in ipairs(groups) do
                if group.price and not group.done and #group.items > 0 then
                    local own = scoreOf(group)
                    if own > score then
                        best, score = group, own
                    end
                end
            end
            if not best then
                break
            end
            local victim = nil
            if free <= 0 then
                victim = swaps < 4 and Logic.pickVictim(rows, score) or nil
                if not victim then
                    break
                end
            end
            -- Harga dipastikan lagi tepat sebelum listing
            local value = values[best.label]
            if not value or os.clock() - value.at > 20 then
                A.sellStatus, A.sellDetail = "Checking market prices", best.label
                local reason
                value, reason = appraise(best.items[1], alive, true)
                if not value then
                    return listed, reason, #groups
                end
            end
            local changed = best.price ~= value.price
            best.price = value.price
            if not value.price then
                reasonLeft, best.done = value.reason, true
            elseif A.balance("points") < Logic.listingFee(value.price) then
                return listed, "Not enough Points for the listing fee", #groups
            elseif victim and changed and Logic.pickVictim(rows, scoreOf(best)) ~= victim then
                best.done = true
            else
                if victim then
                    local row = table.remove(rows, victim)
                    A.sellStatus = "Swapping a slot"
                    A.sellDetail = row.label .. " out, " .. best.label .. " in"
                    local ok, reason = pullBack(row.listing, row.label, alive)
                    if not ok then
                        return listed, reason, #groups
                    end
                    swaps, free = swaps + 1, free + 1
                    onSale[row.label] = math.max(0, (onSale[row.label] or 1) - 1)
                    A.sellStats.swaps = A.sellStats.swaps + 1
                    if row.dead then
                        values[row.label] = nil
                    end
                end
                A.sellStatus, A.sellDetail = "Listing fruits", best.label
                local item = table.remove(best.items, 1)
                local outcome, reason = listOne(item, value.price, alive)
                if outcome == "listed" then
                    listed, free = listed + 1, free - 1
                    onSale[best.label] = (onSale[best.label] or 0) + 1
                elseif outcome == "full" then
                    return listed, nil, #groups
                elseif outcome == "retry" then
                    return listed, reason, #groups
                end
            end
        end
        return listed, reasonLeft, #groups
    end

    local function collectReturned(inbox, alive)
        for _, entry in ipairs(inbox or {}) do
            local view = type(entry.Item) == "table" and entry.Item or {}
            local label = labelOf(view)
            if awaiting[label] and view.Kind == "Fruit" and not entry.Retired and entry.Index ~= nil then
                awaiting[label] = nil
                market(alive, "collect", entry.Index)
                return
            end
        end
    end

    -- ---------- Loop utama ----------
    local function sellCycle(alive)
        if tradeOpen() then
            A.sellStatus, A.sellDetail = "Paused", "Continues when the trade is finished"
            return 1
        end
        local ok, why, pending, inbox = A.refreshListings()
        if not ok then
            A.sellStatus, A.sellDetail = "Waiting for the market", why
            return 8
        end
        if pending then
            A.sellStatus, A.sellDetail = "Waiting for the market", MESSAGES.Pending
            return 3
        end
        collectReturned(inbox, alive)
        -- Slot kosong diisi dulu, baru harga pesaing diperiksa
        local listed, problem, waiting = fillSlots(alive)
        if not alive() then
            return 0
        end
        if listed > 0 and not A.refreshListings() then
            return 3
        end
        local relisted = A.sellStats.relists
        local issue = maintain(alive)
        if not alive() then
            return 0
        end
        if A.sellStats.relists ~= relisted then
            A.refreshListings()
        end
        issue = issue or problem
        local count = #A.listings
        if count > 0 then
            A.sellStatus = string.format("Selling %d %s", count, count == 1 and "fruit" or "fruits")
            A.sellDetail = issue or "Watching prices and waiting for buyers"
        elseif waiting == 0 then
            A.sellStatus, A.sellDetail = "No fruits to sell", "Starts again when you get unlocked fruits"
        else
            A.sellStatus, A.sellDetail = "Waiting", issue or "Trying again shortly"
        end
        return sell.fast and 2 or 6
    end

    function A.setAutoSell(on)
        A.sellToken = A.sellToken + 1
        local token = A.sellToken
        A.sellOn = on == true
        if not on then
            A.sellStatus = "Off"
            A.sellDetail = #A.listings > 0 and "Fruits already on sale stay on the market" or "Turn on Auto Sell to start"
            return
        end
        A.sellStatus, A.sellDetail = "Starting", "Reading your listings"
        strikes, values, books = {}, {}, {}
        local function alive()
            return STATE.alive() and A.sellOn and A.sellToken == token
        end
        STATE.spawn(function()
            local failures = 0
            while alive() do
                A.saleSignal = false
                local ok, pause = pcall(sellCycle, alive)
                if ok then
                    failures = 0
                else
                    failures = failures + 1
                    A.fail("Auto Sell: " .. tostring(pause))
                    if alive() then
                        A.sellStatus, A.sellDetail = "Waiting", "Something went wrong, trying again"
                    end
                    pause = math.min(60, 5 * 2 ^ math.min(failures, 4))
                end
                local deadline = os.clock() + (tonumber(pause) or 5)
                while alive() and os.clock() < deadline and not A.saleSignal do
                    task.wait(0.25)
                end
            end
        end)
    end

    -- Penjualan tetap tercatat walau Auto Sell mati. Event hanya didengarkan, tanpa hook.
    local remotes = A.MarketRemote and A.MarketRemote.Parent
    local event = remotes and remotes:FindFirstChild("MarketEvent")
    if event and event:IsA("RemoteEvent") then
        STATE.connect(event.OnClientEvent, function(kind, info)
            if kind == "notice" and type(info) == "table" and info.What == "Sold" then
                A.saleSignal = true
            end
        end)
    end
    STATE.spawn(function()
        local due = 0
        while STATE.alive() do
            if not A.sellOn and (A.saleSignal or os.clock() >= due) then
                A.saleSignal = false
                due = os.clock() + (A.refreshListings() and 60 or 10)
            end
            task.wait(1)
        end
    end)
end

-- ============================================================
-- Walk to Market: berjalan biasa lewat jalur, tanpa teleport
-- ============================================================
local function setupWalker(A)
    local STATE, sell = A.STATE, A.cfg.sell
    local PathfindingService = game:GetService("PathfindingService")
    local UserInputService = game:GetService("UserInputService")
    local token, wanted = 0, false
    A.walking = false
    A.walkStatus = "Selling works from anywhere, so this is optional"

    local MOVE_KEYS = {
        Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
        Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Left, Enum.KeyCode.Right,
    }
    local function flat(a, b)
        return ((a - b) * Vector3.new(1, 0, 1)).Magnitude
    end
    local function marketPosition()
        local lobby = workspace:FindFirstChild("Lobby")
        local spot = lobby and lobby:FindFirstChild("MarketSpot", true)
        local center = spot and spot:IsA("BasePart") and spot.Position or MARKET_SPOT
        -- Berhenti di depan lingkaran: menginjaknya membuka menu Market milik game dan menutupi layar
        return center + Vector3.new(12, 0, 0)
    end
    -- Pemain menggerakkan karakter sendiri: tombol jalan, atau analog/layar sentuh yang melawan arah tujuan
    local function steering(humanoid, root, goal)
        if not UserInputService:GetFocusedTextBox() then
            for _, key in ipairs(MOVE_KEYS) do
                if UserInputService:IsKeyDown(key) then
                    return true
                end
            end
        end
        local toward = (goal - root.Position) * Vector3.new(1, 0, 1)
        return humanoid.MoveDirection.Magnitude > 0.2 and toward.Magnitude > 6
            and humanoid.MoveDirection:Dot(toward.Unit) < -0.3
    end

    -- Hasil: "arrived", "manual", "stopped", "stuck"
    local function walk(alive)
        for _ = 1, 5 do
            local root = A.rootOf(LocalPlayer)
            local humanoid = root and root.Parent:FindFirstChildOfClass("Humanoid")
            if not root or not humanoid or humanoid.Health <= 0 then
                return "stopped"
            end
            local goal = marketPosition()
            if flat(root.Position, goal) <= 4 then
                return "arrived"
            end
            local path = PathfindingService:CreatePath({ AgentRadius = 3, AgentHeight = 6, AgentCanJump = true })
            local ok = pcall(path.ComputeAsync, path, root.Position, goal)
            if not alive() then
                return "stopped"
            end
            local points = {}
            if ok and path.Status == Enum.PathStatus.Success then
                points = path:GetWaypoints()
                table.remove(points, 1)
            end
            if #points == 0 then
                table.insert(points, { Position = goal, Action = Enum.PathWaypointAction.Walk })
            end
            local blocked = false
            for index, point in ipairs(points) do
                local reach = index == #points and 3 or 5
                local best, bestAt, against = math.huge, os.clock(), 0
                if point.Action == Enum.PathWaypointAction.Jump then
                    humanoid.Jump = true
                end
                humanoid:MoveTo(point.Position)
                while true do
                    if not alive() or not root.Parent or humanoid.Health <= 0 then
                        if root.Parent then
                            humanoid:MoveTo(root.Position)
                        end
                        return "stopped"
                    end
                    local distance = flat(root.Position, point.Position)
                    if distance <= reach then
                        if index == #points then
                            humanoid:MoveTo(root.Position)
                        end
                        break
                    end
                    against = steering(humanoid, root, point.Position) and against + 1 or 0
                    if against >= 4 then
                        return "manual"
                    end
                    if distance < best - 0.5 then
                        best, bestAt = distance, os.clock()
                    elseif os.clock() - bestAt > 1.5 then
                        blocked = true
                        break
                    end
                    task.wait(0.05)
                end
                if blocked then
                    humanoid.Jump = true
                    break
                end
            end
            if not blocked and flat(root.Position, goal) <= 5 then
                return "arrived"
            end
        end
        return "stuck"
    end

    function A.stopWalk()
        token = token + 1
        wanted = false
        if A.walking then
            A.walking = false
            A.walkStatus = "Stopped"
        end
    end

    function A.walkToMarket()
        token = token + 1
        local mine = token
        wanted = false
        if A.tradeOpen() then
            A.walkStatus = "Finish the trade first"
            return false
        end
        A.walking = true
        A.walkStatus = "Walking to the market"
        STATE.spawn(function()
            local ok, outcome = pcall(walk, function()
                return STATE.alive() and token == mine and not A.tradeOpen()
            end)
            if token ~= mine then
                return
            end
            A.walking = false
            if not ok then
                A.fail("Walk to Market: " .. tostring(outcome))
            end
            A.walkStatus = ({
                arrived = "You are at the market",
                manual = "Stopped because you moved",
                stopped = "Stopped",
            })[outcome] or "Could not reach the market"
        end)
        return true
    end

    -- Dipanggil saat Auto Sell atau opsinya menyala, dan setelah respawn
    function A.queueWalk()
        wanted = sell.walk == true and A.sellOn
        if not wanted then
            A.stopWalk()
        end
    end
    STATE.connect(LocalPlayer.CharacterAdded, function()
        A.stopWalk()
        task.wait(2)
        if STATE.alive() and sell.walk == true and A.sellOn then
            wanted = true
        end
    end)
    STATE.spawn(function()
        while STATE.alive() do
            if wanted and not A.walking and not A.tradeOpen() and A.rootOf(LocalPlayer) then
                A.walkToMarket()
            end
            task.wait(0.5)
        end
    end)
    STATE.onCleanup(A.stopWalk)
end

-- ============================================================
-- Auto Delete Fruits (memakai fitur Delete milik game)
-- ============================================================
local function setupDeleter(A)
    local STATE, cfg = A.STATE, A.cfg
    local remotes = A.TradeRemote and A.TradeRemote.Parent
    local remote = remotes and remotes:FindFirstChild("Inventory")
    if remote and not remote:IsA("RemoteEvent") then
        remote = nil
    end

    A.deleteOn = false
    A.deleteToken = 0
    A.deleteStatus = "Off"
    A.deleteDetail = "Choose fruits and mutations below, then turn on Auto Delete"
    A.deleteStats = { deleted = 0 }

    local MESSAGES = {
        Changed = "Your inventory changed, checking again",
        Locked = "A fruit was locked, checking again",
        Protected = "The game does not allow deleting this fruit",
        Trade = "Paused while a trade is open",
        Tutorial = "Not available during the tutorial",
        Busy = "The game is busy, trying again shortly",
        Dead = "Waiting for your character",
        Loading = "Your inventory is still loading",
        NotReady = "Your inventory is still loading",
        Carrying = "Put down the fruit you are carrying",
        Expired = "Too late to undo",
        Room = "No room to put them back",
        Timeout = "The game did not respond",
    }
    local function explain(code)
        return MESSAGES[code] or ("The game refused: " .. tostring(code))
    end

    -- Aturan game disimpan sebagai atribut di remote-nya
    local function rule(name, fallback)
        local value = remote and remote:GetAttribute(name)
        return value == nil and fallback or value
    end
    local rare = {}
    for name in tostring(rule("StrongMutations", "Void,Astral,Nebula,Divine,Glitched")):gmatch("[^,]+") do
        rare[Logic.trim(name)] = true
    end
    A.rareNames = {}
    for name in pairs(rare) do
        table.insert(A.rareNames, name)
    end
    table.sort(A.rareNames)
    local strongGiant = tonumber(rule("StrongGiant", 800)) or 800
    local strongBatch = tonumber(rule("StrongBatch", 10)) or 10
    local undoSeconds = tonumber(rule("UndoSeconds", 10)) or 10
    -- Tetap di bawah batas "banyak sekaligus" milik game
    local batchSize = math.clamp(math.min(strongBatch - 1, tonumber(rule("MaxBatch", 50)) or 50), 1, 9)

    -- Game meminta konfirmasi kuat (tahan tombol) untuk isi seperti ini
    local function needsStrong(batch)
        if #batch >= strongBatch then
            return true
        end
        for _, item in ipairs(batch) do
            if item.giant >= strongGiant or Logic.isRare(item.mutations, 0, rare) then
                return true
            end
        end
        return false
    end

    -- Hasil: daftar yang akan dihapus, dan jumlah fruit langka yang dilindungi
    function A.deletable()
        local list, guarded = {}, 0
        if A.filterEmpty(cfg.delete) then
            return list, 0
        end
        for _, item in ipairs(A.collect(A.filterOf(cfg.delete), "delete")) do
            if cfg.delete.protect and Logic.isRare(item.mutations, item.giant, rare) then
                guarded = guarded + 1
            else
                table.insert(list, item)
            end
        end
        return list, guarded
    end

    -- Satu permintaan pada satu waktu; server mengirim balik nomor yang sama.
    -- Nomor besar supaya tidak tertukar dengan nomor milik UI game.
    local serial, pending = 1000000 + os.time() % 1000000, nil :: any
    if remote then
        STATE.connect(remote.OnClientEvent, function(kind, id, payload)
            if pending and id == pending.id then
                pending.kind, pending.payload = kind, payload
            end
        end)
    end
    local function ask(action, ...)
        serial = serial + 1
        local ticket: any = { id = serial }
        pending = ticket
        remote:FireServer(action, serial, ...)
        local deadline = os.clock() + 12
        while not ticket.kind and os.clock() < deadline and STATE.alive() do
            task.wait()
        end
        if pending == ticket then
            pending = nil
        end
        if not ticket.kind then
            return "refused", "Timeout"
        end
        return ticket.kind, ticket.payload
    end

    -- Tidak mengandalkan balasan server saja: hitung Uid yang benar-benar hilang
    local function countGone(batch, seconds)
        local deadline, gone = os.clock() + seconds, 0
        repeat
            local owned = A.ownedUids()
            gone = 0
            for _, item in ipairs(batch) do
                if not owned[item.uid] then
                    gone = gone + 1
                end
            end
            if gone == #batch then
                break
            end
            task.wait(0.1)
        until os.clock() > deadline or not STATE.alive()
        return gone
    end

    local function record(batch)
        local counts, order = {}, {}
        for _, item in ipairs(batch) do
            local label = item.fruit .. (item.giant > 0 and " +" .. item.giant .. "%" or "")
            local key = label .. "\0" .. (#item.mutations > 0 and table.concat(item.mutations, " + ") or NO_MUTATION)
            if not counts[key] then
                counts[key] = 0
                table.insert(order, key)
            end
            counts[key] = counts[key] + 1
        end
        for _, key in ipairs(order) do
            local title, note = key:match("^(.-)%z(.*)$")
            A.log("deleted", title, note, "x" .. counts[key])
        end
    end

    local last = nil
    function A.undoLeft()
        return last and math.max(0, last.untilTime - os.clock()) or 0
    end

    local failures, busy = 0, false
    local function deleteCycle(alive)
        if A.session or A.role then
            A.deleteStatus, A.deleteDetail = "Paused", "Continues when the trade is finished"
            return 1
        end
        if A.marketBusy then
            return 0.5
        end
        if not A.rootOf(LocalPlayer) then
            A.deleteStatus, A.deleteDetail = "Paused", MESSAGES.Dead
            return 1
        end
        local list, guarded = A.deletable()
        if #list == 0 then
            failures = 0
            A.deleteStatus = "Watching your backpack"
            A.deleteDetail = guarded > 0 and string.format("%d rare %s protected and will not be deleted", guarded, guarded == 1 and "fruit is" or "fruits are")
                or "New fruits that match are deleted automatically"
            return 1
        end
        local batch, tools = {}, {}
        for index = 1, math.min(batchSize, #list) do
            batch[index], tools[index] = list[index], list[index].tool
            A.lock(list[index].uid, "delete", 20)
        end
        A.deleteStatus = "Deleting"
        A.deleteDetail = string.format("%d matching %s left", #list, #list == 1 and "fruit" or "fruits")
        if not alive() then
            return 0
        end
        local kind, payload = ask("delete", { pets = {}, eggs = {}, fruits = tools }, needsStrong(batch))
        local gone = countGone(batch, kind == "deleted" and 3 or 0)
        for _, item in ipairs(batch) do
            A.unlock(item.uid, "delete")
        end
        if gone > 0 and (kind == "deleted" or payload == "Timeout") then
            failures = 0
            A.deleteStats.deleted = A.deleteStats.deleted + gone
            record(batch)
            local token = type(payload) == "table" and payload.token
            last = type(token) == "string" and { token = token, count = gone, untilTime = os.clock() + undoSeconds - 0.5 } or nil
            return 2.5
        end
        failures = failures + 1
        A.deleteStatus = "Waiting"
        A.deleteDetail = explain(kind == "refused" and payload or "Changed")
        return math.min(60, 3 * 2 ^ math.min(failures - 1, 5))
    end

    function A.setAutoDelete(on)
        A.deleteToken = A.deleteToken + 1
        local token = A.deleteToken
        A.deleteOn = on == true and remote ~= nil
        if not A.deleteOn then
            A.deleteStatus = "Off"
            A.deleteDetail = remote and "Choose fruits and mutations below, then turn on Auto Delete" or "Delete is not available in this game version"
            return
        end
        A.deleteStatus, A.deleteDetail, failures = "Starting", "Checking your backpack", 0
        local function alive()
            return STATE.alive() and A.deleteOn and A.deleteToken == token
        end
        STATE.spawn(function()
            while busy and alive() do
                task.wait(0.1)
            end
            while alive() do
                busy = true
                local ok, pause = pcall(deleteCycle, alive)
                busy = false
                if not ok then
                    A.fail("Auto Delete: " .. tostring(pause))
                    pause = 10
                end
                local deadline = os.clock() + (tonumber(pause) or 5)
                while alive() and os.clock() < deadline do
                    task.wait(0.1)
                end
            end
        end)
    end

    -- Mengembalikan penghapusan terakhir. Auto Delete dimatikan agar tidak langsung terhapus lagi.
    function A.undoDelete()
        if A.deleteOn then
            A.setAutoDelete(false)
            A.switchOff("delete", function() return not A.deleteOn end)
        end
        while busy and STATE.alive() do
            task.wait(0.05)
        end
        if not last or A.undoLeft() <= 0 then
            return false, "Nothing to undo. Undo works for " .. undoSeconds .. " seconds after a delete"
        end
        local target = last
        last = nil
        busy = true
        local ok, kind, reason = pcall(ask, "undo", target.token)
        busy = false
        if not ok or kind ~= "undone" then
            return false, explain(ok and reason or "Timeout")
        end
        A.deleteStats.deleted = math.max(0, A.deleteStats.deleted - target.count)
        A.log("deleted", "Undo", "Returned to your backpack", "x" .. target.count)
        return true, target.count .. (target.count == 1 and " fruit is" or " fruits are") .. " back in your backpack"
    end
end

-- ============================================================
-- Notifikasi Discord (URL hanya disimpan di file lokal, tidak pernah dicetak)
-- ============================================================
local function setupWebhook(A)
    local STATE, hook = A.STATE, A.cfg.webhook
    local queue = {}
    A.webhookStatus = nil

    -- Bisa diganti saat pengujian
    A.http = (type(request) == "function" and request)
        or (type(http_request) == "function" and http_request)
        or nil

    local function embed(title, text, color, fields)
        return {
            title = title,
            description = text,
            color = color,
            fields = fields,
            thumbnail = { url = A.UI.LOGO_URL },
            footer = { text = "QUANTUMBLOXHUB | Chop a Tree and Grow an Egg" },
            timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        }
    end

    -- Mengembalikan "ok", "invalid", "retry" + detik tunggu, atau "failed"
    local function post(url, embeds)
        local ok, result = pcall(A.http, {
            Url = url,
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = HttpService:JSONEncode({
                username = "QUANTUMBLOXHUB",
                avatar_url = A.UI.LOGO_URL,
                allowed_mentions = { parse = {} },
                embeds = embeds,
            }),
        })
        local code = ok and type(result) == "table" and tonumber(result.StatusCode) or 0
        if code >= 200 and code < 300 then
            return "ok"
        elseif code == 401 or code == 403 or code == 404 then
            return "invalid"
        elseif code == 429 then
            local okBody, body = pcall(function() return HttpService:JSONDecode(result.Body) end)
            return "retry", math.clamp(okBody and type(body) == "table" and tonumber(body.retry_after) or 5, 1, 60)
        elseif code == 0 or code >= 500 then
            return "retry", 5
        end
        return "failed"
    end

    local working = false
    local function work()
        if working then
            return
        end
        working = true
        STATE.spawn(function()
            local tries = 0
            while STATE.alive() and #queue > 0 do
                local url, embeds = hook.url, {}
                if url == "" then
                    table.clear(queue)
                    break
                end
                -- Beberapa penjualan sekaligus digabung dalam satu pesan (batas Discord: 10 embed)
                for index = 1, math.min(10, #queue) do
                    embeds[index] = queue[index]
                end
                local outcome, delay = post(url, embeds)
                tries = tries + 1
                if outcome == "retry" and tries < 5 then
                    A.webhookStatus = "Discord is busy, trying again"
                    task.wait(delay)
                else
                    tries = 0
                    for _ = 1, #embeds do
                        table.remove(queue, 1)
                    end
                    if outcome == "ok" then
                        A.webhookStatus = "Last message sent at " .. os.date("%H:%M")
                    elseif outcome == "invalid" then
                        A.webhookStatus = "Discord rejected this webhook. Paste a new URL"
                        table.clear(queue)
                    else
                        A.webhookStatus = "Message could not be sent"
                    end
                    task.wait(1)
                end
            end
            working = false
            if #queue > 0 and STATE.alive() then
                work()
            end
        end)
    end

    local function push(item)
        if not A.http then
            A.webhookStatus = "Your executor does not support webhooks"
            return
        end
        if #queue < 100 then
            table.insert(queue, item)
        end
        work()
    end

    function A.setWebhook(raw)
        local url = Logic.webhookUrl(raw)
        if not url then
            return false
        end
        hook.url, hook.enabled = url, true
        A.webhookStatus = nil
        A.save()
        return true
    end
    function A.removeWebhook()
        hook.url = ""
        A.webhookStatus = nil
        A.save()
    end
    function A.testWebhook()
        if hook.url == "" then
            return false
        end
        push(embed("Notifications are working", "You will get a message here when a fruit is sold.", 3718648, {
            { name = "Account", value = "`" .. LocalPlayer.Name .. "`", inline = true },
        }))
        return true
    end
    function A.onSale(label, amount)
        if not hook.enabled or hook.url == "" then
            return
        end
        push(embed("Fruit sold", "**" .. label .. "**", 3462041, {
            { name = "Price", value = Logic.format(amount) .. " Points", inline = true },
            { name = "Balance", value = Logic.format(A.balance("points")) .. " Points", inline = true },
            { name = "Still On Sale", value = #A.listings .. "/" .. MARKET_MAX_LISTINGS, inline = true },
            { name = "Sold This Session", value = Logic.format(A.sellStats.sold), inline = true },
            { name = "Earned This Session", value = Logic.format(A.sellStats.earned) .. " Points", inline = true },
            { name = "Account", value = "`" .. LocalPlayer.Name .. "`", inline = true },
        }))
    end
end

-- ============================================================
-- UI
-- ============================================================
local function normalizeList(value)
    local list = {}
    for _, entry in ipairs(type(value) == "table" and value or {}) do
        local name = type(entry) == "table" and entry.Title or entry
        if type(name) == "string" then
            table.insert(list, name)
        end
    end
    return list
end

local function single(value)
    if type(value) == "table" then
        value = value.Title or value[1]
    end
    return type(value) == "string" and value or nil
end

-- Panel berbingkai yang bisa dilipat, supaya tiap tab ringkas
local function panel(page, title, icon, opened)
    return page:Section({
        Title = title,
        Icon = icon,
        TextSize = 16,
        Box = true,
        BoxBorder = true,
        Opened = opened == true,
    })
end

-- Kotak pilihan bawaan WindUI terlalu sempit untuk teks seperti "Select Player".
-- Hanya untuk dropdown dengan penjelasan pendek, karena kotak lebar menimpa teks di kirinya.
local function widen(dropdown, width)
    pcall(function() dropdown.UIElements.Dropdown.Size = UDim2.fromOffset(width or 176, 36) end)
end

-- Komponen tampilan sendiri (kartu angka, status, daftar) dengan gaya yang sama di semua tab.
-- Ditaruh langsung di halaman WindUI, jadi ikut terhapus bersama window.
local function setupKit(A)
    -- Font dan warna kartu disamakan dengan elemen bawaan WindUI
    local FONT = "rbxassetid://12187365364"
    local COLORS = {
        text = "#F8FAFC", muted = "#94A3B8",
        good = "#4ADE80", warn = "#FBBF24", bad = "#FB7185", info = "#38BDF8", idle = "#64748B",
    }
    local Kit = { colors = COLORS }
    A.Kit = Kit

    local function make(class, props, parent)
        local item = Instance.new(class)
        for key, value in pairs(props) do
            item[key] = value
        end
        item.Parent = parent
        return item
    end
    Kit.make = make

    local function text(parent, size, color, weight, props)
        local label = make("TextLabel", {
            BackgroundTransparency = 1,
            Text = "",
            TextSize = size,
            TextColor3 = Color3.fromHex(COLORS[color]),
            TextXAlignment = Enum.TextXAlignment.Left,
            FontFace = Font.new(FONT, (Enum.FontWeight :: any)[weight]),
        })
        for key, value in pairs(props or {}) do
            label[key] = value
        end
        label.Parent = parent
        return label
    end

    local function card(parent, height)
        local frame = make("Frame", {
            Size = UDim2.new(1, 0, 0, height or 0),
            AutomaticSize = height and Enum.AutomaticSize.None or Enum.AutomaticSize.Y,
            BackgroundColor3 = Color3.fromHex(COLORS.text),
            BackgroundTransparency = 0.94,
            BorderSizePixel = 0,
        }, parent)
        make("UICorner", { CornerRadius = UDim.new(0, 12) }, frame)
        return frame
    end

    -- Bingkai luar memberi jarak antar blok, karena jarak bawaan halaman kecil
    local function block(page)
        local holder = make("Frame", {
            Size = UDim2.new(1, 0, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
        }, page.UIElements.ContainerFrame)
        make("UIPadding", {
            PaddingLeft = UDim.new(0, 1), PaddingRight = UDim.new(0, 1),
            PaddingTop = UDim.new(0, 1), PaddingBottom = UDim.new(0, 5),
        }, holder)
        return holder
    end

    local function assign(label, value)
        if label.Text ~= value then
            label.Text = value
        end
    end

    -- Baris kartu angka: label kecil di atas, nilai besar di bawah
    function Kit.tiles(page, tiles)
        local holder = block(page)
        local row = make("Frame", { Size = UDim2.new(1, 0, 0, 62), BackgroundTransparency = 1 }, holder)
        make("UIListLayout", {
            FillDirection = Enum.FillDirection.Horizontal,
            SortOrder = Enum.SortOrder.LayoutOrder,
            Padding = UDim.new(0, 8),
        }, row)
        local gap = 8 * (#tiles - 1) / #tiles
        for index, tile in ipairs(tiles) do
            local frame = card(row, 62)
            frame.LayoutOrder = index
            frame.Size = UDim2.new(1 / #tiles, -gap, 1, 0)
            local name = text(frame, 13, "muted", "Medium", {
                Position = UDim2.fromOffset(14, 11), Size = UDim2.new(1, -20, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd,
            })
            name.Text = tile[2]
            local value = text(frame, 20, tile[3] or "text", "Bold", {
                Position = UDim2.fromOffset(14, 29), Size = UDim2.new(1, -20, 0, 22), TextTruncate = Enum.TextTruncate.AtEnd,
            })
            value.Text = "0"
            A.cards[tile[1]] = { set = function(raw) assign(value, raw) end }
        end
    end

    -- Kartu status: titik warna, judul, dan penjelasan singkat
    function Kit.status(page, name)
        local frame = card(block(page))
        make("UIPadding", {
            PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14),
            PaddingTop = UDim.new(0, 12), PaddingBottom = UDim.new(0, 12),
        }, frame)
        local dot = make("Frame", {
            Position = UDim2.fromOffset(0, 5), Size = UDim2.fromOffset(8, 8), BorderSizePixel = 0,
            BackgroundColor3 = Color3.fromHex(COLORS.idle),
        }, frame)
        make("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
        local title = text(frame, 17, "text", "SemiBold", {
            Position = UDim2.fromOffset(18, 0), Size = UDim2.new(1, -18, 0, 18), TextTruncate = Enum.TextTruncate.AtEnd,
        })
        local detail = text(frame, 15, "muted", "Medium", {
            Position = UDim2.fromOffset(18, 22), Size = UDim2.new(1, -18, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
            TextWrapped = true, LineHeight = 1.15,
        })
        A.cards[name] = {
            set = function(heading, body, tone)
                assign(title, heading)
                assign(detail, body)
                dot.BackgroundColor3 = Color3.fromHex(COLORS[tone] or COLORS.idle)
            end,
        }
    end

    -- Daftar rapi: nama + keterangan di kiri, nilai + tanda di kanan
    function Kit.list(page, name, heading, empty)
        local frame = card(block(page))
        make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, frame)
        local head = make("Frame", { LayoutOrder = 0, Size = UDim2.new(1, 0, 0, 40), BackgroundTransparency = 1 }, frame)
        text(head, 16, "text", "SemiBold", { Position = UDim2.fromOffset(14, 0), Size = UDim2.new(0.6, 0, 1, 0) }).Text = heading
        local count = text(head, 14, "muted", "Medium", {
            AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 0), Size = UDim2.new(0.4, 0, 1, 0),
            TextXAlignment = Enum.TextXAlignment.Right,
        })
        local blank = text(frame, 14, "muted", "Medium", {
            LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 40), Position = UDim2.fromOffset(14, 0),
        })
        make("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingBottom = UDim.new(0, 8) }, blank)
        blank.Text = empty
        local rows = {}
        local function rowAt(index)
            if rows[index] then
                return rows[index]
            end
            local row = make("Frame", { LayoutOrder = index + 1, Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1 }, frame)
            make("Frame", {
                Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -28, 0, 1), BorderSizePixel = 0,
                BackgroundColor3 = Color3.fromHex(COLORS.text), BackgroundTransparency = 0.93,
            }, row)
            local cell = {
                frame = row,
                title = text(row, 15, "text", "Medium", {
                    Position = UDim2.fromOffset(14, 7), Size = UDim2.new(0.62, -14, 0, 17), TextTruncate = Enum.TextTruncate.AtEnd,
                }),
                note = text(row, 13, "muted", "Medium", {
                    Position = UDim2.fromOffset(14, 25), Size = UDim2.new(0.62, -14, 0, 14), TextTruncate = Enum.TextTruncate.AtEnd,
                }),
                value = text(row, 15, "text", "SemiBold", {
                    AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 7), Size = UDim2.new(0.38, 0, 0, 17),
                    TextXAlignment = Enum.TextXAlignment.Right,
                }),
                tag = text(row, 13, "muted", "Medium", {
                    AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 25), Size = UDim2.new(0.38, 0, 0, 14),
                    TextXAlignment = Enum.TextXAlignment.Right,
                }),
            }
            rows[index] = cell
            return cell
        end
        A.cards[name] = {
            set = function(summary, items)
                assign(count, summary)
                blank.Visible = #items == 0
                for index, item in ipairs(items) do
                    local cell = rowAt(index)
                    cell.frame.Visible = true
                    assign(cell.title, item.title)
                    assign(cell.note, item.note)
                    assign(cell.value, item.value)
                    assign(cell.tag, item.tag)
                    cell.tag.TextColor3 = Color3.fromHex(COLORS[item.tone] or COLORS.muted)
                end
                for index = #items + 1, #rows do
                    rows[index].frame.Visible = false
                end
            end,
        }
    end

    function Kit.set(name, ...)
        local target = A.cards[name]
        if target then
            target.set(...)
        end
    end
end

-- Elemen WindUI yang disembunyikan tidak memakan tempat, jadi hanya pilihan yang relevan yang terlihat
local function show(element, visible)
    pcall(function() element.ElementFrame.Visible = visible == true end)
end

-- Dropdown satu pilihan yang ikut diperbarui saat config dimuat atau direset
local function addChoice(A, tab, section, field, values, title, desc, changed)
    local dropdown = tab:Dropdown({
        Title = title,
        Desc = desc,
        Values = values,
        Value = section[field],
        Callback = function(value)
            local picked = single(value)
            if picked and table.find(values, picked) and picked ~= section[field] then
                section[field] = picked
                A.save()
                if changed then
                    changed()
                end
            end
        end,
    })
    A.bind(function()
        dropdown:Select(section[field])
        if changed then
            changed()
        end
    end)
    return dropdown
end

local function addText(A, tab, section, field, title, desc, placeholder)
    local input = tab:Input({
        Title = title,
        Desc = desc,
        Value = section[field],
        Placeholder = placeholder,
        Callback = function(value)
            section[field] = Logic.trim(value)
            A.save()
        end,
    })
    A.bind(function() input:Set(section[field]) end)
    return input
end

local function addSwitch(A, tab, section, field, title, desc, changed)
    local toggle = tab:Toggle({
        Title = title,
        Desc = desc,
        Value = section[field] == true,
        Callback = function(on)
            section[field] = on == true
            A.save()
            if changed then
                changed()
            end
        end,
    })
    A.bind(function() toggle:Set(section[field] == true, false) end)
    return toggle
end

-- Dropdown multi-select dengan search. Tombol Select All/Clear hanya untuk filter wajib (tanpa desc). Pilihan kosong tetap kosong.
local function addFilterPicker(A, tab, section, field, title, values, desc, changed)
    local known = {}
    for _, name in ipairs(values) do
        known[name] = true
    end
    local function clean()
        local list = {}
        for _, name in ipairs(section[field]) do
            if known[name] then
                table.insert(list, name)
            end
        end
        section[field] = table.clone(list)
        return list
    end
    local function store(list)
        section[field] = list
        A.save()
        if changed then
            changed()
        end
    end
    local dropdown = tab:Dropdown({
        Title = title,
        Desc = desc or "Choose at least one",
        Values = values,
        Value = clean(),
        Multi = true,
        AllowNone = true,
        SearchBarEnabled = true,
        Callback = function(selected)
            store(normalizeList(selected))
        end,
    })
    A.bind(function() dropdown:Select(clean()) end)
    if desc then
        return dropdown
    end
    local row = tab:Group({})
    row:Button({
        Title = "Select All",
        Icon = "check-check",
        Callback = function()
            store(table.clone(values))
            dropdown:Select(table.clone(values))
        end,
    })
    row:Button({
        Title = "Clear",
        Icon = "x",
        Callback = function()
            store({})
            dropdown:Select({})
        end,
    })
    return dropdown
end

local function addMatchMode(A, tab, section, changed)
    addChoice(A, tab, section, "match", { "Exact", "Contains Any" }, "Multi-Mutation Match",
        "Exact needs every mutation selected. Contains Any needs one", changed)
end

-- Anti AFK: input virtual hanya saat Roblox menandai pemain idle (tanpa hook).
-- VirtualUser mereset timer idle Roblox. AfkHopClient milik game menghitung idle dari
-- UserInputService.InputBegan, yang hanya terpicu oleh ketukan tombol (F15 tidak dipakai game).
local function setupAntiAfk(A)
    local VirtualUser = game:GetService("VirtualUser")
    local VirtualInput = game:GetService("VirtualInputManager")
    A.afkCount = 0
    A.STATE.connect(LocalPlayer.Idled, function()
        if not A.cfg.antiAfk or not A.STATE.alive() then
            return
        end
        local ok, err = pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
            VirtualInput:SendKeyEvent(true, Enum.KeyCode.F15, false, game)
            task.wait(0.05)
            VirtualInput:SendKeyEvent(false, Enum.KeyCode.F15, false, game)
        end)
        if ok then
            A.afkCount = A.afkCount + 1
        else
            A.fail("Anti AFK: " .. tostring(err))
        end
    end)
end

-- Bar ringkas di tengah atas layar selama window diminimalkan
local function setupMiniBar(A)
    local STATE, Window = A.STATE, A.Window
    local TweenService = game:GetService("TweenService")
    local UserInputService = game:GetService("UserInputService")
    local FONT = "rbxasset://fonts/families/GothamSSm.json"

    local function make(class, props, parent)
        local item = Instance.new(class)
        for key, value in pairs(props) do
            item[key] = value
        end
        item.Parent = parent
        return item
    end

    local gui = make("ScreenGui", {
        Name = "QBX_ChopMiniBar",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        DisplayOrder = 9999,
        Enabled = false,
    })
    STATE.onCleanup(function() gui:Destroy() end)
    local okParent = pcall(function()
        gui.Parent = type(gethui) == "function" and gethui() or game:GetService("CoreGui")
    end)
    if not okParent then
        gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
    end

    -- Posisi terakhir disimpan; selalu dijepit agar tetap terlihat di layar
    local bar
    local function place(x, y)
        local view, size = gui.AbsoluteSize, bar.AbsoluteSize
        local reach = math.max(0, (view.X - size.X) / 2)
        return UDim2.new(0.5, math.clamp(x, -reach, reach), 0, math.clamp(y, 0, math.max(0, view.Y - size.Y)))
    end
    bar = make("TextButton", {
        Name = "Bar",
        Text = "",
        AutoButtonColor = false,
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 0, 8),
        Size = UDim2.fromOffset(0, 46),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundColor3 = Color3.fromHex("#0F172A"),
        BackgroundTransparency = 0.04,
        BorderSizePixel = 0,
    }, gui)
    make("UICorner", { CornerRadius = UDim.new(1, 0) }, bar)
    local stroke = make("UIStroke", {
        Color = Color3.fromHex("#38BDF8"),
        Transparency = 0.65,
        Thickness = 1,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, bar)
    make("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 14) }, bar)
    make("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        VerticalAlignment = Enum.VerticalAlignment.Center,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 10),
    }, bar)

    local logo, isCustom = A.UI.loadHubLogo()
    if isCustom then
        make("ImageLabel", {
            Image = logo,
            LayoutOrder = 1,
            Size = UDim2.fromOffset(30, 30),
            BackgroundTransparency = 1,
            ScaleType = Enum.ScaleType.Fit,
        }, bar)
    end

    local function label(parent, order, size, color, weight, text)
        return make("TextLabel", {
            Text = text,
            LayoutOrder = order,
            Size = UDim2.fromOffset(0, size + 4),
            AutomaticSize = Enum.AutomaticSize.X,
            BackgroundTransparency = 1,
            TextSize = size,
            TextColor3 = Color3.fromHex(color),
            TextXAlignment = Enum.TextXAlignment.Left,
            FontFace = Font.new(FONT, weight),
        }, parent)
    end
    local function column(order)
        local frame = make("Frame", {
            LayoutOrder = order,
            Size = UDim2.fromOffset(0, 34),
            AutomaticSize = Enum.AutomaticSize.X,
            BackgroundTransparency = 1,
        }, bar)
        make("UIListLayout", {
            SortOrder = Enum.SortOrder.LayoutOrder,
            VerticalAlignment = Enum.VerticalAlignment.Center,
            Padding = UDim.new(0, 1),
        }, frame)
        return frame
    end
    local function divider(order)
        make("Frame", {
            LayoutOrder = order,
            Size = UDim2.fromOffset(1, 22),
            BackgroundColor3 = Color3.fromHex("#334155"),
            BorderSizePixel = 0,
        }, bar)
    end

    local left = column(2)
    label(left, 1, 13, "#F8FAFC", Enum.FontWeight.Bold, "QUANTUMBLOXHUB")
    local status = label(left, 2, 11, "#94A3B8", Enum.FontWeight.Medium, "Idle")
    divider(3)
    local right = column(4)
    local points = label(right, 1, 13, "#F8FAFC", Enum.FontWeight.Bold, "0")
    label(right, 2, 11, "#94A3B8", Enum.FontWeight.Medium, "Points")
    divider(5)
    label(bar, 6, 12, "#7DD3FC", Enum.FontWeight.Bold, "Open")

    function A.updateMiniBar(text, active)
        if not gui.Enabled then
            return
        end
        status.Text = #text > 34 and text:sub(1, 31) .. "..." or text
        status.TextColor3 = Color3.fromHex(active and "#4ADE80" or "#94A3B8")
        points.Text = Logic.format(A.balance("points"))
    end

    STATE.connect(bar.MouseEnter, function() stroke.Transparency = 0.2 end)
    STATE.connect(bar.MouseLeave, function() stroke.Transparency = 0.65 end)

    -- Bisa digeser; sentuhan tanpa geser membuka kembali window
    local drag, moved
    STATE.connect(bar.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            drag, moved = { input = input, from = input.Position, at = bar.Position }, false
        end
    end)
    STATE.connect(UserInputService.InputChanged, function(input)
        if not drag or (input ~= drag.input and input.UserInputType ~= Enum.UserInputType.MouseMovement) then
            return
        end
        local delta = input.Position - drag.from
        if moved or delta.Magnitude > 8 then
            moved, drag.moved = true, true
            bar.Position = place(drag.at.X.Offset + delta.X, drag.at.Y.Offset + delta.Y)
        end
    end)
    STATE.connect(UserInputService.InputEnded, function(input)
        if drag and (input == drag.input or input.UserInputType == Enum.UserInputType.MouseButton1) then
            local dragged = drag.moved
            drag = nil
            if dragged then
                A.cfg.barX, A.cfg.barY = bar.Position.X.Offset, bar.Position.Y.Offset
                A.save()
            end
        end
    end)
    STATE.connect(bar.Activated, function()
        if not moved then
            Window:Open()
        end
    end)

    Window:OnClose(function()
        if not STATE.alive() then
            return
        end
        drag, moved = nil, false
        gui.Enabled = true
        A.refreshStatus()
        local home = place(A.cfg.barX, A.cfg.barY)
        bar.Position = home - UDim2.fromOffset(0, 60)
        TweenService:Create(bar, TweenInfo.new(0.3, Enum.EasingStyle.Quint), { Position = home }):Play()
    end)
    Window:OnOpen(function() gui.Enabled = false end)
    -- Menutup permanen lewat tombol X memanggil Close dulu, lalu Destroy
    Window:OnDestroy(function() gui.Enabled = false end)
    A.miniBar = gui
end

local function buildTradeTab(A)
    local cfg, STATE = A.cfg, A.STATE
    local page = A.Window:Tab({ Title = "Trade", Icon = "arrow-left-right" })
    A.tabs.trade = page

    A.Kit.tiles(page, { { "points", "Points" }, { "choco", "Choco" }, { "matching", "Matching Fruits" } })
    A.Kit.status(page, "trade")
    A.toggles.trade = page:Toggle({
        Title = "Auto Trade",
        Desc = "Sends everything chosen below to the target, then turns off by itself",
        Value = false,
        Callback = function(on)
            if on == true then
                A.startTrade()
            else
                A.stopTrade()
            end
        end,
    })

    -- ---------- Target ----------
    local tab = panel(page, "Target Player", "user", true)
    local picker, manual
    local function arrange()
        show(picker, cfg.targetMode ~= "Manual Input")
        show(manual, cfg.targetMode == "Manual Input")
    end
    local mode = tab:Dropdown({
        Title = "Choose By",
        Values = { "Select Player", "Manual Input" },
        Value = cfg.targetMode,
        Callback = function(value)
            A.setTarget(single(value) == "Manual Input" and "Manual Input" or "Select Player")
            arrange()
        end,
    })
    widen(mode)

    local function names()
        local list = {}
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer then
                table.insert(list, player.Name)
            end
        end
        table.sort(list, function(a, b) return a:lower() < b:lower() end)
        return list
    end
    local refreshing = false
    picker = tab:Dropdown({
        Title = "Player",
        Desc = "In this server",
        Values = names(),
        Value = cfg.targetSelected ~= "" and cfg.targetSelected or nil,
        SearchBarEnabled = true,
        Callback = function(value)
            local name = single(value)
            if refreshing or not name or name == cfg.targetSelected then
                return
            end
            cfg.targetSelected = name
            if cfg.targetMode == "Select Player" then
                cfg.targetUserId = 0
            end
            A.save()
        end,
    })
    widen(picker)
    local function refresh()
        task.defer(function()
            if STATE.alive() then
                refreshing = true
                pcall(function() picker:Refresh(names()) end)
                task.wait(0.1)
                refreshing = false
            end
        end)
    end
    STATE.connect(Players.PlayerAdded, refresh)
    STATE.connect(Players.PlayerRemoving, function() task.delay(0.3, refresh) end)

    manual = tab:Input({
        Title = "Username",
        Desc = "Exact username, not the display name",
        Value = cfg.targetManual,
        Placeholder = "Username",
        Callback = function(value)
            local name = Logic.trim(value)
            if name:lower() ~= cfg.targetManual:lower() and cfg.targetMode == "Manual Input" then
                cfg.targetUserId = 0
            end
            cfg.targetManual = name
            A.save()
        end,
    })
    arrange()
    A.bind(function()
        mode:Select(cfg.targetMode)
        picker:Select(cfg.targetSelected ~= "" and cfg.targetSelected or nil)
        manual:Set(cfg.targetManual)
        arrange()
    end)

    -- ---------- Isi trade ----------
    local sendNames = { LABELS.points, LABELS.choco, LABELS.fruits }
    local boxes = {}
    local function arrangeBoxes()
        for kind, box in pairs(boxes) do
            show(box, table.find(cfg.send, LABELS[kind]) ~= nil)
        end
    end
    tab = panel(page, "What to Send", "package", true)
    widen(addFilterPicker(A, tab, cfg, "send", "Send", sendNames, "Settings appear below", arrangeBoxes), 214)

    for _, info in ipairs({ { "points", "coins" }, { "choco", "candy" } }) do
        local kind = info[1]
        local section = cfg[kind]
        local box = panel(page, LABELS[kind], info[2], true)
        boxes[kind] = box
        local amount
        local function arrangeAmount()
            show(amount, section.mode ~= "All")
        end
        addChoice(A, box, section, "mode", { "Amount", "All" }, "How Much", "The total to send, not per trade", function()
            arrangeAmount()
        end)
        amount = addText(A, box, section, "amount", "Amount", "Examples: 1500, 1.5K, 2M", "1.5K")
        addText(A, box, section, "keep", "Keep Minimum", "Balance that is never sent", "0")
        arrangeAmount()
    end

    local box = panel(page, "Fruits", "apple", true)
    boxes.fruits = box
    addFilterPicker(A, box, cfg.trade, "types", "Fruit Type", A.tradeFruits)
    addFilterPicker(A, box, cfg.trade, "mutations", "Mutation", A.mutationNames)
    addMatchMode(A, box, cfg.trade)
    local custom
    local function arrangeQuantity()
        show(custom, cfg.trade.quantity == "Custom")
    end
    addChoice(A, box, cfg.trade, "quantity", { "1", "Custom", "All" }, "Quantity", "Locked and equipped fruits are always skipped", function()
        arrangeQuantity()
    end)
    custom = addText(A, box, cfg.trade, "custom", "Custom Quantity", "Sent in batches of " .. TRADE_MAX_ITEMS, "10")
    arrangeQuantity()
    arrangeBoxes()
    A.bind(arrangeBoxes)

    page:Space()
    A.Kit.list(page, "sent", "Sent This Session", "Nothing sent yet")
end

local function buildAcceptTab(A)
    local cfg = A.cfg
    local page = A.Window:Tab({ Title = "Auto Accept", Icon = "handshake" })
    A.tabs.accept = page
    A.Kit.tiles(page, { { "gotTrades", "Trades" }, { "gotFruits", "Fruits" }, { "gotPoints", "Points", "good" }, { "gotChoco", "Choco" } })
    A.Kit.status(page, "accept")
    A.toggles.accept = page:Toggle({
        Title = "Auto Accept",
        Desc = "Accepts trades from your target only. Everyone else is ignored",
        Value = false,
        Callback = function(on)
            A.setAccept(on)
            cfg.active.accept = on == true
            A.save()
        end,
    })
    local tab = panel(page, "Options", "sliders-horizontal", true)
    addSwitch(A, tab, cfg, "autoReady", "Auto Ready", "Readies when the offer is stable and your side is empty. Cancels if the offer changes", function()
        A.setAccept(A.accept.request)
    end)
    tab:Button({
        Title = "Change Target",
        Desc = "The target is shared with the Trade tab",
        Icon = "user",
        Callback = function() A.tabs.trade:Select() end,
    })
    page:Space()
    A.Kit.list(page, "received", "Received This Session", "Nothing received yet")
end

local function buildDeleteTab(A)
    local cfg, STATE, Kit = A.cfg, A.STATE, A.Kit
    local page = A.Window:Tab({ Title = "Auto Delete", Icon = "trash-2" })
    A.tabs.delete = page

    Kit.tiles(page, { { "todelete", "Matching Now", "warn" }, { "guarded", "Protected", "good" }, { "deleted", "Deleted" } })
    Kit.status(page, "delete")
    local function off()
        A.switchOff("delete", function() return not A.deleteOn end)
    end
    local asking = false
    A.toggles.delete = page:Toggle({
        Title = "Auto Delete",
        Desc = "Deletes fruits that match your selection. Locked and equipped fruits are never deleted",
        Value = false,
        Callback = function(on)
            if on ~= true then
                if A.deleteOn then
                    A.setAutoDelete(false)
                end
                return
            end
            if asking or A.deleteOn then
                return
            end
            if A.filterEmpty(cfg.delete) then
                STATE.notify("Auto Delete", "Choose at least one fruit and one mutation first", 4)
                off()
                return
            end
            asking = true
            local list, guarded = A.deletable()
            local text = string.format("%d %s will be deleted now. New fruits that match are deleted too while this is on. You get nothing back.",
                #list, #list == 1 and "fruit" or "fruits")
            if guarded > 0 then
                text = text .. string.format(" %d rare %s protected.", guarded, guarded == 1 and "fruit is" or "fruits are")
            end
            A.Window:Dialog({
                Title = "Turn on Auto Delete?",
                Icon = "trash-2",
                Content = text,
                Width = 360,
                Buttons = {
                    { Title = "Cancel", Variant = "Secondary", Callback = function()
                        asking = false
                        off()
                    end },
                    { Title = "Turn On", Variant = "Primary", Callback = function()
                        asking = false
                        A.setAutoDelete(true)
                    end },
                },
            })
        end,
    })

    -- Pilihan yang diubah saat menyala tidak boleh langsung menghapus fruit
    local function changed()
        if A.deleteOn then
            A.setAutoDelete(false)
            off()
            STATE.notify("Auto Delete", "Turned off because the selection changed. Turn it on again when ready", 5)
        end
    end
    local tab = panel(page, "Fruits to Delete", "apple", true)
    addFilterPicker(A, tab, cfg.delete, "types", "Fruit Type", A.tradeFruits, nil, changed)
    addFilterPicker(A, tab, cfg.delete, "mutations", "Mutation", A.mutationNames, nil, changed)
    addMatchMode(A, tab, cfg.delete, changed)

    tab = panel(page, "Safety", "shield-check", true)
    addSwitch(A, tab, cfg.delete, "protect", "Protect Rare Fruits",
        "Never deletes Giant fruits or these mutations: " .. table.concat(A.rareNames, ", "), changed)
    tab:Button({
        Title = "Undo Last Delete",
        Desc = "Works for a few seconds after a delete, and turns Auto Delete off",
        Icon = "undo-2",
        Callback = function()
            local ok, message = A.undoDelete()
            STATE.notify(ok and "Fruits restored" or "Undo", message, 4)
        end,
    })

    page:Space()
    Kit.list(page, "deletedList", "Recently Deleted", "Nothing deleted yet")
end

local function buildSellTab(A)
    local cfg, STATE, Kit = A.cfg, A.STATE, A.Kit
    local sell, hook = cfg.sell, cfg.webhook
    local page = A.Window:Tab({ Title = "Auto Sell", Icon = "store" })
    A.tabs.sell = page

    Kit.tiles(page, { { "earned", "Points Earned", "good" }, { "sold", "Sold" }, { "onsale", "On Sale" }, { "waiting", "In Backpack" } })
    Kit.status(page, "sell")
    A.toggles.sell = page:Toggle({
        Title = "Auto Sell",
        Desc = "Sells your most valuable unlocked fruits first, keeps the best price, and swaps out listings that cannot sell",
        Value = false,
        Callback = function(on)
            if on == true or A.sellOn then
                A.setAutoSell(on == true)
                A.queueWalk()
            end
            cfg.active.sell = on == true
            A.save()
        end,
    })

    addSwitch(A, page, sell, "fast", "Fast Sell",
        "Sells quickly even if cheap. Prices drop every 3 minutes until bought, down to 10 Points. Lowest Price is not used")

    local tab = panel(page, "Walk to Market", "footprints", true)
    addSwitch(A, tab, sell, "walk", "Walk to Market",
        "Walks to the market when Auto Sell starts and after a respawn. Move yourself to stop the walk", function()
            A.queueWalk()
        end)
    A.cards.walk = tab:Paragraph({ Title = "Status", Desc = A.walkStatus })
    tab:Button({
        Title = "Walk Now",
        Icon = "footprints",
        Callback = function()
            A.walkToMarket()
        end,
    })

    tab = panel(page, "Discord Notifications", "bell")
    A.cards.webhook = tab:Paragraph({ Title = "Not connected", Desc = "Paste a webhook URL to get a message when a fruit is sold" })
    local input
    input = tab:Input({
        Title = "Webhook URL",
        Desc = "Saved on this device only and hidden after saving",
        Value = "",
        Placeholder = "Paste URL here",
        Callback = function(value)
            if Logic.trim(value) == "" then
                return
            end
            if A.setWebhook(value) then
                STATE.notify("Discord Notifications", "Webhook saved. Press Send Test to check it", 4)
                if A.toggles.webhook then
                    A.toggles.webhook:Set(true)
                end
            else
                STATE.notify("Discord Notifications", "That is not a Discord webhook URL", 4)
            end
            task.defer(function()
                pcall(function() input:Set("") end)
            end)
        end,
    })
    A.toggles.webhook = tab:Toggle({
        Title = "Notify When Sold",
        Value = hook.enabled == true,
        Callback = function(on)
            hook.enabled = on == true
            A.save()
        end,
    })
    local row = tab:Group({})
    row:Button({
        Title = "Send Test",
        Icon = "send",
        Callback = function()
            if not A.testWebhook() then
                STATE.notify("Discord Notifications", "Paste a webhook URL first", 3)
            end
        end,
    })
    row:Button({ Title = "Remove", Icon = "trash-2", Callback = function() A.removeWebhook() end })

    tab = panel(page, "Options", "sliders-horizontal")
    addFilterPicker(A, tab, sell, "keepTypes", "Never Sell: Fruits", A.fruits, "These fruits stay in your backpack")
    addFilterPicker(A, tab, sell, "keepMutations", "Never Sell: Mutations", A.mutationNames, "Fruits with any of these stay in your backpack")
    local lowest = tab:Input({
        Title = "Lowest Price",
        Desc = "Never sells below this, except with Fast Sell. The market minimum is " .. MARKET_MIN_PRICE .. " Points",
        Value = tostring(sell.lowest),
        Placeholder = tostring(MARKET_MIN_PRICE),
        Callback = function(value)
            local number, why = Logic.parseAmount(value)
            if Logic.trim(value) == "" then
                number = MARKET_MIN_PRICE
            end
            if not number then
                STATE.notify("Lowest Price", why .. ". Previous value kept", 3)
                return
            end
            sell.lowest = math.max(MARKET_MIN_PRICE, number)
            A.save()
        end,
    })
    A.bind(function() lowest:Set(tostring(sell.lowest)) end)
    local after = tab:Slider({
        Title = "Lower Price After",
        Desc = "Not used by Fast Sell. Minutes without a sale before the price drops. Starts at 10% and grows. Each relist costs the 2% market fee",
        Value = { Min = 10, Max = 180, Default = sell.dropAfter },
        Step = 5,
        Callback = function(value)
            sell.dropAfter = math.clamp(tonumber(value) or 30, 10, 180)
            A.save()
        end,
    })
    A.bind(function() after:Set(sell.dropAfter) end)

    page:Space()
    Kit.list(page, "listings", "On Sale", "Nothing on sale yet")
end

local function buildSettingsTab(A)
    local cfg, STATE = A.cfg, A.STATE
    local page = A.Window:Tab({ Title = "Settings", Icon = "settings" })
    A.tabs.settings = page
    A.Kit.status(page, "config")

    local tab = panel(page, "Configuration", "save", true)
    addSwitch(A, tab, cfg, "resume", "Resume Last Session",
        "Turns Auto Accept and Auto Sell back on next time if they were on. Auto Trade and Auto Delete always start off")

    local function confirm(title, content, action, run)
        A.Window:Dialog({
            Title = title,
            Content = content,
            Width = 360,
            Buttons = {
                { Title = "Cancel", Variant = "Secondary", Callback = function() end },
                { Title = action, Variant = "Primary", Callback = run },
            },
        })
    end
    local row = tab:Group({})
    row:Button({
        Title = "Save Config",
        Icon = "save",
        Callback = function()
            local ok = A.saveConfig()
            STATE.notify("Config", ok and "Saved. Use Load Config to come back to it" or "Your executor does not allow writing files", 4)
        end,
    })
    row:Button({
        Title = "Load Config",
        Icon = "folder-open",
        Callback = function()
            if not A.savedAt then
                STATE.notify("Config", "No saved config yet. Press Save Config first", 4)
                return
            end
            confirm("Load saved config?", "Your current settings are replaced and running features are turned off.", "Load", function()
                STATE.notify("Config", A.loadConfig() and "Saved config loaded" or "The saved config could not be read", 4)
            end)
        end,
    })
    row:Button({
        Title = "Reset Config",
        Icon = "rotate-ccw",
        Callback = function()
            confirm("Reset all settings?", "Everything goes back to default and running features are turned off. Your saved config and Discord webhook are kept.", "Reset", function()
                A.resetConfig()
                STATE.notify("Config", "Settings are back to default", 4)
            end)
        end,
    })

    tab = panel(page, "General", "sliders-horizontal", true)
    addSwitch(A, tab, cfg, "antiAfk", "Anti AFK", "Prevents the idle kick and the AFK server hop")
    local timeout = tab:Slider({
        Title = "Trade Timeout",
        Desc = "Cancels a trade after this many seconds without any change",
        Value = { Min = 20, Max = 180, Default = cfg.tradeTimeout },
        Step = 5,
        Callback = function(value)
            cfg.tradeTimeout = math.clamp(tonumber(value) or 60, 20, 180)
            A.save()
        end,
    })
    A.bind(function() timeout:Set(cfg.tradeTimeout) end)
end

local function setupUI(A)
    A.tabs, A.cards = {}, {}
    A.toggles = A.toggles or {}
    setupKit(A)
    local Kit = A.Kit
    -- Paragraph WindUI hanya ditulis ulang saat isinya berubah
    local shown = {}
    local function setParagraph(name, title, desc)
        local card, key = A.cards[name], title .. "\0" .. desc
        if card and shown[name] ~= key then
            shown[name] = key
            pcall(function()
                card:SetTitle(title)
                card:SetDesc(desc)
            end)
        end
    end

    buildTradeTab(A)
    buildAcceptTab(A)
    buildSellTab(A)
    buildDeleteTab(A)
    buildSettingsTab(A)

    local function progress()
        local parts = {}
        for _, kind in ipairs(SEND_KINDS) do
            local job = A.jobs[kind]
            if job then
                table.insert(parts, string.format("%s %s/%s", LABELS[kind], Logic.format(job.sent), Logic.format(job.total)))
            end
        end
        return #parts > 0 and table.concat(parts, ", ") or "None"
    end

    local function listingRows()
        local rows = {}
        local now = (A.marketClock or os.time()) + (A.marketClock and os.clock() or 0)
        for _, listing in ipairs(A.listings) do
            local view = type(listing.Item) == "table" and listing.Item or {}
            local mutations, giant = Logic.splitMutations(view.Mutation), tonumber(view.Giant) or 0
            local left = math.max(0, (tonumber(listing.EndsAt) or now) - now)
            local tag, tone = "Listed", "muted"
            if listing.Shown == true then
                local rival = A.rivals[Logic.comboLabel(tostring(view.Name), mutations, view.Giant)]
                local lowest = rival and (not rival.price or (tonumber(listing.Price) or 0) < rival.price)
                tag, tone = lowest and "Lowest price" or "Visible", "good"
            elseif listing.Shown == false then
                local ahead = tonumber(listing.Ahead) or 0
                tag, tone = ahead > 0 and ("Hidden, " .. ahead .. " cheaper") or "Waiting", "warn"
            end
            table.insert(rows, {
                title = tostring(view.Name or view.Kind) .. (giant > 0 and " +" .. giant .. "%" or ""),
                note = (#mutations > 0 and table.concat(mutations, " + ") or NO_MUTATION) .. "  |  " .. math.ceil(left / 3600) .. "h left",
                value = Logic.format(listing.Price) .. (listing.Currency == "Points" and " P" or " " .. tostring(listing.Currency)),
                tag = tag,
                tone = tone,
            })
        end
        return rows
    end

    local function update()
        local player = A.resolveTarget()
        local targetText = A.targetName() == "" and "none, choose one in the Trade tab" or A.targetName() .. ", not in this server"
        if player then
            local distance = A.distanceTo(player)
            targetText = player.Name .. ", " .. (distance < math.huge and (math.floor(distance + 0.5) .. " studs away") or "too far away or not spawned")
        end
        -- Error hanya tampil sebentar agar pesan lama tidak menetap di layar
        local recent = A.lastErrorAt and os.clock() - A.lastErrorAt < 45
        local errorText = recent and "\n" .. A.lastError or ""

        Kit.set("points", Logic.format(A.balance("points")))
        Kit.set("choco", Logic.format(A.balance("choco")))
        Kit.set("matching", A.filterEmpty(A.cfg.trade) and "-" or tostring(#A.collect(A.filterOf(A.cfg.trade), "trade")))
        local lines = { "Target: " .. targetText }
        if next(A.jobs) then
            table.insert(lines, string.format("Progress: %s, batch %d of %d", progress(), A.stats.batch, A.stats.batches))
        end
        Kit.set("trade", A.tradeStatus, table.concat(lines, "\n") .. errorText, recent and "bad" or next(A.jobs) and "good" or "idle")
        Kit.set("sent", #A.history.sent > 0 and (A.stats.trades .. (A.stats.trades == 1 and " trade" or " trades")) or "", A.history.sent)

        local accepting = A.accept.request
        Kit.set("gotTrades", tostring(A.stats.received))
        Kit.set("gotFruits", tostring(A.stats.gotFruits))
        Kit.set("gotPoints", Logic.format(A.stats.gotPoints))
        Kit.set("gotChoco", Logic.format(A.stats.gotChoco))
        Kit.set("accept", accepting and A.acceptStatus or "Off", "Target: " .. targetText .. errorText,
            recent and "bad" or accepting and "good" or "idle")
        Kit.set("received", "", A.history.received)

        local matching, guarded = A.deletable()
        Kit.set("deleted", tostring(A.deleteStats.deleted))
        Kit.set("todelete", A.filterEmpty(A.cfg.delete) and "-" or tostring(#matching))
        Kit.set("guarded", A.filterEmpty(A.cfg.delete) and "-" or tostring(guarded))
        Kit.set("delete", A.deleteStatus, A.deleteDetail, A.deleteOn and "good" or "idle")
        Kit.set("deletedList", A.undoLeft() > 0 and ("Undo available, " .. math.ceil(A.undoLeft()) .. "s") or "", A.history.deleted)

        Kit.set("config", A.saveFailed and "Settings could not be saved" or "Settings are saved automatically",
            (A.saveFailed and "Your executor does not allow writing files" or "Your last settings are back the next time you run the script")
            .. "\nSaved config: " .. (A.savedAt and os.date("%d %b %Y, %H:%M", A.savedAt) or "none yet"), A.saveFailed and "bad" or "good")

        Kit.set("earned", Logic.format(A.sellStats.earned))
        Kit.set("sold", tostring(A.sellStats.sold))
        Kit.set("onsale", #A.listings .. "/" .. MARKET_MAX_LISTINGS)
        Kit.set("waiting", tostring(#A.collect(A.sellFilter(), "sell")))
        Kit.set("sell", A.sellStatus, A.sellDetail, A.sellOn and (#A.listings > 0 and "good" or "warn") or "idle")
        local stats = A.sellStats
        Kit.set("listings", stats.listed > 0 and string.format("%d relisted, %d swapped, %s P in fees", stats.relists, stats.swaps, Logic.format(stats.fees)) or "", listingRows())
        local hook = A.cfg.webhook
        local connected = hook.url ~= ""
        setParagraph("webhook", connected and (hook.enabled and "Connected" or "Connected, paused") or "Not connected",
            A.webhookStatus or (connected and "You get a message when a fruit is sold" or "Paste a webhook URL to get a message when a fruit is sold"))

        setParagraph("walk", A.walking and "Walking" or "Status", A.walkStatus)

        local active, summary = true, nil
        if next(A.jobs) then
            summary = A.tradeStatus
        elseif A.deleteOn then
            summary = "Auto Delete: " .. A.deleteStatus
        elseif A.sellOn then
            summary = "Auto Sell: " .. A.sellStatus
        elseif accepting then
            summary = "Auto Accept: " .. A.acceptStatus
        else
            active, summary = false, A.cfg.antiAfk and "Idle, Anti AFK on" or "Idle"
        end
        A.updateMiniBar(summary, active)
    end
    function A.refreshStatus()
        pcall(update)
    end
    setupMiniBar(A)

    A.STATE.spawn(function()
        while A.STATE.alive() do
            local ok, err = pcall(update)
            if not ok then
                A.fail("UI: " .. tostring(err))
            end
            task.wait(0.5)
        end
    end)
    pcall(function() A.tabs.trade:Select() end)
end

-- Dipakai saat config dimuat atau direset: semua fitur berhenti dulu
local function setupStop(A)
    function A.stopFeatures()
        A.stopTrade()
        A.setAccept(false)
        if A.deleteOn then
            A.setAutoDelete(false)
        end
        if A.sellOn then
            A.setAutoSell(false)
        end
        A.stopWalk()
        A.cfg.active.sell, A.cfg.active.accept = false, false
        for _, name in ipairs({ "trade", "accept", "sell", "delete" }) do
            A.toggles[name]:Set(false, false)
        end
    end

    -- Hanya Auto Accept dan Auto Sell, dan hanya jika user menyalakan "Resume Last Session".
    -- Auto Trade dan Auto Delete tidak pernah menyala sendiri.
    local cfg, names = A.cfg, {}
    if cfg.resume ~= true then
        cfg.active.sell, cfg.active.accept = false, false
        return
    end
    for _, info in ipairs({ { "accept", "Auto Accept" }, { "sell", "Auto Sell" } }) do
        if cfg.active[info[1]] == true then
            table.insert(names, info[2])
            A.toggles[info[1]]:Set(true)
        end
    end
    if #names > 0 then
        A.STATE.notify("Session resumed", table.concat(names, " and ") .. " turned on", 5)
    end
end

local function setupTelemetry(A, ctx)
    local Telemetry = ctx.Telemetry or A.STATE.telemetry
    if not Telemetry or type(Telemetry.registerProvider) ~= "function" then
        return
    end
    Telemetry.registerProvider(GAME_KEY, function()
        local fruits = 0
        for _, tool in pairs(A.ownedUids()) do
            if tool:GetAttribute("Fruit") then
                fruits = fruits + 1
            end
        end
        return {
            currency = A.balance("points"),
            specialCurrencies = { chocolate = A.balance("choco") },
            inventoryCounts = { Fruits = fruits },
            progress = "Active",
            activity = next(A.jobs) and "Auto Trade" or A.sellOn and "Auto Sell" or "Idle",
        }
    end)
end

function M.init(ctx)
    ctx = ctx or {}
    local STATE, UI, WindUI = ctx.STATE, ctx.UI, ctx.WindUI
    if not STATE then
        STATE = loadstring(game:HttpGet(BASE_URL .. "/core/lifecycle.lua?t=" .. tostring(os.time())))()(_G.STATE)
    end
    if not UI then
        UI = loadstring(game:HttpGet(BASE_URL .. "/core/ui.lua?t=" .. tostring(os.time())))()
    end
    if not WindUI then
        WindUI = UI.loadWindUI()
    end
    UI.attachNotify(STATE, WindUI)
    STATE.cfg = STATE.cfg or {}

    local A = { STATE = STATE, UI = UI, WindUI = WindUI, toggles = {} }
    M.active = A
    setupConfig(A)
    setupData(A)
    setupSession(A)
    setupSender(A)
    setupReceiver(A)
    setupSeller(A)
    setupWalker(A)
    setupDeleter(A)
    setupWebhook(A)

    -- Opsi tampilan khusus modul ini, tanpa mengubah core/ui.lua
    local Styled = setmetatable({
        CreateWindow = function(_, options)
            options.SideBarWidth = 176
            options.ScrollBarEnabled = true
            options.OpenButton = { Enabled = false }
            return WindUI:CreateWindow(options)
        end,
    }, { __index = WindUI })
    A.Window = UI.createWindow(STATE, Styled, {
        title = "QUANTUMBLOXHUB",
        author = "Chop a Tree and Grow an Egg",
        version = ctx.version or "v1.5.0",
        size = UDim2.fromOffset(680, 500),
    })
    setupAntiAfk(A)
    setupUI(A)
    setupStop(A)
    setupTelemetry(A, ctx)
    return A
end

-- Standalone compatibility: jika dieksekusi langsung tanpa router main.lua
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
