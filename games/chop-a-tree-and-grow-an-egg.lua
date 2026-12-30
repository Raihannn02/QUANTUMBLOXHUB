--[[
    QUANTUMBLOXHUB - Chop a Tree and Grow an Egg Module
    Terisolasi penuh untuk map ini (PlaceId: 86473586185495 / GameId: 10774649708).
    Fitur: Auto Trade (Points, Choco, Fruits), Auto Accept, Auto Sell Market, Auto Delete Fruits,
    berjalan ke player/market, notifikasi Discord, simpan/muat/reset konfigurasi, Anti AFK.
    Tampilan (HUD) dibuat di dalam modul ini, jadi WindUI tidak dipakai.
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
local PRICE_STEP = 0.07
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

-- Ukuran Giant mencapai batas yang diatur di filter
function Logic.isBig(giant, filter)
    return filter.giant ~= nil and (tonumber(giant) or 0) >= filter.giant.min
end

-- types/mutations berupa set {[nama]=true}. Set kosong selalu berarti tidak ada yang cocok.
-- Bila filter punya aturan Giant, fruit sebesar itu hanya mengikuti saklarnya, apa pun jenis dan mutasinya.
function Logic.matches(fruit, mutations, filter, giant)
    if Logic.isBig(giant, filter) then
        return filter.giant.on == true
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

function Logic.median(list)
    if #list == 0 then
        return nil
    end
    local sorted = table.clone(list)
    table.sort(sorted)
    return sorted[math.ceil(#sorted / 2)]
end

-- Harga pasar dari daftar penawaran (terurut naik). Satu listing yang jauh lebih murah dari
-- berikutnya dianggap salah harga dan dilewati, selama harga berikutnya juga masuk akal.
function Logic.marketPrice(offers)
    local low, second, third = offers[1], offers[2], offers[3]
    if second and low < second * 0.6 then
        if third and second >= third * 0.5 or not third and second <= low * 5 then
            return second
        end
    end
    return low
end

-- Harga wajar dari catatan harga beberapa jam terakhir. Memakai nilai tengah, jadi satu penjual
-- yang membanting harga tidak langsung menurunkannya. Hasil: harga, sudah cukup data atau belum.
function Logic.fairPrice(samples)
    local prices, firm = {}, 0
    for _, sample in ipairs(samples or {}) do
        table.insert(prices, sample.p)
        if not sample.g then
            firm = firm + 1
        end
        if sample.s then
            table.insert(prices, sample.p)
            firm = firm + 3
        end
    end
    if #prices == 0 then
        return nil, false
    end
    table.sort(prices)
    return prices[math.floor(#prices / 2) + 1], firm >= 3
end

-- Batas bawah otomatis. Fruit yang lama tertahan di batas ini boleh turun sedikit lagi (patience).
function Logic.floorPrice(fair, firm, patience)
    if not fair then
        return MARKET_MIN_PRICE
    end
    local share = math.max(firm and 0.4 or 0.2, (firm and 0.6 or 0.35) * 0.9 ^ (patience or 0))
    return math.max(MARKET_MIN_PRICE, math.ceil(fair * share))
end

-- Pesaing termurah yang masih bisa dikalahkan tanpa menembus batas bawah, dan jumlah yang lebih murah dari itu
function Logic.rivalPrice(offers, floor)
    for index, price in ipairs(offers) do
        if price > floor then
            return price, index - 1
        end
    end
    return nil, #offers
end

-- Menit tanpa pembeli sebelum harga turun satu langkah: 15, 21, 29, 41, lalu 60
function Logic.dropWait(drops)
    return math.min(60, 15 * 1.4 ^ (drops or 0))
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

-- Harga listing baru: tepat di bawah penjual termurah yang persis sama
function Logic.salePrice(info)
    local price
    if info.own and (not info.competitor or info.own <= info.competitor) then
        price = info.own
    elseif info.competitor then
        price = info.competitor - 1
        -- Satu listing asal mahal bukan harga pasar: jangan ikut jauh di atas harga yang sudah dikenal
        if info.fair and price > info.fair * 3 then
            price = info.fair * 1.5
        end
    elseif info.cheaper then
        return nil, "Some fruits wait because other sellers are far below the usual price"
    else
        price = (info.memo and info.memo.price) or info.reference
    end
    if not price then
        return nil, "Some fruits have no market price yet and stay in your backpack"
    end
    if info.memo and info.memo.stale then
        price = math.min(price, info.memo.price)
    end
    return math.min(MARKET_MAX_PRICE, math.max(info.floor, math.floor(price)))
end

-- Harga baru untuk listing yang kalah murah atau terlalu lama tidak laku; nil berarti biarkan.
-- Selalu satu langkah kecil dan tidak pernah di bawah batas bawah.
function Logic.lowerPrice(info)
    local target, stale
    if info.competitor and info.competitor <= info.price then
        target = info.competitor - math.max(1, math.floor(info.competitor * (info.undercut or 0)))
    elseif info.expired then
        target, stale = math.min(info.price - 1, math.floor(info.price * (1 - PRICE_STEP))), true
    else
        return nil
    end
    target = math.max(info.floor, target)
    if target >= info.price then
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
        walkToTarget = true,
        points = { mode = "Amount", amount = "", keep = "" },
        choco = { mode = "Amount", amount = "", keep = "" },
        trade = { types = {}, mutations = {}, match = "Exact", quantity = "1", custom = "", giant = { on = false, min = 800 } },
        sell = { types = {}, mutations = {}, walk = false, giant = { on = false, min = 800 } },
        delete = { types = {}, mutations = {}, match = "Exact", protect = true },
        webhook = { enabled = true, url = "" },
        autoReady = true,
        resume = false,
        active = { sell = false, accept = false },
        lastSend = {},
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
    A.readJson, A.writeJson = readJson, writeJson

    -- ---------- Save / Load / Reset ----------
    -- Pengaturan aktif selalu tersimpan otomatis. "Save Config" menyimpan satu salinan terpisah
    -- yang bisa dimuat kembali. Webhook, posisi bar, dan status aktif tidak ikut disalin.
    local PRIVATE = { "webhook", "barX", "barY", "active", "lastSend" }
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
        A.migrateSell()
        A.migrateSend()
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
    A.mutationColors = {}

    -- Baca Config game supaya fruit dan mutasi baru dari update langsung dikenali
    local configModule = EggGame and EggGame:FindFirstChild("Config")
    if configModule then
        local ok, found = A.isolated(5, function()
            local config = require(configModule)
            local names, codes, colors = {}, {}, {}
            for key, info in pairs(config.Fruits or {}) do
                local name = type(info) == "table" and info.Name or key
                if type(name) == "string" and name ~= "Meteor Fruit" then
                    table.insert(names, name)
                end
            end
            for key, info in pairs(config.Mutations or {}) do
                if type(info) == "table" and typeof(info.Color) == "Color3" then
                    colors[type(info.Name) == "string" and info.Name or key] = info.Color
                end
                if type(info) == "table" and type(info.MarketCode) == "string" then
                    local name = type(info.Name) == "string" and info.Name or key
                    if type(name) == "string" and name ~= "Normal" then
                        codes[name] = info.MarketCode
                    end
                end
            end
            return { names = names, codes = codes, colors = colors }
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
            A.mutationColors = found.colors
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
            and Logic.matches(item.fruit, item.mutations, filter, item.giant)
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
                    item.big = Logic.isBig(item.giant, filter)
                    table.insert(list, item)
                end
            end
        end
        table.sort(list, function(a, b)
            if a.big ~= b.big then
                return a.big
            end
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
        return { types = toSet(section.types), mutations = toSet(section.mutations), mode = section.match, giant = section.giant }
    end
    function A.filterEmpty(section)
        return (#section.types == 0 or #section.mutations == 0) and not (section.giant and section.giant.on)
    end
    -- Jumlah Giant di Backpack yang mencapai batas ukuran, lepas dari saklarnya
    function A.countBig(section, owner)
        return #A.collect({ types = {}, mutations = {}, giant = { on = true, min = section.giant.min } }, owner)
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

    -- Trade sudah selesai: kosongkan target supaya kiriman berikutnya tidak salah orang
    function A.clearTarget()
        cfg.targetSelected, cfg.targetManual, cfg.targetUserId = "", "", 0
        A.traded = nil
        if A.stopFollow and A.walking == "player" then
            A.stopFollow()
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

    function A.inTreeZone(position)
        if zones and type(zones.isPvP) == "function" then
            local ok, inside = A.isolated(1, zones.isPvP, position)
            return ok and inside == true
        end
        return false
    end

    -- Karakter yang jauh tidak dimuat di client (StreamingEnabled); plot pemiliknya jadi tujuan sementara.
    -- Hasil: posisi, apakah itu posisi karakternya
    function A.locate(player)
        local root = A.rootOf(player)
        if root then
            return root.Position, true
        end
        local plots = workspace:FindFirstChild("Plots")
        local plot = plots and plots:FindFirstChild("Plot" .. tostring(player:GetAttribute("PlotId")))
        local frame = plot and plot:GetAttribute("Frame")
        return typeof(frame) == "CFrame" and frame.Position or nil, false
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
        if A.inTreeZone(root.Position) then
            return false, who .. " inside the tree zone"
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
                session.countdownAt = session.countdownAt or os.clock()
            else
                session.countdownAt = nil
            end
            session.bothReady = session.bothReady or (data.readyMine == true and data.readyTheirs == true)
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

    -- Hasil: jumlah total, alasan bila gagal, jumlah Giant di dalamnya.
    -- "How Many" hanya untuk fruit yang dipilih; semua Giant yang cukup besar ditambahkan di atasnya.
    function A.planFruits()
        local info = cfg.trade
        if #info.types == 0 and not info.giant.on then
            return nil, "Select at least one Fruit Type"
        elseif #info.types > 0 and #info.mutations == 0 then
            return nil, "Select at least one Mutation"
        end
        local list, big = A.collect(A.filterOf(info), "trade"), 0
        for _, item in ipairs(list) do
            big = big + (item.big and 1 or 0)
        end
        local regular = #list - big
        if #info.types == 0 then
            if big == 0 then
                return nil, "No fruits at " .. info.giant.min .. "% or bigger"
            end
            return big, nil, big
        end
        if #list == 0 then
            return nil, "No matching fruits"
        end
        if info.quantity == "All" then
            return #list, nil, big
        end
        local wanted = 1
        if info.quantity == "Custom" then
            local value, bad = Logic.parseAmount(info.custom)
            if not value then
                return nil, bad
            end
            wanted = value
        end
        if regular < wanted then
            return nil, string.format("Only %d matching fruits, %d requested", regular, wanted)
        end
        return wanted + big, nil, big
    end

    -- ---------- Pengaman kirim ganda ----------
    -- Server tidak memberi tahu apakah trade berhasil, dan potongan saldo bisa datang terlambat.
    -- Karena itu potongan dicari sejak Auto Trade dinyalakan, bukan hanya sejak trade terakhir dibuka.
    -- Hasil: "exact" (sesuai nominal), "odd" (ada potongan besar yang tidak dikenali), atau nil
    local function debitOf(batch, kind, gain)
        local job, amount = batch.jobs[kind], batch[kind]
        if not job or amount <= 0 then
            return nil
        end
        local slack, odd = math.max(2, math.ceil(amount * 0.02)), nil
        for _, entry in ipairs(A.deltas[kind]) do
            if entry.t >= job.started and entry.d < 0 and not entry.used then
                if math.abs(entry.d + amount) <= slack
                    or ((gain or 0) > 0 and math.abs(entry.d + amount - gain) <= slack) then
                    return "exact", entry
                elseif -entry.d >= amount * 0.5 then
                    odd = entry
                end
            end
        end
        if odd then
            return "odd", odd
        end
        -- Cadangan bila perubahan saldo tidak sempat tercatat satu per satu
        if A.balance(kind) <= job.balance - job.sent - amount * 0.5 then
            return "odd"
        end
        return nil
    end
    local function debited(batch)
        return debitOf(batch, "points") or debitOf(batch, "choco")
    end
    -- Dicatat ke file sebelum trade selesai, jadi tetap diingat walau game tertutup di tengah jalan
    local function remember(batch, state)
        cfg.lastSend = {
            name = A.targetName(), points = batch.points, choco = batch.choco, fruits = #batch.fruits,
            at = os.time(), state = state,
        }
        A.save()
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
            local need = math.min(TRADE_MAX_ITEMS, job.total - job.sent)
            -- Jatah Giant dan fruit biasa dihitung terpisah, jadi yang satu tidak pernah menggantikan yang lain
            local big = job.giants - job.giantSent
            local regular = job.total - job.sent - big
            local list = {}
            for _, item in ipairs(A.collect(A.filterOf(cfg.trade), "trade")) do
                if #list < need and (item.big and big or regular) > 0 then
                    big, regular = big - (item.big and 1 or 0), regular - (item.big and 0 or 1)
                    table.insert(list, item)
                end
            end
            if #list < need then
                if job.all and #list == 0 then
                    job.finished = true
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

    -- Memastikan hasil dari inventory/saldo.
    -- "sent" = terbukti terkirim, "none" = pasti batal, "unsure" = mungkin terkirim (tidak boleh diulang)
    local function verify(batch, session)
        local theirs = session.theirs or {}
        local gain = { points = tonumber(theirs.points) or 0, choco = tonumber(theirs.chocolate) or 0 }
        local ended = session.closed or os.clock()
        -- Hitung mundur yang berjalan (hampir) penuh berarti trade kemungkinan besar selesai di server
        local ranOut = session.countdownAt ~= nil and ended - session.countdownAt >= 3.5
        local risky = ranOut or session.paidAt ~= nil
        local deadline = os.clock() + (risky and 45 or (session.countdownSeen or session.readied) and 15 or 2)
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
                    if debitOf(batch, kind, gain[kind]) == "exact" then
                        paid = paid + 1
                    end
                end
            end
            -- Harus bertahan 1 detik agar respawn (Backpack kosong sesaat) tidak dihitung terkirim
            if gone == #batch.fruits and paid == needed and (needed > 0 or session.countdownSeen)
                and (#batch.fruits == 0 or (A.rootOf(LocalPlayer) and LocalPlayer:FindFirstChildOfClass("Backpack"))) then
                completeSince = completeSince or os.clock()
                if os.clock() - completeSince >= 1 then
                    return "sent"
                end
            else
                completeSince = nil
            end
            if session.countdownSeen or session.readied then
                A.tradeStatus = string.format("Confirming the payment (%ds)", math.max(0, math.ceil(deadline - os.clock())))
            end
            task.wait(0.25)
        until os.clock() > deadline or not STATE.alive()
        -- Hanya hitung mundur yang terlihat berhenti sebelum trade ditutup yang membuktikan batal
        local stopped = session.countdownSeen and session.countdownAt == nil
        if risky or (session.bothReady and not stopped) or gone > 0 or paid > 0 or debited(batch) then
            return "unsure"
        end
        return "none"
    end

    local function commit(batch)
        -- Potongan ini sudah dihitung, supaya tidak dikira milik batch berikutnya
        for _, kind in ipairs({ "points", "choco" }) do
            local _, entry = debitOf(batch, kind)
            if entry then
                entry.used = true
            end
        end
        remember(batch, "sent")
        A.log("sent", Logic.contents(#batch.fruits, batch.points, batch.choco), "To " .. A.targetName(), "Sent")
        A.stats.trades = A.stats.trades + 1
        A.stats.points = A.stats.points + batch.points
        A.stats.choco = A.stats.choco + batch.choco
        A.stats.fruits = A.stats.fruits + #batch.fruits
        A.stats.batch = A.stats.batch + 1
        for kind, job in pairs(batch.jobs) do
            job.sent = job.sent + (kind == "fruits" and #batch.fruits or batch[kind])
            for _, item in ipairs(kind == "fruits" and batch.fruits or {}) do
                job.giantSent = job.giantSent + (item.big and 1 or 0)
            end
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
            if state.countdown ~= nil and not session.noted then
                session.noted = true
                remember(batch, "pending")
            end
            if cancelled then
                A.fire("cancel")
                task.wait(1)
            elseif session.paidAt or debited(batch) then
                -- Sudah terbayar: jangan pernah menawarkan atau Ready lagi, tutup trade yang tersisa
                session.paidAt = session.paidAt or os.clock()
                A.tradeStatus = "Payment sent, closing the trade"
                if not session.countdownSeen or os.clock() - session.paidAt > 3 then
                    A.fire("cancel")
                    task.wait(1)
                end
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
                        session.readied = true
                        A.fire("ready", true, { points = batch.points, chocolate = batch.choco })
                    end
                end
            end
            task.wait(0.1)
        end
        if not STATE.alive() then
            return "none"
        end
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
            if A.walking == "player" then
                why = "Walking to " .. target.Name
            end
            return nil, why
        end
        local distance = A.distanceTo(target)
        if distance > TRADE_DISTANCE and A.walking == "player" then
            return nil, string.format("Walking to %s (%d studs left)", target.Name, math.floor(distance + 0.5))
        elseif distance > TRADE_DISTANCE then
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
            if debited(batch) then
                return nil, "The last payment arrived late"
            end
            if not Players:GetPlayerByUserId(userId) then
                return nil, "Target left the server"
            end
            A.tradeStatus = "Request sent, waiting for the target"
            task.wait(0.1)
        end
        return nil, "Request was not accepted"
    end

    local UNSURE = "Stopped, the last trade could not be confirmed. Check your balance before sending again"
    local function worker()
        local failures, last = 0, nil
        while anyJob() and STATE.alive() do
            local target, why = gate()
            -- Potongan dari percobaan sebelumnya baru muncul: hitung sebagai terkirim, jangan buka trade baru
            if last and debited(last) then
                if debited(last) == "exact" and #last.fruits == 0 then
                    commit(last)
                else
                    stopAll(UNSURE, true)
                end
                last = nil
            elseif not target then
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
                    last = batch
                    if result == "sent" then
                        failures, last = 0, nil
                        commit(batch)
                        waitWhile(3, "Next batch")
                    elseif result == "unsure" then
                        -- Jangan ulangi: bisa berakibat kirim dua kali
                        last = nil
                        remember(batch, "pending")
                        if anyJob() then
                            stopAll(UNSURE, true)
                        else
                            A.tradeStatus = UNSURE
                            A.fail(UNSURE)
                        end
                    elseif anyJob() then
                        cfg.lastSend = cfg.lastSend.state == "pending" and {} or cfg.lastSend
                        A.save()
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

    -- ---------- Isi pengaturan kirim ----------
    -- Tidak ada saklar per jenis: yang sudah diisi akan dikirim, yang kosong dilewati
    local function filled(kind)
        if kind == "fruits" then
            return #cfg.trade.types > 0 or cfg.trade.giant.on
        end
        local amount = Logic.trim(cfg[kind].amount)
        return cfg[kind].mode == "All" or (amount ~= "" and amount ~= "0")
    end
    function A.sendKinds()
        local kinds = {}
        for _, kind in ipairs(SEND_KINDS) do
            if filled(kind) then
                table.insert(kinds, kind)
            end
        end
        return kinds
    end
    -- Hasil: teks yang akan dikirim, atau nil dan alasannya bila pengaturannya belum benar
    function A.describeSend(kind)
        local total, why, giants
        if kind == "fruits" then
            total, why, giants = A.planFruits()
        else
            total, why = A.planCurrency(kind)
        end
        if not total then
            return nil, why
        end
        return kind == "fruits" and total .. (total == 1 and " fruit" or " fruits") .. (giants > 0 and " (" .. giants .. " giant)" or "") or Logic.format(total) .. " " .. LABELS[kind]
    end
    local function setupKey(kind)
        if kind == "fruits" then
            return table.concat({ table.concat(cfg.trade.types, ","), table.concat(cfg.trade.mutations, ","),
                cfg.trade.match, cfg.trade.quantity, cfg.trade.custom, tostring(cfg.trade.giant.on), tostring(cfg.trade.giant.min) }, "|")
        end
        return cfg[kind].mode .. "|" .. cfg[kind].amount
    end
    -- Batas "Always Keep" dan pilihan mutasi dipertahankan; tanpa jumlah atau jenis fruit tidak ada yang terkirim
    local function clearSetup(kind)
        if kind == "fruits" then
            cfg.trade.types, cfg.trade.quantity, cfg.trade.custom = {}, "1", ""
            cfg.trade.giant.on = false
        else
            cfg[kind].mode, cfg[kind].amount = "Amount", ""
        end
        A.save()
    end
    -- Versi lama punya saklar per jenis. Isi yang saklarnya mati dikosongkan agar tidak ikut terkirim.
    function A.migrateSend()
        if type(cfg.send) ~= "table" then
            return
        end
        local last = cfg.lastSend
        local done = last.state == "sent" and tostring(last.name):lower() == A.targetName():lower()
        for _, kind in ipairs(SEND_KINDS) do
            if done or not table.find(cfg.send, LABELS[kind]) then
                clearSetup(kind)
            end
        end
        if done then
            A.clearTarget()
        end
        cfg.send = nil
        A.save()
    end
    A.migrateSend()

    -- Setelah selesai: kosongkan yang sudah terkirim penuh, lalu targetnya bila semuanya beres.
    -- Kalau hasilnya belum pasti atau baru sebagian, semua tetap agar bisa dicek.
    local function finishRun(run)
        local all = A.stats.batch > 0
        for kind, job in pairs(run.jobs) do
            if job.finished or job.sent >= job.total then
                if setupKey(kind) == run.keys[kind] then
                    clearSetup(kind)
                end
            else
                all = false
            end
        end
        if all and not A.accept.request and A.targetName() == run.target then
            A.clearTarget()
        end
        if A.refreshSend then
            A.refreshSend()
        end
    end

    function A.stopTrade()
        if anyJob() then
            stopAll()
            A.tradeStatus = "Stopped"
        end
    end

    -- Peringatan bila Points/Choco baru saja dikirim ke player yang sama, atau trade terakhir belum pasti
    function A.repeatWarning(plans)
        local last = cfg.lastSend
        local at = tonumber(last.at)
        if not at or tostring(last.name):lower() ~= A.targetName():lower() then
            return nil
        end
        local minutes = math.floor((os.time() - at) / 60)
        local what = Logic.contents(tonumber(last.fruits) or 0, tonumber(last.points) or 0, tonumber(last.choco) or 0)
        local ago = minutes < 1 and "less than a minute ago" or minutes == 1 and "1 minute ago" or minutes .. " minutes ago"
        if last.state == "pending" and minutes < 1440 then
            return string.format("Your last trade with %s (%s, %s) could not be confirmed. It may have gone through. Check your balance and ask them first.",
                A.targetName(), what, ago)
        elseif last.state == "sent" and minutes < 15
            and ((plans.points and (tonumber(last.points) or 0) > 0) or (plans.choco and (tonumber(last.choco) or 0) > 0)) then
            return string.format("You already sent %s to %s %s. This sends more on top of that.", what, A.targetName(), ago)
        end
        return nil
    end

    -- Satu toggle untuk semua: tidak ada yang mulai jika salah satu pilihan belum benar
    -- confirmed = user sudah menyetujui pengiriman ulang ke player yang sama
    function A.startTrade(confirmed)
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
            refuse("Set an amount or pick fruits first")
            return
        elseif workerRunning then
            refuse("Still confirming the last trade, try again shortly")
            return
        end
        for _, kind in ipairs(kinds) do
            local total, why, keep, giants
            if kind == "fruits" then
                total, why, giants = A.planFruits()
            else
                total, why, keep = A.planCurrency(kind)
            end
            if not total then
                refuse(LABELS[kind] .. ": " .. tostring(why))
                return
            end
            plans[kind] = { total = total, keep = keep or 0, giants = giants or 0 }
        end
        local warning = not confirmed and A.repeatWarning(plans)
        if warning then
            A.tradeStatus = "Waiting for your confirmation"
            A.Hud.confirm("Send again?", warning, "Send Again", function()
                A.startTrade(true)
                A.toggles.trade:Set(anyJob(), false)
            end, function()
                A.tradeStatus = "Not started"
                A.switchOff("trade", function() return not anyJob() end)
            end)
            return
        end
        A.stats.batch, A.stats.batches = 0, 1
        A.tradeStatus = "Starting"
        local run = { target = A.targetName(), jobs = {}, keys = {} }
        for kind, plan in pairs(plans) do
            A.tokens[kind] = A.tokens[kind] + 1
            A.jobs[kind] = {
                kind = kind, token = A.tokens[kind], total = plan.total, sent = 0, keep = plan.keep,
                started = os.clock(), balance = kind ~= "fruits" and A.balance(kind) or 0,
                all = kind == "fruits" and (cfg.trade.quantity == "All" or plan.total == plan.giants),
                giants = plan.giants, giantSent = 0,
            }
            run.jobs[kind], run.keys[kind] = A.jobs[kind], setupKey(kind)
            if kind == "fruits" then
                A.stats.batches = math.max(1, math.ceil(plan.total / TRADE_MAX_ITEMS))
            end
        end
        if A.goToTarget then
            A.goToTarget()
        end
        if not workerRunning then
            workerRunning = true
            STATE.spawn(function()
                local ok, err = pcall(worker)
                workerRunning = false
                A.role = nil
                finishRun(run)
                if not ok then
                    A.fail(err)
                    stopAll("Stopped by an internal error", true)
                elseif not anyJob() and not A.tradeStatus:find("Finished", 1, true)
                    and not A.tradeStatus:find("Check your balance", 1, true) then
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
        A.releaseTarget()
    end
    -- Selama Auto Accept menyala target dipertahankan, karena kiriman bisa datang dalam beberapa trade
    function A.releaseTarget()
        if not accept.request and A.traded and A.traded == A.targetName() and next(A.jobs) == nil then
            A.clearTarget()
        end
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
                A.traded = A.targetName()
                A.releaseTarget()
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

    -- Versi lama menyimpan daftar "jangan dijual"; dibalik sekali menjadi daftar yang dijual
    function A.migrateSell()
        if sell.version == 3 then
            return
        end
        if sell.version == 2 then
            local function rest(all, kept)
                local skip, list = {}, {}
                for _, name in ipairs(type(kept) == "table" and kept or {}) do
                    skip[name] = true
                end
                for _, name in ipairs(all) do
                    if not skip[name] then
                        table.insert(list, name)
                    end
                end
                return list
            end
            sell.types = rest(A.fruits, sell.keepTypes)
            sell.mutations = rest(A.mutationNames, sell.keepMutations)
        end
        for key in pairs(table.clone(sell)) do
            if key ~= "types" and key ~= "mutations" and key ~= "walk" and key ~= "giant" then
                sell[key] = nil
            end
        end
        sell.version = 3
        A.save()
    end
    A.migrateSell()

    local function filter()
        return A.filterOf(sell)
    end
    A.sellFilter = filter

    -- ---------- Harga wajar: catatan harga tiap jenis, tersimpan agar tetap diingat setelah script dibuka lagi ----------
    local pricePath = "QUANTUMBLOXHUB/" .. GAME_KEY .. "-prices.json"
    local samples, patience, pricesDirty = {}, {}, false
    local SAMPLE_KEEP, SAMPLE_GAP, SAMPLE_MAX = 36 * 3600, 600, 24
    for label, list in pairs(A.readJson(pricePath) or {}) do
        if type(label) == "string" and type(list) == "table" then
            local kept = {}
            for _, sample in ipairs(list) do
                if type(sample) == "table" and tonumber(sample.t) and tonumber(sample.p) and os.time() - sample.t < SAMPLE_KEEP then
                    table.insert(kept, { t = sample.t, p = sample.p, s = sample.s == true or nil, g = sample.g == true or nil })
                end
            end
            samples[label] = #kept > 0 and kept or nil
        end
    end
    -- kind: "sale" = harga laku sendiri, "guess" = perkiraan, nil = harga penjual lain
    local function addSample(label, price, kind, at)
        local list = samples[label] or {}
        samples[label] = list
        local now, gap = os.time(), SAMPLE_GAP
        -- Pasar yang tiba-tiba jatuh hanya menggeser patokan sedikit demi sedikit (berjam-jam, bukan menit)
        local fair, firm = Logic.fairPrice(list)
        if fair and firm and not kind then
            if price < fair * 0.6 then
                gap = SAMPLE_GAP * 3
            end
            price = math.floor(math.clamp(price, fair * 0.85, fair * 1.3))
        end
        for index = #list, 1, -1 do
            local sample = list[index]
            if now - sample.t > SAMPLE_KEEP or (sample.g and kind ~= "guess") then
                table.remove(list, index)
            elseif not kind and not sample.s and now - sample.t < gap then
                return
            end
        end
        table.insert(list, { t = at or now, p = price, s = kind == "sale" or nil, g = kind == "guess" or nil })
        if #list > SAMPLE_MAX then
            table.remove(list, 1)
        end
        pricesDirty = true
    end
    local function savePrices()
        if pricesDirty then
            pricesDirty = false
            A.writeJson(pricePath, samples)
        end
    end
    STATE.onCleanup(savePrices)
    function A.fairPrice(label)
        return (Logic.fairPrice(samples[label]))
    end
    local function floorOf(label)
        local fair, firm = Logic.fairPrice(samples[label])
        return Logic.floorPrice(fair, firm, patience[label])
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
    local drops, values, hotUntil = {}, {}, {}
    local function isHot(label)
        return os.clock() < (hotUntil[label] or 0)
    end
    local seenSales, startedAt = {}, nil

    local function recordSale(entry)
        local label, amount = labelOf(entry), tonumber(entry.Amount) or 0
        A.sellStats.sold = A.sellStats.sold + 1
        A.sellStats.earned = A.sellStats.earned + amount
        addSample(label, amount, "sale")
        memo[label] = { price = math.ceil(amount * 1.05) }
        hotUntil[label] = os.clock() + 1800
        relists[label], coolUntil[label], drops[label], values[label], patience[label] = nil, nil, nil, nil, nil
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
            -- Penjualan sebelum script jalan dipakai sebagai patokan harga: yang terbaik per jenis dalam 24 jam
            for _, entry in ipairs(result.history or {}) do
                local label, amount = labelOf(entry), tonumber(entry.Amount)
                local age = startedAt - (tonumber(entry.At) or 0)
                if entry.What == "Sold" and entry.Currency == "Points" and amount and age < 86400 then
                    local best = memo[label]
                    memo[label] = { price = math.max(best and best.price or 0, amount) }
                    hotUntil[label] = math.max(hotUntil[label] or 0, os.clock() + 1800 - age)
                end
            end
            for label, best in pairs(memo) do
                if not samples[label] then
                    addSample(label, best.price)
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
        local found = { offers = {} }
        for _, entry in ipairs(result.entries or {}) do
            local price, ends = tonumber(entry.Price), tonumber(entry.EndsAt)
            if price and price >= MARKET_MIN_PRICE and (not ends or ends > now) then
                if entry.Mine then
                    found.own = math.min(found.own or math.huge, price)
                else
                    table.insert(found.offers, price)
                end
            end
        end
        table.sort(found.offers)
        found.competitor = found.offers[1]
        return found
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
            local price = found and (Logic.marketPrice(found.offers) or found.own) or nil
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

        -- Giant tanpa penjual di ukuran ini: pakai ukuran terdekat di bawahnya dengan mutasi yang sama.
        -- Ukuran penuh (1000%) berkali-kali lipat lebih mahal, jadi tidak pernah ditebak dari ukuran di bawahnya.
        if item.giant > 100 and item.giant < 1000 then
            for step = 1, 5 do
                local price = priceOf(item.fruit, item.mutations, item.giant - step * 10)
                if failure then
                    return nil, failure, true
                elseif price then
                    return math.floor(price * 1.1), nil, false
                end
            end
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

    -- Harga jual satu jenis fruit sekarang. Hasil: { price, reason, at }, atau nil + alasan jika market tidak menjawab.
    local function appraise(item, ready)
        local label = item.label
        local known = values[label]
        local found, why, code = A.lookup(item.fruit, item.mutations, item.giant, ready)
        if not found and code then
            return nil, why
        end
        found = found or { offers = {} }
        -- Listing sendiri bisa terlambat muncul di market, jadi harganya diambil juga dari daftar sendiri
        for _, listing in ipairs(A.listings) do
            local price = tonumber(listing.Price)
            if price and listing.Currency == "Points" and type(listing.Item) == "table" and labelOf(listing.Item) == label then
                found.own = math.min(found.own or math.huge, price)
            end
        end
        local value = { at = os.clock() }
        local reference = nil
        if #found.offers > 0 then
            addSample(label, Logic.marketPrice(found.offers))
        elseif not found.own and not memo[label] then
            reference = known and known.reference or A.fairPrice(label)
            if not reference then
                local guess, reason, failed = estimate(item, ready)
                if failed then
                    return nil, reason
                end
                reference = guess
                if guess then
                    addSample(label, guess, "guess")
                end
            end
            value.reference = reference
        end
        values[label] = value
        local floor = floorOf(label)
        local competitor, cheaper = Logic.rivalPrice(found.offers, floor)
        value.price, value.reason = Logic.salePrice({
            competitor = competitor, cheaper = cheaper > 0, own = found.own, memo = memo[label],
            reference = reference, fair = A.fairPrice(label), floor = floor,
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
                and A.usable(live, filter(), "sell")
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
        coolUntil[label] = os.clock() + math.min(900, 60 * 2 ^ relists[label])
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
                and Logic.matches(view.Name, mutations, rules, view.Giant) then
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
            -- Kalah harga, dan menyainginya berarti menembus batas bawah: slotnya boleh dipakai fruit lain
            local rival = A.rivals[row.label]
            row.dead = rival ~= nil and os.clock() - rival.at < 300 and rival.low ~= nil and rival.low <= row.price
                and rival.low <= floorOf(row.label) and row.age >= 1200
        end
        return rows
    end

    -- "Shown" belum tentu berarti paling murah, jadi pesaing dibaca langsung, sekali per jenis tiap RIVAL_KEEP detik.
    -- Hanya listing terdepan per jenis yang diturunkan; salinannya menunggu giliran, jadi biayanya sia-sia.
    -- Tiap putaran hanya beberapa jenis yang dibaca, supaya slot yang baru kosong cepat terisi lagi.
    local RIVAL_READS = 3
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
            if row.front and age >= (isHot(label) and 180 or 90) and os.clock() >= (coolUntil[label] or 0) then
                local rival = A.rivals[label]
                if not rival or os.clock() - rival.at >= 45 then
                    if reads >= RIVAL_READS then
                        return nil
                    end
                    reads = reads + 1
                    A.sellDetail = "Comparing " .. label
                    local found, why, code = A.lookup(row.fruit, row.mutations, row.giant, alive)
                    if not found and code then
                        return why
                    end
                    local offers = found and found.offers or {}
                    if #offers > 0 then
                        addSample(label, Logic.marketPrice(offers))
                    end
                    rival = { at = os.clock(), offers = offers, low = offers[1] }
                    A.rivals[label] = rival
                end
                local floor = floorOf(label)
                local target, stale = Logic.lowerPrice({
                    price = price, competitor = Logic.rivalPrice(rival.offers, floor), floor = floor,
                    expired = age >= Logic.dropWait(drops[label]) * 60,
                    undercut = (relists[label] or 0) >= 3 and 0.03 or 0,
                })
                -- Sudah di batas bawah dan tetap tidak laku berjam-jam: longgarkan batasnya sedikit
                if not target and price <= floor and age >= 3 * 3600 then
                    patience[label] = (patience[label] or 0) + 1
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
            if not value or age >= VALUE_MAX or (age >= VALUE_KEEP and refresh > 0) then
                refresh = refresh - 1
                A.sellStatus = "Checking market prices"
                A.sellDetail = string.format("%d of %d fruit types", index, #groups)
                local why
                value, why = appraise(group.items[1], alive)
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
                value, reason = appraise(best.items[1], alive)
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
        savePrices()
        issue = issue or problem
        local count = #A.listings
        if count > 0 then
            A.sellStatus = string.format("Selling %d %s", count, count == 1 and "fruit" or "fruits")
            A.sellDetail = issue or "Watching prices and waiting for buyers"
        elseif waiting == 0 then
            A.sellStatus, A.sellDetail = "No fruits to sell", "Starts again when you get fruits that match your selection"
        else
            A.sellStatus, A.sellDetail = "Waiting", issue or "Trying again shortly"
        end
        return 4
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
        strikes, values = {}, {}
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
-- Berjalan ke market atau ke player target lewat jalur biasa, tanpa teleport
-- ============================================================
local function setupWalker(A)
    local STATE, cfg = A.STATE, A.cfg
    local sell = cfg.sell
    local PathfindingService = game:GetService("PathfindingService")
    local UserInputService = game:GetService("UserInputService")
    local FOLLOW_NEAR, FOLLOW_FAR = 6, 10
    local token, wantMarket = 0, false
    -- once = datangi sekali setelah target dipilih; paused = pemain mengambil alih
    local follow = { once = false, paused = false }
    A.walking = nil
    A.walkStatus = "Selling works from anywhere, so this is optional"
    A.followStatus = nil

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

    -- goalOf dibaca terus, jadi player yang bergerak tetap diikuti.
    -- Hasil: "arrived", "manual", "stopped", "stuck", "lost"
    local function walk(alive, goalOf, near)
        local tries, expires = 0, os.clock() + 180
        while tries < 6 and os.clock() < expires do
            local root = A.rootOf(LocalPlayer)
            local humanoid = root and root.Parent:FindFirstChildOfClass("Humanoid")
            if not alive() or not root or not humanoid or humanoid.Health <= 0 then
                return "stopped"
            end
            local goal = goalOf()
            if not goal then
                return "lost"
            elseif flat(root.Position, goal) <= near then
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
            local outcome = nil
            for index, point in ipairs(points) do
                local reach = index == #points and 3 or 5
                local best, bestAt, against, sentAt = math.huge, os.clock(), 0, os.clock()
                if point.Action == Enum.PathWaypointAction.Jump then
                    humanoid.Jump = true
                end
                humanoid:MoveTo(point.Position)
                while not outcome do
                    if not alive() or not root.Parent or humanoid.Health <= 0 then
                        if root.Parent then
                            humanoid:MoveTo(root.Position)
                        end
                        return "stopped"
                    end
                    local current = goalOf()
                    if not current then
                        humanoid:MoveTo(root.Position)
                        return "lost"
                    elseif flat(root.Position, current) <= near then
                        humanoid:MoveTo(root.Position)
                        return "arrived"
                    elseif flat(current, goal) > 8 then
                        outcome = "moved"
                        break
                    end
                    local distance = flat(root.Position, point.Position)
                    if distance <= reach then
                        break
                    end
                    against = steering(humanoid, root, point.Position) and against + 1 or 0
                    if against >= 4 then
                        return "manual"
                    end
                    if distance < best - 0.5 then
                        best, bestAt = distance, os.clock()
                    elseif os.clock() - bestAt > 1.5 then
                        outcome = "blocked"
                        humanoid.Jump = true
                        break
                    end
                    -- MoveTo berhenti sendiri setelah 8 detik
                    if os.clock() - sentAt > 4 then
                        sentAt = os.clock()
                        humanoid:MoveTo(point.Position)
                    end
                    task.wait(0.05)
                end
                if outcome then
                    break
                end
            end
            if outcome ~= "moved" then
                tries = tries + 1
            end
        end
        return "stuck"
    end

    function A.stopWalk()
        token = token + 1
        wantMarket = false
        if A.walking == "market" then
            A.walkStatus = "Stopped"
        end
        A.walking = nil
    end

    local function start(kind, goalOf, near, finish)
        token = token + 1
        local mine = token
        A.walking = kind
        STATE.spawn(function()
            local ok, outcome = pcall(walk, function()
                return STATE.alive() and token == mine and A.session == nil
            end, goalOf, near)
            if token ~= mine then
                return
            end
            A.walking = nil
            if not ok then
                A.fail("Walk: " .. tostring(outcome))
            end
            finish(outcome)
        end)
    end

    function A.walkToMarket()
        wantMarket = false
        if A.tradeOpen() then
            A.walkStatus = "Finish the trade first"
            return false
        end
        follow.once = false
        A.walkStatus = "Walking to the market"
        start("market", marketPosition, 4, function(outcome)
            A.walkStatus = ({
                arrived = "You are at the market",
                manual = "Stopped because you moved",
                stopped = "Stopped",
            })[outcome] or "Could not reach the market"
        end)
        return true
    end

    -- ---------- Mendatangi player target ----------
    -- Dipanggil saat target dipilih, saat Auto Trade/Auto Accept dinyalakan, dan dari tombol di HUD
    function A.goToTarget(force)
        if not cfg.walkToTarget and not force then
            return
        end
        follow.once, follow.paused = true, false
    end
    function A.stopFollow()
        follow.once, follow.paused = false, true
        if A.walking == "player" then
            A.stopWalk()
        end
        A.followStatus = "Stopped"
    end
    local function needed()
        if follow.paused then
            return false
        end
        return follow.once or (cfg.walkToTarget and (next(A.jobs) ~= nil or A.accept.request))
    end

    local function followTick()
        local target = A.resolveTarget()
        if not needed() or not target or A.session or not A.rootOf(LocalPlayer) then
            if A.walking == "player" and not needed() then
                A.stopWalk()
            end
            if not A.walking and not follow.paused then
                A.followStatus = nil
            end
            return
        end
        if A.walking == "player" then
            return
        end
        local goal, seen = A.locate(target)
        if not goal then
            A.followStatus = "Waiting for " .. target.Name .. " to spawn"
            return
        elseif seen and A.inTreeZone(goal) then
            A.followStatus = target.Name .. " is in the tree zone, waiting"
            return
        end
        local distance = flat(A.rootOf(LocalPlayer).Position, goal)
        if distance <= FOLLOW_FAR then
            follow.once = follow.once and not seen
            A.followStatus = seen and "Next to " .. target.Name or "Waiting at the base of " .. target.Name
            return
        end
        A.followStatus = "Walking to " .. target.Name
        local id = target.UserId
        start("player", function()
            local current = A.resolveTarget()
            if not current or current.UserId ~= id or not needed() then
                return nil
            end
            local position, visible = A.locate(current)
            if position and visible and A.inTreeZone(position) then
                return nil
            end
            return position
        end, FOLLOW_NEAR, function(outcome)
            if outcome == "manual" then
                follow.once, follow.paused = false, true
                A.followStatus = "Stopped because you moved"
            elseif outcome == "stuck" then
                follow.once, follow.paused = false, true
                A.followStatus = "Could not reach " .. target.Name
            end
        end)
    end

    -- Dipanggil saat Auto Sell atau opsinya menyala, dan setelah respawn
    function A.queueWalk()
        wantMarket = sell.walk == true and A.sellOn
        if not wantMarket and A.walking == "market" then
            A.stopWalk()
        end
    end
    STATE.connect(LocalPlayer.CharacterAdded, function()
        A.stopWalk()
        task.wait(2)
        if STATE.alive() and sell.walk == true and A.sellOn then
            wantMarket = true
        end
    end)
    STATE.spawn(function()
        while STATE.alive() do
            local ok, err = pcall(followTick)
            if not ok then
                A.fail("Walk to Player: " .. tostring(err))
            end
            if wantMarket and not A.walking and not needed() and not A.tradeOpen() and A.rootOf(LocalPlayer) then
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

-- ============================================================
-- HUD: komponen tampilan milik modul ini sendiri (tanpa library luar)
-- ============================================================
local HUD_COLORS = {
    back = "#121015", rail = "#17141C", panel = "#1D1923", raised = "#282330", line = "#38313F",
    text = "#F6F2F8", muted = "#A89FB3", faint = "#7B7287",
    accent = "#FF9A56", ink = "#24120A", good = "#5BD6A2", warn = "#FFCE5A", bad = "#FF6F85", idle = "#6B6277",
}
local HUD_ICONS = {
    trade = 131324733048447, store = 90338129673705, trash = 109843431391323, settings = 80758916183665,
    user = 81589895647169, coins = 116510979641930, candy = 107812129154678, apple = 104349242902442,
    walk = 139192589041315, bell = 97392696311902, shield = 87354736164608, check = 93898873302694,
    close = 110786993356448, minus = 118026365011536, send = 127751956873796, inbox = 134814648082393,
    save = 126116963775616, folder = 76018996254888, reset = 110116685948665, undo = 113885292059932,
    down = 134243273101015, tag = 129104970103940, clock = 121808839832144, sliders = 85538382643347,
    sparkles = 138635884129147, leaf = 119951075637174, power = 96479131758775,
}

-- Dasar: pembuat instance, teks, ikon, animasi, dan penanganan klik
local function setupHudBase(A)
    local TweenService = game:GetService("TweenService")
    local FONT = "rbxasset://fonts/families/BuilderSans.json"
    local Hud = { order = 0 }
    A.Hud = Hud

    function Hud.color(name)
        return Color3.fromHex(HUD_COLORS[name] or name)
    end
    function Hud.make(class, props, parent)
        local item = Instance.new(class)
        if item:IsA("GuiObject") then
            item.BorderSizePixel = 0
            Hud.order = Hud.order + 1
            item.LayoutOrder = Hud.order
        end
        for key, value in pairs(props) do
            item[key] = value
        end
        item.Parent = parent
        return item
    end
    local make = Hud.make
    function Hud.corner(parent, radius)
        return make("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
    end
    function Hud.stroke(parent, color, transparency)
        return make("UIStroke", {
            Color = Hud.color(color), Transparency = transparency or 0, Thickness = 1,
            ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        }, parent)
    end
    function Hud.pad(parent, left, top, right, bottom)
        return make("UIPadding", {
            PaddingLeft = UDim.new(0, left), PaddingTop = UDim.new(0, top or left),
            PaddingRight = UDim.new(0, right or left), PaddingBottom = UDim.new(0, bottom or top or left),
        }, parent)
    end
    function Hud.stack(parent, gap, horizontal, wraps)
        local layout = make("UIListLayout", {
            SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, gap),
            FillDirection = horizontal and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical,
        }, parent)
        if horizontal then
            layout.VerticalAlignment = Enum.VerticalAlignment.Center
        end
        if wraps then
            layout.Wraps = true
            layout.VerticalAlignment = Enum.VerticalAlignment.Top
        end
        return layout
    end
    -- Wadah tanpa warna yang tingginya mengikuti isi
    function Hud.group(parent, gap)
        local frame = make("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
        }, parent)
        Hud.stack(frame, gap or 8)
        return frame
    end
    function Hud.label(parent, text, size, color, weight, props)
        local label = make("TextLabel", {
            BackgroundTransparency = 1, Text = text, TextSize = size, TextColor3 = Hud.color(color or "text"),
            TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 0, size + 4),
            TextTruncate = Enum.TextTruncate.AtEnd,
            FontFace = Font.new(FONT, weight or Enum.FontWeight.Medium),
        })
        for key, value in pairs(props or {}) do
            label[key] = value
        end
        label.Parent = parent
        return label
    end
    -- Teks yang boleh lebih dari satu baris
    function Hud.paragraph(parent, text, size, color, props)
        local label = Hud.label(parent, text, size, color, nil, {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true,
            TextTruncate = Enum.TextTruncate.None,
        })
        for key, value in pairs(props or {}) do
            label[key] = value
        end
        return label
    end
    function Hud.icon(parent, name, size, color, props)
        local image = make("ImageLabel", {
            BackgroundTransparency = 1, Size = UDim2.fromOffset(size, size),
            Image = "rbxassetid://" .. tostring(HUD_ICONS[name] or 0), ImageColor3 = Hud.color(color or "text"),
            ScaleType = Enum.ScaleType.Fit,
        })
        for key, value in pairs(props or {}) do
            image[key] = value
        end
        image.Parent = parent
        return image
    end
    function Hud.tween(item, seconds, props, style)
        local tween = TweenService:Create(item, TweenInfo.new(seconds, style or Enum.EasingStyle.Quint, Enum.EasingDirection.Out), props)
        tween:Play()
        return tween
    end
    function Hud.set(item, key, value)
        if item[key] ~= value then
            item[key] = value
        end
    end
    function Hud.click(button, fn)
        A.STATE.connect(button.Activated, function()
            if A.STATE.alive() then
                fn()
            end
        end)
    end
    function Hud.hover(button, item, normal, over)
        A.STATE.connect(button.MouseEnter, function() Hud.tween(item, 0.15, { BackgroundColor3 = Hud.color(over) }) end)
        A.STATE.connect(button.MouseLeave, function() Hud.tween(item, 0.15, { BackgroundColor3 = Hud.color(normal) }) end)
    end
    function Hud.button(parent, title, icon, fn, kind)
        local fill = kind == "primary" and "accent" or "raised"
        local ink = kind == "primary" and "ink" or kind == "danger" and "bad" or "text"
        local button = make("TextButton", {
            Text = "", AutoButtonColor = false, BackgroundColor3 = Hud.color(fill), Size = UDim2.new(1, 0, 0, 34),
        }, parent)
        Hud.corner(button, 9)
        local inner = make("Frame", {
            BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X,
        }, button)
        Hud.stack(inner, 7, true)
        local image = icon and Hud.icon(inner, icon, 15, ink) or nil
        local label = Hud.label(inner, title, 14, ink, Enum.FontWeight.SemiBold, {
            Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextTruncate = Enum.TextTruncate.None,
        })
        if kind ~= "primary" then
            Hud.hover(button, button, fill, "line")
        end
        Hud.click(button, fn)
        return { frame = button, icon = image, text = function(value) Hud.set(label, "Text", value) end }
    end
    -- Baris kolom sama lebar
    function Hud.columns(parent, count, height, gap)
        gap = gap or 8
        local row = make("Frame", {
            BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, height or 0),
            AutomaticSize = height and Enum.AutomaticSize.None or Enum.AutomaticSize.Y,
        }, parent)
        Hud.stack(row, gap, true).VerticalAlignment = Enum.VerticalAlignment.Top
        local cells = {}
        for index = 1, count do
            cells[index] = make("Frame", {
                BackgroundTransparency = 1, Size = UDim2.new(1 / count, -gap * (count - 1) / count, 0, height or 0),
                AutomaticSize = height and Enum.AutomaticSize.None or Enum.AutomaticSize.Y,
            }, row)
        end
        return cells, row
    end
    function Hud.buttons(parent, list)
        local cells, row = Hud.columns(parent, #list, 34)
        local made = {}
        for index, info in ipairs(list) do
            made[index] = Hud.button(cells[index], info[1], info[2], info[3], info[4])
        end
        return made, row
    end
    -- Warna mutasi yang gelap (Void, Astral) dicerahkan supaya terbaca sebagai teks
    function Hud.readable(color)
        if not color then
            return Hud.color("muted")
        end
        local light = color.R * 0.3 + color.G * 0.59 + color.B * 0.11
        return light < 0.6 and color:Lerp(Color3.new(1, 1, 1), (0.6 - light) / (1 - light)) or color
    end
    -- Gambar fruit memakai aset milik game
    local food = ReplicatedStorage:FindFirstChild("Assets")
    food = food and food:FindFirstChild("Vectors")
    food = food and food:FindFirstChild("Food")
    function Hud.fruitImage(name)
        local image = food and food:FindFirstChild(tostring(name))
        return image and image:IsA("ImageLabel") and image.Image or ""
    end
end

-- Window, navigasi, dialog, pemberitahuan, dan bar ringkas
local function setupHudShell(A, version)
    local STATE, Hud, cfg = A.STATE, A.Hud, A.cfg
    local make = Hud.make
    local UserInputService = game:GetService("UserInputService")
    local WIDTH, HEIGHT, RAIL = 740, 480, 176

    local gui = make("ScreenGui", {
        Name = "QBX_ChopHud", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 9999,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    })
    STATE.onCleanup(function() gui:Destroy() end)
    if not pcall(function() gui.Parent = type(gethui) == "function" and gethui() or game:GetService("CoreGui") end) then
        gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
    end
    STATE.window = { Destroy = function() gui:Destroy() end }
    Hud.gui = gui

    -- ---------- Window ----------
    local window = make("Frame", {
        Name = "Window", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(WIDTH, HEIGHT), BackgroundColor3 = Hud.color("back"), Active = true, ClipsDescendants = true,
    }, gui)
    Hud.corner(window, 16)
    Hud.stroke(window, "line")
    local scale = make("UIScale", {}, window)
    -- Layar kecil (HP): window dipendekkan dulu supaya teks tetap terbaca, baru dikecilkan
    function Hud.fit(view)
        view = view or gui.AbsoluteSize
        WIDTH, HEIGHT = math.clamp(view.X - 24, 620, 740), math.clamp(view.Y - 24, 366, 480)
        window.Size = UDim2.fromOffset(WIDTH, HEIGHT)
        return math.clamp(math.min((view.X - 24) / WIDTH, (view.Y - 24) / HEIGHT), 0.5, 1)
    end
    scale.Scale = Hud.fit()

    local rail = make("Frame", { Size = UDim2.new(0, RAIL, 1, 0), BackgroundColor3 = Hud.color("rail"), Active = true }, window)
    Hud.corner(rail, 16)
    -- Menutup sudut kanan rail supaya hanya sisi kiri yang membulat
    make("Frame", { Position = UDim2.new(1, -16, 0, 0), Size = UDim2.new(0, 16, 1, 0), BackgroundColor3 = Hud.color("rail") }, rail)
    make("Frame", { Position = UDim2.new(1, -1, 0, 0), Size = UDim2.new(0, 1, 1, 0), BackgroundColor3 = Hud.color("line") }, rail)

    local logo, isCustom = nil, false
    pcall(function() logo, isCustom = A.UI.loadHubLogo() end)
    local function brandMark(parent, size, props)
        local image
        if isCustom then
            image = make("ImageLabel", {
                Image = logo, Size = UDim2.fromOffset(size, size), BackgroundTransparency = 1, ScaleType = Enum.ScaleType.Fit,
            }, parent)
        else
            image = Hud.icon(parent, "leaf", size, "accent")
        end
        for key, value in pairs(props or {}) do
            image[key] = value
        end
        return image
    end
    brandMark(rail, 34, { Position = UDim2.fromOffset(16, 16) })
    Hud.label(rail, "QuantumBlox", 16, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(59, 16), Size = UDim2.new(1, -66, 0, 18) })
    Hud.label(rail, version, 13, "muted", nil, { Position = UDim2.fromOffset(59, 34), Size = UDim2.new(1, -66, 0, 15) })

    local nav = make("Frame", { Position = UDim2.fromOffset(10, 70), Size = UDim2.new(1, -20, 1, -150), BackgroundTransparency = 1 }, rail)
    Hud.stack(nav, 4)

    local wallet = make("Frame", {
        AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 10, 1, -10), Size = UDim2.new(1, -20, 0, 62),
        BackgroundColor3 = Hud.color("panel"),
    }, rail)
    Hud.corner(wallet, 11)
    local function purse(y, icon, color)
        Hud.icon(wallet, icon, 15, color, { Position = UDim2.fromOffset(12, y + 2) })
        return Hud.label(wallet, "0", 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(35, y), Size = UDim2.new(1, -45, 0, 19) })
    end
    local points, choco = purse(9, "coins", "accent"), purse(34, "candy", "muted")
    function Hud.wallet(first, second)
        Hud.set(points, "Text", first)
        Hud.set(choco, "Text", second)
    end

    -- ---------- Kepala halaman ----------
    local head = make("Frame", { Position = UDim2.fromOffset(RAIL, 0), Size = UDim2.new(1, -RAIL, 0, 54), BackgroundTransparency = 1, Active = true }, window)
    local heading = Hud.label(head, "", 20, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(18, 16), Size = UDim2.new(1, -110, 0, 24) })
    local function headButton(offset, icon, fn)
        local button = make("TextButton", {
            Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, offset, 0, 12),
            Size = UDim2.fromOffset(32, 32), BackgroundColor3 = Hud.color("back"),
        }, head)
        Hud.corner(button, 9)
        Hud.icon(button, icon, 16, "muted", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
        Hud.hover(button, button, "back", "raised")
        Hud.click(button, fn)
    end

    -- ---------- Halaman ----------
    local pages, current = {}, nil
    function Hud.select(id)
        local chosen = pages[id]
        if not chosen or current == id then
            return
        end
        current = id
        for name, page in pairs(pages) do
            local on = name == id
            page.view.Visible = on
            Hud.tween(page.button, 0.2, { BackgroundTransparency = on and 0 or 1 })
            page.icon.ImageColor3 = Hud.color(on and "accent" or "muted")
            page.title.TextColor3 = Hud.color(on and "text" or "muted")
            page.mark.Visible = on
        end
        heading.Text = chosen.name
        chosen.view.Position = UDim2.fromOffset(RAIL, 62)
        Hud.tween(chosen.view, 0.25, { Position = UDim2.fromOffset(RAIL, 54) })
    end
    function Hud.current()
        return current
    end
    function Hud.page(id, name, icon)
        local button = make("TextButton", {
            Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 48), BackgroundColor3 = Hud.color("raised"), BackgroundTransparency = 1,
        }, nav)
        Hud.corner(button, 11)
        local mark = make("Frame", {
            Position = UDim2.new(0, 0, 0.5, -9), Size = UDim2.fromOffset(3, 18), BackgroundColor3 = Hud.color("accent"), Visible = false,
        }, button)
        Hud.corner(mark, 2)
        local image = Hud.icon(button, icon, 18, "muted", { Position = UDim2.fromOffset(13, 15) })
        local title = Hud.label(button, name, 15, "muted", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(42, 7), Size = UDim2.new(1, -46, 0, 18) })
        local state = Hud.label(button, "Off", 13, "faint", nil, { Position = UDim2.fromOffset(42, 25), Size = UDim2.new(1, -46, 0, 15) })
        local view = make("ScrollingFrame", {
            Position = UDim2.fromOffset(RAIL, 54), Size = UDim2.new(1, -RAIL, 1, -54), BackgroundTransparency = 1, Visible = false,
            CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 4,
            ScrollBarImageColor3 = Hud.color("line"), ScrollingDirection = Enum.ScrollingDirection.Y,
        }, window)
        Hud.pad(view, 18, 4, 18, 18)
        Hud.stack(view, 12)
        pages[id] = { name = name, button = button, icon = image, title = title, mark = mark, view = view, state = state }
        Hud.click(button, function() Hud.select(id) end)
        return view
    end
    -- Keadaan singkat di navigasi, jadi semua fitur terlihat dari halaman mana pun
    function Hud.navState(id, text, on)
        local page = pages[id]
        if page then
            Hud.set(page.state, "Text", text)
            Hud.set(page.state, "TextColor3", Hud.color(on and "good" or "faint"))
        end
    end

    -- ---------- Pemberitahuan ----------
    local toasts = make("Frame", {
        AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -16, 1, -16), Size = UDim2.new(0, 290, 1, -32),
        BackgroundTransparency = 1, ZIndex = 50,
    }, gui)
    local toastStack = Hud.stack(toasts, 8)
    toastStack.VerticalAlignment = Enum.VerticalAlignment.Bottom
    local live = {}
    STATE.notify = function(title, content, duration)
        if not STATE.alive() or not gui.Parent then
            return
        end
        if #live >= 3 then
            local oldest = table.remove(live, 1)
            oldest:Destroy()
        end
        local slot = make("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }, toasts)
        local box = make("Frame", {
            Position = UDim2.fromOffset(320, 0), Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
            BackgroundColor3 = Hud.color("panel"),
        }, slot)
        Hud.corner(box, 12)
        Hud.stroke(box, "line")
        Hud.pad(box, 14, 11)
        Hud.stack(box, 2)
        Hud.label(box, tostring(title), 15, "accent", Enum.FontWeight.SemiBold)
        Hud.paragraph(box, tostring(content), 14, "text")
        table.insert(live, slot)
        Hud.tween(box, 0.35, { Position = UDim2.new() })
        task.delay(tonumber(duration) or 3, function()
            local index = table.find(live, slot)
            if not index then
                return
            end
            table.remove(live, index)
            Hud.tween(box, 0.25, { Position = UDim2.fromOffset(320, 0) })
            task.wait(0.25)
            slot:Destroy()
        end)
    end

    -- ---------- Dialog ----------
    local shade = make("TextButton", {
        Text = "", AutoButtonColor = false, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Hud.color("back"),
        BackgroundTransparency = 0.25, Visible = false, ZIndex = 20,
    }, window)
    Hud.corner(shade, 16)
    local box, dismiss = nil, nil
    local function closeDialog(run)
        if box then
            box:Destroy()
            box = nil
        end
        shade.Visible = false
        dismiss = nil
        if run then
            run()
        end
    end
    function Hud.confirm(title, content, action, accept, cancel)
        if box then
            closeDialog(dismiss)
        end
        shade.Visible = true
        dismiss = cancel
        local frame = make("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 10), Size = UDim2.fromOffset(360, 0),
            AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Hud.color("panel"), Active = true, ZIndex = 21,
        }, shade)
        box = frame
        Hud.corner(frame, 14)
        Hud.stroke(frame, "line")
        Hud.pad(frame, 18)
        Hud.stack(frame, 10)
        Hud.label(frame, title, 18, "text", Enum.FontWeight.Bold, { Size = UDim2.new(1, 0, 0, 22) })
        Hud.paragraph(frame, content, 15, "muted")
        make("Frame", { Size = UDim2.new(1, 0, 0, 2), BackgroundTransparency = 1 }, frame)
        Hud.buttons(frame, {
            { "Cancel", nil, function() closeDialog(cancel) end },
            { action, nil, function() closeDialog(accept) end, "primary" },
        })
        Hud.tween(frame, 0.25, { Position = UDim2.fromScale(0.5, 0.5) })
    end
    Hud.click(shade, function() closeDialog(dismiss) end)

    -- ---------- Menggeser ----------
    local function pressed(input)
        return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
    end
    -- move(delta) dipanggil selama digeser; done(moved) saat dilepas
    function Hud.drag(handle, begin, move, done)
        local held = nil
        STATE.connect(handle.InputBegan, function(input)
            if pressed(input) and not held then
                held = { input = input, from = input.Position, moved = false }
                begin(input.Position)
            end
        end)
        STATE.connect(UserInputService.InputChanged, function(input)
            if held and (input == held.input or input.UserInputType == Enum.UserInputType.MouseMovement) then
                local delta = input.Position - held.from
                if held.moved or delta.Magnitude > 6 then
                    held.moved = true
                    move(delta, input.Position)
                end
            end
        end)
        STATE.connect(UserInputService.InputEnded, function(input)
            if held and (input == held.input or input.UserInputType == Enum.UserInputType.MouseButton1) then
                local moved = held.moved
                held = nil
                if done then
                    done(moved)
                end
            end
        end)
    end
    -- Sebagian window boleh keluar layar, tetapi kepala halaman selalu bisa dijangkau
    local function keep(x, y)
        local view = gui.AbsoluteSize
        local w, h = WIDTH * scale.Scale / 2, HEIGHT * scale.Scale / 2
        return UDim2.new(0.5, math.clamp(x, -view.X / 2 - w + 160, view.X / 2 + w - 160), 0.5,
            math.clamp(y, math.min(0, h - view.Y / 2), view.Y / 2 + h - 60))
    end
    local home, origin = window.Position, window.Position
    for _, handle in ipairs({ head, rail }) do
        Hud.drag(handle, function() origin = window.Position end, function(delta)
            window.Position = keep(origin.X.Offset + delta.X, origin.Y.Offset + delta.Y)
            home = window.Position
        end)
    end

    -- ---------- Bar ringkas di tengah atas saat diminimalkan ----------
    local pill = make("TextButton", {
        Name = "Bar", Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(0.5, 0), Size = UDim2.fromOffset(0, 44),
        AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = Hud.color("rail"), Visible = false,
    }, gui)
    Hud.corner(pill, 22)
    Hud.stroke(pill, "line")
    Hud.pad(pill, 9, 0, 16, 0)
    Hud.stack(pill, 10, true)
    brandMark(pill, 28)
    local pulse = make("Frame", { Size = UDim2.fromOffset(8, 8), BackgroundColor3 = Hud.color("idle") }, pill)
    Hud.corner(pulse, 4)
    local function pillText(size, color, weight)
        return Hud.label(pill, "", size, color, weight, {
            Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextTruncate = Enum.TextTruncate.None,
        })
    end
    local pillStatus = pillText(15, "text", Enum.FontWeight.SemiBold)
    make("Frame", { Size = UDim2.fromOffset(1, 18), BackgroundColor3 = Hud.color("line") }, pill)
    Hud.icon(pill, "coins", 15, "accent")
    local pillPoints = pillText(15, "text", Enum.FontWeight.SemiBold)
    function Hud.bar(text, active, balance)
        Hud.set(pillStatus, "Text", #text > 40 and text:sub(1, 37) .. "..." or text)
        Hud.set(pulse, "BackgroundColor3", Hud.color(active and "good" or "idle"))
        Hud.set(pillPoints, "Text", balance)
    end
    local function place(x, y)
        local view, size = gui.AbsoluteSize, pill.AbsoluteSize
        local reach = math.max(0, (view.X - size.X) / 2)
        return UDim2.new(0.5, math.clamp(x, -reach, reach), 0, math.clamp(y, 0, math.max(0, view.Y - size.Y)))
    end

    Hud.open = true
    -- Window mengecil ke posisi bar, dan muncul lagi dari sana
    function Hud.minimize()
        if not Hud.open then
            return
        end
        Hud.open = false
        closeDialog(dismiss)
        pill.Visible = true
        A.refreshStatus()
        local target = place(cfg.barX, cfg.barY)
        pill.Position = target - UDim2.fromOffset(0, 60)
        Hud.tween(pill, 0.35, { Position = target })
        Hud.tween(scale, 0.2, { Scale = 0.2 })
        Hud.tween(window, 0.2, { Position = UDim2.new(0.5, target.X.Offset, 0, 30) })
        task.delay(0.2, function()
            if not Hud.open then
                window.Visible = false
            end
        end)
    end
    function Hud.restore()
        if Hud.open then
            return
        end
        Hud.open = true
        pill.Visible = false
        window.Visible = true
        Hud.tween(scale, 0.3, { Scale = Hud.fit() })
        Hud.tween(window, 0.3, { Position = home })
        A.refreshStatus()
    end
    local at, slid = pill.Position, false
    Hud.drag(pill, function() at, slid = pill.Position, false end, function(delta)
        slid = true
        pill.Position = place(at.X.Offset + delta.X, at.Y.Offset + delta.Y)
    end, function(moved)
        if moved then
            cfg.barX, cfg.barY = pill.Position.X.Offset, pill.Position.Y.Offset
            A.save()
        end
    end)
    Hud.click(pill, function()
        if not slid then
            Hud.restore()
        end
    end)
    STATE.connect(gui:GetPropertyChangedSignal("AbsoluteSize"), function()
        if Hud.open then
            scale.Scale = Hud.fit()
            home = keep(home.X.Offset, home.Y.Offset)
            window.Position = home
        else
            pill.Position = place(cfg.barX, cfg.barY)
        end
    end)
    STATE.connect(UserInputService.InputBegan, function(input, handled)
        if not handled and input.KeyCode == Enum.KeyCode.RightShift then
            if Hud.open then
                Hud.minimize()
            else
                Hud.restore()
            end
        end
    end)

    headButton(-14, "close", function()
        Hud.confirm("Close QuantumBlox?", "All features stop. Fruits already on sale stay on the market. Use the minus button to hide the window instead.", "Close", function()
            STATE.cleanup()
        end)
    end)
    headButton(-50, "minus", Hud.minimize)
end

-- Elemen isian: switch, pilihan, teks, angka, dan pemilih fruit/mutasi
local function setupHudInputs(A)
    local STATE, Hud = A.STATE, A.Hud
    local make = Hud.make

    -- Kartu halaman. Dengan judul, isinya bisa dilipat.
    function Hud.card(parent, title, icon, options)
        options = options or {}
        local frame = make("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Hud.color("panel"),
        }, parent)
        Hud.corner(frame, 13)
        Hud.pad(frame, 14, 12)
        Hud.stack(frame, 10)
        local card = { frame = frame }
        if title then
            local bar = make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1 }, frame)
            Hud.icon(bar, icon, 17, "accent", { Position = UDim2.fromOffset(0, 3) })
            Hud.label(bar, title, 16, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(26, 0), Size = UDim2.new(0.6, -26, 1, 0) })
            card.note = Hud.label(bar, "", 14, "muted", nil, {
                AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, options.fold and -24 or 0, 0, 0), Size = UDim2.new(0.5, 0, 1, 0),
                TextXAlignment = Enum.TextXAlignment.Right,
            })
            card.body = Hud.group(frame, 10)
            card.bar = bar
            if options.fold then
                local arrow = Hud.icon(bar, "down", 16, "muted", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 3) })
                local function fold(open)
                    card.body.Visible = open
                    Hud.tween(arrow, 0.2, { Rotation = open and 180 or 0 })
                end
                fold(options.open == true)
                Hud.click(bar, function() fold(not card.body.Visible) end)
            end
        else
            card.body = frame
        end
        return card
    end

    local function knob(parent, props)
        local track = make("Frame", { Size = UDim2.fromOffset(42, 24), BackgroundColor3 = Hud.color("line") }, parent)
        for key, value in pairs(props) do
            track[key] = value
        end
        Hud.corner(track, 12)
        local dot = make("Frame", { Position = UDim2.fromOffset(3, 3), Size = UDim2.fromOffset(18, 18), BackgroundColor3 = Hud.color("muted") }, track)
        Hud.corner(dot, 9)
        return function(on)
            Hud.tween(track, 0.2, { BackgroundColor3 = Hud.color(on and "accent" or "line") })
            Hud.tween(dot, 0.2, { Position = UDim2.fromOffset(on and 21 or 3, 3), BackgroundColor3 = Hud.color(on and "ink" or "muted") })
        end
    end
    -- Set(nilai) menjalankan callback; Set(nilai, false) hanya mengubah tampilan
    local function switchObject(paint, value, fn)
        local object = { Value = value == true }
        function object:Set(on, fire)
            self.Value = on == true
            paint(self.Value)
            if fire ~= false then
                fn(self.Value)
            end
        end
        paint(object.Value)
        return object
    end

    function Hud.toggle(parent, title, desc, value, fn)
        local row = make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }, parent)
        local texts = make("Frame", { Size = UDim2.new(1, -56, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }, row)
        Hud.stack(texts, 1)
        Hud.label(texts, title, 15, "text")
        local note = desc and Hud.paragraph(texts, desc, 14, "muted")
        local object = switchObject(knob(row, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 2) }), value, fn)
        Hud.click(row, function() object:Set(not object.Value) end)
        object.frame, object.note = row, note
        return object
    end

    -- Tombol utama sebuah fitur: judul, status langsung, dan switch dalam satu kartu
    function Hud.feature(parent, title, icon, fn)
        local frame = make("TextButton", {
            Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Hud.color("panel"),
        }, parent)
        Hud.corner(frame, 13)
        local edge = Hud.stroke(frame, "accent", 1)
        Hud.pad(frame, 14, 13, 14, 11)
        local badge = make("Frame", { Size = UDim2.fromOffset(34, 34), BackgroundColor3 = Hud.color("raised") }, frame)
        Hud.corner(badge, 10)
        local image = Hud.icon(badge, icon, 18, "muted", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
        Hud.label(frame, title, 17, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(44, 7), Size = UDim2.new(1, -96, 0, 20) })
        local texts = make("Frame", { Position = UDim2.fromOffset(0, 43), Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }, frame)
        Hud.stack(texts, 1)
        local status = Hud.label(texts, "Off", 15, "muted", Enum.FontWeight.SemiBold)
        local detail = Hud.paragraph(texts, "", 14, "muted")
        local slide = knob(frame, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 5) })
        local object = switchObject(function(on)
            slide(on)
            Hud.tween(edge, 0.25, { Transparency = on and 0.35 or 1 })
            Hud.tween(badge, 0.25, { BackgroundColor3 = Hud.color(on and "accent" or "raised") })
            image.ImageColor3 = Hud.color(on and "ink" or "muted")
        end, false, fn)
        Hud.click(frame, function() object:Set(not object.Value) end)
        function object.status(text, body, tone)
            Hud.set(status, "Text", text)
            Hud.set(status, "TextColor3", Hud.color(tone or "muted"))
            Hud.set(detail, "Text", body)
        end
        return object
    end

    function Hud.segment(parent, title, desc, values, value, fn)
        local box = Hud.group(parent, 5)
        if title then
            Hud.label(box, title, 15, "text")
        end
        if desc then
            Hud.paragraph(box, desc, 14, "muted")
        end
        local track = make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = Hud.color("back") }, box)
        Hud.corner(track, 9)
        Hud.stroke(track, "line")
        local thumb = make("Frame", { Size = UDim2.new(1 / #values, -6, 1, -6), Position = UDim2.fromOffset(3, 3), BackgroundColor3 = Hud.color("raised") }, track)
        Hud.corner(thumb, 7)
        local labels, object = {}, { Value = value, frame = box }
        function object:Set(picked, fire)
            local index = table.find(values, picked) or 1
            self.Value = values[index]
            Hud.tween(thumb, 0.2, { Position = UDim2.new((index - 1) / #values, 3, 0, 3) })
            for place, label in ipairs(labels) do
                label.TextColor3 = Hud.color(place == index and "text" or "muted")
            end
            if fire ~= false then
                fn(self.Value)
            end
        end
        for index, name in ipairs(values) do
            local button = make("TextButton", {
                Text = "", BackgroundTransparency = 1, Position = UDim2.fromScale((index - 1) / #values, 0), Size = UDim2.fromScale(1 / #values, 1), ZIndex = 2,
            }, track)
            labels[index] = Hud.label(button, name, 14, "muted", Enum.FontWeight.SemiBold, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center })
            Hud.click(button, function()
                if object.Value ~= name then
                    object:Set(name)
                end
            end)
        end
        object:Set(value, false)
        return object
    end

    function Hud.input(parent, title, desc, value, placeholder, fn)
        local box = Hud.group(parent, 5)
        if title then
            Hud.label(box, title, 15, "text")
        end
        if desc then
            Hud.paragraph(box, desc, 14, "muted")
        end
        local field = make("TextBox", {
            Size = UDim2.new(1, 0, 0, 36), BackgroundColor3 = Hud.color("back"), Text = value, PlaceholderText = placeholder or "",
            PlaceholderColor3 = Hud.color("faint"), TextColor3 = Hud.color("text"), TextSize = 15, ClearTextOnFocus = false,
            TextXAlignment = Enum.TextXAlignment.Left, ClipsDescendants = true,
            FontFace = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Medium),
        }, box)
        Hud.corner(field, 9)
        Hud.pad(field, 12, 0)
        local edge = Hud.stroke(field, "line")
        STATE.connect(field.Focused, function() edge.Color = Hud.color("accent") end)
        STATE.connect(field.FocusLost, function()
            edge.Color = Hud.color("line")
            fn(field.Text)
        end)
        local object = { frame = box, field = field }
        function object:Set(text)
            field.Text = tostring(text or "")
        end
        return object
    end

    function Hud.slider(parent, title, desc, range, value, fn)
        local low, high, step = range[1], range[2], range[3]
        local box = Hud.group(parent, 5)
        local top = make("Frame", { Size = UDim2.new(1, 0, 0, 19), BackgroundTransparency = 1 }, box)
        Hud.label(top, title, 15, "text")
        local shown = Hud.label(top, "", 15, "accent", Enum.FontWeight.SemiBold, { TextXAlignment = Enum.TextXAlignment.Right })
        if desc then
            Hud.paragraph(box, desc, 14, "muted")
        end
        local area = make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1 }, box)
        local track = make("Frame", { Position = UDim2.new(0, 0, 0.5, -3), Size = UDim2.new(1, 0, 0, 6), BackgroundColor3 = Hud.color("line") }, area)
        Hud.corner(track, 3)
        local fill = make("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Hud.color("accent") }, track)
        Hud.corner(fill, 3)
        local dot = make("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(16, 16), BackgroundColor3 = Hud.color("text") }, track)
        Hud.corner(dot, 8)
        local object = { Value = value }
        local function paint(number)
            number = math.clamp(math.floor((number - low) / step + 0.5) * step + low, low, high)
            object.Value = number
            local share = (number - low) / (high - low)
            fill.Size = UDim2.fromScale(share, 1)
            dot.Position = UDim2.fromScale(share, 0.5)
            shown.Text = number .. (range[4] or "")
        end
        local function follow(position)
            paint(low + (high - low) * math.clamp((position.X - track.AbsolutePosition.X) / math.max(1, track.AbsoluteSize.X), 0, 1))
        end
        Hud.drag(area, follow, function(_, position) follow(position) end, function() fn(object.Value) end)
        function object:Set(number)
            paint(tonumber(number) or low)
        end
        paint(value)
        return object
    end

    -- Pemilih banyak pilihan berupa keping: gambar fruit atau warna mutasi langsung terlihat.
    -- Keping dibuat saat pertama kali dibuka supaya HUD tetap ringan.
    function Hud.picker(parent, title, names, section, field, changed)
        local known = {}
        for _, name in ipairs(names) do
            known[name] = true
        end
        local box = Hud.group(parent, 8)
        local head = make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 46), BackgroundColor3 = Hud.color("raised") }, box)
        Hud.corner(head, 10)
        Hud.hover(head, head, "raised", "line")
        Hud.label(head, title, 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(13, 6), Size = UDim2.new(1, -120, 0, 18) })
        local summary = Hud.label(head, "", 14, "muted", nil, { Position = UDim2.fromOffset(13, 24), Size = UDim2.new(1, -110, 0, 16) })
        local count = Hud.label(head, "", 14, "accent", Enum.FontWeight.SemiBold, {
            AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -38, 0.5, 0), Size = UDim2.fromOffset(60, 18), TextXAlignment = Enum.TextXAlignment.Right,
        })
        local arrow = Hud.icon(head, "down", 16, "muted", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -13, 0.5, 0) })
        local body = Hud.group(box, 8)
        body.Visible = false
        local object, chips, counts = {}, {}, {}

        local function chosen()
            local set, list = {}, {}
            for _, name in ipairs(section[field]) do
                if known[name] and not set[name] then
                    set[name] = true
                    table.insert(list, name)
                end
            end
            return set, list
        end
        local function paint()
            local set, list = chosen()
            local all = #list == #names
            Hud.set(count, "Text", all and "All" or #list .. "/" .. #names)
            Hud.set(count, "TextColor3", Hud.color(#list == 0 and "warn" or "accent"))
            Hud.set(summary, "Text", #list == 0 and "Nothing selected" or all and "Everything selected" or table.concat(list, ", "))
            for name, chip in pairs(chips) do
                local on = set[name] == true
                Hud.set(chip.frame, "BackgroundColor3", Hud.color(on and "raised" or "back"))
                Hud.set(chip.edge, "Color", Hud.color(on and "accent" or "line"))
                Hud.set(chip.label, "TextColor3", Hud.color(on and "text" or "muted"))
                Hud.set(chip.label, "Text", counts[name] and name .. "  x" .. counts[name] or name)
            end
        end
        local function store(list)
            section[field] = list
            A.save()
            paint()
            if changed then
                changed()
            end
        end
        local function build()
            Hud.buttons(body, {
                { "Select All", "check", function() store(table.clone(names)) end },
                { "Clear", "close", function() store({}) end },
            })
            local wrap = make("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }, body)
            Hud.stack(wrap, 6, true, true)
            for _, name in ipairs(names) do
                local chip = make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.fromOffset(0, 32), AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = Hud.color("back") }, wrap)
                Hud.corner(chip, 9)
                Hud.pad(chip, 9, 0, 11, 0)
                Hud.stack(chip, 7, true)
                local image = Hud.fruitImage(name)
                if image ~= "" then
                    make("ImageLabel", { Size = UDim2.fromOffset(20, 20), BackgroundTransparency = 1, Image = image, ScaleType = Enum.ScaleType.Fit }, chip)
                elseif A.mutationColors[name] then
                    local dot = make("Frame", { Size = UDim2.fromOffset(10, 10), BackgroundColor3 = A.mutationColors[name] }, chip)
                    Hud.corner(dot, 5)
                    Hud.stroke(dot, "text", 0.7)
                end
                chips[name] = {
                    frame = chip,
                    edge = Hud.stroke(chip, "line"),
                    label = Hud.label(chip, name, 14, "muted", nil, { Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextTruncate = Enum.TextTruncate.None }),
                }
                Hud.click(chip, function()
                    local set, list = chosen()
                    if set[name] then
                        table.remove(list, table.find(list, name))
                    else
                        table.insert(list, name)
                    end
                    store(list)
                end)
            end
        end
        Hud.click(head, function()
            if not next(chips) then
                build()
                paint()
            end
            body.Visible = not body.Visible
            Hud.tween(arrow, 0.2, { Rotation = body.Visible and 180 or 0 })
        end)
        -- Jumlah yang dimiliki sekarang, tampil di keping
        function object.counts(map)
            counts = map
            if body.Visible then
                paint()
            end
        end
        A.bind(paint)
        paint()
        return object
    end
end

-- Elemen tampilan: angka, daftar, dan slot market
local function setupHudViews(A)
    local Hud = A.Hud
    local make = Hud.make

    function Hud.tiles(parent, defs)
        local cells = Hud.columns(parent, #defs, 60)
        for index, def in ipairs(defs) do
            local cell = cells[index]
            cell.BackgroundTransparency = 0
            cell.BackgroundColor3 = Hud.color("panel")
            Hud.corner(cell, 12)
            Hud.label(cell, def[2], 14, "muted", nil, { Position = UDim2.fromOffset(13, 9), Size = UDim2.new(1, -20, 0, 16) })
            local value = Hud.label(cell, "0", 20, def[3] or "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(13, 28), Size = UDim2.new(1, -20, 0, 23) })
            A.cards[def[1]] = function(text) Hud.set(value, "Text", text) end
        end
    end

    -- Daftar: judul + keterangan di kiri, nilai + waktu di kanan
    function Hud.list(parent, name, title, icon, empty)
        local card = Hud.card(parent, title, icon)
        local blank = Hud.paragraph(card.body, empty, 14, "muted")
        local rows = {}
        A.cards[name] = function(note, items)
            Hud.set(card.note, "Text", note)
            Hud.set(blank, "Visible", #items == 0)
            for index, item in ipairs(items) do
                local row = rows[index]
                if not row then
                    local frame = make("Frame", { Size = UDim2.new(1, 0, 0, 38), BackgroundTransparency = 1 }, card.body)
                    local right = Enum.TextXAlignment.Right
                    row = {
                        frame = frame,
                        title = Hud.label(frame, "", 15, "text", nil, { Size = UDim2.new(0.68, 0, 0, 19) }),
                        note = Hud.label(frame, "", 14, "muted", nil, { Position = UDim2.fromOffset(0, 19), Size = UDim2.new(0.68, 0, 0, 17) }),
                        value = Hud.label(frame, "", 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromScale(0.68, 0), Size = UDim2.new(0.32, 0, 0, 19), TextXAlignment = right }),
                        tag = Hud.label(frame, "", 14, "muted", nil, { Position = UDim2.new(0.68, 0, 0, 19), Size = UDim2.new(0.32, 0, 0, 17), TextXAlignment = right }),
                    }
                    rows[index] = row
                end
                Hud.set(row.frame, "Visible", true)
                for _, key in ipairs({ "title", "note", "value", "tag" }) do
                    Hud.set(row[key], "Text", tostring(item[key] or ""))
                end
            end
            for index = #items + 1, #rows do
                Hud.set(rows[index].frame, "Visible", false)
            end
        end
    end

    -- Sepuluh slot market seperti rak toko: fruit, harga, dan posisinya terhadap penjual lain
    function Hud.shelf(parent, name)
        local card = Hud.card(parent, "Market Slots", "tag")
        local wrap = make("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }, card.body)
        make("UIGridLayout", {
            CellSize = UDim2.new(0.2, -7, 0, 92), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder,
        }, wrap)
        local slots = {}
        for index = 1, MARKET_MAX_LISTINGS do
            local frame = make("Frame", { BackgroundColor3 = Hud.color("back") }, wrap)
            Hud.corner(frame, 11)
            local center = Enum.TextXAlignment.Center
            slots[index] = {
                frame = frame,
                edge = Hud.stroke(frame, "line"),
                image = make("ImageLabel", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 7), Size = UDim2.fromOffset(28, 28), BackgroundTransparency = 1, ScaleType = Enum.ScaleType.Fit }, frame),
                kind = Hud.label(frame, "", 13, "muted", nil, { Position = UDim2.fromOffset(4, 36), Size = UDim2.new(1, -8, 0, 15), TextXAlignment = center }),
                price = Hud.label(frame, "", 16, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(4, 51), Size = UDim2.new(1, -8, 0, 19), TextXAlignment = center }),
                tag = Hud.label(frame, "", 13, "muted", nil, { Position = UDim2.fromOffset(4, 70), Size = UDim2.new(1, -8, 0, 15), TextXAlignment = center }),
            }
        end
        A.cards[name] = function(note, items)
            Hud.set(card.note, "Text", note)
            for index, slot in ipairs(slots) do
                local item = items[index]
                Hud.set(slot.image, "Image", item and Hud.fruitImage(item.fruit) or "")
                Hud.set(slot.kind, "Text", item and item.kind or "")
                Hud.set(slot.kind, "TextColor3", item and item.color or Hud.color("muted"))
                Hud.set(slot.price, "Text", item and item.price or "")
                Hud.set(slot.tag, "Text", item and item.tag or "Empty")
                Hud.set(slot.tag, "Position", UDim2.fromOffset(4, item and 70 or 38))
                Hud.set(slot.tag, "TextColor3", Hud.color(item and item.tone or "faint"))
            end
        end
    end
end

-- ============================================================
-- Halaman
-- ============================================================
local function addSwitch(A, parent, section, field, title, desc, changed)
    local toggle = A.Hud.toggle(parent, title, desc, section[field] == true, function(on)
        section[field] = on
        A.save()
        if changed then
            changed()
        end
    end)
    A.bind(function() toggle:Set(section[field] == true, false) end)
    return toggle
end

local function addChoice(A, parent, section, field, values, title, desc, changed)
    local choice = A.Hud.segment(parent, title, desc, values, section[field], function(value)
        section[field] = value
        A.save()
        if changed then
            changed()
        end
    end)
    A.bind(function()
        choice:Set(section[field], false)
        if changed then
            changed()
        end
    end)
    return choice
end

local function addText(A, parent, section, field, title, desc, placeholder)
    local input = A.Hud.input(parent, title, desc, section[field], placeholder, function(value)
        section[field] = Logic.trim(value)
        A.save()
    end)
    A.bind(function() input:Set(section[field]) end)
    return input
end

-- Pilihan Giant: saklar, batas ukuran, dan jumlah yang dimiliki. Dipakai di Trade dan Auto Sell.
local function addGiant(A, parent, section, owner, verb)
    local Hud, make, info = A.Hud, A.Hud.make, section.giant
    local box = make("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Hud.color("raised") }, parent)
    Hud.corner(box, 10)
    Hud.pad(box, 13, 9)
    Hud.stack(box, 9)
    local toggle, size, count, field
    local function paint()
        size.Visible = info.on
        field.Text = info.min .. "%"
        Hud.set(toggle.note, "Text", info.on and verb .. " all fruits at " .. info.min .. "% or bigger, any type and mutation"
            or "Off. Fruits at " .. info.min .. "% or bigger stay in your backpack")
        Hud.set(count, "Text", A.countBig(section, owner) .. " in your backpack")
    end
    toggle = Hud.toggle(box, "Giant Fruits", "", info.on == true, function(on)
        info.on = on
        A.save()
        paint()
        A.refreshStatus()
    end)
    size = make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1 }, box)
    Hud.label(size, "Minimum Size", 15, "text", nil, { Size = UDim2.new(1, -110, 0, 17) })
    count = Hud.label(size, "", 14, "accent", nil, { Position = UDim2.fromOffset(0, 18), Size = UDim2.new(1, -110, 0, 16) })
    field = make("TextBox", {
        AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(96, 34), BackgroundColor3 = Hud.color("back"),
        Text = "", TextColor3 = Hud.color("text"), TextSize = 15, ClearTextOnFocus = true, PlaceholderText = "800%", PlaceholderColor3 = Hud.color("faint"),
        FontFace = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.SemiBold),
    }, size)
    Hud.corner(field, 9)
    local edge = Hud.stroke(field, "line")
    A.STATE.connect(field.Focused, function() edge.Color = Hud.color("accent") end)
    A.STATE.connect(field.FocusLost, function()
        edge.Color = Hud.color("line")
        local text = field.Text:gsub("[%s%%,]", "")
        local value = text:match("^%d+$") and tonumber(text)
        if value and value >= 10 and value <= 10000 then
            info.min = value
            A.save()
        elseif text ~= "" then
            A.STATE.notify("Giant Fruits", "Type a size from 10 to 10000, for example 800", 4)
        end
        paint()
        A.refreshStatus()
    end)
    paint()
    A.bind(function()
        toggle:Set(info.on == true, false)
        paint()
    end)
    table.insert(A.giantCounts, function()
        Hud.set(count, "Text", A.countBig(section, owner) .. " in your backpack")
    end)
end

-- Target bersama untuk kirim dan terima: klik player di server ini, atau ketik username
local function buildTargetCard(A, page)
    local cfg, STATE, Hud = A.cfg, A.STATE, A.Hud
    local make = Hud.make
    local card = Hud.card(page)
    local top = make("Frame", { Size = UDim2.new(1, 0, 0, 48), BackgroundTransparency = 1 }, card.body)
    local face = make("ImageLabel", { Size = UDim2.fromOffset(48, 48), BackgroundColor3 = Hud.color("raised"), ScaleType = Enum.ScaleType.Crop }, top)
    Hud.corner(face, 24)
    local ring = Hud.stroke(face, "line")
    ring.Thickness = 2
    local blank = Hud.icon(face, "user", 22, "faint", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
    local name = Hud.label(top, "", 18, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(62, 4), Size = UDim2.new(1, -170, 0, 21) })
    local note = Hud.label(top, "", 14, "muted", nil, { Position = UDim2.fromOffset(62, 26), Size = UDim2.new(1, -170, 0, 17) })
    local side = make("Frame", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(96, 34), BackgroundTransparency = 1 }, top)
    local go = Hud.button(side, "Walk", "walk", function()
        if A.walking == "player" then
            A.stopFollow()
        elseif A.resolveTarget() then
            A.goToTarget(true)
        else
            STATE.notify("Target", "Your target is not in this server", 3)
        end
        A.refreshStatus()
    end)

    local field
    local function choose(mode, text)
        local before = A.targetName():lower()
        A.setTarget(mode, text)
        if A.targetName() ~= "" and A.targetName():lower() ~= before then
            A.goToTarget()
        end
        A.refreshStatus()
    end
    field = Hud.input(card.body, nil, nil, "", "Search, or type a username and press Enter", function(value)
        local text = Logic.trim(value)
        if text ~= "" then
            field:Set("")
            choose("Manual Input", text)
        end
    end)

    -- Player di server ini. Mengetik menyaring daftar ini.
    local strip = make("ScrollingFrame", {
        Size = UDim2.new(1, 0, 0, 40), BackgroundTransparency = 1, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.X,
        ScrollingDirection = Enum.ScrollingDirection.X, ScrollBarThickness = 3, ScrollBarImageColor3 = Hud.color("line"),
    }, card.body)
    Hud.stack(strip, 7, true).VerticalAlignment = Enum.VerticalAlignment.Top
    Hud.pad(strip, 1, 1)
    local alone = Hud.label(card.body, "No other players here yet. You can still type a username and wait for them.", 14, "muted")
    local tiles = {}
    local function thumb(userId)
        return "rbxthumb://type=AvatarHeadShot&id=" .. userId .. "&w=150&h=150"
    end
    local function filter()
        local text, any = Logic.trim(field.field.Text):lower(), false
        for player, tile in pairs(tiles) do
            tile.frame.Visible = text == "" or player.Name:lower():find(text, 1, true) ~= nil or player.DisplayName:lower():find(text, 1, true) ~= nil
            any = true
        end
        alone.Visible = not any
        strip.Visible = any
    end
    local function add(player)
        if player == LocalPlayer or tiles[player] then
            return
        end
        local tile = make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.fromOffset(0, 34), AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = Hud.color("raised") }, strip)
        Hud.corner(tile, 17)
        Hud.pad(tile, 5, 0, 13, 0)
        Hud.stack(tile, 7, true)
        local image = make("ImageLabel", { Size = UDim2.fromOffset(24, 24), BackgroundColor3 = Hud.color("line"), Image = thumb(player.UserId) }, tile)
        Hud.corner(image, 12)
        Hud.label(tile, player.Name, 14, "text", nil, { Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextTruncate = Enum.TextTruncate.None })
        tiles[player] = { frame = tile, edge = Hud.stroke(tile, "line") }
        Hud.click(tile, function()
            field:Set("")
            choose("Select Player", player.Name)
        end)
    end
    for _, player in ipairs(Players:GetPlayers()) do
        add(player)
    end
    STATE.connect(Players.PlayerAdded, function(player)
        add(player)
        filter()
    end)
    STATE.connect(Players.PlayerRemoving, function(player)
        if tiles[player] then
            tiles[player].frame:Destroy()
            tiles[player] = nil
        end
        filter()
    end)
    STATE.connect(field.field:GetPropertyChangedSignal("Text"), filter)
    filter()

    addSwitch(A, card.body, cfg, "walkToTarget", "Walk to Player", "Walks to your target after you choose them. Move yourself to stop", function()
        if not cfg.walkToTarget and A.walking == "player" then
            A.stopFollow()
        end
    end)

    A.cards.target = function(player, status, tone)
        local text = A.targetName()
        Hud.set(name, "Text", player and player.Name or text ~= "" and text or "Choose a player")
        Hud.set(note, "Text", status)
        Hud.set(ring, "Color", Hud.color(tone))
        Hud.set(face, "Image", player and thumb(player.UserId) or "")
        Hud.set(blank, "Visible", player == nil)
        go.text(A.walking == "player" and "Stop" or "Walk")
        for who, tile in pairs(tiles) do
            Hud.set(tile.edge, "Color", Hud.color(who == player and "accent" or "line"))
        end
    end
