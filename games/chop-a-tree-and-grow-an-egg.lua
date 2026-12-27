--[[
    QUANTUMBLOXHUB - Chop a Tree and Grow an Egg Module
    Terisolasi penuh untuk map ini (PlaceId: 86473586185495 / GameId: 10774649708).
    Fitur: Auto Trade (Points, Choco, Fruits), Auto Accept, Auto Sell Market, Anti AFK.
    Mendukung pemanggilan via router main.lua (M.init(ctx)) maupun standalone loadstring.

    Catatan protokol (dibaca dari kode client game):
      - Trade : EggGame.Remotes.Trade (RemoteEvent). Tidak ada tombol Confirm; setelah kedua
                pihak Ready, server menghitung mundur 5 detik lalu trade selesai.
      - Market: EggGame.Remotes.Market (RemoteFunction). Fee listing 2% dibayar di muka.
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
local MARKET_FEE_RATE = 0.02
local MARKET_READ_GAP = 2.1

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
function Logic.matches(fruit, mutations, filter)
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

-- Menentukan harga jual. competitor = harga terendah milik pemain lain, own = listing sendiri termurah.
function Logic.decidePrice(competitor, own, minimum, opts)
    local price, basis
    if own and (not competitor or own <= competitor) then
        price, basis = own, "Matches your own lowest listing"
    elseif competitor then
        if opts.priceMode == "Match Lowest" then
            price, basis = competitor, "Match lowest"
        else
            price, basis = math.max(MARKET_MIN_PRICE, competitor - opts.undercut), "Undercut"
        end
    elseif opts.useFallback and opts.fallback then
        price, basis = opts.fallback, "Fallback price"
    else
        return nil, "No comparable listing"
    end
    if price < MARKET_MIN_PRICE then
        return nil, "Below market minimum (" .. MARKET_MIN_PRICE .. ")"
    end
    if price > MARKET_MAX_PRICE then
        return nil, "Above market maximum"
    end
    if minimum == nil then
        return nil, "Set a Minimum Price first", price
    end
    if minimum > 0 and price < minimum then
        return nil, "Below Minimum Price", price
    end
    return price, basis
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

    local cfg = {
        targetMode = "Select Player",
        targetSelected = "",
        targetManual = "",
        targetUserId = 0,
        points = { mode = "Amount", amount = "", keep = "" },
        choco = { mode = "Amount", amount = "", keep = "" },
        trade = { types = {}, mutations = {}, match = "Exact", quantity = "1", custom = "" },
        sell = {
            types = {}, mutations = {}, match = "Exact",
            priceMode = "Undercut", undercut = 1,
            customMinimum = {},
            useFallback = false,
            repriceCooldown = 300,
        },
        tradeTimeout = 60,
        antiAfk = false,
        barX = 0,
        barY = 8,
    }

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

    if type(isfile) == "function" and type(readfile) == "function" then
        pcall(function()
            if isfile(path) then
                local data = HttpService:JSONDecode(readfile(path))
                if type(data) == "table" then
                    merge(cfg, data)
                end
            end
        end)
    end

    local dirty = false
    function A.save()
        dirty = true
    end

    local function flush()
        if not dirty or type(writefile) ~= "function" then
            return
        end
        dirty = false
        pcall(function()
            if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder(FOLDER) then
                makefolder(FOLDER)
            end
            writefile(path, HttpService:JSONEncode(cfg))
        end)
    end

    A.STATE.onCleanup(flush)
    A.STATE.spawn(function()
        while A.STATE.alive() do
            task.wait(1)
            flush()
        end
    end)

    A.cfg = cfg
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
    A.stats = { points = 0, choco = 0, fruits = 0, trades = 0, received = 0, batch = 0, batches = 0 }

    function A.fail(message)
        A.lastError = os.date("%H:%M:%S") .. "  " .. tostring(message)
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
    local LABELS = { points = "Points", choco = "Choco", fruits = "Fruits" }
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
        local toggle = A.toggles[kind]
        if toggle then
            task.delay(0.15, function()
                if STATE.alive() and not A.jobs[kind] then
                    pcall(function() toggle:Set(false) end)
                end
            end)
        end
    end

    local function stopAll(message, isError)
        for _, kind in ipairs({ "points", "choco", "fruits" }) do
            if A.jobs[kind] then
                A.stopJob(kind, message, isError)
            end
        end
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

    function A.startJob(kind)
        if A.jobs[kind] then
            return
        end
        if not A.TradeRemote then
            A.stopJob(kind, "Trade remote not found", true)
            return
        end
        local total, why, keep
        if kind == "fruits" then
            total, why = A.planFruits()
        else
            total, why, keep = A.planCurrency(kind)
        end
        if not total then
            A.stopJob(kind, why, true)
            return
        end
        if A.targetName() == "" then
            A.stopJob(kind, "Select a target player first", true)
            return
        end
        if not anyJob() then
            A.stats.batch, A.stats.batches = 0, 0
        end
        A.tokens[kind] = A.tokens[kind] + 1
        A.jobs[kind] = {
            kind = kind, token = A.tokens[kind], total = total, sent = 0, keep = keep or 0,
            all = kind == "fruits" and cfg.trade.quantity == "All",
        }
        A.stats.batches = math.max(A.stats.batches, kind == "fruits" and math.ceil(total / TRADE_MAX_ITEMS) or 1)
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
    A.accept = { request = false, ready = false, confirm = false }
    local accept = A.accept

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
            local disabled = not (accept.ready and accept.confirm and isTarget)
            if changed or disabled or not mineEmpty then
                if state.countdown ~= nil then
                    cancelTrade(session, disabled and "Auto Confirm was turned off or the target changed, trade cancelled"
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
            A.acceptStatus = "Trade open, Auto Ready is off"
        elseif not accept.confirm then
            A.acceptStatus = "Trade open, enable Auto Confirm to press Ready"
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
    A.previewOnly = true
    A.autoReprice = false
    A.marketBusy = false
    A.sellStatus = "Idle"
    A.previewText = "Press Refresh Preview to check prices."
    A.listings = {}
    A.inboxCount = 0
    A.sellStats = { listed = 0, fees = 0, earned = 0, sold = 0, reprices = 0, repriceFees = 0 }

    local MESSAGES = {
        Full = "All market slots are in use",
        Pending = "Market is still processing the previous action",
        Price = "Price was rejected by the market",
        Trading = "Market is blocked while a trade is open",
        Locked = "Fruit is locked",
        Later = "Market is busy",
        Timeout = "Market did not respond",
    }

    -- ---------- Pembacaan market dengan batas laju ----------
    local nextRead = 0
    local function ask(...)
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

    local function read(...)
        for attempt = 1, 3 do
            local slot = math.max(os.clock(), nextRead)
            nextRead = slot + MARKET_READ_GAP
            while os.clock() < slot do
                task.wait(0.05)
            end
            local result = ask(...)
            if result.code ~= "Later" or attempt == 3 then
                return result
            end
            task.wait(1.1 * attempt)
        end
        return { ok = false, code = "Later" }
    end

    local seenSales, startedAt = {}, nil
    function A.refreshListings()
        local result = read("mine", true)
        if not result.ok then
            return false, MESSAGES[result.code] or ("Market error: " .. tostring(result.code))
        end
        A.listings = type(result.listings) == "table" and result.listings or {}
        A.inboxCount = type(result.inbox) == "table" and #result.inbox or 0
        startedAt = startedAt or tonumber(result.now) or os.time()
        local counts = {}
        for _, entry in ipairs(result.history or {}) do
            if entry.What == "Sold" and entry.Currency == "Points" and (tonumber(entry.At) or 0) >= startedAt then
                local key = table.concat({ tostring(entry.At), tostring(entry.Name), tostring(entry.Mutation), tostring(entry.Giant), tostring(entry.Amount) }, "|")
                counts[key] = (counts[key] or 0) + 1
                if counts[key] > (seenSales[key] or 0) then
                    seenSales[key] = counts[key]
                    A.sellStats.sold = A.sellStats.sold + 1
                    A.sellStats.earned = A.sellStats.earned + (tonumber(entry.Amount) or 0)
                end
            end
        end
        return true, nil, result.pending == true
    end

    -- Harga terendah untuk fruit, kombinasi mutasi, dan ukuran Giant yang persis sama
    function A.lookup(fruit, mutations, giant)
        local key = Logic.marketKey(mutations, giant, A.codes)
        if not key then
            return nil, "Mutation has no market code"
        end
        local result = read("offers", "Fruit", "Points", fruit, key, 1)
        if not result.ok then
            return nil, MESSAGES[result.code] or ("Market error: " .. tostring(result.code))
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

    function A.minimumFor(fruit, mutations)
        local custom = sell.customMinimum[Logic.comboKey(fruit, mutations)]
        if type(custom) == "number" then
            return custom
        end
        return type(sell.minimum) == "number" and sell.minimum or nil
    end

    local function priceOptions()
        return {
            priceMode = sell.priceMode,
            undercut = math.max(1, tonumber(sell.undercut) or 1),
            useFallback = sell.useFallback == true,
            fallback = type(sell.fallback) == "number" and sell.fallback or nil,
        }
    end

    local function quote(item)
        local found, why = A.lookup(item.fruit, item.mutations, item.giant)
        if not found then
            return nil, why, nil, true
        end
        local price, basis, rejected = Logic.decidePrice(found.competitor, found.own, A.minimumFor(item.fruit, item.mutations), priceOptions())
        return price, basis, found, false, rejected
    end

    -- ---------- Preview / pemindaian ----------
    local function groupsOf(items)
        local groups, order = {}, {}
        for _, item in ipairs(items) do
            if A.marketFruits[item.fruit] then
                local key = Logic.comboLabel(item.fruit, item.mutations, item.giant)
                if not groups[key] then
                    groups[key] = { label = key, sample = item, count = 0 }
                    table.insert(order, groups[key])
                end
                groups[key].count = groups[key].count + 1
            end
        end
        return order
    end

    local function describeRow(group)
        local minimum = A.minimumFor(group.sample.fruit, group.sample.mutations)
        local found = group.found or {}
        local lowest = found.competitor or found.own
        local parts = {
            string.format("%dx %s", group.count, group.label),
            "Lowest: " .. (lowest and Logic.format(lowest) or "None") .. ((not found.competitor and found.own) and " (yours)" or ""),
            "Min: " .. (minimum == nil and "Not set" or minimum == 0 and "Off" or Logic.format(minimum)),
        }
        if group.price then
            table.insert(parts, "Sell: " .. Logic.format(group.price))
            table.insert(parts, "Net: " .. Logic.format(group.price - Logic.listingFee(group.price)))
        else
            table.insert(parts, (group.rejected and ("Would be " .. Logic.format(group.rejected) .. ", ") or "") .. "Skip: " .. tostring(group.reason))
        end
        return table.concat(parts, "  |  ")
    end

    -- alive() diperiksa di setiap langkah agar pemindaian bisa dihentikan
    local function scan(alive)
        if A.filterEmpty(sell) then
            A.previewText = "Select at least one Fruit Type and one Mutation."
            return nil, "Select at least one Fruit Type and one Mutation"
        end
        local groups = groupsOf(A.collect(A.filterOf(sell), "sell"))
        if #groups == 0 then
            A.previewText = "No matching fruits in your inventory."
            return nil, "No matching fruits"
        end
        local lines = {}
        for index, group in ipairs(groups) do
            if not alive() then
                return nil, "Stopped"
            end
            A.sellStatus = string.format("Checking prices (%d/%d)", index, #groups)
            group.price, group.reason, group.found, group.failed, group.rejected = quote(group.sample)
            table.insert(lines, describeRow(group))
            A.previewText = table.concat(lines, "\n")
        end
        return groups
    end

    local previewRunning = false
    function A.runPreview()
        if previewRunning or A.sellOn then
            STATE.notify("Auto Sell", "A price check is already running", 3)
            return
        end
        previewRunning = true
        STATE.spawn(function()
            local ok, err = pcall(function()
                local groups, why = scan(function() return STATE.alive() and not A.sellOn end)
                A.sellStatus = groups and "Preview ready, nothing was listed" or why
            end)
            previewRunning = false
            if not ok then
                A.fail(err)
            end
        end)
    end

    -- ---------- Memasang listing ----------
    local strikes = {}

    local function tradeOpen()
        return A.session ~= nil or A.role ~= nil or next(A.jobs) ~= nil
    end

    -- Memasang satu fruit. Hasil: "listed", "skip", "full", "retry"
    local function listOne(item, alive)
        local price, why, _, failed = quote(item)
        if not price then
            return failed and "retry" or "skip", why
        end
        local live = A.describe(item.tool)
        if not alive() or A.previewOnly or tradeOpen() then
            return "retry", "Paused"
        end
        if not live or live.uid ~= item.uid or item.tool.Parent ~= LocalPlayer:FindFirstChildOfClass("Backpack")
            or not A.usable(live, A.filterOf(sell), "sell") then
            return "skip", "Fruit is no longer available"
        end
        -- Minimum Price bisa berubah saat harga sedang dibaca
        local minimum = A.minimumFor(item.fruit, item.mutations)
        if minimum == nil then
            return "skip", "Set a Minimum Price first"
        elseif price < minimum then
            return "skip", "Below Minimum Price"
        end
        local fee = Logic.listingFee(price)
        if A.balance("points") < fee then
            return "retry", "Not enough Points for the listing fee"
        end
        A.marketBusy = true
        A.lock(item.uid, "sell", 60)
        local result = ask("sell", item.tool, "Fruit", "Points", price)
        A.marketBusy = false
        if result.code == "Listed" then
            A.sellStats.listed = A.sellStats.listed + 1
            A.sellStats.fees = A.sellStats.fees + fee
            A.sellStatus = "Listed " .. Logic.comboLabel(item.fruit, item.mutations, item.giant) .. " for " .. Logic.format(price)
            return "listed", nil, fee
        end
        local message = MESSAGES[result.code] or ("Market error: " .. tostring(result.code))
        A.fail(message)
        if result.code == "Full" then
            A.unlock(item.uid, "sell")
            return "full", message
        end
        -- Timeout/Pending: hasil belum pasti, kunci tetap dipegang agar tidak dipasang dua kali
        if result.code ~= "Timeout" and result.code ~= "Pending" and result.code ~= "Error" then
            A.unlock(item.uid, "sell")
        end
        strikes[item.uid] = (strikes[item.uid] or 0) + 1
        return "retry", message
    end

    -- ---------- Auto Reprice ----------
    local repricedAt = {}
    local function repriceOnce(alive)
        local filter = A.filterOf(sell)
        for _, listing in ipairs(A.listings) do
            if not alive() or not A.autoReprice or A.previewOnly or tradeOpen() then
                return
            end
            local view = type(listing.Item) == "table" and listing.Item or {}
            local mutations = Logic.splitMutations(view.Mutation)
            local key = Logic.comboLabel(tostring(view.Name), mutations, view.Giant)
            local price = tonumber(listing.Price)
            if view.Kind == "Fruit" and listing.Currency == "Points" and listing.Step == "Open" and price
                and Logic.matches(view.Name, mutations, filter)
                and os.clock() - (repricedAt[key] or -math.huge) >= sell.repriceCooldown then
                local target, _, found = quote({ fruit = view.Name, mutations = mutations, giant = view.Giant })
                repricedAt[key] = os.clock()
                if target and found and found.competitor and found.competitor < price and target < price
                    and A.balance("points") >= Logic.listingFee(target)
                    and alive() and A.autoReprice and not A.previewOnly and not tradeOpen() then
                    local before = A.ownedUids()
                    A.sellStatus = "Repricing " .. key
                    A.marketBusy = true
                    local result = ask("cancel", listing.Id)
                    A.marketBusy = false
                    if result.code == "Returned" then
                        local item, deadline = nil, os.clock() + 6
                        while not item and os.clock() < deadline and alive() do
                            task.wait(0.25)
                            for uid, tool in pairs(A.ownedUids()) do
                                local info = not before[uid] and A.describe(tool)
                                if info and Logic.comboLabel(info.fruit, info.mutations, info.giant) == key then
                                    item = info
                                    break
                                end
                            end
                        end
                        if item then
                            local outcome, _, fee = listOne(item, alive)
                            if outcome == "listed" then
                                A.sellStats.reprices = A.sellStats.reprices + 1
                                A.sellStats.repriceFees = A.sellStats.repriceFees + (fee or 0)
                            end
                        else
                            A.fail("Cancelled listing has not returned to the inventory yet")
                        end
                        return
                    elseif result.code ~= "Sold" and result.code ~= "Gone" then
                        A.fail(MESSAGES[result.code] or ("Market error: " .. tostring(result.code)))
                    end
                end
            end
        end
    end

    -- ---------- Loop utama ----------
    local function sellCycle(alive)
        if tradeOpen() then
            A.sellStatus = "Paused while a trade is active"
            return 1
        end
        if type(sell.minimum) ~= "number" and next(sell.customMinimum) == nil then
            A.sellStatus = "Set a Minimum Price first"
            return 1
        end
        local ok, why, pending = A.refreshListings()
        if not ok then
            A.fail(why)
            A.sellStatus = why
            return 10
        end
        if pending then
            A.sellStatus = MESSAGES.Pending
            return 3
        end
        if A.previewOnly then
            local groups, reason = scan(alive)
            A.sellStatus = groups and "Preview Only is on, nothing was listed" or reason
            return 30
        end
        if A.autoReprice then
            repriceOnce(alive)
        end
        local free = MARKET_MAX_LISTINGS - #A.listings
        if free <= 0 then
            A.sellStatus = "All market slots are in use, waiting for a sale"
            return 15
        end
        local groups, reason = scan(alive)
        if not groups then
            A.sellStatus = reason
            return 10
        end
        -- Slot terbatas: fruit dengan harga tertinggi dipasang lebih dulu
        table.sort(groups, function(a, b)
            return (a.price or 0) > (b.price or 0)
        end)
        local listed, lastReason = 0, nil
        for _, group in ipairs(groups) do
            if group.price then
                for _, item in ipairs(A.collect(A.filterOf(sell), "sell")) do
                    if not alive() or free <= 0 then
                        return 1
                    end
                    if Logic.comboLabel(item.fruit, item.mutations, item.giant) == group.label and (strikes[item.uid] or 0) < 3 then
                        local outcome, message = listOne(item, alive)
                        if outcome == "listed" then
                            listed, free = listed + 1, free - 1
                        elseif outcome == "full" then
                            A.sellStatus = message
                            return 15
                        else
                            lastReason = message
                            if outcome == "retry" then
                                A.sellStatus = message
                                return 8
                            end
                            break
                        end
                    end
                end
            else
                lastReason = group.reason
            end
        end
        if listed == 0 then
            A.sellStatus = "Nothing listed: " .. tostring(lastReason or "no eligible fruits")
            return 30
        end
        return 5
    end

    function A.setAutoSell(on)
        A.sellToken = A.sellToken + 1
        local token = A.sellToken
        if not on then
            A.sellOn = false
            A.sellStatus = "Idle"
            return
        end
        local problem = nil
        if not A.MarketRemote then
            problem = "Market remote not found"
        elseif type(sell.minimum) ~= "number" and next(sell.customMinimum) == nil then
            problem = "Set a Minimum Price first"
        elseif A.filterEmpty(sell) then
            problem = "Select at least one Fruit Type and one Mutation"
        end
        if problem then
            A.sellOn = false
            A.sellStatus = problem
            A.fail("Auto Sell: " .. problem)
            STATE.notify("Auto Sell", problem, 4)
            task.delay(0.15, function()
                if STATE.alive() and not A.sellOn and A.toggles.sell then
                    pcall(function() A.toggles.sell:Set(false) end)
                    A.sellStatus = problem
                end
            end)
            return
        end
        A.sellOn = true
        strikes = {}
        local function alive()
            return STATE.alive() and A.sellOn and A.sellToken == token
        end
        STATE.spawn(function()
            local failures = 0
            while alive() do
                local ok, pause = pcall(sellCycle, alive)
                if not ok then
                    A.marketBusy = false
                    failures = failures + 1
                    A.fail(pause)
                    pause = math.min(60, 5 * 2 ^ math.min(failures, 4))
                else
                    failures = 0
                end
                local previewBefore = A.previewOnly
                local deadline = os.clock() + (tonumber(pause) or 5)
                while alive() and os.clock() < deadline and A.previewOnly == previewBefore do
                    task.wait(0.25)
                end
            end
        end)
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

-- Kotak pilihan bawaan WindUI terlalu sempit untuk teks seperti "Select Player"
local function widen(dropdown)
    pcall(function() dropdown.UIElements.Dropdown.Size = UDim2.fromOffset(176, 36) end)
end

-- Baris kartu angka: nilai besar di atas, label kecil di bawah
local function addTiles(A, page, tiles)
    local row = page:Group({})
    for _, tile in ipairs(tiles) do
        A.cards[tile[1]] = row:Paragraph({ Title = "0", Desc = tile[2] })
    end
end

-- Dropdown multi-select dengan search, Select All, dan Clear. Pilihan kosong tetap kosong.
local function addFilterPicker(A, tab, section, field, title, values)
    local known = {}
    for _, name in ipairs(values) do
        known[name] = true
    end
    local initial = {}
    for _, name in ipairs(section[field]) do
        if known[name] then
            table.insert(initial, name)
        end
    end
    section[field] = table.clone(initial)
    local dropdown = tab:Dropdown({
        Title = title,
        Desc = "Nothing selected means nothing is processed",
        Values = values,
        Value = initial,
        Multi = true,
        AllowNone = true,
        SearchBarEnabled = true,
        Callback = function(selected)
            section[field] = normalizeList(selected)
            A.save()
        end,
    })
    local row = tab:Group({})
    row:Button({
        Title = "Select All",
        Icon = "check-check",
        Callback = function()
            section[field] = table.clone(values)
            dropdown:Select(table.clone(values))
            A.save()
        end,
    })
    row:Button({
        Title = "Clear",
        Icon = "x",
        Callback = function()
            section[field] = {}
            dropdown:Select({})
            A.save()
        end,
    })
end

local function addMatchMode(A, tab, section)
    widen(tab:Dropdown({
        Title = "Multi-Mutation Match",
        Desc = "Exact needs every mutation selected. Contains Any needs one",
        Values = { "Exact", "Contains Any" },
        Value = section.match,
        Callback = function(value)
            section.match = single(value) == "Contains Any" and "Contains Any" or "Exact"
            A.save()
        end,
    }))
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

    addTiles(A, page, { { "points", "Points" }, { "choco", "Choco" }, { "matching", "Matching Fruits" } })
    A.cards.trade = page:Paragraph({ Title = "Idle", Desc = "No target selected" })

    local tab = panel(page, "Target Player", "user", true)
    widen(tab:Dropdown({
        Title = "Target Mode",
        Values = { "Select Player", "Manual Input" },
        Value = cfg.targetMode,
        Callback = function(value)
            A.setTarget(single(value) == "Manual Input" and "Manual Input" or "Select Player")
        end,
    }))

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
    local picker = tab:Dropdown({
        Title = "Select Player",
        Desc = "Usernames in this server, refreshed automatically",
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

    tab:Input({
        Title = "Manual Username",
        Desc = "Exact username, not the display name. Used in Manual Input mode",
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

    local function sendToggle(box, kind, title, desc)
        A.toggles[kind] = box:Toggle({
            Title = title,
            Desc = desc,
            Value = false,
            Callback = function(on)
                if on then
                    A.startJob(kind)
                elseif A.jobs[kind] then
                    A.stopJob(kind)
                    A.tradeStatus = "Stopped"
                end
            end,
        })
    end

    for _, info in ipairs({ { "points", "Points", "coins" }, { "choco", "Choco", "candy" } }) do
        local kind, label = info[1], info[2]
        local section = cfg[kind]
        local box = panel(page, "Send " .. label, info[3])
        box:Dropdown({
            Title = "Mode",
            Desc = "Amount is the total to send, not per trade",
            Values = { "Amount", "All" },
            Value = section.mode,
            Callback = function(value)
                section.mode = single(value) == "All" and "All" or "Amount"
                A.save()
            end,
        })
        box:Input({
            Title = "Amount",
            Desc = "Examples: 1500, 1.5K, 2M",
            Value = section.amount,
            Placeholder = "1.5K",
            Callback = function(value)
                section.amount = Logic.trim(value)
                A.save()
            end,
        })
        box:Input({
            Title = "Keep Minimum",
            Desc = "Balance that is never sent. Empty means 0",
            Value = section.keep,
            Placeholder = "0",
            Callback = function(value)
                section.keep = Logic.trim(value)
                A.save()
            end,
        })
        sendToggle(box, kind, "Send " .. label, "Sends the total above to the target, then turns off")
    end

    tab = panel(page, "Send Fruits", "apple")
    addFilterPicker(A, tab, cfg.trade, "types", "Fruit Type", A.tradeFruits)
    addFilterPicker(A, tab, cfg.trade, "mutations", "Mutation", A.mutationNames)
    addMatchMode(A, tab, cfg.trade)
    tab:Dropdown({
        Title = "Quantity",
        Values = { "1", "Custom", "All" },
        Value = cfg.trade.quantity,
        Callback = function(value)
            cfg.trade.quantity = single(value) or "1"
            A.save()
        end,
    })
    tab:Input({
        Title = "Custom Quantity",
        Desc = "Split into batches of " .. TRADE_MAX_ITEMS,
        Value = cfg.trade.custom,
        Placeholder = "10",
        Callback = function(value)
            cfg.trade.custom = Logic.trim(value)
            A.save()
        end,
    })
    sendToggle(tab, "fruits", "Send Fruits", "Only fruits matching both filters. Locked and equipped fruits are skipped")
end

local function buildAcceptTab(A)
    local page = A.Window:Tab({ Title = "Auto Accept", Icon = "handshake" })
    A.tabs.accept = page
    A.cards.accept = page:Paragraph({ Title = "Idle", Desc = "No target selected" })
    local tab = panel(page, "Receive From Target", "shield-check", true)
    tab:Toggle({
        Title = "Auto Accept Request",
        Desc = "Accepts requests only from the target chosen in the Trade tab",
        Value = false,
        Callback = function(on) A.accept.request = on == true end,
    })
    tab:Toggle({
        Title = "Auto Ready",
        Desc = "Readies after the target's offer is stable. Your side must stay empty",
        Value = false,
        Callback = function(on) A.accept.ready = on == true end,
    })
    tab:Toggle({
        Title = "Auto Confirm",
        Desc = "This game has no Confirm button: Ready starts a 5s countdown. Required by Auto Ready, and cancels if contents change",
        Value = false,
        Callback = function(on) A.accept.confirm = on == true end,
    })
end

local function buildSellTab(A)
    local cfg, STATE = A.cfg, A.STATE
    local sell = cfg.sell
    local page = A.Window:Tab({ Title = "Auto Sell", Icon = "store" })
    A.tabs.sell = page

    addTiles(A, page, { { "listed", "Listed" }, { "sold", "Sold" }, { "earned", "Points Earned" } })
    A.cards.sell = page:Paragraph({ Title = "Idle", Desc = "Loading" })

    local tab = panel(page, "Controls", "sliders-horizontal", true)
    A.toggles.preview = tab:Toggle({
        Title = "Preview Only",
        Desc = "Shows prices without listing anything",
        Value = true,
        Callback = function(on) A.previewOnly = on ~= false end,
    })
    A.toggles.sell = tab:Toggle({
        Title = "Auto Sell",
        Desc = "Lists matching fruits for Points. Never buys anything",
        Value = false,
        Callback = function(on)
            if on == true or A.sellOn then
                A.setAutoSell(on == true)
            end
        end,
    })
    tab:Button({
        Title = "Refresh Preview",
        Icon = "refresh-cw",
        Desc = "Checks market prices for matching fruits, about 2 seconds per type",
        Callback = function() A.runPreview() end,
    })
    tab = panel(page, "Prices and Listings", "list", true)
    A.cards.preview = tab:Paragraph({ Title = "Preview", Desc = "Press Refresh Preview to check prices." })
    A.cards.listings = tab:Paragraph({ Title = "Active Listings", Desc = "Not loaded yet" })

    tab = panel(page, "Filter", "filter")
    addFilterPicker(A, tab, sell, "types", "Fruit Type", A.fruits)
    addFilterPicker(A, tab, sell, "mutations", "Mutation", A.mutationNames)
    addMatchMode(A, tab, sell)

    tab = panel(page, "Minimum Price", "shield")
    -- Input kosong berarti belum diisi; input tidak valid tidak mengubah nilai lama
    local function priceInput(box, title, desc, value, apply)
        box:Input({
            Title = title,
            Desc = desc,
            Value = value ~= nil and tostring(value) or "",
            Placeholder = "100",
            Callback = function(text)
                if Logic.trim(text) == "" then
                    apply(nil)
                else
                    local number, why = Logic.parseAmount(text, true)
                    if not number then
                        STATE.notify(title, why .. ". Previous value kept", 3)
                        return
                    end
                    apply(number)
                end
                A.save()
            end,
        })
    end
    priceInput(tab, "Global Minimum Price", "Required. 0 disables the limit on purpose", sell.minimum, function(value)
        sell.minimum = value
    end)

    local combo = { fruit = nil, mutations = {}, price = "" }
    tab:Dropdown({
        Title = "Custom Minimum: Fruit",
        Values = A.fruits,
        SearchBarEnabled = true,
        Callback = function(value) combo.fruit = single(value) end,
    })
    tab:Dropdown({
        Title = "Custom Minimum: Mutations",
        Desc = "Exact combination. Pick several for multi-mutation fruits",
        Values = A.mutationNames,
        Value = {},
        Multi = true,
        AllowNone = true,
        SearchBarEnabled = true,
        Callback = function(value) combo.mutations = normalizeList(value) end,
    })
    tab:Input({
        Title = "Custom Minimum: Price",
        Placeholder = "100",
        Value = "",
        Callback = function(value) combo.price = value end,
    })
    local function comboKey()
        if not combo.fruit or #combo.mutations == 0 then
            return nil, "Pick a fruit and its mutations first"
        end
        local picked = {}
        for _, name in ipairs(combo.mutations) do
            if name ~= NO_MUTATION then
                table.insert(picked, name)
            end
        end
        if #picked > 0 and #picked ~= #combo.mutations then
            return nil, "No Mutation cannot be combined with other mutations"
        end
        table.sort(picked)
        return Logic.comboKey(combo.fruit, picked)
    end
    local function showCustom()
        local lines = {}
        for key, value in pairs(sell.customMinimum) do
            table.insert(lines, key:gsub("|", " [", 1) .. "]: " .. (value == 0 and "Off" or Logic.format(value)))
        end
        table.sort(lines)
        A.setCard("custom", #lines > 0 and table.concat(lines, "\n") or "None")
    end
    local row = tab:Group({})
    row:Button({
        Title = "Save",
        Icon = "save",
        Callback = function()
            local key, why = comboKey()
            local price, bad = Logic.parseAmount(combo.price, true)
            if not key or not price then
                STATE.notify("Custom Minimum", why or bad, 3)
                return
            end
            sell.customMinimum[key] = price
            A.save()
            showCustom()
        end,
    })
    row:Button({
        Title = "Remove",
        Icon = "trash-2",
        Callback = function()
            local key, why = comboKey()
            if not key then
                STATE.notify("Custom Minimum", why, 3)
                return
            end
            sell.customMinimum[key] = nil
            A.save()
            showCustom()
        end,
    })
    A.cards.custom = tab:Paragraph({ Title = "Custom Minimum Prices", Desc = "None" })
    showCustom()

    tab = panel(page, "Pricing", "tag")
    widen(tab:Dropdown({
        Title = "Price Mode",
        Values = { "Undercut", "Match Lowest" },
        Value = sell.priceMode,
        Callback = function(value)
            sell.priceMode = single(value) == "Match Lowest" and "Match Lowest" or "Undercut"
            A.save()
        end,
    }))
    tab:Input({
        Title = "Undercut Amount",
        Desc = "Points below the lowest listing. The market minimum is " .. MARKET_MIN_PRICE,
        Value = tostring(sell.undercut),
        Placeholder = "1",
        Callback = function(value)
            local number, why = Logic.parseAmount(value)
            if number then
                sell.undercut = number
                A.save()
            else
                STATE.notify("Undercut Amount", why, 3)
            end
        end,
    })
    tab:Toggle({
        Title = "Use Fallback Price",
        Desc = "When there is no comparable listing. Off means skip",
        Value = sell.useFallback == true,
        Callback = function(on)
            sell.useFallback = on == true
            A.save()
        end,
    })
    priceInput(tab, "Fallback Price", "Used only when no comparable listing exists", sell.fallback, function(value)
        sell.fallback = value
    end)
    tab:Toggle({
        Title = "Auto Reprice",
        Desc = "Relists matching listings when someone is cheaper. Every relist pays the 2% fee again",
        Value = false,
        Callback = function(on) A.autoReprice = on == true end,
    })
    tab:Slider({
        Title = "Reprice Cooldown",
        Desc = "Seconds between reprices of the same fruit type",
        Value = { Min = 60, Max = 1800, Default = sell.repriceCooldown },
        Step = 30,
        Callback = function(value)
            sell.repriceCooldown = math.max(60, tonumber(value) or 300)
            A.save()
        end,
    })
end

local function buildSettingsTab(A)
    local cfg = A.cfg
    local page = A.Window:Tab({ Title = "Settings", Icon = "settings" })
    A.tabs.settings = page
    local tab = panel(page, "General", "shield-check", true)
    tab:Toggle({
        Title = "Anti AFK",
        Desc = "Prevents the 20 minute idle kick. Also stops the game's AFK server hop and AFK return to your log",
        Value = cfg.antiAfk == true,
        Callback = function(on)
            cfg.antiAfk = on == true
            A.save()
        end,
    })
    tab:Slider({
        Title = "Trade Timeout",
        Desc = "Cancels a trade after this many seconds without any change",
        Value = { Min = 20, Max = 180, Default = cfg.tradeTimeout },
        Step = 5,
        Callback = function(value)
            cfg.tradeTimeout = math.clamp(tonumber(value) or 60, 20, 180)
            A.save()
        end,
    })
    A.UI.attachCommonSettings(page, A.Window, A.STATE, A.STATE.cfg)
end

local function setupUI(A)
    A.tabs, A.cards = {}, {}
    A.toggles = A.toggles or {}
    local shown = {}
    function A.setCard(name, text)
        local card = A.cards[name]
        if card and shown[name] ~= text then
            shown[name] = text
            pcall(function() card:SetDesc(text) end)
        end
    end
    local titles = {}
    local function setTitle(name, text)
        local card = A.cards[name]
        if card and titles[name] ~= text then
            titles[name] = text
            pcall(function() card:SetTitle(text) end)
        end
    end

    buildTradeTab(A)
    buildAcceptTab(A)
    buildSellTab(A)
    buildSettingsTab(A)

    local function progress()
        local parts = {}
        for _, info in ipairs({ { "points", "Points" }, { "choco", "Choco" }, { "fruits", "Fruits" } }) do
            local job = A.jobs[info[1]]
            if job then
                table.insert(parts, string.format("%s %s/%s", info[2], Logic.format(job.sent), Logic.format(job.total)))
            end
        end
        return #parts > 0 and table.concat(parts, ", ") or "None"
    end

    local function listingText()
        local lines = {}
        for _, listing in ipairs(A.listings) do
            local view = type(listing.Item) == "table" and listing.Item or {}
            table.insert(lines, string.format("%s: %s %s", Logic.comboLabel(tostring(view.Name or view.Kind), Logic.splitMutations(view.Mutation), view.Giant),
                Logic.format(listing.Price), tostring(listing.Currency)))
        end
        local text = string.format("%d/%d slots", #A.listings, MARKET_MAX_LISTINGS)
        if #lines > 0 then
            text = text .. "\n" .. table.concat(lines, "\n")
        end
        if A.inboxCount > 0 then
            text = text .. "\n" .. A.inboxCount .. " item(s) waiting in the market inbox"
        end
        return text
    end

    local function update()
        local player, status = A.resolveTarget()
        local targetText = status
        if player then
            local distance = A.distanceTo(player)
            targetText = string.format("%s (UserId %d)  |  %s", player.Name, player.UserId,
                distance < math.huge and (math.floor(distance + 0.5) .. " studs away") or "too far away or not spawned")
        end
        local errorText = A.lastError ~= "None" and "\nLast error: " .. A.lastError or ""

        setTitle("points", Logic.format(A.balance("points")))
        setTitle("choco", Logic.format(A.balance("choco")))
        setTitle("matching", A.filterEmpty(A.cfg.trade) and "-" or tostring(#A.collect(A.filterOf(A.cfg.trade), "trade")))
        setTitle("trade", A.tradeStatus)
        local lines = { "Target: " .. targetText }
        if next(A.jobs) then
            table.insert(lines, string.format("Progress: %s  |  Batch %d/%d", progress(), A.stats.batch, A.stats.batches))
        end
        if A.stats.trades > 0 then
            table.insert(lines, string.format("Sent: %s Points, %s Choco, %d Fruits in %d trades",
                Logic.format(A.stats.points), Logic.format(A.stats.choco), A.stats.fruits, A.stats.trades))
        end
        A.setCard("trade", table.concat(lines, "\n") .. errorText)

        setTitle("accept", A.acceptStatus)
        A.setCard("accept", string.format("Target: %s\nCompleted incoming trades: %d%s", targetText, A.stats.received, errorText))

        setTitle("listed", tostring(A.sellStats.listed))
        setTitle("sold", tostring(A.sellStats.sold))
        setTitle("earned", Logic.format(A.sellStats.earned))
        setTitle("sell", A.sellStatus)
        A.setCard("sell", string.format("Listing fees paid: %s  |  Reprices: %d (fees %s)%s",
            Logic.format(A.sellStats.fees), A.sellStats.reprices, Logic.format(A.sellStats.repriceFees), errorText))
        A.setCard("preview", A.previewText)
        A.setCard("listings", listingText())

        local active, summary = true, nil
        if next(A.jobs) then
            summary = A.tradeStatus
        elseif A.sellOn then
            summary = "Auto Sell: " .. A.sellStatus
        elseif A.accept.request or A.accept.ready then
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
    -- Muat listing aktif sekali saat dibuka (hanya membaca)
    A.STATE.spawn(function()
        A.refreshListings()
    end)
    pcall(function() A.tabs.trade:Select() end)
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
        version = ctx.version or "v1.1.0",
        size = UDim2.fromOffset(680, 500),
    })
    setupAntiAfk(A)
    setupUI(A)
    setupTelemetry(A, ctx)
    return A
end

-- Standalone compatibility: jika dieksekusi langsung tanpa router main.lua
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