end

local function buildSendPanel(A, parent)
    local cfg, Hud = A.cfg, A.Hud
    local first = #A.binds + 1
    Hud.paragraph(parent, "Set up what you want to send, then turn on Auto Trade. Anything left empty is not sent. Amounts are totals, not per trade.", 14, "muted")
    local function section(kind, icon)
        local card = Hud.card(parent, LABELS[kind], icon)
        A.cards["send_" .. kind] = function(text, tone)
            Hud.set(card.note, "Text", text)
            Hud.set(card.note, "TextColor3", Hud.color(tone))
        end
        return card.body
    end

    for _, kind in ipairs({ "points", "choco" }) do
        local info = cfg[kind]
        local body = section(kind, kind == "points" and "coins" or "candy")
        local amount
        local function arrange()
            if amount then
                amount.frame.Visible = info.mode ~= "All"
            end
        end
        addChoice(A, body, info, "mode", { "Amount", "All" }, nil, nil, arrange)
        local cells = Hud.columns(body, 2, nil, 10)
        addText(A, cells[1], info, "keep", "Always Keep", nil, "0")
        amount = addText(A, cells[2], info, "amount", "Amount", nil, "1500, 1.5K, 2M")
        arrange()
    end

    local body = section("fruits", "apple")
    A.pickers.trade = Hud.picker(body, "Fruits", A.tradeFruits, cfg.trade, "types")
    Hud.picker(body, "Mutations", A.mutationNames, cfg.trade, "mutations")
    addChoice(A, body, cfg.trade, "match", { "Exact", "Contains Any" }, "Fruits With Several Mutations", "Exact needs every mutation selected. Contains Any needs one")
    local custom
    local function arrange()
        if custom then
            custom.frame.Visible = cfg.trade.quantity == "Custom"
        end
    end
    addChoice(A, body, cfg.trade, "quantity", { "1", "Custom", "All" }, "How Many", "Locked and equipped fruits are always skipped", arrange)
    custom = addText(A, body, cfg.trade, "custom", nil, nil, "Number of fruits")
    arrange()
    addGiant(A, body, cfg.trade, "trade", "Sends")

    local last = #A.binds
    function A.refreshSend()
        for index = first, last do
            pcall(A.binds[index])
        end
    end
end

local function buildTradePage(A)
    local cfg, Hud = A.cfg, A.Hud
    local page = Hud.page("trade", "Trade", "trade")
    buildTargetCard(A, page)

    local cells = Hud.columns(page, 2, nil, 12)
    local send = Hud.feature(cells[1], "Auto Trade", "send", function(on)
        if on then
            A.startTrade()
        else
            A.stopTrade()
        end
        A.refreshStatus()
    end)
    local accept = Hud.feature(cells[2], "Auto Accept", "inbox", function(on)
        if on and A.targetName() == "" then
            A.STATE.notify("Auto Accept", "Choose a target player first", 4)
            A.switchOff("accept", function() return not A.accept.request end)
            return
        end
        A.setAccept(on)
        cfg.active.accept = on
        A.save()
        if on then
            A.goToTarget()
        end
        A.refreshStatus()
    end)
    A.toggles.trade, A.toggles.accept = send, accept

    local panels = {}
    local tabs = Hud.segment(page, nil, nil, { "Send", "Receive", "Activity" }, "Send", function(value)
        for name, panel in pairs(panels) do
            panel.Visible = name == value
        end
    end)
    for _, name in ipairs({ "Send", "Receive", "Activity" }) do
        panels[name] = Hud.group(page, 12)
        panels[name].Visible = name == tabs.Value
    end
    buildSendPanel(A, panels.Send)

    Hud.tiles(panels.Receive, { { "gotTrades", "Trades" }, { "gotFruits", "Fruits" }, { "gotPoints", "Points", "good" }, { "gotChoco", "Choco" } })
    local card = Hud.card(panels.Receive)
    addSwitch(A, card.body, cfg, "autoReady", "Auto Ready",
        "Readies when the offer is stable and your side is empty. Cancels if the offer changes", function()
            A.setAccept(A.accept.request)
        end)
    Hud.paragraph(card.body, "Only trades from your target are accepted. Everyone else is ignored.", 14, "muted")

    Hud.list(panels.Activity, "sent", "Sent", "send", "Nothing sent yet")
    Hud.list(panels.Activity, "received", "Received", "inbox", "Nothing received yet")
end

local function buildSellPage(A)
    local cfg, STATE, Hud = A.cfg, A.STATE, A.Hud
    local sell, hook = cfg.sell, cfg.webhook
    local page = Hud.page("sell", "Auto Sell", "store")
    A.toggles.sell = Hud.feature(page, "Auto Sell", "store", function(on)
        if on and A.filterEmpty(sell) then
            STATE.notify("Auto Sell", "Choose fruits and mutations, or turn on Giant Fruits", 4)
            A.switchOff("sell", function() return not A.sellOn end)
            return
        end
        if on or A.sellOn then
            A.setAutoSell(on)
            A.queueWalk()
        end
        cfg.active.sell = on
        A.save()
        A.refreshStatus()
    end)
    Hud.tiles(page, { { "earned", "Points Earned", "good" }, { "sold", "Sold" }, { "waiting", "Ready to Sell" }, { "fees", "Market Fees" } })

    local card = Hud.card(page, "What to Sell", "apple")
    A.pickers.sell = Hud.picker(card.body, "Fruits", A.fruits, sell, "types")
    Hud.picker(card.body, "Mutations", A.mutationNames, sell, "mutations")
    addGiant(A, card.body, sell, "sell", "Sells")
    Hud.paragraph(card.body, "A fruit with several mutations is sold only if all of them are selected. Locked fruits are never sold.", 14, "muted")

    Hud.shelf(page, "listings")

    card = Hud.card(page, "Smart Price", "sparkles")
    Hud.paragraph(card.body, "Starts 1 Point below the cheapest seller of the same fruit. If nobody buys, the price goes down 7% at a time. "
        .. "It stops well above throwaway prices, based on what the fruit usually costs, and skips sellers who are far too cheap.", 14, "muted")

    card = Hud.card(page, "Walk to Market", "walk")
    local walkNote = card.note
    A.cards.walk = function(text) Hud.set(walkNote, "Text", text) end
    addSwitch(A, card.body, sell, "walk", "Walk When Auto Sell Starts", "Selling works from anywhere, so this is optional. Move yourself to stop", function() A.queueWalk() end)
    Hud.buttons(card.body, { { "Walk Now", "walk", function() A.walkToMarket() end } })

    local notices = Hud.card(page, "Discord Notifications", "bell", { fold = true })
    local info = Hud.paragraph(notices.body, "", 14, "muted")
    A.cards.webhook = function(title, text)
        Hud.set(notices.note, "Text", title)
        Hud.set(info, "Text", text)
    end
    local input
    input = Hud.input(notices.body, nil, "Saved on this device only and hidden after saving", "", "Paste webhook URL", function(value)
        if Logic.trim(value) == "" then
            return
        end
        input:Set("")
        if A.setWebhook(value) then
            STATE.notify("Discord Notifications", "Webhook saved. Press Send Test to check it", 4)
            A.toggles.webhook:Set(true)
        else
            STATE.notify("Discord Notifications", "That is not a Discord webhook URL", 4)
        end
    end)
    A.toggles.webhook = Hud.toggle(notices.body, "Notify When Sold", nil, hook.enabled == true, function(on)
        hook.enabled = on
        A.save()
    end)
    Hud.buttons(notices.body, {
        { "Send Test", "send", function()
            if not A.testWebhook() then
                STATE.notify("Discord Notifications", "Paste a webhook URL first", 3)
            end
        end },
        { "Remove", "trash", function() A.removeWebhook() end, "danger" },
    })
end

local function buildDeletePage(A)
    local cfg, STATE, Hud = A.cfg, A.STATE, A.Hud
    local page = Hud.page("delete", "Auto Delete", "trash")
    local function off()
        A.switchOff("delete", function() return not A.deleteOn end)
    end
    A.toggles.delete = Hud.feature(page, "Auto Delete", "trash", function(on)
        if not on then
            if A.deleteOn then
                A.setAutoDelete(false)
            end
            return
        end
        if A.deleteOn then
            return
        end
        if A.filterEmpty(cfg.delete) then
            STATE.notify("Auto Delete", "Choose at least one fruit and one mutation first", 4)
            off()
            return
        end
        local list, guarded = A.deletable()
        local text = string.format("%d %s will be deleted now. New fruits that match are deleted too while this is on. You get nothing back.",
            #list, #list == 1 and "fruit" or "fruits")
        if guarded > 0 then
            text = text .. string.format(" %d rare %s protected.", guarded, guarded == 1 and "fruit is" or "fruits are")
        end
        Hud.confirm("Turn on Auto Delete?", text, "Turn On", function() A.setAutoDelete(true) end, off)
    end)
    Hud.tiles(page, { { "todelete", "Matching Now", "warn" }, { "guarded", "Protected", "good" }, { "deleted", "Deleted" } })

    -- Pilihan yang diubah saat menyala tidak boleh langsung menghapus fruit
    local function changed()
        if A.deleteOn then
            A.setAutoDelete(false)
            off()
            STATE.notify("Auto Delete", "Turned off because the selection changed. Turn it on again when ready", 5)
        end
    end
    local card = Hud.card(page, "Fruits to Delete", "apple")
    A.pickers.delete = Hud.picker(card.body, "Fruits", A.tradeFruits, cfg.delete, "types", changed)
    Hud.picker(card.body, "Mutations", A.mutationNames, cfg.delete, "mutations", changed)
    addChoice(A, card.body, cfg.delete, "match", { "Exact", "Contains Any" }, "Fruits With Several Mutations",
        "Exact needs every mutation selected. Contains Any needs one", changed)

    card = Hud.card(page, "Safety", "shield")
    addSwitch(A, card.body, cfg.delete, "protect", "Protect Rare Fruits",
        "Never deletes Giant fruits or these mutations: " .. table.concat(A.rareNames, ", "), changed)
    Hud.buttons(card.body, { { "Undo Last Delete", "undo", function()
        local ok, message = A.undoDelete()
        STATE.notify(ok and "Fruits restored" or "Undo", message, 4)
    end } })
    Hud.list(page, "deletedList", "Recently Deleted", "clock", "Nothing deleted yet")
end

local function buildSettingsPage(A)
    local cfg, STATE, Hud = A.cfg, A.STATE, A.Hud
    local page = Hud.page("settings", "Settings", "settings")
    local card = Hud.card(page, "Configuration", "save")
    local info, note = Hud.paragraph(card.body, "", 14, "muted"), card.note
    A.cards.config = function(state, text)
        Hud.set(note, "Text", state)
        Hud.set(info, "Text", text)
    end
    Hud.buttons(card.body, {
        { "Save", "save", function()
            STATE.notify("Config", A.saveConfig() and "Saved. Use Load to come back to it" or "Your executor does not allow writing files", 4)
        end },
        { "Load", "folder", function()
            if not A.savedAt then
                STATE.notify("Config", "No saved config yet. Press Save first", 4)
                return
            end
            Hud.confirm("Load saved config?", "Your current settings are replaced and running features are turned off.", "Load", function()
                STATE.notify("Config", A.loadConfig() and "Saved config loaded" or "The saved config could not be read", 4)
            end)
        end },
        { "Reset", "reset", function()
            Hud.confirm("Reset all settings?", "Everything goes back to default and running features are turned off. Your saved config and Discord webhook are kept.", "Reset", function()
                A.resetConfig()
                STATE.notify("Config", "Settings are back to default", 4)
            end)
        end, "danger" },
    })

    card = Hud.card(page, "General", "sliders")
    addSwitch(A, card.body, cfg, "antiAfk", "Anti AFK", "Prevents the idle kick and the AFK server hop")
    addSwitch(A, card.body, cfg, "resume", "Resume Last Session",
        "Turns Auto Accept and Auto Sell back on next time if they were on. Auto Trade and Auto Delete always start off")
    local timeout = Hud.slider(card.body, "Trade Timeout", "Cancels a trade after this long without any change", { 20, 180, 5, "s" }, cfg.tradeTimeout, function(value)
        cfg.tradeTimeout = value
        A.save()
    end)
    A.bind(function() timeout:Set(cfg.tradeTimeout) end)
    Hud.paragraph(page, "Press Right Shift to hide or show this window.", 14, "faint")
end

local function setupUI(A)
    local Hud, cfg = A.Hud, A.cfg
    A.cards, A.pickers, A.giantCounts = {}, {}, {}
    buildTradePage(A)
    buildSellPage(A)
    buildDeletePage(A)
    buildSettingsPage(A)

    local function shelfItems()
        local items = {}
        for _, listing in ipairs(A.listings) do
            local view = type(listing.Item) == "table" and listing.Item or {}
            local mutations, giant = Logic.splitMutations(view.Mutation), tonumber(view.Giant) or 0
            local price = tonumber(listing.Price) or 0
            local rival = A.rivals[Logic.comboLabel(tostring(view.Name), mutations, view.Giant)]
            local tag, tone = "On sale", "muted"
            if rival and (not rival.low or price < rival.low) then
                tag, tone = "Cheapest", "good"
            elseif rival then
                local cheaper = 0
                for _, other in ipairs(rival.offers) do
                    cheaper = cheaper + (other <= price and 1 or 0)
                end
                tag, tone = cheaper .. " cheaper", "warn"
            elseif listing.Shown == false then
                tag, tone = "Waiting", "warn"
            end
            local kind = #mutations > 0 and table.concat(mutations, " + ") or giant > 0 and "Giant" or "Normal"
            table.insert(items, {
                fruit = view.Name, kind = giant > 0 and kind .. " +" .. giant .. "%" or kind, color = Hud.readable(A.mutationColors[mutations[1] or "Normal"]),
                price = Logic.format(price) .. (listing.Currency == "Points" and " P" or ""), tag = tag, tone = tone, sort = price,
            })
        end
        table.sort(items, function(a, b) return a.sort > b.sort end)
        return items
    end

    local function put(name, ...)
        local card = A.cards[name]
        if card then
            card(...)
        end
    end
    local function plural(count, word)
        return count .. " " .. word .. (count == 1 and "" or "s")
    end

    local function updateTrade(errorText)
        local player, why = A.resolveTarget()
        local status, tone = why or "", "warn"
        if player then
            local distance = A.distanceTo(player)
            status = distance < math.huge and math.floor(distance + 0.5) .. " studs away" or "In this server, far away"
            if A.followStatus then
                status = A.followStatus .. (distance < math.huge and ", " .. math.floor(distance + 0.5) .. " studs" or "")
            end
            tone = "good"
        elseif A.targetName() == "" then
            status, tone = "Pick someone below or type a username", "line"
        end
        put("target", player, status, tone)
        for _, kind in ipairs(SEND_KINDS) do
            local job, text, reason = A.jobs[kind], nil, nil
            if not job and table.find(A.sendKinds(), kind) then
                text, reason = A.describeSend(kind)
            end
            if job then
                put("send_" .. kind, Logic.format(job.sent) .. " of " .. Logic.format(job.total) .. " sent", "good")
            elseif text then
                put("send_" .. kind, "Sends " .. (kind == "fruits" and text or text:match("^%S+")), "accent")
            else
                put("send_" .. kind, reason or "Not sent", reason and "warn" or "faint")
            end
        end

        local sending = next(A.jobs) ~= nil
        local detail
        if sending then
            local parts = {}
            for _, kind in ipairs(SEND_KINDS) do
                local job = A.jobs[kind]
                if job then
                    table.insert(parts, string.format("%s %s/%s", LABELS[kind], Logic.format(job.sent), Logic.format(job.total)))
                end
            end
            detail = table.concat(parts, ", ")
        else
            local chosen, problem = {}, nil
            for _, kind in ipairs(A.sendKinds()) do
                local text, reason = A.describeSend(kind)
                if text then
                    table.insert(chosen, text)
                else
                    problem = problem or LABELS[kind] .. ": " .. tostring(reason)
                end
            end
            detail = problem or #chosen > 0 and "Will send: " .. table.concat(chosen, ", ") or "Set up what to send below"
        end
        A.toggles.trade.status(sending and A.tradeStatus or A.tradeStatus == "Idle" and "Off" or A.tradeStatus, errorText or detail, errorText and "bad" or sending and "good" or "muted")
        local accepting = A.accept.request
        A.toggles.accept.status(accepting and A.acceptStatus or "Off",
            accepting and (cfg.autoReady and "Accepts and readies by itself" or "Accepts, you press Ready") or "Receive trades from your target only", accepting and "good" or "muted")
        Hud.navState("trade", sending and "Sending" or accepting and "Accepting" or "Off", sending or accepting)

        put("sent", A.stats.trades > 0 and plural(A.stats.trades, "trade") or "", A.history.sent)
        put("received", "", A.history.received)
        put("gotTrades", tostring(A.stats.received))
        put("gotFruits", tostring(A.stats.gotFruits))
        put("gotPoints", Logic.format(A.stats.gotPoints))
        put("gotChoco", Logic.format(A.stats.gotChoco))
        return sending, accepting
    end

    local function updateSell()
        local stats = A.sellStats
        A.toggles.sell.status(A.sellStatus, A.sellDetail, A.sellOn and (#A.listings > 0 and "good" or "warn") or "muted")
        Hud.navState("sell", A.sellOn and #A.listings .. "/" .. MARKET_MAX_LISTINGS .. " on sale" or "Off", A.sellOn)
        put("earned", Logic.format(stats.earned))
        put("sold", tostring(stats.sold))
        put("fees", Logic.format(stats.fees))
        put("waiting", tostring(#A.collect(A.sellFilter(), "sell")))
        put("listings", #A.listings .. " of " .. MARKET_MAX_LISTINGS .. " in use", shelfItems())
        put("walk", A.walking == "market" and "Walking" or A.walkStatus == "Selling works from anywhere, so this is optional" and "" or A.walkStatus)
        local connected = cfg.webhook.url ~= ""
        put("webhook", connected and (cfg.webhook.enabled and "Connected" or "Paused") or "Not connected",
            A.webhookStatus or (connected and "You get a message when a fruit is sold" or "Paste a webhook URL to get a message when a fruit is sold"))
    end

    local function updateDelete()
        local empty = A.filterEmpty(cfg.delete)
        local matching, guarded = A.deletable()
        A.toggles.delete.status(A.deleteStatus, A.deleteDetail, A.deleteOn and "good" or "muted")
        Hud.navState("delete", A.deleteOn and "On" or "Off", A.deleteOn)
        put("deleted", tostring(A.deleteStats.deleted))
        put("todelete", empty and "-" or tostring(#matching))
        put("guarded", empty and "-" or tostring(guarded))
        put("deletedList", A.undoLeft() > 0 and "Undo available, " .. math.ceil(A.undoLeft()) .. "s" or "", A.history.deleted)
    end

    local countedAt = 0
    local function updateCounts()
        if os.clock() - countedAt < 2 then
            return
        end
        countedAt = os.clock()
        local counts = {}
        for _, tool in pairs(A.ownedUids()) do
            local item = A.describe(tool)
            if item then
                counts[item.fruit] = (counts[item.fruit] or 0) + 1
            end
        end
        for _, picker in pairs(A.pickers) do
            picker.counts(counts)
        end
        for _, refresh in ipairs(A.giantCounts) do
            refresh()
        end
    end

    local function update()
        -- Error hanya tampil sebentar agar pesan lama tidak menetap di layar
        local errorText = A.lastErrorAt and os.clock() - A.lastErrorAt < 45 and A.lastError or nil
        local points = Logic.format(A.balance("points"))
        local sending, accepting = updateTrade(errorText)
        updateSell()
        updateDelete()
        Hud.wallet(points, Logic.format(A.balance("choco")))
        Hud.navState("settings", cfg.antiAfk and "Anti AFK on" or "", cfg.antiAfk)
        put("config", A.saveFailed and "Not saved" or "Saved automatically",
            A.saveFailed and "Your executor does not allow writing files"
            or "Your last settings come back next time. Saved copy: " .. (A.savedAt and os.date("%d %b %Y, %H:%M", A.savedAt) or "none yet"))
        if Hud.open then
            updateCounts()
        end

        local summary = cfg.antiAfk and "Idle, Anti AFK on" or "Idle"
        if sending then
            summary = A.tradeStatus
        elseif A.walking == "player" then
            summary = A.followStatus or "Walking"
        elseif A.deleteOn then
            summary = "Delete: " .. A.deleteStatus
        elseif A.sellOn then
            summary = A.sellStatus
        elseif accepting then
            summary = "Accept: " .. A.acceptStatus
        end
        Hud.bar(summary, sending or accepting or A.deleteOn or A.sellOn or A.walking ~= nil, points)
    end
    function A.refreshStatus()
        pcall(update)
    end

    A.STATE.spawn(function()
        while A.STATE.alive() do
            local ok, err = pcall(update)
            if not ok then
                A.fail("HUD: " .. tostring(err))
            end
            task.wait(0.5)
        end
    end)
    Hud.select("trade")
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
    local STATE, UI = ctx.STATE, ctx.UI
    if not STATE then
        STATE = loadstring(game:HttpGet(BASE_URL .. "/core/lifecycle.lua?t=" .. tostring(os.time())))()(_G.STATE)
    end
    if not UI then
        UI = loadstring(game:HttpGet(BASE_URL .. "/core/ui.lua?t=" .. tostring(os.time())))()
    end
    STATE.cfg = STATE.cfg or {}
    if STATE.window and STATE.window.Destroy then
        pcall(function() STATE.window:Destroy() end)
        STATE.window = nil
    end

    local A = { STATE = STATE, UI = UI, toggles = {} }
    M.active = A
    setupConfig(A)
    setupHudBase(A)
    setupHudShell(A, ctx.version or "v2.1.0")
    setupHudInputs(A)
    setupHudViews(A)
    setupData(A)
    setupSession(A)
    setupSender(A)
    setupReceiver(A)
    setupSeller(A)
    setupWalker(A)
    setupDeleter(A)
    setupWebhook(A)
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
