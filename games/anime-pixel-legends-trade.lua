--[[
    QUANTUMBLOXHUB - Anime Pixel Legends: Checker & Trade (v1.5.0)
    Windows & Mobile Executor

    Checker   Counts Secret and Divine fighters in the Bag, gear (scythes first) and pets.
    Send      Sends the amounts you choose to one player.
    Receive   Accepts and readies trades from the players you choose. Never gives items.
    Exchange  Sells the amounts you choose for Gems, priced from the live market.
    Snipe     Buys the Secret and Divine items you choose at the lowest price the market gives.
    Summon    Standard x50, Limited x10 or both in turn, and never below the Gems you keep.
    Orders    Only with the QuantumBlox Delivery app on the same PC: delivers its orders one by one.

    How a trade is kept from being sent twice:
      - One trade at a time. The partner is checked by UserId, never by display name.
      - Ready is pressed only while the server's own view of the offer equals the batch.
      - The batch is written to disk before Ready. The amount left goes down only when the trade is
        confirmed (server "done" event, or trade counter plus inventory), in the same save.
      - After a lost connection or a re-run the saved batch is compared with the inventory first.
        If the result is not certain, sending stops and asks. It never guesses and never retries.
      - Orders: the PC app must allow every batch before Ready, and each result is saved together
        with the batch and reported until the app has it. Amounts per order are also counted here.

    How the Exchange, Snipe and Summon pages stay safe:
      - They never work while a trade is open or unconfirmed, and a trade waits until they are done,
        because a trade is confirmed by comparing the inventory.
      - Every offer is written to disk before it is placed. Without an answer from the server the
        offer list decides, and selling stops when that is not certain either.
      - Snipe counts a purchase only by the server's own fill counter of the offer. Turning it off
        takes every waiting buy offer back.
      - Snipe and Summon always leave at least 1M Gems (Logic.KEEP).

    Thread rule: requiring game modules lowers the thread identity, so the GUI is only touched
    from RenderStepped and from clicks. Everything else stores plain Lua values.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local MODULE_VERSION = "v1.6.0"
local TARGET_PLACE_ID = 127888232241302
local TARGET_GAME_ID = 10774764208
local MAX_THINGS = 8 -- server limit: "Up to 8 things per trade"

local M = {}

-- =============================================================================
-- Decisions about prices and summons: plain numbers in, plain values out
-- =============================================================================
local Logic = {}
M.logic = Logic
Logic.LIMITED, Logic.STANDARD = 10, 50

local function amount(value)
    return type(value) == "number" and value == value and value >= 1 and value < math.huge and math.floor(value) or nil
end
-- book: Ask = cheapest seller, Bid = highest buyer, Recent = last sales, Guide = the game's own guide,
-- all for the same grade and level or better. know = what earlier sales taught (see Logic.learn).
-- fee = the listing fee of one copy, more = more copies wait for a slot. Returns price and "instant" or
-- "listed", or nil and the reason not to sell now.
function Logic.price(book, speed, know, fee, more)
    local ask, bid = amount(book.Ask), amount(book.Bid)
    local usual = amount(book.Recent) or amount(book.Guide)
    if not usual then
        return nil, "No recent sales to compare with"
    end
    if speed == "instant" then
        if not bid then return nil, "No buyer is waiting" end
        if bid < usual * 0.7 then return nil, "The best buyer pays far below recent sales" end
        return bid, "instant"
    end
    -- Asking more than the cheapest seller is a bet that costs the fee again when it is lost
    local quick = know ~= nil and know.quick == true and not (fee and fee > usual * 0.01)
    local price = math.floor(usual * (1 + (know and know.over or Logic.START)))
    if ask then
        -- First in line costs only a few Gems. An item that sells within minutes does not have to
        -- follow one seller below the usual price: that copy is gone soon
        local under = ask - math.max(1, math.floor(ask * 0.0005))
        if under < usual * 0.7 and (bid or 0) < usual * 0.7 then
            return nil, "The market is far below recent sales"
        end
        if under < price then
            local own = math.floor(usual * (1 + math.max(0, know and know.over or 0) * 0.25))
            price = quick and math.min(price, math.max(under, own)) or under
        end
    end
    price = math.max(1, price, bid or 1)
    if price < usual * 0.7 then
        return nil, "The market is far below recent sales"
    end
    -- A copy that does not sell pays its fee again. So with a large fee a buyer may be a little further away
    local near = quick and 0.99 or 0.97
    if fee and fee > price * 0.01 then
        near = near - math.min(0.04, fee / price)
    elseif more and know and not quick then
        -- Small fee, but this item is known to sell slowly and others wait: a slot is worth more than the last 3%
        near = near - 0.03
    end
    if bid and bid >= price * near then
        return bid, "instant"
    end
    return price, "listed"
end
-- What one sale or one wait teaches. over = how far above the usual price the next copy starts,
-- quick = copies sell within minutes. waited = seconds on the market, sold = false when nobody bought
Logic.START, Logic.LEAST, Logic.MOST = 0.05, -0.05, 0.15
Logic.PATIENCE = 600
function Logic.learn(know, waited, sold)
    local over, step = know and know.over or Logic.START, 0
    if not sold then
        step = -0.02
    elseif waited <= 45 then
        step = 0.02
    elseif waited <= 240 then
        step = 0.01
    elseif waited > 900 then
        step = -0.01
    end
    return { over = math.clamp(math.floor((over + step) * 1000 + 0.5) / 1000, Logic.LEAST, Logic.MOST), quick = sold and waited <= 300 }
end
-- One collected sale: what the buyers paid and what the game kept of it. gems = what arrived.
-- A copy can go for a little more than asked, then the price is worked out from the Gems
function Logic.split(price, count, gems, taxBps)
    local rate = (tonumber(taxBps) or 1000) / 10000
    local gross = price * count
    if math.abs(gross - gross * rate - gems) > count + 1 then gross = math.floor(gems / (1 - rate) + 0.5) end
    gross = math.max(gross, gems)
    return gross, gross - gems
end
-- Gems left after the sale tax and the listing fee
function Logic.net(price, count, taxBps, fee)
    if type(fee) ~= "table" or type(fee.Amount) ~= "number" or type(taxBps) ~= "number" then return nil end
    local total = price * count
    return total - math.floor(total * taxBps / 10000) - fee.Amount * (fee.PerUnit and count or 1)
end
-- Copies worth many times the normal price: S and X gear, A and S pets, every shiny pet
function Logic.top(kind, grade, shiny)
    if kind == "egg" then return false end
    return shiny == true or (tonumber(grade) or 0) >= (kind == "gear" and 4 or 3)
end
-- fee = the listing fee of one copy. It is paid again at every move. So a small fee moves after about ten
-- minutes, and a fee that is a larger part of the price, as for fighters, a little later and less often
function Logic.patience(price, fee)
    return math.clamp(Logic.PATIENCE * fee / (price * 0.01), Logic.PATIENCE, 900)
end
-- A move must bring the price down by clearly more than it costs, else the fee is wasted. With a large fee
-- at least by the fee itself: a copy that never sells costs more, because it blocks a slot for days
function Logic.drop(price, fee)
    return math.max(price * 0.01, math.min(fee * 3, math.max(price * 0.03, fee)))
end
-- What an unsold copy teaches: one step down from the price that did not sell
function Logic.lower(know, price, usual, fee)
    local over = know and know.over or Logic.START
    if not usual then return Logic.learn({ over = over }, 0, false) end
    local step = math.max(0.02, Logic.drop(price, fee) / usual + 0.001)
    return { over = math.max(Logic.LEAST, math.floor((math.min(over, price / usual - 1) - step) * 1000) / 1000), quick = false }
end
-- With nobody cheaper there is no hurry, unless more copies wait for this slot
function Logic.relist(offer, price, now, fee, ask, more)
    local wait = Logic.patience(offer.price, fee) * (not more and (not ask or ask >= offer.price) and 3 or 1)
    return offer.moves < 8 and fee * (offer.moves + 1) <= offer.price * 0.08 and fee <= offer.price * 0.05 and now - offer.at >= wait
        and price <= offer.price - Logic.drop(offer.price, fee)
end
-- costs: { standard =, limited = }, limited is nil when no banner is live. turn counts the summons
function Logic.summon(mode, gems, keep, costs, turn)
    local pick = mode
    if mode == "mix" then
        pick = costs.limited and turn % 2 == 0 and "limited" or "standard"
    end
    local cost = amount(costs[pick])
    return cost and type(gems) == "number" and gems - cost >= keep and pick or nil
end
-- What an item usually costs. The lower of two sources, so a few fake sales cannot raise it
function Logic.usual(book)
    local recent, guide = amount(book.Recent), amount(book.Guide)
    return recent and guide and math.min(recent, guide) or recent or guide
end
-- Smart Snipe. A buy offer goes on the Exchange at once. It starts low and gives more only while nobody
-- sells: 1% of the usual price every three minutes until it is first in line, and never more than a little over usual. A seller this far under usual is taken at once
Logic.DEAL, Logic.LOW, Logic.HIGH = 0.93, 0.95, 1.02
Logic.KEEP = 1000000 -- Gems that buying and summoning always leave
function Logic.ceiling(waited)
    return math.min(Logic.HIGH, Logic.LOW + math.floor(math.max(0, waited or 0) / 180) * 0.01)
end
-- The most that is paid right now
function Logic.limit(book, waited)
    local usual = Logic.usual(book)
    return usual and math.max(1, math.floor(usual * Logic.ceiling(waited)))
end
-- Just above the best buyer, as far as the limit of this moment allows. With weak buyers a fair part of
-- the usual price, or nobody would ever sell
local function offerPrice(bid, usual, waited)
    local first = bid and bid + math.max(1, math.floor(bid * 0.001)) or 1
    return math.max(1, math.floor(math.min(usual * Logic.ceiling(waited), math.max(first, usual * (Logic.ceiling(waited) - 0.05)))))
end
-- Price to offer and "take" (the cheapest seller, now) or "bid" (wait for a seller), or nil and the reason.
-- Placing and taking back a buy offer is free, so waiting in line costs nothing
function Logic.snipe(book, waited)
    local ask, usual = amount(book.Ask), Logic.usual(book)
    if not usual then return nil, "No recent sales yet. Waiting for a price to compare with" end
    local price = offerPrice(amount(book.Bid), usual, waited)
    -- A seller is taken when the price is far under usual, or when waiting would cost the same or more
    if ask and (ask <= usual * Logic.DEAL or price >= ask) then return ask, "take" end
    return price, "bid"
end
-- True when a waiting buy offer { price, how, at } must be taken back and placed again
function Logic.rebid(offer, book, waited, now)
    local age = now - offer.at
    if offer.how == "take" then return age >= 30 end
    local ask, bid, usual, limit = amount(book.Ask), amount(book.Bid), Logic.usual(book), Logic.limit(book, waited)
    if not limit then return false end
    if offer.price > math.min(limit * 1.01, usual * Logic.HIGH) then return true end
    if ask and ask > offer.price and ask <= usual * Logic.DEAL then return true end
    if bid and bid <= offer.price then bid = nil end -- that is this offer itself
    local price = offerPrice(bid, usual, waited)
    return age >= 45 and (bid ~= nil and price > bid or price >= offer.price * 1.008)
end
-- "250k", "1.5M" and "100,000" as a number
function Logic.number(text)
    local digits, unit = tostring(text):lower():gsub("[,%s]", ""):match("^(%d+%.?%d*)([kmb]?)$")
    local value = tonumber(digits)
    value = value and value * (({ k = 1e3, m = 1e6, b = 1e9 })[unit] or 1)
    return value and value <= 1e12 and math.floor(value + 0.5) or nil
end
function Logic.short(value)
    value = tonumber(value) or 0
    for _, step in ipairs({ { 1e9, "B" }, { 1e6, "M" }, { 1e3, "K" } }) do
        if value >= step[1] * 0.9995 or value >= step[1] then
            return (string.format("%.2f", value / step[1]):gsub("%.?0+$", "")) .. step[2]
        end
    end
    return tostring(math.floor(value))
end

-- What the owner must look at: rows for the Orders page, and a short line for the small bar.
-- reply is the PC app's answer, on tells whether Auto Delivery runs here. Older apps send no held list.
function Logic.attention(reply, on)
    local rows = {}
    if type(reply) ~= "table" or not reply.sender then return rows, nil end
    local waiting = tonumber(reply.waiting) or 0
    if waiting > 0 and not on and reply.mode == "on" then
        table.insert(rows, {
            key = "off", title = waiting == 1 and "1 order is waiting" or waiting .. " orders are waiting",
            text = "Auto Delivery is off here. Turn it on to send them.",
        })
    end
    local held = type(reply.held) == "table" and reply.held or {}
    for _, order in ipairs(held) do
        local name = tostring(order.username or "")
        table.insert(rows, {
            key = tostring(order.id) .. tostring(order.reason), text = tostring(order.reason),
            title = (name ~= "" and "@" .. name or "No username") .. "  ·  " .. tostring(order.title or ""),
        })
    end
    local count = math.max(tonumber(reply.heldCount) or 0, #held)
    if count > #held then
        table.insert(rows, { key = "more", title = count - #held .. " more orders on hold", text = "See all of them in the QuantumBlox Delivery page." })
    end
    local short = count > 0 and (count == 1 and "1 order needs you" or count .. " orders need you") or rows[1] and rows[1].title .. ", delivery is off" or nil
    return rows, short
end

function M.init(ctx)
    ctx = ctx or {}
    local STATE = ctx.STATE
    local UI = ctx.UI

    local function stripBom(s)
        if type(s) == "string" and s:sub(1, 3) == "\239\187\191" then
            return s:sub(4)
        end
        return s
    end

    local function httpGetWithRetry(url, maxAttempts, baseDelay)
        maxAttempts = tonumber(maxAttempts) or 5
        baseDelay = tonumber(baseDelay) or 0.8
        local reqFn = request or http_request or (syn and syn.request) or (fluxus and fluxus.request)
        local lastErr = "HTTP error"
        local function isBad(body)
            if type(body) ~= "string" then return true end
            local trimmed = body:match("^%s*(.-)%s*$") or ""
            local head = trimmed:sub(1, 256):lower()
            return (#trimmed == 0)
                or head:find("^<!doctype") ~= nil
                or head:find("^<html") ~= nil
                or head:find("502 bad gateway", 1, true) ~= nil
                or head:find("503 service", 1, true) ~= nil
                or head:find("504 gateway", 1, true) ~= nil
        end
        for attempt = 1, maxAttempts do
            local sep = url:find("?", 1, true) and "&" or "?"
            local reqUrl = url .. sep .. "t=" .. tostring(os.time())
            local useReq = (attempt % 2 == 0) and type(reqFn) == "function"
            local ok, body = pcall(function()
                if useReq then
                    local r = reqFn({
                        Url = reqUrl,
                        Method = "GET",
                        Headers = { ["Connection"] = "close", ["Accept"] = "text/plain, */*" },
                    })
                    local sc = type(r) == "table" and (tonumber(r.StatusCode) or tonumber(r.status_code) or 200) or 0
                    if sc >= 200 and sc < 300 then return r.Body or r.body or "" end
                    error("HTTP " .. tostring(sc))
                end
                return game:HttpGet(reqUrl)
            end)
            if ok and not isBad(body) then
                return stripBom(body):match("^%s*(.-)%s*$")
            end
            if (not ok or isBad(body)) and not useReq and type(reqFn) == "function" then
                local ok2, r2 = pcall(reqFn, {
                    Url = reqUrl,
                    Method = "GET",
                    Headers = { ["Connection"] = "close", ["Accept"] = "text/plain, */*" },
                })
                local sc2 = (ok2 and type(r2) == "table") and (tonumber(r2.StatusCode) or tonumber(r2.status_code) or 200) or 0
                local b2 = (ok2 and type(r2) == "table") and (r2.Body or r2.body or "") or ""
                if sc2 >= 200 and sc2 < 300 and not isBad(b2) then
                    return stripBom(b2):match("^%s*(.-)%s*$")
                end
            end
            lastErr = ok and "Received empty or HTML error response" or tostring(body)
            if attempt < maxAttempts then
                task.wait(math.min(6, baseDelay * (2 ^ (attempt - 1))) + (math.random(5, 35) / 100))
            end
        end
        error(lastErr)
    end

    local function safeLoad(src)
        local fn = loadstring or (type(getgenv) == "function" and getgenv().loadstring) or load
        return assert(fn(stripBom(src)))()
    end

    if not STATE then
        local initLifecycle = safeLoad(httpGetWithRetry(BASE_URL .. "/core/lifecycle.lua", 5, 0.8))
        STATE = initLifecycle(_G.STATE)
    end
    if not UI then
        UI = safeLoad(httpGetWithRetry(BASE_URL .. "/core/ui.lua", 5, 0.8))
    end
    local HUD = ctx.HUD
    if not HUD then
        local okHud, loaded = pcall(function()
            return safeLoad(httpGetWithRetry(BASE_URL .. "/core/hud.lua", 5, 0.8))
        end)
        HUD = okHud and loaded or nil
    end
    if type(HUD) ~= "table" or type(HUD.window) ~= "function" then
        warn("[QBX] core/hud.lua could not be loaded")
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", {
                Title = "APL Trade", Text = "The window could not be loaded. Run the script again.", Duration = 8,
            })
        end)
        return
    end
    if game.PlaceId ~= TARGET_PLACE_ID and game.GameId ~= TARGET_GAME_ID then
        local okWrong, WrongLoader = pcall(function()
            return safeLoad(httpGetWithRetry(BASE_URL .. "/core/wrong_loader.lua", 5, 0.8))
        end)
        if okWrong and type(WrongLoader) == "table" then
            WrongLoader.show(STATE, UI, {
                expectedGameId = "anime-pixel-legends",
                expectedName = "Anime Pixel Legends - Checker & Trade",
                expectedPlaceId = tostring(TARGET_PLACE_ID),
                currentName = "Unrecognized Map",
                currentPlaceId = game.PlaceId,
                currentGameId = game.GameId,
            })
        else
            warn("[QBX] Wrong game. Expected Anime Pixel Legends.")
        end
        return
    end

    -- =========================================================================
    -- Saved settings and the unfinished batch, one file per account
    -- =========================================================================
    local FILE = "QBX_APL_Trade_" .. tostring(LocalPlayer.UserId) .. ".json"
    local cfg = {
        target = "",          -- username that receives items
        plan = {},            -- [item id] = amount still to send
        from = {},            -- usernames whose requests are accepted
        autoAccept = false,
        autoReady = true,
        declineOthers = false,
        antiAfk = true,
        ownedOnly = true,
        outbox = {},          -- results the PC app has not received yet: { batchId, result }
        done = {},            -- [order key] = amount sent, a second count next to the PC app's
        sell = {},            -- Exchange: [item id] = amount still to put up
        sellMode = "smart",   -- "smart" or "instant"
        follow = true,        -- lower the price step by step while nobody buys
        learnRule = 0,        -- lessons of an older rule are forgotten
        learn = {},           -- [item key # grade] = { over, quick, at }: what earlier sales taught
        keepTop = true,       -- never sell S and X gear, A and S pets, shiny pets
        offers = {},          -- [offer id] = what this script placed
        batch = {},           -- sales summary: { at, done, items = { [item id] = { sold, gross, tax, fee } } }
        moves = {},           -- [item id] = how often its price was lowered since the last sale
        placing = nil,        -- offer that was sent and is not seen yet
        summonMode = "standard", -- "standard", "limited" or "mix"
        keepGems = 1000000,   -- summons never go below this, at least Logic.KEEP
        snipe = {},           -- Snipe: [item id] = { want, grade }
        snipeKeep = 1000000,  -- buying never goes below this, at least Logic.KEEP
        bids = {},            -- [offer id] = buy offer this script placed
        bidding = nil,        -- buy offer that was sent and is not seen yet
        pending = nil,        -- batch that was readied and is not confirmed yet
    }
    local anyone = false      -- accept from everyone; never saved
    local canSave = type(writefile) == "function" and type(readfile) == "function"
    local ui = { dirty = true, lists = true, notes = {} }

    local function notify(title, text, seconds)
        table.insert(ui.notes, { title, text, seconds or 5 })
    end
    local function save()
        if not canSave then
            return false
        end
        local ok = pcall(function() writefile(FILE, HttpService:JSONEncode(cfg)) end)
        return ok
    end
    if canSave then
        pcall(function()
            if type(isfile) == "function" and not isfile(FILE) then
                return
            end
            local data = HttpService:JSONDecode(readfile(FILE))
            for key, value in pairs(data) do
                if (key == "pending" or key == "placing" or key == "bidding") and type(value) == "table" then
                    cfg[key] = value
                elseif cfg[key] ~= nil and type(cfg[key]) == type(value) then
                    cfg[key] = value
                end
            end
        end)
    end
    cfg.keepGems, cfg.snipeKeep = math.max(Logic.KEEP, cfg.keepGems), math.max(Logic.KEEP, cfg.snipeKeep)
    if cfg.learnRule ~= 2 then cfg.learnRule, cfg.learn = 2, {} end -- rule 1 also learned from waiting buyers
    for _, target in pairs(cfg.snipe) do target.max = nil end -- older versions had an own maximum

    -- =========================================================================
    -- Game data (official modules, read only)
    -- =========================================================================
    local Game = { ready = false, catalog = {}, byId = {}, names = {}, inv = nil }
    local GROUPS = {
        { id = "egg", title = "Bag Fighters", short = "Fighters", icon = "users" },
        { id = "gear", title = "Heroes Gear", short = "Gear", icon = "swords" },
        { id = "pet", title = "Pets", short = "Pets", icon = "leaf" },
    }

    local function safe(fn, ...)
        local ok, value = pcall(fn, ...)
        return ok, value
    end
    local function nice(name)
        return (string.lower(tostring(name)):gsub("(%a)([%w']*)", function(a, b) return string.upper(a) .. b end))
    end
    -- Shown name of any item id, also for items outside the Secret and Divine list
    local function nameOf(id)
        return Game.byId[id] and Game.byId[id].name or Game.names[id] or nice((id:gsub("^%a+:", "")))
    end
    local function addItem(kind, key, name, rarity, scythe)
        local item = { id = kind .. ":" .. key, kind = kind, key = key, name = name, rarity = rarity, scythe = scythe }
        Game.byId[item.id] = item
        table.insert(Game.catalog, item)
        return item
    end
    -- Icon of an item as plain values: image id, plus the face area for fighters.
    -- The game's own art tables are used, so new items get their icon without an update here.
    local function readIcons(client, shared)
        local assets = require(client:WaitForChild("Assets", 60))
        local faces = require(shared:WaitForChild("Faces", 60))
        for _, item in ipairs(Game.catalog) do
            local art = item.kind == "egg" and item.char or item.key
            local ok, image = pcall(assets.Id, art)
            if ok and type(image) == "string" and image ~= "" then
                item.icon = image
                local face = item.kind == "egg" and faces[art]
                local fine, sprite = pcall(assets.Sprite, art)
                if type(face) == "table" and fine and type(sprite) == "table" and sprite.iw and sprite.ih then
                    -- { x, y, size } in image pixels, kept inside the image
                    local x, y = math.max(0, face[1]), math.max(0, face[2])
                    local size = math.min(face[3], sprite.iw - x, sprite.ih - y)
                    if size > 0 then item.face = { x, y, size } end
                end
            end
        end
    end
    local function loadGame()
        local shared = ReplicatedStorage:WaitForChild("Shared", 60)
        local client = ReplicatedStorage:WaitForChild("Client", 60)
        Game.PlayerData = require(client:WaitForChild("PlayerData", 60))
        Game.Pets = require(shared:WaitForChild("Pets", 60))
        Game.Meta = require(shared:WaitForChild("Meta", 60))
        Game.Equip = require(shared:WaitForChild("Equip", 60))
        Game.Defs = require(shared:WaitForChild("Defs", 60))
        Game.Blocked = require(shared:WaitForChild("TradeItems", 60))
        -- Only for the Exchange and Summon pages: trading works without them
        safe(function()
            Game.Exchange = require(shared:WaitForChild("ExchangeItems", 10))
            Game.Auction = require(shared:WaitForChild("Auction", 10))
            Game.Banner = require(client:WaitForChild("Screens", 10):WaitForChild("BannerUI", 10))
        end)
        while STATE.alive() and not Game.PlayerData.IsLoaded() do
            task.wait(0.25)
        end
        for _, stack in ipairs(Game.Pets.Stacks) do
            Game.names["egg:" .. stack.key] = nice(stack.name)
            if stack.char then
                local rarity = Game.Defs.RarityOf(stack.char)
                local name = rarity and rarity.name
                if name == "Secret" or name == "Divine" then
                    addItem("egg", stack.key, nice(stack.name), name).char = stack.char
                end
            end
        end
        for key, def in pairs(Game.Equip.Defs) do
            Game.names["gear:" .. key] = tostring(def.name)
            if def.r == Game.Equip.SECRET or def.r == Game.Equip.DIVINE then
                local text = string.lower(key .. " " .. tostring(def.name))
                addItem("gear", key, tostring(def.name), def.r == Game.Equip.DIVINE and "Divine" or "Secret", text:find("scythe", 1, true) ~= nil)
            end
        end
        for key, def in pairs(Game.Pets.Defs) do
            Game.names["pet:" .. key] = tostring(def.name)
            if def.rarity == Game.Pets.SECRET or def.rarity == Game.Pets.DIVINE then
                addItem("pet", key, tostring(def.name), def.rarity == Game.Pets.DIVINE and "Divine" or "Secret")
            end
        end
        table.sort(Game.catalog, function(a, b)
            if a.rarity ~= b.rarity then return a.rarity == "Divine" end
            if (a.scythe or false) ~= (b.scythe or false) then return a.scythe == true end
            return a.name < b.name
        end)
        for _, item in ipairs(Game.catalog) do
            if item.kind == "egg" and Game.Exchange then
                local ok, key = safe(Game.Exchange.KeyOfStack, item.key)
                item.market = ok and key or nil
            end
            -- Exchange name for buying the plain item. One unknown name makes the server refuse a whole price list
            local key = item.kind == "egg" and item.market or item.kind ~= "egg" and item.id
            local ok, info = safe(function() return key and Game.Exchange.Parse(key) end)
            item.buy = ok and info and key or nil
        end
        -- Icons are decoration: without them the script still works
        local ok, err = pcall(readIcons, client, shared)
        if not ok then
            warn("[QBX] icons: " .. tostring(err))
        end
    end
    -- Server-confirmed data. Get() may contain local predictions, so it is only the fallback.
    local function rawData()
        local ok, data = pcall(function() return Game.PlayerData.Handle().Data end)
        if ok and type(data) == "table" and data.gear then
            return data
        end
        return Game.PlayerData.Get()
    end
    -- Grade and Exchange name of one copy. They only change with the copy itself, so they are kept
    local marks = {}
    local function markOf(data, kind, id, copy, rank)
        local name = id .. ":" .. rank
        if not marks[name] and Game.Exchange then
            local mark = { grade = 99, shiny = copy.sh ~= nil }
            safe(function()
                local thing = Game.Auction.Item(kind == "pet" and { k = "pet", t = copy.k, s = copy.s, st = copy.st, sh = copy.sh } or copy)
                local grade = Game.Exchange.GradeOf(thing)
                mark.market = grade and Game.Exchange.KeyOfThing(thing) or nil
                mark.grade = grade or 99
            end)
            marks[name] = mark
        end
        local mark = marks[name] or { grade = 0, shiny = false }
        return { id = id, rank = rank, grade = mark.grade, shiny = mark.shiny, market = mark.market, locked = copy.lk and true or false }
    end
    -- Plain snapshot: total, tradeable amount and tradeable unit ids for each item
    local function readInventory()
        local data = rawData()
        local inv = { items = {}, gear = {}, pets = {}, trades = tonumber(data.trades) or 0 }
        local offOk, enabled = safe(function() return Game.Blocked.Enabled:Get() end)
        local open = not offOk or enabled ~= false
        for _, item in ipairs(Game.catalog) do
            inv.items[item.id] = { total = 0, free = 0, units = {} }
            if item.kind == "egg" then
                local slot = inv.items[item.id]
                slot.total = tonumber(Game.Pets.Eggs(data, item.key)) or 0
                local ok, blocked = safe(Game.Blocked.IsStackBlocked, item.key)
                slot.free = open and ok and not blocked and slot.total or 0
            end
        end
        for id, piece in pairs(data.gear or {}) do
            inv.gear[id] = true
            local item = Game.byId["gear:" .. tostring(piece.t)]
            if item then
                local slot = inv.items[item.id]
                slot.total = slot.total + 1
                -- Any failed check counts as "not tradeable"
                local okT, tradeable = safe(Game.Meta.GearTradeable, piece)
                local okW, wearer = safe(Game.Meta.Wearer, data, id)
                local okB, blocked = safe(Game.Blocked.IsGearBlocked, piece)
                local smith = type(data.smithPending) == "table" and data.smithPending.id == id
                if open and okT and tradeable and okW and not wearer and okB and not blocked and not smith then
                    table.insert(slot.units, markOf(data, "gear", id, piece, tonumber(piece.l) or 0))
                end
            end
        end
        for id, pet in pairs(data.petBag or {}) do
            inv.pets[id] = true
            local item = Game.byId["pet:" .. tostring(pet.k)]
            if item then
                local slot = inv.items[item.id]
                slot.total = slot.total + 1
                local okD, def = safe(Game.Pets.Def, pet.k)
                local okB, blocked = safe(Game.Blocked.IsPetBlocked, pet)
                if open and okD and def and not def.bound and okB and not blocked and id ~= data.petId then
                    table.insert(slot.units, markOf(data, "pet", id, pet, tonumber(pet.st) or 0))
                end
            end
        end
        for _, item in ipairs(Game.catalog) do
            local slot = inv.items[item.id]
            if item.kind ~= "egg" then
                -- The plainest copy first: a shiny or high grade copy can be worth fifty times more
                table.sort(slot.units, function(a, b)
                    if a.shiny ~= b.shiny then return b.shiny end
                    if a.grade ~= b.grade then return a.grade < b.grade end
                    if a.rank ~= b.rank then return a.rank < b.rank end
                    return a.id < b.id
                end)
                slot.free = #slot.units
            end
        end
        return inv
    end
    local function refresh()
        local ok, inv = pcall(readInventory)
        if ok then
            Game.inv = inv
            ui.dirty = true
            return inv
        end
        warn("[QBX] inventory: " .. tostring(inv))
        return nil
    end

    -- =========================================================================
    -- Trade connection
    -- =========================================================================
    local stats = { trades = 0, sent = 0, got = 0, log = {} }
    local session = nil       -- the open trade (or the last one, until it is settled)
    local requests = {}       -- [userId] = expiry
    local ask = nil           -- our last request { id, at, declined }
    local sending, sendToken = false, 0
    local settling = false    -- a send job is still finishing or confirming its trade
    local sendStatus, sendTone = "Off", "muted"
    local receiveStatus = "Off"
    local remotes = { call = nil, event = nil }

    local function setSend(text, tone)
        sendStatus, sendTone = text, tone or "good"
        ui.dirty = true
    end
    -- One line of the Activity page. kind: "sent", "got", "cancelled", "declined" or "failed"
    local function log(kind, userId, name, text, counts)
        local player = Players:GetPlayerByUserId(tonumber(userId) or 0)
        table.insert(stats.log, 1, {
            kind = kind, userId = tonumber(userId) or 0, name = player and player.Name or tostring(name),
            display = player and player.DisplayName or tostring(name), text = text, counts = counts, time = os.date("%H:%M"),
        })
        stats.log[13] = nil
        ui.log = true
        ui.dirty = true
    end
    local function itemsText(total)
        return total .. (total == 1 and " item" or " items")
    end
    -- Returns ok, message. ok is nil when the server gave no answer, so the outcome is unknown.
    local function call(...)
        local args, reply, finished = table.pack(...), nil, false
        task.spawn(function()
            local ok, result = pcall(function()
                return remotes.call:InvokeServer(table.unpack(args, 1, args.n))
            end)
            reply = ok and result or nil
            finished = true
        end)
        local limit = os.clock() + 10
        while not finished and os.clock() < limit do
            task.wait()
        end
        if type(reply) ~= "table" then
            return nil, "No answer from the server"
        end
        return reply.ok == true, tostring(reply.msg or "Refused by the server")
    end
    local function live()
        return session ~= nil and session.ended == nil
    end

    -- Offer as text, so two offers can be compared exactly
    local function offerKey(offer)
        local parts = {}
        for _, entry in ipairs(offer.eggs or {}) do table.insert(parts, "egg:" .. tostring(entry.k) .. "=" .. tostring(entry.n)) end
        for _, entry in ipairs(offer.gear or {}) do table.insert(parts, "gear#" .. tostring(entry.id)) end
        for _, entry in ipairs(offer.pets or {}) do table.insert(parts, "pet#" .. tostring(entry.id)) end
        for _, entry in ipairs(offer.chars or {}) do table.insert(parts, "char#" .. HttpService:JSONEncode(entry)) end
        table.sort(parts)
        return table.concat(parts, "|")
    end
    local function batchKey(batch)
        local parts = {}
        for _, entry in ipairs(batch) do
            table.insert(parts, entry.kind == "egg" and ("egg:" .. entry.key .. "=" .. entry.n) or (entry.kind .. "#" .. entry.unit))
        end
        table.sort(parts)
        return table.concat(parts, "|")
    end
    local function describe(counts)
        local parts = {}
        for id, n in pairs(counts) do
            table.insert(parts, n .. "x " .. nameOf(id))
        end
        table.sort(parts)
        return #parts > 0 and table.concat(parts, ", ") or "nothing"
    end
    local function countOffer(offer)
        local counts, total = {}, 0
        local function add(id, n)
            counts[id] = (counts[id] or 0) + n
            total = total + n
        end
        for _, entry in ipairs(offer.eggs or {}) do add("egg:" .. tostring(entry.k), tonumber(entry.n) or 1) end
        for _, entry in ipairs(offer.gear or {}) do add("gear:" .. tostring(entry.t), 1) end
        for _, entry in ipairs(offer.pets or {}) do add("pet:" .. tostring(entry.k), 1) end
        for _ in ipairs(offer.chars or {}) do add("char:fighter", 1) end
        return counts, total
    end

    local function onTradeEvent(kind, data)
        local now = os.clock()
        ui.dirty = true
        if kind == "request" and type(data) == "table" and data.fromId then
            requests[data.fromId] = now + (tonumber(data.time) or 30) - 1
        elseif (kind == "open" or kind == "update") and type(data) == "table" and data.you and data.them then
            if kind == "open" or not live() then
                local mine = ask and ask.id == data.partnerId and now - ask.at < 45
                -- data.partner is the display name; anyone can copy it, so show the username
                local player = Players:GetPlayerByUserId(tonumber(data.partnerId) or 0)
                session = {
                    partnerId = data.partnerId, partner = player and player.Name or tostring(data.partner), openedAt = now, changedAt = now,
                    role = kind == "open" and mine and "send" or "receive",
                }
                ask = nil
            end
            local print = offerKey(data.you) .. "/" .. offerKey(data.them)
            if print ~= session.print then
                session.print = print
                session.changedAt = now
            end
            session.view = data
        elseif kind == "declined" then
            if ask then ask.declined = true end
        elseif session and kind == "done" then
            session.ended = "done"
        elseif session and (kind == "closed" or kind == "failed") then
            session.message = type(data) == "table" and data.msg and tostring(data.msg) or session.message
            session.ended = session.ended or kind
        end
    end

    -- =========================================================================
    -- Send: batch, confirmation and the job itself
    -- =========================================================================
    local spent = {} -- unit ids that were delivered; never offered again
    local Orders = { on = false, job = nil, tries = {}, app = "Looking for the PC app", tone = "muted", mode = nil, waiting = 0, sent = 0, count = 0, view = "", rows = {}, known = {}, short = nil, rowView = "" }
    local Work = { busy = false }
    local Market = { on = false, token = 0, status = "Off", tone = "muted", prices = {}, held = {}, used = {}, claimed = {}, checked = {}, log = {}, asked = -60, earned = 0, sold = 0, paid = 0, worth = 0, open = {}, watched = -600, view = "" }
    local Gacha = { on = false, token = 0, status = "Off", tone = "muted", costs = {}, gems = 0, pulls = 0, spent = 0, best = 0, turn = 1, fails = 0, log = {} }
    local Snipe = { on = false, token = 0, status = "Off", tone = "muted", books = {}, notes = {}, held = {}, claimed = {}, dropped = {}, missing = {}, usual = {}, since = {}, stuck = {}, log = {}, bought = 0, spent = 0, turn = 0 }
    -- What the current trade is filled from: the order being delivered, or the Send page
    local function activePlan()
        return Orders.job and { [Orders.job.item] = Orders.job.amount } or cfg.plan
    end
    local function planLeft()
        local total = 0
        for _, n in pairs(cfg.plan) do total = total + n end
        return total
    end
    local function buildBatch(inv)
        local batch = {}
        for _, item in ipairs(Game.catalog) do
            local want = activePlan()[item.id] or 0
            local slot = inv.items[item.id]
            if want > 0 and slot and #batch < MAX_THINGS then
                if item.kind == "egg" then
                    local n = math.min(want, slot.free)
                    if n > 0 then
                        table.insert(batch, { item = item.id, kind = "egg", key = item.key, n = n, before = slot.total })
                    end
                else
                    for _, unit in ipairs(slot.units) do
                        if want < 1 or #batch >= MAX_THINGS then break end
                        if not spent[unit.id] then
                            table.insert(batch, { item = item.id, kind = item.kind, unit = unit.id, n = 1 })
                            want = want - 1
                        end
                    end
                end
            end
        end
        return batch
    end
    -- "sent", "not" or "unsure", judged only by the trade counter and the inventory
    local function verdict(pending)
        local inv = refresh()
        if not inv then
            return "unsure"
        end
        local gone, kept, mixed = 0, 0, 0
        for _, entry in ipairs(pending.items) do
            if entry.kind == "egg" then
                local slot = inv.items[entry.item]
                local now = slot and slot.total or 0
                if now <= entry.before - entry.n then
                    gone = gone + 1
                elseif now >= entry.before then
                    kept = kept + 1
                else
                    mixed = mixed + 1
                end
            elseif (entry.kind == "gear" and inv.gear or inv.pets)[entry.unit] then
                kept = kept + 1
            else
                gone = gone + 1
            end
        end
        local traded = inv.trades > pending.trades
        if traded and gone == #pending.items then
            return "sent"
        elseif not traded and kept == #pending.items then
            return "not"
        end
        return "unsure"
    end
    local function countBatch(items)
        local counts, total = {}, 0
        for _, entry in ipairs(items) do
            counts[entry.item] = (counts[entry.item] or 0) + entry.n
            total = total + entry.n
        end
        return counts, total
    end
    -- The amount left and the unfinished batch change in one save, so a batch is counted once
    local function credit()
        local pending = cfg.pending
        if not pending then
            return
        end
        local counts, total = countBatch(pending.items)
        if pending.batchId then
            cfg.done[pending.key] = (cfg.done[pending.key] or 0) + total
            table.insert(cfg.outbox, { pending.batchId, "sent" })
            Orders.sent = Orders.sent + total
            Orders.count = Orders.count + 1
        else
            for id, n in pairs(counts) do
                local left = (cfg.plan[id] or 0) - n
                cfg.plan[id] = left > 0 and left or nil
            end
        end
        for _, entry in ipairs(pending.items) do
            if entry.unit then spent[entry.unit] = true end
        end
        cfg.pending = nil
        save()
        stats.sent = stats.sent + total
        stats.trades = stats.trades + 1
        ui.lists = true
        log("sent", pending.userId, pending.name, "Sent " .. itemsText(total) .. ", trade completed" .. (pending.orderId and "  ·  Order " .. pending.orderId or ""), counts)
    end
    local function forgetPending()
        if cfg.pending and cfg.pending.batchId then
            table.insert(cfg.outbox, { cfg.pending.batchId, "not" })
        end
        cfg.pending = nil
        save()
        ui.dirty = true
    end
    -- "Not sent" needs an answer from the server. After a lost connection the inventory here stands
    -- still and looks like nothing was sent, while the trade may have finished on the server.
    -- An answered cancel also means that no trade is open any more.
    local function provenNot()
        if live() or cfg.pending.done or call("cancel") == nil then return false end
        task.wait(0.5)
        return cfg.pending ~= nil and verdict(cfg.pending) == "not"
    end
    -- Settles a batch left by a lost connection, a crash or a re-run
    local function settleOld()
        if not cfg.pending then
            return true
        end
        -- "not" must hold for 5 seconds, because a finished trade can reach the inventory late
        local started, result = os.clock(), nil
        repeat
            result = verdict(cfg.pending)
            if result == "sent" or os.clock() - started > 5 then break end
            setSend("Checking the last trade")
            task.wait(0.5)
        until not STATE.alive() or not cfg.pending
        if not STATE.alive() or not cfg.pending then
            return cfg.pending == nil
        end
        if result == "not" and not provenNot() then result = "unsure" end
        if not cfg.pending then return true end
        setSend("Off", "muted")
        if result == "sent" then
            credit()
        elseif result == "not" then
            log("cancelled", cfg.pending.userId, cfg.pending.name, "The last trade did not happen, nothing was sent")
            forgetPending()
        end
        return result ~= "unsure"
    end

    local function active(token)
        return sending and sendToken == token and STATE.alive()
    end
    local function stopSending(text, tone)
        sending = false
        Orders.on = false
        sendToken = sendToken + 1
        setSend(text or "Off", tone or "muted")
    end
    local function findPlayer(name)
        name = string.lower(name)
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and string.lower(player.Name) == name then
                return player
            end
        end
        return nil
    end

    -- -------------------------------------------------------------------------
    -- PC app: requests to this PC only, with the key the app left in the workspace folder
    -- -------------------------------------------------------------------------
    pcall(function()
        local key = isfile("QBX_Delivery_Key.txt") and readfile("QBX_Delivery_Key.txt"):match("^%s*(%x+)%s*$")
        local send = request or http_request or (http and http.request)
        if key and #key == 64 and canSave and type(send) == "function" then
            Orders.key, Orders.request = key, send
        end
    end)
    -- Returns the answer as a table, or nil when the app did not answer in time
    function Orders.call(path, body, seconds)
        local finished, answer = false, nil
        body.userId = LocalPlayer.UserId
        task.spawn(function()
            pcall(function()
                local reply = Orders.request({
                    Url = "http://127.0.0.1:47820/bridge/" .. path, Method = "POST",
                    Headers = { ["Content-Type"] = "application/json", ["X-QBX-Key"] = Orders.key },
                    Body = HttpService:JSONEncode(body),
                })
                if type(reply) ~= "table" then return end
                if reply.StatusCode == 401 then Orders.refused = true end
                local decoded = reply.StatusCode == 200 and HttpService:JSONDecode(reply.Body)
                answer = type(decoded) == "table" and decoded or nil
            end)
            finished = true
        end)
        local limit = os.clock() + (seconds or 6)
        while not finished and os.clock() < limit and STATE.alive() do task.wait(0.05) end
        return answer
    end
    function Orders.report(batchId, result)
        table.insert(cfg.outbox, { batchId, result })
        save()
    end
    -- Delivers saved results in order. True when none is left
    function Orders.flush()
        if Orders.flushing then return false end
        Orders.flushing = true
        while cfg.outbox[1] and STATE.alive() do
            local entry = cfg.outbox[1]
            local reply = Orders.call("result", { batchId = entry[1], result = entry[2] })
            if not reply then break end
            if reply.ok ~= true and entry[2] == "sent" then
                -- Only possible when the app lost its log. cfg.done still stops a second delivery
                notify("Order Not Counted", "The PC app does not know a finished trade. Check its log before you continue.", 8)
            end
            table.remove(cfg.outbox, 1)
            save()
        end
        Orders.flushing = false
        return cfg.outbox[1] == nil
    end

    -- One trade from open to confirmed result: "sent", "not" or "unsure"
    local function runTrade(token, trade, userId, name)
        local job = Orders.job
        trade.handled = true
        local function open()
            return trade.ended == nil
        end
        while Work.busy and STATE.alive() do -- an offer or a summon is still being written down
            task.wait(0.1)
        end
        local function cancel(reason)
            if open() then
                trade.message = reason
                call("cancel")
            end
        end
        local wanted = nil
        if trade.view.partnerId ~= userId then
            cancel("The trade opened with a different player")
        elseif offerKey(trade.view.you) ~= "" then
            cancel("The trade already had items in it")
        else
            local inv = refresh()
            local batch = inv and buildBatch(inv) or {}
            local staged = {}
            for index, entry in ipairs(batch) do
                if not open() or not active(token) then break end
                setSend(string.format("Adding items %d of %d", index, #batch))
                local ok, message
                if entry.kind == "egg" then
                    ok, message = call("add", "egg", entry.key, entry.n)
                else
                    ok, message = call("add", entry.kind, entry.unit)
                end
                if ok == nil then
                    cancel(message)
                elseif ok then
                    table.insert(staged, entry)
                else
                    trade.refused = message
                end
                task.wait(0.12)
            end
            if #staged == 0 then
                cancel(trade.refused or "No item could be added")
            elseif open() and active(token) then
                -- The server's view must show exactly this batch before Ready
                wanted = batchKey(staged)
                local limit = os.clock() + 5
                while open() and offerKey(trade.view.you) ~= wanted and os.clock() < limit do
                    task.wait(0.1)
                end
                if open() and offerKey(trade.view.you) ~= wanted then
                    wanted = nil
                    cancel("The offer did not match the plan")
                elseif open() and job then
                    -- The PC app reads the order again and writes this batch down before it allows Ready
                    setSend("Checking the order")
                    local batchId = HttpService:GenerateGUID(false)
                    local _, total = countBatch(staged)
                    local reply = Orders.call("open", { orderId = job.orderId, batchId = batchId, amount = total, username = name, item = job.item }, 40)
                    local allowed = reply and reply.ok == true and open() and active(token) and offerKey(trade.view.you) == wanted
                    if allowed then
                        cfg.pending = { name = name, userId = userId, items = staged, trades = inv.trades, at = os.time(), orderId = job.orderId, batchId = batchId, key = job.key }
                        allowed = save()
                        if not allowed then cfg.pending = nil end
                    end
                    if not allowed then
                        trade.denied = true
                        cancel(reply and reply.reason == "closed" and "The order is no longer active" or "The PC app did not allow this trade")
                        Orders.report(batchId, "not")
                    end
                elseif open() then
                    cfg.pending = { name = name, userId = userId, items = staged, trades = inv.trades, at = os.time() }
                    if not save() and not ui.warned then
                        ui.warned = true
                        notify("Not Saved", "Your executor cannot save files. Do not rejoin while a trade is open.", 8)
                    end
                end
            end
        end
        local limit, pressed = os.clock() + 90, 0
        while open() and cfg.pending do
            if not active(token) then
                cancel("Stopped by you")
                break
            elseif trade.view.partnerId ~= userId or offerKey(trade.view.you) ~= wanted then
                cancel("The offer changed")
                break
            elseif os.clock() > limit then
                cancel("The other player did not get ready")
                break
            elseif not trade.view.youReady and os.clock() - pressed > 1.5 then
                pressed = os.clock()
                call("ready", true)
            end
            setSend(trade.view.themReady and "Both ready, finishing the trade" or "Ready, waiting for @" .. name)
            task.wait(0.1)
        end
        if open() then
            cancel("Stopped by you")
        end
        local closing = os.clock() + 6
        while open() and os.clock() < closing do
            task.wait(0.1)
        end
        trade.ended = trade.ended or "closed"
        if trade.ended == "failed" then
            call("cancel") -- leaves nothing open; harmless when the trade is already gone
        end
        if not cfg.pending then
            return "not", trade.message -- Ready was never pressed, so nothing can have moved
        end

        setSend("Confirming the trade")
        local started = os.clock()
        while STATE.alive() do
            local result = verdict(cfg.pending)
            local waited = os.clock() - started
            if result == "sent" then
                credit()
                return "sent"
            elseif trade.ended == "done" then
                -- The server said done: it counts as sent even if the inventory is late
                if waited > 12 then
                    if cfg.pending.batchId then -- orders are never counted without proof
                        cfg.pending.done = true
                        save()
                        return "unsure"
                    end
                    credit()
                    return "late"
                end
            elseif result == "not" and waited > 3 and provenNot() then
                forgetPending()
                return "not", trade.message
            elseif waited > 12 then
                return "unsure"
            end
            task.wait(0.4)
        end
        return "unsure"
    end

    local function askToTrade(token, target)
        setSend("Asking @" .. target.Name .. " to trade")
        ask = { id = target.UserId, at = os.clock() }
        local mine = ask
        local ok, message = call("ask", target.UserId)
        if ok then
            while active(token) and not live() and not mine.declined and os.clock() - mine.at < 32 do
                setSend(string.format("Waiting for @%s to accept (%ds)", target.Name, math.max(0, 32 - math.floor(os.clock() - mine.at))))
                task.wait(0.2)
            end
            if mine.declined then
                log("declined", target.UserId, target.Name, "Said no to your request")
                task.wait(5)
            end
        else
            ask = nil
            setSend(message, "warn")
            task.wait(4)
        end
    end

    -- Orders: one step at a time, so the PC app decides anew before every request and every trade
    function Orders.hold(job, reason)
        Orders.tries[job.orderId] = nil
        Orders.flush() -- the log keeps its order: first the trade, then the hold
        Orders.call("hold", { orderId = job.orderId, reason = reason })
        log("cancelled", job.userId, job.username, "Order " .. job.orderId .. " is on hold. See the PC app.")
    end
    -- Settles a batch the script could not confirm. False while only the owner can tell
    function Orders.settle()
        if not cfg.pending then return true end
        if settleOld() then return true end
        if not cfg.pending.batchId then
            setSend("Check the last trade on the Send page first", "warn")
            return false
        end
        if not cfg.pending.reported then
            table.insert(cfg.outbox, { cfg.pending.batchId, "unsure" })
            cfg.pending.reported = true
            save()
            Orders.flush()
        end
        local reply = Orders.call("job", { name = LocalPlayer.Name, players = {}, batchId = cfg.pending.batchId })
        if reply and reply.settled == "sent" then
            credit()
            return true
        elseif reply and reply.settled == "not" then
            forgetPending()
            return true
        end
        setSend("The last trade is not certain. Decide it in the PC app", "warn")
        return false
    end
    function Orders.step(token)
        if not Orders.flush() then
            setSend("Waiting for the PC app", "warn")
            return 3
        elseif live() and (cfg.pending or session.role ~= "send" or session.handled) then
            setSend("Waiting for the open trade to end", "muted")
            return 0.5
        elseif not Orders.settle() then
            return 4
        end
        local names = {}
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer then table.insert(names, player.Name) end
        end
        local reply = Orders.call("job", { name = LocalPlayer.Name, players = names })
        Orders.seen(reply)
        if not reply then
            setSend("Waiting for the PC app", "warn")
            return 3
        elseif not reply.sender then
            setSend("Choose this account as the sender in the PC app", "warn")
            return 3
        elseif reply.mode ~= "on" then
            setSend("Auto Delivery is off in the PC app", "warn")
            return 3
        end
        local job = type(reply.job) == "table" and reply.job or nil
        local target = job and findPlayer(job.username)
        if not target then
            setSend(Orders.waiting > 0 and "Waiting for buyers to join" or "No orders waiting")
            return 3
        end
        job.userId = target.UserId
        local item, inv = Game.byId[job.item], refresh()
        local slot = item and inv and inv.items[job.item]
        if not inv then
            return 2
        elseif (cfg.done[job.key] or 0) + job.amount > job.limit then
            Orders.hold(job, "count_mismatch")
            return 1
        elseif not slot or slot.free < job.amount then
            Orders.hold(job, "no_stock")
            return 1
        end
        local tries = Orders.tries[job.orderId] or { silent = 0, fails = 0 }
        Orders.tries[job.orderId] = tries
        Orders.job = job
        ui.dirty = true
        if not live() then
            if tries.silent >= 10 then
                Orders.hold(job, "no_answer")
                return 1
            end
            tries.silent = tries.silent + 1
            askToTrade(token, target)
            return 0
        end
        local trade = session
        local result, message = runTrade(token, trade, target.UserId, target.Name)
        tries.silent = 0
        if result == "sent" then
            tries.fails = 0
        elseif result == "not" and not trade.denied and active(token) then
            tries.fails = tries.fails + 1
            log("cancelled", target.UserId, target.Name, "Nothing was sent: " .. tostring(message or "the trade was cancelled") .. "  ·  Order " .. job.orderId)
            if tries.fails >= 3 then Orders.hold(job, "cancelled_3") end
        end
        return 2
    end
    function Orders.seen(reply)
        Orders.mode = reply and reply.mode or nil
        Orders.waiting = reply and tonumber(reply.waiting) or 0
        Orders.tone = reply and "good" or "warn"
        if reply then -- without an answer the last known warnings stay
            local rows, short = Logic.attention(reply, Orders.on)
            local known = {}
            for _, row in ipairs(rows) do
                known[row.key] = true
                if not Orders.known[row.key] and row.key ~= "more" then notify(row.title, row.text, 9) end
            end
            Orders.rows, Orders.short, Orders.known = rows, short, known
        end
        Orders.app = reply and (reply.practice and "Connected, practice shop" or "Connected")
            or Orders.refused and "Wrong key. Run this script again" or "Not running. Start QuantumBlox Delivery on this PC"
        ui.dirty = true
    end
    function Orders.run(token)
        setSend("Starting")
        while not Game.ready and active(token) do task.wait(0.2) end
        while active(token) do
            local pause = Orders.step(token)
            -- The job stays visible while the same order goes on; it is read again in the next step
            if pause ~= 0 then Orders.job = nil end
            local limit = os.clock() + math.max(pause, 0.1)
            while active(token) and os.clock() < limit do task.wait(0.1) end
        end
    end
    -- In the background, also while Orders is off: report results and the stock
    function Orders.background()
        while STATE.alive() do
            local inv = Game.inv
            if Game.ready and inv then
                local items = {}
                for _, item in ipairs(Game.catalog) do
                    local slot = inv.items[item.id]
                    table.insert(items, { id = item.id, name = item.name, rarity = item.rarity, free = slot.free, total = slot.total })
                end
                local reply = Orders.call("hello", { name = LocalPlayer.Name, items = items })
                if not reply or not Orders.on then Orders.seen(reply and Orders.call("job", { name = LocalPlayer.Name, players = {} })) end
                if reply then Orders.flush() end
            end
            local limit = os.clock() + 8
            while STATE.alive() and os.clock() < limit do task.wait(0.25) end
        end
    end

    local function sendJob(token)
        setSend("Starting")
        while not Game.ready and active(token) do
            task.wait(0.2)
        end
        if not active(token) then return end
        if not settleOld() then
            return stopSending("Check the last trade below first", "warn")
        end
        local fails, silent, sentNow = 0, 0, 0
        while active(token) do
            local target = findPlayer(cfg.target)
            local inv = refresh()
            local batch = inv and buildBatch(inv)
            if live() and session.role == "send" and not session.handled and target then
                local result, message = runTrade(token, session, target.UserId, target.Name)
                silent = 0
                if result == "sent" then
                    fails, sentNow = 0, sentNow + 1
                elseif result == "late" then
                    return stopSending("Trade done, but the inventory did not update. Rejoin before sending more.", "warn")
                elseif result == "unsure" then
                    notify("Check Needed", "The last trade could not be confirmed. Nothing is sent again until you decide.", 8)
                    return stopSending("Check the last trade below first", "warn")
                else
                    fails = fails + 1
                    if active(token) then
                        log("cancelled", target.UserId, target.Name, "Nothing was sent: " .. tostring(message or "the trade was cancelled"))
                    end
                    if fails >= 3 then
                        return stopSending("Stopped after 3 cancelled trades. Nothing was sent in them.", "warn")
                    end
                end
                if active(token) then task.wait(2) end
            elseif live() then
                setSend("Waiting for the open trade to end", "muted")
                task.wait(0.5)
            elseif planLeft() == 0 then
                notify("All Sent", "Everything on your list was delivered to @" .. cfg.target .. ".", 6)
                return stopSending("Done, everything was sent", "good")
            elseif batch and #batch == 0 then
                return stopSending(sentNow > 0 and "Done. The items left on the list cannot be traded now." or "The items on your list are equipped or gone", "warn")
            elseif not target then
                setSend("Waiting for @" .. cfg.target .. " to join", "warn")
                task.wait(1)
            elseif silent >= 10 then
                return stopSending("@" .. target.Name .. " did not answer 10 requests", "warn")
            elseif batch then
                silent = silent + 1
                askToTrade(token, target)
            else
                task.wait(1)
            end
        end
    end
    local function startSending(orders)
        sendToken = sendToken + 1
        sending = true
        Orders.on = orders == true
        local token = sendToken
        setSend("Starting")
        STATE.spawn(function()
            -- Only one job at a time: an earlier one first confirms its trade
            while settling and STATE.alive() do
                task.wait(0.1)
            end
            if not active(token) then return end
            settling = true
            local ok, err = pcall(orders == true and Orders.run or sendJob, token)
            Orders.job = nil
            settling = false
            if ok and not sending then
                if sendStatus == "Confirming the trade" then setSend("Off", "muted") end
                ui.dirty = true
            end
            if not ok then
                warn("[QBX] send: " .. tostring(err))
                if live() and session.role == "send" then call("cancel") end
                if sendToken == token then stopSending("Stopped by an error. Turn it on to check and continue.", "bad") end
            end
        end)
    end

    -- =========================================================================
    -- Exchange and Summon
    -- =========================================================================
    -- Both change the inventory, and a trade is confirmed by comparing the inventory.
    -- So they wait for every trade, and runTrade waits for them.
    function Work.blocked()
        return Work.busy or live() or cfg.pending ~= nil or Orders.job ~= nil
            or (sending or settling) and not Orders.on
            or ask ~= nil and os.clock() - ask.at < 35
    end
    -- Runs fn alone. False when a trade goes first
    function Work.run(seconds, fn)
        local limit = os.clock() + 5
        while Work.busy and os.clock() < limit do task.wait(0.1) end
        if Work.blocked() then return false end
        Work.busy = true
        local ok, err = pcall(fn)
        if not ok then warn("[QBX] work: " .. tostring(err)) end
        task.wait(seconds) -- the inventory follows a little later
        Work.busy = false
        refresh()
        return ok
    end
    -- Returns the answers of a remote, or nothing when the server stayed silent
    function Work.invoke(name, ...)
        local remote = ReplicatedStorage.Remotes:FindFirstChild(name)
        if not remote then return end
        local args, reply = table.pack(...), nil
        task.spawn(function()
            local answers = table.pack(pcall(remote.InvokeServer, remote, table.unpack(args, 1, args.n)))
            reply = answers[1] and answers or { n = 0, failed = true }
        end)
        local limit = os.clock() + 12
        while not reply and os.clock() < limit do task.wait() end
        if reply and not reply.failed then return table.unpack(reply, 2, reply.n) end
    end
    -- Gems that are really left. Right after spending, the old amount can still be shown
    function Work.gems()
        local gems = tonumber(rawData().gems) or 0
        return Work.left and os.clock() - Work.spentAt < 6 and math.min(gems, Work.left) or gems
    end
    function Work.spend(cost)
        Work.left, Work.spentAt = Work.gems() - cost, os.clock()
    end
    function Work.list(list, entry)
        entry.time = os.date("%H:%M")
        table.insert(list, 1, entry)
        list[9] = nil
        ui.dirty = true
    end
    function Work.pause(alive, seconds)
        local limit = os.clock() + seconds
        while alive() and os.clock() < limit do task.wait(0.1) end
    end

    -- The server loads the offers of this account only when it is asked to, as the game's own Exchange
    -- window does. Until then the list looks empty, so nothing may be decided from it.
    -- Afterwards it reports a sale only about every five minutes, unless it is asked again: every seconds
    function Work.ready(every)
        local exchange = Market.data()
        if exchange and exchange.Available then
            Work.asleep = nil
            if every and (tonumber(exchange.SlotsUsed) or 0) > 0 and os.clock() - (Work.asked or -60) > every then
                Work.asked = os.clock()
                Work.invoke("Exchange/Refresh")
            end
            return true
        elseif exchange and not exchange.Paused and os.clock() - (Work.asked or -60) > 10 then
            Work.asked = os.clock()
            Work.asleep = Work.asleep or os.clock()
            Work.invoke("Exchange/Refresh")
        end
        return false
    end
    -- Checks that selling and buying share. Returns a pause in seconds when it is not the time
    function Work.gate(owner)
        local exchange, data = Market.data()
        if not exchange or type(exchange.Offers) ~= "table" then
            owner.say("Waiting for the Exchange", "warn")
            return 3
        elseif (tonumber(data.level) or 0) < (tonumber(exchange.MinLevel) or 0) then
            owner.stop("The Exchange opens at level " .. tostring(exchange.MinLevel), "warn")
            return 0
        elseif data.tradeOk ~= true then
            owner.stop("This account cannot trade, so it cannot use the Exchange either", "warn")
            return 0
        elseif Work.busy then
            return 0.3
        elseif Work.blocked() then
            owner.say("Waiting for the trade to end", "muted")
            return 1
        elseif exchange.Paused then
            owner.say("The Exchange is paused by the game", "warn")
            return 10
        elseif not Work.ready(12) then
            local long = Work.asleep and os.clock() - Work.asleep > 30
            owner.say(long and "The Exchange is not available right now. Trying again" or "Opening the Exchange", long and "warn" or "muted")
            return 1
        end
    end

    function Market.say(text, tone)
        Market.status, Market.tone = text, tone or "good"
        ui.dirty = true
    end
    function Market.stop(text, tone)
        Market.on = false
        Market.token = Market.token + 1
        Market.say(text or "Off", tone or "muted")
    end
    function Market.data()
        local data = rawData()
        return type(data.exchange) == "table" and data.exchange or nil, data
    end
    -- Copies of an item that may be sold, lowest grade and level first
    function Market.units(item)
        local list, slot = {}, Game.inv and Game.inv.items[item.id]
        for _, unit in ipairs(slot and slot.units or {}) do
            if unit.market and not unit.locked and not (cfg.keepTop and Logic.top(item.kind, unit.grade, unit.shiny))
                and os.clock() - (Market.used[unit.id] or -60) > 15 then
                table.insert(list, unit)
            end
        end
        return list
    end
    function Market.free(item)
        if item.kind ~= "egg" then return #Market.units(item) end
        return item.market and Game.inv and Game.inv.items[item.id].free or 0
    end
    function Market.left()
        local total = 0
        for _, n in pairs(cfg.sell) do total = total + n end
        return total
    end
    -- The price service allows about one question per second
    function Market.guide(...)
        while os.clock() - Market.asked < 1.2 do task.wait(0.1) end
        Market.asked = os.clock()
        return Work.invoke("Exchange/Guide", ...)
    end
    function Market.book(key, grade, level)
        local ok, book = Market.guide(key, grade or 0, level or 0)
        return ok == true and type(book) == "table" and book or nil
    end
    -- Usual prices of everything that is owned, for the page
    function Market.preview()
        local keys, asked = {}, {}
        for _, item in ipairs(Game.catalog) do
            local unit = item.kind ~= "egg" and Market.units(item)[1]
            local key = unit and unit.market or item.market
            if key and Market.free(item) > 0 and not asked[key] and #keys < 50 then
                asked[key] = { item.id, unit and tostring(unit.grade) }
                table.insert(keys, key)
            end
        end
        if #keys == 0 then return end
        local ok, guide, more = Market.guide(keys)
        if ok ~= true or type(guide) ~= "table" then return end
        for key, info in pairs(asked) do
            local market = type(more) == "table" and type(more[key]) == "table" and more[key].Market or nil
            local quote = market and (market.ByGrade and market.ByGrade[info[2] or ""] or market.Item)
            Market.prices[info[1]] = tonumber(quote and quote.Price or guide[key])
        end
        ui.dirty = true
    end

    -- What is known about one item and grade. After half a day the market is a new one
    function Market.know(key, grade)
        local know = cfg.learn[key .. "#" .. tostring(grade or 0)]
        return know and os.time() - know.at < 43200 and know or nil
    end
    -- One lesson per price: copies that were listed before the last lesson say nothing new
    -- cheap = sold under the usual price: a falling price may recover slowly, but never above other sellers
    function Market.teach(mine, waited, sold, cheap)
        if cfg.sellMode ~= "smart" then return end
        local know = Market.know(mine.key, mine.grade)
        if know and mine.at < know.at then return end
        if cheap and not know then return end
        local new = Logic.learn(know, waited, sold)
        if cheap then new = { over = math.min(new.over, know.over + 0.01, Logic.START), quick = false } end
        new.at = os.time()
        cfg.learn[mine.key .. "#" .. tostring(mine.grade or 0)] = new
        return new.over - (know and know.over or Logic.START)
    end
    -- The server keeps the last sales, so the first price does not start from nothing
    function Market.recall()
        local ok, page = Work.invoke("Exchange/History")
        Market.past = {}
        for _, offer in ipairs(ok == true and type(page) == "table" and type(page.Offers) == "table" and page.Offers or {}) do
            local from, to, price = tonumber(offer.CreatedAtMs), tonumber(offer.ClosedAtMs), tonumber(offer.Price)
            if offer.Side == "sell" and offer.CloseReason == "filled" and from and to and price and workspace:GetServerTimeNow() - to / 1000 < 21600 then
                local past = Market.past[offer.ItemKey] or { count = 0, waited = 0, price = 0 }
                Market.past[offer.ItemKey] = past
                past.count, past.waited, past.price = past.count + 1, past.waited + math.max(0, (to - from) / 1000 - 20), past.price + price
            end
        end
    end
    -- Past sales count only when they were near the price of this grade
    function Market.first(key, usual)
        local past = Market.past and Market.past[key]
        if not past or past.count < 3 or not usual then return nil end
        local near = past.price / past.count / usual
        -- Under the usual price they went to waiting buyers, which does not make it a fast market
        return near >= 0.99 and near < 1.25 and { over = Logic.START, quick = past.waited / past.count <= 300 } or nil
    end

    -- Price for the next copy. When the cheapest offer is an own one it is no competitor:
    -- a slow item may go below it after a step down, a fast one may go above it
    function Market.quote(book, key, know, fee)
        for _, mine in pairs(cfg.offers) do
            if mine.key == key and mine.price == book.Ask and not mine.moving and cfg.sellMode == "smart" then
                local alone = table.clone(book)
                alone.Ask = nil
                local price, how = Logic.price(alone, "smart", know, fee, Market.left() >= 3)
                if how == "listed" and not (know and know.quick) then price = math.min(price, mine.price) end
                return price, how
            end
        end
        return Logic.price(book, cfg.sellMode, know, fee, Market.left() >= 3)
    end

    -- The summary of a batch: everything that is sold until the list is empty or a new one is started.
    -- A listing fee is paid when an offer is placed, the tax when a copy is sold
    function Market.batch(fresh)
        if fresh or type(cfg.batch.items) ~= "table" then
            cfg.batch = { at = os.time(), items = {} }
            for _, mine in pairs(cfg.offers) do Market.tally(mine.item, "fee", tonumber(mine.fee) or 0) end
        end
        return cfg.batch
    end
    function Market.tally(id, what, value)
        local items = Market.batch().items
        items[id] = items[id] or { sold = 0, gross = 0, tax = 0, fee = 0 }
        items[id][what] = math.max(0, items[id][what] + value)
    end
    function Market.count(mine, copies, gems)
        local exchange = Market.data()
        local gross, tax = Logic.split(mine.price, copies, gems, exchange and exchange.TaxBps)
        Market.tally(mine.item, "sold", copies)
        Market.tally(mine.item, "gross", gross)
        Market.tally(mine.item, "tax", tax)
        return tax
    end
    -- Totals, and one row per item: sold and total copies, gross, tax, fee and net
    function Market.totals(exchange)
        local all, rows, waiting = { sold = 0, total = 0, gross = 0, tax = 0, fee = 0, net = 0 }, {}, {}
        for _, offer in pairs(exchange and exchange.Offers or {}) do
            local mine = cfg.offers[offer.OfferId]
            if mine then waiting[mine.item] = (waiting[mine.item] or 0) + math.max(0, (tonumber(offer.Qty) or 1) - (mine.done or 0)) end
        end
        local items = type(cfg.batch.items) == "table" and cfg.batch.items or {}
        for index, item in ipairs(Game.catalog) do
            local own, left = items[item.id], (cfg.sell[item.id] or 0) + (waiting[item.id] or 0)
            if own or left > 0 then
                own = own or { sold = 0, gross = 0, tax = 0, fee = 0 }
                local row = { item = item, index = index, sold = own.sold, total = own.sold + left, gross = own.gross, tax = own.tax, fee = own.fee, net = own.gross - own.tax - own.fee }
                for key in pairs(all) do all[key] = all[key] + row[key] end
                table.insert(rows, row)
            end
        end
        table.sort(rows, function(a, b)
            if a.net ~= b.net then return a.net > b.net end
            return a.index < b.index
        end)
        return all, rows
    end
    -- What n copies bring after tax and listing fee, at the usual price
    function Market.expect(id, n, exchange)
        local item, price = Game.byId[id], Market.prices[id]
        if not item or not price or n < 1 then return 0 end
        local unit = item.kind ~= "egg" and Game.inv and Game.inv.items[id] and Game.inv.items[id].units[1]
        local key = unit and unit.market or item.market
        local info = key and Game.Exchange and Game.Exchange.Parse(key)
        local rate = info and exchange and exchange.Fees and exchange.Fees[info.FeeClass]
        return math.max(0, price * n * (1 - (exchange and tonumber(exchange.TaxBps) or 1000) / 10000) - (rate and rate.Amount or 0) * n)
    end

    -- Finds the offer that belongs to the saved intent. Only a new offer with the same item and price counts
    function Market.adopt()
        local plan, exchange = cfg.placing, Market.data()
        for _, offer in pairs(plan and exchange and exchange.Offers or {}) do
            if offer.Side == "sell" and offer.ItemKey == plan.key and offer.Price == plan.price and not plan.known[offer.OfferId] then
                Market.batch()
                Market.tally(plan.item, "fee", tonumber(plan.fee) or 0)
                cfg.offers[offer.OfferId] = { item = plan.item, key = plan.key, price = plan.price, grade = plan.grade, level = plan.level, fee = plan.fee, how = plan.how, usual = plan.usual, at = os.time(), moves = cfg.moves[plan.item] or 0 }
                local left = (cfg.sell[plan.item] or 0) - plan.count
                cfg.sell[plan.item] = left > 0 and left or nil
                cfg.placing = nil
                save()
                Work.list(Market.log, { item = plan.item, text = (plan.how == "instant" and "Sent to the best buyer at " or "Listed at ") .. Logic.short(plan.price) .. (plan.count > 1 and " each, " .. plan.count .. "x" or ""), tone = "muted" })
                return true
            end
        end
        return false
    end
    -- True when no placed offer is open to doubt
    function Market.settle(seconds)
        local limit = os.clock() + seconds
        while cfg.placing and STATE.alive() do
            if Market.adopt() then return true end
            if os.clock() > limit then return false end
            task.wait(0.3)
        end
        return cfg.placing == nil
    end
    function Market.place(item, unit, count, key, price, how, fee, usual)
        local exchange = Market.data()
        local known = {}
        for _, offer in pairs(exchange.Offers) do known[offer.OfferId] = true end
        cfg.placing = {
            item = item.id, key = key, price = price, count = count, how = how, fee = fee, usual = usual,
            grade = unit and unit.grade or 0, level = unit and unit.rank or 0, known = known,
        }
        if not save() then
            cfg.placing = nil
            return Market.stop("Your executor cannot save files, so selling is off", "bad")
        end
        if unit then Market.used[unit.id] = os.clock() end
        Market.say("Placing " .. item.name)
        local before = Work.gems()
        local ok, answer = Work.invoke("Exchange/Place", { Side = "sell", ItemKey = key, Qty = count, Price = price, CopyId = unit and unit.id or nil })
        if ok == false then
            cfg.placing = nil -- a clear no: nothing was placed
            save()
            Market.held[item.id] = { os.clock() + 120, tostring(answer) }
            return Market.say(item.name .. ": " .. tostring(answer), "warn")
        end
        Work.left, Work.spentAt = before - fee, os.clock()
        if not Market.settle(20) then
            Market.stop("The last offer is not certain. Check the Exchange, then turn this on again", "warn")
        end
    end
    -- Collects Gems and returned items. Items of an expired or moved offer go back on the list
    function Market.claim(manual)
        local exchange = Market.data()
        -- A copy: collecting removes offers from the game's own list
        for _, offer in pairs(table.clone(exchange and exchange.Offers or {})) do
            local id, mine = offer.OfferId, cfg.offers[offer.OfferId]
            local boxes = (tonumber(offer.ItemsBox) or 0) + (tonumber(offer.GemsBox) or 0)
            if offer.Side == "sell" and offer.Status ~= "hold" and boxes > 0 and os.clock() - (Market.claimed[id] or -60) > 8 and (mine or manual) then
                Market.claimed[id] = os.clock()
                -- Read before collecting: the game changes the offer while it is collected
                local filled, closed, from = tonumber(offer.Filled) or 0, offer.Status == "closed", tonumber(offer.ActiveAtMs)
                local expired = offer.CloseReason == "expired"
                Work.run(2, function()
                    local ok, got = Work.invoke("Exchange/Collect", id)
                    if ok ~= true or type(got) ~= "table" then return end
                    local gems, items = tonumber(got.Gems) or 0, tonumber(got.Items) or 0
                    local item = mine and mine.item or Market.itemOf(offer.ItemKey)
                    if gems > 0 and filled == 0 then
                        -- Cancelled before it was on the market: this is the listing fee, not a sale
                        if mine then Market.tally(mine.item, "fee", -gems) end
                        Work.list(Market.log, { item = item, text = "Listing fee returned", gems = gems, tone = "muted" })
                    elseif gems > 0 then
                        Market.earned = Market.earned + gems
                        local copies = math.max(1, filled - (mine and mine.done or 0))
                        if mine then mine.done = filled end
                        Market.sold = Market.sold + copies
                        local text, tax = "Sold", mine and Market.count(mine, copies, gems) or nil
                        if mine then
                            cfg.moves[mine.item] = nil
                            -- Only a sale that happened while the script was watching has a known time
                            if closed and from and Market.open[id] and os.clock() - Market.watched < 60 then
                                local waited = math.max(0, Market.open[id] - from / 1000)
                                -- A waiting buyer takes a copy at once in any market. That teaches nothing
                                local step = mine.how ~= "instant" and Market.teach(mine, waited, true, mine.price < (mine.usual or 0) * 0.99) or nil
                                text = waited < 5 and "Sold at once" or "Sold in " .. (waited < 90 and math.floor(waited) .. "s" or math.floor(waited / 60 + 0.5) .. " min")
                                text = text .. (step and step ~= 0 and string.format(", next %+d%%", math.floor(step * 100 + (step > 0 and 0.5 or -0.5))) or "")
                            end
                            if mine.usual then
                                Market.paid, Market.worth = Market.paid + mine.price * copies, Market.worth + mine.usual * copies
                            end
                        end
                        Work.list(Market.log, { item = item, text = text, count = copies, tax = tax, gems = gems, tone = "good" })
                    end
                    if items > 0 then
                        if mine and (mine.moving or expired) then
                            cfg.sell[mine.item] = (cfg.sell[mine.item] or 0) + items
                            if mine.moving then cfg.moves[mine.item] = mine.moves + 1 end
                        else
                            Work.list(Market.log, { item = item, text = "Returned to your inventory, " .. items .. "x", tone = "muted" })
                        end
                    end
                    if closed then cfg.offers[id] = nil end
                    save()
                end)
            end
        end
    end
    function Market.itemOf(key)
        for _, item in ipairs(Game.catalog) do
            if item.market == key then return item.id end
        end
        local kind, name = tostring(key):match("^(%a+):([%w_]+)")
        return tostring(kind) .. ":" .. tostring(name)
    end
    -- Moves an offer to a lower price, one step at a time, while nobody buys it
    function Market.follow(active)
        local exchange = Market.data()
        for _, offer in pairs(exchange.Offers) do
            local mine = cfg.offers[offer.OfferId]
            local quantity = tonumber(offer.Qty) or 1
            local fee = mine and tonumber(mine.fee) and mine.fee / quantity or math.huge
            if mine and not mine.moving and offer.Status == "open" and (tonumber(offer.Filled) or 0) < quantity and active()
                and os.time() - mine.at >= Logic.patience(mine.price, fee) and os.clock() - (Market.checked[offer.OfferId] or -600) > 120 then
                Market.checked[offer.OfferId] = os.clock()
                local book = Market.book(mine.key, mine.grade, mine.level)
                local know = Market.know(mine.key, mine.grade)
                -- Another copy may have taught the lower price already
                local lower = know
                if book and not (know and mine.at < know.at) then
                    lower = Logic.lower(know, mine.price, amount(book.Recent) or amount(book.Guide), fee)
                end
                local price = book and Market.quote(book, mine.key, lower, fee)
                if price and active() and Logic.relist(mine, price, os.time(), fee, amount(book.Ask), Market.left() > 0) then
                    if lower ~= know then
                        lower.at = os.time()
                        cfg.learn[mine.key .. "#" .. tostring(mine.grade or 0)] = lower
                    end
                    mine.moving = true
                    save()
                    Work.run(2, function()
                        if Work.invoke("Exchange/Cancel", offer.OfferId) == false then
                            mine.moving = nil
                            save()
                        end
                    end)
                    return -- one at a time: the others wait for the new price to show what it does
                end
            end
        end
    end
    -- The next thing to sell. Items without an offer go first, so the slots hold different items.
    -- Within that the most valuable goes first: a slot is the scarce thing
    function Market.next(exchange)
        local open = {}
        for _, offer in pairs(exchange.Offers) do
            local mine = cfg.offers[offer.OfferId]
            if mine then open[mine.item] = true end
        end
        local order = {}
        for index, item in ipairs(Game.catalog) do
            if (cfg.sell[item.id] or 0) > 0 then table.insert(order, { item, Market.prices[item.id] or 0, index }) end
        end
        table.sort(order, function(a, b)
            if a[2] ~= b[2] then return a[2] > b[2] end
            return a[3] < b[3]
        end)
        for pass = 1, 2 do
            for _, entry in ipairs(order) do
                local item = entry[1]
                local held = Market.held[item.id]
                if (cfg.sell[item.id] or 0) > 0 and (open[item.id] == true) == (pass == 2) and not (held and os.clock() < held[1]) then
                    if Market.free(item) > 0 then return item end
                    Market.held[item.id] = { os.clock() + 20, "Equipped, locked, kept or gone" }
                end
            end
        end
        return nil
    end
    function Market.sell(active, exchange, data, item)
        local unit = item.kind ~= "egg" and Market.units(item)[1] or nil
        local key = unit and unit.market or item.market
        local info = key and Game.Exchange.Parse(key)
        local function hold(reason)
            Market.held[item.id] = { os.clock() + 120, reason }
            ui.dirty = true
        end
        if not info or not Game.Exchange.IsEnabled(info, exchange.Items, data.paidOk == true) then
            return hold("The Exchange does not take this item")
        end
        Market.say("Checking the price of " .. item.name)
        local book = Market.book(key, unit and unit.grade, unit and unit.rank)
        if not book then return hold("No price from the server") end
        local usual = amount(book.Recent) or amount(book.Guide)
        local know = Market.know(key, unit and unit.grade) or Market.first(key, usual)
        -- Gear and pets are single copies. Fighters go up to the game's limit per offer, as far as there are
        -- enough of them, because a slot is the scarce thing
        local count = 1
        if not unit then
            count = math.max(1, math.min(cfg.sell[item.id], Market.free(item), tonumber(exchange.GroupLimits and exchange.GroupLimits[info.Group]) or 1))
        end
        local rate = exchange.Fees and exchange.Fees[info.FeeClass]
        local price, how = Market.quote(book, key, know, rate and rate.Amount / (rate.PerUnit and 1 or count))
        if not price then return hold(how) end
        local net = Logic.net(price, count, exchange.TaxBps, rate)
        if not net or net <= 0 then return hold("The fee is higher than the price") end
        local fee = rate.Amount * (rate.PerUnit and count or 1)
        if (tonumber(data.gems) or 0) < fee then
            return Market.say("Needs " .. Logic.short(fee) .. " Gems for the listing fee", "warn")
        end
        if active() then
            Work.run(2.5, function() Market.place(item, unit, count, key, price, how, fee, usual) end)
        end
    end
    function Market.step(active)
        local pause = Work.gate(Market)
        if pause then
            return pause
        elseif not Market.settle(5) then
            -- A saved intent without an offer: the connection was lost before the server took it
            cfg.placing = nil
            save()
        end
        -- When an offer was last seen open tells how long it took to sell
        for _, offer in pairs(Market.data().Offers) do
            if offer.Status ~= "closed" then Market.open[offer.OfferId] = workspace:GetServerTimeNow() end
            if cfg.offers[offer.OfferId] then cfg.offers[offer.OfferId].filled = tonumber(offer.Filled) or 0 end
        end
        Market.claim()
        Market.watched = os.clock()
        if not active() then return 0 end
        local exchange, data = Market.data()
        if exchange.Paused or not exchange.Available then
            Market.say("The Exchange is paused by the game", "warn")
            return 10
        end
        if cfg.follow then Market.follow(active) end
        if not active() then return 0 end
        exchange, data = Market.data()
        local free, mine = (tonumber(exchange.SlotCap) or 0) - (tonumber(exchange.SlotsUsed) or 0), 0
        local there = {}
        for _, offer in pairs(exchange.Offers) do
            there[offer.OfferId] = true
            if cfg.offers[offer.OfferId] then mine = mine + 1 end
        end
        for id, own in pairs(cfg.offers) do -- claimed in the game's own window
            if not there[id] and os.time() - own.at > 60 then
                local copies = (own.filled or 0) - (own.done or 0)
                if copies > 0 then
                    Market.sold = Market.sold + copies
                    Market.count(own, copies, own.price * copies * (1 - (tonumber(exchange.TaxBps) or 1000) / 10000))
                end
                cfg.offers[id] = nil
                save()
            end
        end
        -- Selling would fill every slot again at once, so one is left for a buyer that needs it
        if Snipe.wantsSlot() and (tonumber(exchange.SlotCap) or 0) > 1 then free = free - 1 end
        local item = free > 0 and Market.next(exchange)
        if item then
            Market.sell(active, exchange, data, item)
            return 0.5
        elseif Market.left() == 0 and mine == 0 then
            local all = Market.totals(exchange)
            Market.batch().done = true
            save()
            notify("All Sold", all.sold .. " sold. " .. Logic.short(all.net) .. " Gems received after tax and fees.", 8)
            Market.stop("Done, everything was sold", "good")
            return 0
        end
        if mine > 0 then
            Market.say(mine .. (mine == 1 and " offer" or " offers") .. " on the market, waiting for buyers")
        elseif free <= 0 then
            Market.say("All Exchange slots are in use", "warn")
        else
            Market.say("Nothing can be sold right now. See the notes under Items to Sell", "warn")
        end
        return 4
    end
    function Market.start()
        Market.token = Market.token + 1
        Market.on = true
        Market.held = {}
        Market.batch(cfg.batch.done)
        save()
        local token = Market.token
        local function active() return Market.on and Market.token == token and STATE.alive() end
        Market.say("Starting")
        STATE.spawn(function()
            while Market.running and STATE.alive() do task.wait(0.1) end
            Market.running = true
            Market.open, Market.watched = {}, -600
            pcall(Market.recall)
            if active() and next(Market.prices) == nil then pcall(Market.preview) end
            while active() do
                local ok, pause = pcall(Market.step, active)
                if not ok then
                    warn("[QBX] exchange: " .. tostring(pause))
                    Market.stop("Stopped by an error. Turn it on to try again", "bad")
                end
                Work.pause(active, ok and pause or 1)
            end
            Market.running = false
        end)
    end

    -- =========================================================================
    -- Snipe: buys chosen items for Gems
    -- =========================================================================
    -- The Exchange gives a cheap item to the highest waiting buyer before it is ever shown as an
    -- offer. So the lowest price comes from being that buyer, just above the others. How much that may
    -- cost is decided by Logic.snipe, from the usual price and how long this item is already wanted.
    function Snipe.say(text, tone)
        Snipe.status, Snipe.tone = text, tone or "good"
        ui.dirty = true
    end
    -- Waiting offers hold Gems, so turning off also takes them back
    function Snipe.stop(text, tone)
        Snipe.on = false
        Snipe.token = Snipe.token + 1
        Snipe.say(text or "Off", tone or "muted")
        if next(cfg.bids) then Snipe.clear(text, tone) end
    end
    function Snipe.note(id, text, tone)
        Snipe.notes[id] = { text, tone or "muted" }
        ui.dirty = true
    end
    function Snipe.left()
        local total = 0
        for _, target in pairs(cfg.snipe) do total = total + target.want end
        return total
    end
    -- Seconds since the search for this item began. Every bought copy starts a new search
    function Snipe.waited(id)
        return Snipe.since[id] and os.clock() - Snipe.since[id] or 0
    end
    -- True while a target could be bought but has no offer yet
    function Snipe.wantsSlot()
        if not Snipe.on or next(cfg.bids) or cfg.bidding then return false end
        for id in pairs(cfg.snipe) do
            if os.clock() - (Snipe.stuck[id] or -600) > 120 then return true end
        end
        return false
    end
    function Snipe.adopt()
        local plan, exchange = cfg.bidding, Market.data()
        for _, offer in pairs(plan and exchange and exchange.Offers or {}) do
            if offer.Side == "buy" and offer.ItemKey == plan.key and offer.Price == plan.price and not plan.known[offer.OfferId] then
                cfg.bids[offer.OfferId] = { item = plan.item, key = plan.key, price = plan.price, count = plan.count, grade = plan.grade, how = plan.how, at = os.time(), got = 0 }
                cfg.bidding = nil
                save()
                return true
            end
        end
        return false
    end
    function Snipe.settle(seconds)
        local limit = os.clock() + seconds
        while cfg.bidding and STATE.alive() do
            if Snipe.adopt() then return true end
            if os.clock() > limit then return false end
            task.wait(0.3)
        end
        return cfg.bidding == nil
    end
    function Snipe.place(item, target, count, key, price, how)
        local exchange, known = Market.data(), {}
        for _, offer in pairs(exchange.Offers) do known[offer.OfferId] = true end
        cfg.bidding = { item = item.id, key = key, price = price, count = count, grade = target.grade, how = how, known = known }
        if not save() then
            cfg.bidding = nil
            return Snipe.stop("Your executor cannot save files, so buying is off", "bad")
        end
        local order = { Side = "buy", ItemKey = key, Qty = count, Price = price }
        if item.kind ~= "egg" then order.MinGrade, order.MinLevel = target.grade, 0 end
        local before = Work.gems()
        local ok, answer = Work.invoke("Exchange/Place", order)
        if ok ~= false then Work.left, Work.spentAt = before - price * count, os.clock() end
        if ok == false then
            cfg.bidding = nil -- a clear no: nothing was placed
            save()
            Snipe.held[item.id] = os.clock() + 30
            return Snipe.note(item.id, tostring(answer), "warn")
        end
        if Snipe.settle(20) then
            Snipe.note(item.id, how == "take" and "Buying at " .. Logic.short(price) or "Buy offer placed", "good")
        else
            Snipe.stop("The last buy offer is not certain. Check the Exchange, then turn this on again", "warn")
        end
    end
    -- Bought items leave the wish list here and nowhere else, by the server's own fill counter
    function Snipe.count(mine, n)
        local target = cfg.snipe[mine.item]
        mine.got = mine.got + n
        Snipe.since[mine.item] = nil
        if target then
            target.want = target.want - n
            if target.want <= 0 then cfg.snipe[mine.item] = nil end
        end
        save()
        Snipe.bought = Snipe.bought + n
        Snipe.spent = Snipe.spent + mine.price * n
        Work.list(Snipe.log, { item = mine.item, text = n > 1 and "Bought " .. n .. "x" or "Bought", gems = mine.price * n })
        notify("Item Bought", n .. "x " .. nameOf(mine.item) .. " for " .. Logic.short(mine.price) .. " Gems" .. (n > 1 and " each." or "."), 6)
    end
    -- Counts what was bought, then collects items and Gems of our own offers
    function Snipe.sync()
        local exchange, there = Market.data(), {}
        if not exchange or type(exchange.Offers) ~= "table" or exchange.Loading then return end
        for _, offer in pairs(table.clone(exchange.Offers)) do
            local id = offer.OfferId
            local mine = cfg.bids[id]
            there[id] = true
            if mine and offer.Side == "buy" then
                local filled = tonumber(offer.Filled) or 0
                local items, gems = tonumber(offer.ItemsBox) or 0, tonumber(offer.GemsBox) or 0
                if filled > mine.got then Snipe.count(mine, filled - mine.got) end
                local closed = offer.Status == "closed"
                if closed and not mine.final then
                    mine.final = true
                    save()
                end
                if offer.Status ~= "hold" and items + gems > 0 and os.clock() - (Snipe.claimed[id] or -60) > 8 then
                    Snipe.claimed[id] = os.clock()
                    Work.run(2, function()
                        local ok, got = Work.invoke("Exchange/Collect", id)
                        if ok ~= true or type(got) ~= "table" then return end
                        -- More Gems than the unfilled part: the seller asked less than we offered
                        local extra = (tonumber(got.Gems) or 0) - (closed and (mine.count - filled) * mine.price or 0)
                        if extra > 0 and filled > 0 then
                            Snipe.spent = Snipe.spent - extra
                            Work.list(Snipe.log, { item = mine.item, text = "Cheaper than offered", gems = -extra })
                        end
                        if closed then
                            cfg.bids[id] = nil
                            save()
                        end
                    end)
                elseif closed and items + gems == 0 then
                    cfg.bids[id] = nil
                    save()
                end
            end
        end
        for id, mine in pairs(table.clone(cfg.bids)) do
            if there[id] then
                Snipe.missing[id] = nil
            else
                Snipe.missing[id] = Snipe.missing[id] or os.clock()
                if os.clock() - Snipe.missing[id] > 15 then
                    cfg.bids[id] = nil
                    local target = cfg.snipe[mine.item]
                    if not mine.final and target then
                        -- Closed elsewhere. It may have been bought, and buying twice is worse than buying less
                        target.want = target.want - (mine.count - mine.got)
                        if target.want <= 0 then cfg.snipe[mine.item] = nil end
                        notify("Check Your Inventory", "The buy offer for " .. nameOf(mine.item) .. " was closed outside this script, so it was taken off the list.", 8)
                    end
                    save()
                end
            end
        end
    end
    function Snipe.cancel(id)
        if os.clock() - (Snipe.dropped[id] or -60) < 10 then return end
        Snipe.dropped[id] = os.clock()
        Work.run(1, function() Work.invoke("Exchange/Cancel", id) end)
    end
    -- Takes every waiting offer back
    function Snipe.clear(text, tone)
        if Snipe.clearing then return end
        Snipe.clearing = true
        STATE.spawn(function()
            while Snipe.running and STATE.alive() do task.wait(0.1) end
            local limit = os.clock() + 60
            while next(cfg.bids) and STATE.alive() and os.clock() < limit do
                Snipe.say("Taking your Gems back", "warn")
                local ok, err = pcall(function()
                    if not Work.ready(12) then return end
                    Snipe.sync()
                    for id, mine in pairs(table.clone(cfg.bids)) do
                        if not mine.final then Snipe.cancel(id) end
                    end
                end)
                if not ok then warn("[QBX] snipe: " .. tostring(err)) end
                task.wait(0.5)
            end
            Snipe.clearing = false
            if next(cfg.bids) then
                Snipe.say("A buy offer is still open. Use Take Gems Back", "bad")
            else
                Snipe.say(text or "Off", tone or "muted")
            end
        end)
    end
    -- Usual prices of up to 50 items at once
    function Snipe.ask(keys)
        local ok, guide, more = Market.guide(keys)
        for _, key in ipairs(ok == true and type(guide) == "table" and keys or {}) do
            local market = type(more) == "table" and type(more[key]) == "table" and more[key].Market
            local recent = tonumber(market and market.Item and market.Item.Price)
            Snipe.usual[key] = Logic.usual({ Recent = recent, Guide = tonumber(guide[key]) })
        end
        ui.dirty = true
    end
    function Snipe.look(item, target, age)
        local seen = Snipe.books[item.id]
        if seen and seen.grade == target.grade and os.clock() - seen.at < age then return seen.book end
        local book = item.buy and Market.book(item.buy, target.grade, 0)
        if book then
            -- Without sales of exactly this grade, the price of the plain item counts
            if not Logic.usual(book) then
                if not Snipe.usual[item.buy] then Snipe.ask({ item.buy }) end
                book.Guide = Snipe.usual[item.buy]
            end
            Snipe.books[item.id] = { at = os.clock(), grade = target.grade, book = book }
            ui.dirty = true
        end
        return book
    end
    -- Keeps our waiting offers right: first in line, inside the limit, and still wanted
    function Snipe.manage(active)
        for id, mine in pairs(table.clone(cfg.bids)) do
            local target, item = cfg.snipe[mine.item], Game.byId[mine.item]
            if not active() then return end
            if not mine.final then
                if not target or not item or target.grade ~= mine.grade or target.want < mine.count - mine.got then
                    Snipe.cancel(id)
                else
                    local book = Snipe.look(item, target, 10)
                    if book and mine.how == "bid" then
                        local ahead = (tonumber(book.Bid) or 0) > mine.price
                        Snipe.note(mine.item, not ahead and "First in line. The next seller sells to you"
                            or Logic.ceiling(Snipe.waited(mine.item)) < Logic.HIGH and "The top buyer offers " .. Logic.short(book.Bid) .. ". Going up step by step"
                            or "Others pay more than the usual price. Waiting for a cheaper seller", ahead and "warn" or "good")
                    end
                    Snipe.since[mine.item] = Snipe.since[mine.item] or os.clock()
                    if book and active() and Logic.rebid(mine, book, Snipe.waited(mine.item), os.time()) then
                        Snipe.note(mine.item, mine.how == "take" and "Somebody was faster. Looking again" or "The market moved. Changing the offer", "warn")
                        Snipe.cancel(id)
                    end
                end
            end
        end
    end
    function Snipe.next()
        local busy, list = {}, {}
        for _, mine in pairs(cfg.bids) do busy[mine.item] = true end
        for _, item in ipairs(Game.catalog) do
            if cfg.snipe[item.id] and not busy[item.id] and os.clock() > (Snipe.held[item.id] or 0) then table.insert(list, item) end
        end
        Snipe.turn = Snipe.turn + 1
        return list[(Snipe.turn - 1) % math.max(1, #list) + 1]
    end
    function Snipe.try(active, exchange, data, item)
        local target, key = cfg.snipe[item.id], item.buy
        local info = key and Game.Exchange.Parse(key)
        local function hold(seconds, text, tone)
            Snipe.held[item.id] = os.clock() + seconds
            if seconds >= 15 then Snipe.stuck[item.id] = os.clock() end -- cannot be bought for now
            Snipe.note(item.id, text, tone or "warn")
        end
        if not info or not Game.Exchange.IsEnabled(info, exchange.Items, data.paidOk == true) then
            return hold(120, "The Exchange does not take this item")
        end
        if (cfg.sell[item.id] or 0) > 0 then return hold(15, "Also on your Items to Sell list. Remove it there first") end
        for _, offer in pairs(exchange.Offers) do
            if offer.Side == "sell" and offer.ItemKey == key then return hold(15, "You are selling this item yourself") end
        end
        local limit = exchange.Limits and exchange.Limits[info.Group]
        local room = limit and limit.Limit - limit.Used or exchange.GroupLimits and exchange.GroupLimits[info.Group] or 1
        if room <= 0 then
            return hold(15, "The game allows " .. limit.Limit .. " every " .. tostring(exchange.LimitHours) .. " hours. Waiting")
        end
        local book = Snipe.look(item, target, 1)
        if not book then return hold(10, "No price from the server") end
        Snipe.since[item.id] = Snipe.since[item.id] or os.clock()
        local price, how = Logic.snipe(book, Snipe.waited(item.id))
        if not price then return hold(2, how, "muted") end
        local use = Work.gems() - cfg.snipeKeep
        local count = math.min(how == "take" and 1 or target.want, room, math.floor(use / price))
        if count < 1 then
            return hold(15, "Needs " .. Logic.short(price) .. " Gems, " .. Logic.short(math.max(0, use)) .. " can be used")
        end
        if active() then
            Work.run(2.5, function()
                if active() and cfg.snipe[item.id] == target and Work.gems() - price * count >= cfg.snipeKeep then Snipe.place(item, target, count, key, price, how) end
            end)
        end
    end
    function Snipe.step(active)
        local pause = Work.gate(Snipe)
        if pause then return pause end
        if not Snipe.settle(5) then
            cfg.bidding = nil -- the connection was lost before the server took it
            save()
        end
        Snipe.sync()
        if not active() then return 0 end
        local exchange, data = Market.data()
        if exchange.Paused or not exchange.Available then
            Snipe.say("The Exchange is paused by the game", "warn")
            return 10
        end
        Snipe.manage(active)
        if not active() then return 0 end
        exchange, data = Market.data()
        local open = 0
        for _ in pairs(cfg.bids) do open = open + 1 end
        if Snipe.left() == 0 and open == 0 then
            if Snipe.bought == Snipe.before then -- the targets were removed by hand
                Snipe.stop("Stopped, no targets left")
                return 0
            end
            notify("All Bought", "Every item on your Snipe list was bought.", 6)
            Snipe.stop("Done, everything was bought", "good")
            return 0
        end
        local free = (tonumber(exchange.SlotCap) or 0) - (tonumber(exchange.SlotsUsed) or 0)
        local item = free > 0 and Snipe.next()
        if open > 0 then
            Snipe.say(open .. (open == 1 and " buy offer" or " buy offers") .. " on the Exchange")
        elseif free <= 0 then
            Snipe.say("No free Exchange slot for the buy offer", "warn")
        else
            Snipe.say("Placing a buy offer")
        end
        if item then Snipe.try(active, exchange, data, item) end
        return item and 0.3 or 1.5
    end
    function Snipe.start()
        Snipe.token = Snipe.token + 1
        Snipe.on = true
        Snipe.held, Snipe.notes, Snipe.since = {}, {}, {}
        Snipe.stuck = {}
        Snipe.before = Snipe.bought
        local token = Snipe.token
        local function active() return Snipe.on and Snipe.token == token and STATE.alive() end
        Snipe.say("Starting")
        STATE.spawn(function()
            while (Snipe.running or Snipe.clearing) and STATE.alive() do task.wait(0.1) end
            Snipe.running = true
            while active() do
                local ok, pause = pcall(Snipe.step, active)
                if not ok then
                    warn("[QBX] snipe: " .. tostring(pause))
                    Snipe.stop("Stopped by an error. Turn it on to try again", "bad")
                end
                Work.pause(active, ok and pause or 1)
            end
            Snipe.running = false
            -- Turned off while an offer was on its way
            if not Snipe.on and next(cfg.bids) then Snipe.clear() end
        end)
    end
    -- Usual prices of every item that can be chosen, 50 per question
    function Snipe.preview()
        local keys = {}
        for index, item in ipairs(Game.catalog) do
            if item.buy then table.insert(keys, item.buy) end
            if #keys == 50 or index == #Game.catalog and #keys > 0 then
                Snipe.ask(keys)
                keys = {}
            end
        end
        ui.dirty = true
    end

    function Gacha.say(text, tone)
        Gacha.status, Gacha.tone = text, tone or "good"
        ui.dirty = true
    end
    function Gacha.stop(text, tone)
        Gacha.on = false
        Gacha.token = Gacha.token + 1
        Gacha.say(text or "Off", tone or "muted")
    end
    -- Costs from the game itself, and the first live limited banner
    function Gacha.look()
        local data = rawData()
        local costs, banner = {}, nil
        local okNow, now = safe(function() return Game.Banner.Now() end)
        for _, entry in pairs(Game.Defs.Banners or {}) do
            local ok, isLive = safe(Game.Defs.BannerLive, entry, okNow and now or os.time())
            if ok and isLive and not banner then banner = entry end
        end
        local ok, cost = safe(Game.Defs.SummonCost, data, Logic.STANDARD)
        costs.standard = ok and tonumber(cost) or nil
        if banner then
            ok, cost = safe(Game.Defs.SummonCost, data, Logic.LIMITED, nil, nil, banner)
            costs.limited = ok and tonumber(cost) or nil
        end
        local gems = Work.gems()
        Gacha.costs, Gacha.banner, Gacha.gems = costs, banner, gems
        return costs, banner, gems
    end
    function Gacha.count(results)
        local found = {}
        for _, pull in ipairs(type(results) == "table" and results or {}) do
            local key = type(pull) == "table" and pull.key
            local ok, rarity = safe(Game.Defs.RarityOf, key)
            local name = key and ok and rarity and rarity.name
            if name == "Secret" or name == "Divine" then found[key] = { name, (found[key] and found[key][2] or 0) + 1 } end
        end
        for key, info in pairs(found) do
            local item = nil
            for _, entry in ipairs(Game.catalog) do
                if entry.char == key then item = entry.id end
            end
            Gacha.best = Gacha.best + info[2]
            Work.list(Gacha.log, { item = item, name = nice(Game.Defs.Chars[key] and Game.Defs.Chars[key].name or key), text = info[1] .. (info[2] > 1 and ", " .. info[2] .. "x" or ""), tone = "good" })
            notify(info[1] .. " Fighter", "You summoned " .. nice(Game.Defs.Chars[key] and Game.Defs.Chars[key].name or key) .. ".", 6)
        end
    end
    function Gacha.step(active)
        if Work.busy then
            return 0.3
        elseif Work.blocked() then
            Gacha.say("Waiting for the trade to end", "muted")
            return 1
        end
        local costs, banner, gems = Gacha.look()
        if not costs.standard then
            Gacha.stop("The summon price could not be read", "bad")
            return 0
        end
        local pick = Logic.summon(cfg.summonMode, gems, cfg.keepGems, costs, Gacha.turn)
        if not pick then
            if cfg.summonMode == "limited" and not costs.limited then
                Gacha.say("No limited banner is live now", "warn")
            else
                Gacha.say("Waiting for Gems, " .. Logic.short(cfg.keepGems) .. " are kept", "warn")
            end
            return 4
        end
        local pulls, cost = pick == "limited" and Logic.LIMITED or Logic.STANDARD, costs[pick]
        local featured = nil
        if pick == "standard" then
            local ok, key = safe(function() return Game.Banner.FeaturedNow() end)
            featured = ok and key or nil
        end
        Gacha.say((pick == "limited" and "Limited x10" or "Standard x50") .. ", " .. Logic.short(math.max(0, gems - cfg.keepGems)) .. " Gems left to use")
        local wait = 1
        Work.run(0.8, function()
            if not active() or Work.gems() - cost < cfg.keepGems then return end
            Work.spend(cost)
            local reply = Work.invoke("Roll", pulls, pick == "limited" and banner.id or nil, nil, featured, "normal")
            if type(reply) == "table" and reply.ok then
                Gacha.fails = 0
                Gacha.turn = Gacha.turn + 1
                Gacha.pulls = Gacha.pulls + pulls
                Gacha.spent = Gacha.spent + cost
                Gacha.count(reply.results)
                return
            end
            Gacha.fails = Gacha.fails + 1
            local message = type(reply) == "table" and tostring(reply.msg or "The server said no") or "No answer from the server"
            wait = 5
            if Gacha.fails >= 3 then
                Gacha.stop("Stopped: " .. message, "warn")
            else
                Gacha.say(message, "warn")
            end
        end)
        return wait + (pulls == Logic.STANDARD and 1 or 0)
    end
    function Gacha.start()
        Gacha.token = Gacha.token + 1
        Gacha.on = true
        Gacha.fails = 0
        local token = Gacha.token
        local function active() return Gacha.on and Gacha.token == token and STATE.alive() end
        Gacha.say("Starting")
        STATE.spawn(function()
            while Gacha.running and STATE.alive() do task.wait(0.1) end
            Gacha.running = true
            while active() do
                local ok, pause = pcall(Gacha.step, active)
                if not ok then
                    warn("[QBX] summon: " .. tostring(pause))
                    Gacha.stop("Stopped by an error. Turn it on to try again", "bad")
                end
                Work.pause(active, ok and pause or 1)
            end
            Gacha.running = false
        end)
    end

    -- =========================================================================
    -- Receive: accept and ready. This side never adds an item.
    -- =========================================================================
    local function indexOf(list, name)
        name = string.lower(name)
        for index, value in ipairs(list) do
            if string.lower(value) == name then return index end
        end
        return nil
    end
    local function allowed(userId)
        local player = Players:GetPlayerByUserId(userId)
        return player ~= nil and (anyone or indexOf(cfg.from, player.Name) ~= nil), player
    end
    local function receiveStep()
        local now = os.clock()
        for userId, expires in pairs(requests) do
            local ok, player = allowed(userId)
            if now > expires then
                requests[userId] = nil
            elseif not live() and player then
                -- While sending, only a crossing request from the same player is accepted, and only by one side
                local crossing = ask and ask.id == userId and LocalPlayer.UserId < userId
                if ok and cfg.autoAccept and (not sending or crossing) then
                    requests[userId] = nil
                    if crossing then ask = nil end
                    receiveStatus = "Accepting @" .. player.Name
                    local done, message = call("yes", userId)
                    if not done then
                        log("failed", userId, player.Name, "Their request could not be accepted: " .. message)
                    end
                    task.wait(0.5)
                    return
                elseif not ok and cfg.declineOthers then
                    requests[userId] = nil
                    call("no", userId)
                    log("declined", userId, player.Name, "You declined, this player is not on your list")
                    return
                end
            end
        end
        local trade = session
        if not trade or trade.role ~= "receive" then
            receiveStatus = cfg.autoAccept and "Waiting for a request" or "Off"
            return
        end
        if trade.ended then
            if not trade.counted then
                trade.counted = true
                local counts, total = countOffer(trade.view.them)
                if trade.ended == "done" then
                    stats.got = stats.got + total
                    stats.trades = stats.trades + 1
                    log("got", trade.partnerId, trade.partner, "Received " .. itemsText(total) .. ", trade completed", counts)
                    refresh()
                else
                    log("cancelled", trade.partnerId, trade.partner, trade.message or "The trade ended without items")
                end
            end
            receiveStatus = cfg.autoAccept and "Waiting for a request" or "Off"
            return
        end
        local view, quiet = trade.view, now - trade.changedAt
        local mine, theirs = offerKey(view.you) ~= "", offerKey(view.them) ~= ""
        if not allowed(trade.partnerId) then
            receiveStatus = "This player is not on your list. The trade is left to you."
        elseif not cfg.autoReady then
            receiveStatus = "Trade open. Press Ready yourself."
        elseif mine then
            receiveStatus = "You added items, so Ready is left to you"
        elseif not theirs then
            receiveStatus = "Waiting for items from @" .. trade.partner
            if cfg.autoAccept and now - trade.openedAt > 60 then
                call("cancel")
                task.wait(1)
            end
        elseif view.youReady then
            receiveStatus = "Ready, finishing with @" .. trade.partner
        elseif quiet > 0.6 and (view.themReady or quiet > 4) and now - (trade.pressed or 0) > 1.5 then
            trade.pressed = now
            receiveStatus = "Getting ready"
            call("ready", true)
        end
    end

    -- =========================================================================
    -- HUD
    -- =========================================================================
    local Kit, Shell = HUD.window(STATE, UI, {
        guiName = "QBX_APLTrade_HUD",
        version = "APL Trade " .. MODULE_VERSION,
        barIcon = "trade",
        dense = true,
        closeText = "Sending and auto accept stop, and the window closes. Use the minus button to hide the window instead.",
    })
    Shell.profile(LocalPlayer)
    local TONES = { Divine = "accent", Secret = "bad" }

    -- Item icon in a rounded frame with a rarity edge
    local function itemIcon(parent, item, size)
        local badge = Kit.make("Frame", { Size = UDim2.fromOffset(size, size), BackgroundColor3 = Kit.color("raised") }, parent)
        Kit.corner(badge, size < 30 and 7 or 9)
        Kit.stroke(badge, TONES[item.rarity], 0.45)
        if not item.icon then
            Kit.icon(badge, "package", 18, "muted", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
            return badge
        end
        local inset = item.face and 2 or size < 30 and 4 or 6
        local image = Kit.make("ImageLabel", {
            BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.new(1, -inset, 1, -inset), ScaleType = Enum.ScaleType.Fit, Image = item.icon,
        }, badge)
        if item.face then
            image.ImageRectOffset = Vector2.new(item.face[1], item.face[2])
            image.ImageRectSize = Vector2.new(item.face[3], item.face[3])
            Kit.corner(image, size < 30 and 6 or 8)
        end
        return badge
    end
    ui.itemIcon = itemIcon
    -- Checker row: icon, name with rarity, amount on the right. Returns set(slot), row
    local function itemRow(parent, item)
        local row = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 40), BackgroundTransparency = 1 }, parent)
        itemIcon(row, item, 40)
        local name = Kit.label(row, item.name, 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(52, 1), Size = UDim2.new(1, -152, 0, 19) })
        Kit.label(row, item.rarity, 13, TONES[item.rarity], nil, { Position = UDim2.fromOffset(52, 21), Size = UDim2.new(1, -152, 0, 17) })
        local right = { AnchorPoint = Vector2.new(1, 0), TextXAlignment = Enum.TextXAlignment.Right }
        local amount = Kit.label(row, "x0", 18, "text", Enum.FontWeight.Bold, right)
        local locked = Kit.label(row, "", 13, "muted", nil, right)
        return function(slot)
            local held, some = slot.total - slot.free, slot.total > 0
            Kit.set(amount, "Text", "x" .. slot.total)
            Kit.set(amount, "TextColor3", Kit.color(some and "text" or "faint"))
            Kit.set(name, "TextColor3", Kit.color(some and "text" or "muted"))
            Kit.set(amount, "Position", UDim2.new(1, 0, 0, held > 0 and 0 or 9))
            Kit.set(amount, "Size", UDim2.fromOffset(92, 22))
            Kit.set(locked, "Position", UDim2.new(1, 0, 0, 22))
            Kit.set(locked, "Size", UDim2.fromOffset(92, 16))
            Kit.set(locked, "Text", held > 0 and held .. " locked" or "")
        end, row
    end

    -- Page 1: Checker
    local checkPage = Shell.page("checker", "Checker", "layers")
    local tileDefs = {}
    for _, rarity in ipairs({ "Divine", "Secret" }) do
        for _, group in ipairs(GROUPS) do
            table.insert(tileDefs, { rarity .. group.id, rarity .. " " .. group.short, TONES[rarity] })
        end
    end
    local setTotal = Kit.tiles(checkPage, tileDefs, 3)
    Kit.segment(checkPage, nil, nil, { { value = true, label = "Owned Only" }, { value = false, label = "Show All" } }, cfg.ownedOnly, function(value)
        cfg.ownedOnly = value
        save()
        ui.dirty = true
    end)
    local checkCards = {}
    for _, group in ipairs(GROUPS) do
        local card = Kit.card(checkPage, group.title, group.icon)
        checkCards[group.id] = { card = card, empty = Kit.label(card.body, "Reading your inventory...", 14, "muted"), rows = {} }
    end

    -- Page 2: Send
    local sendPage = Shell.page("send", "Send", "send")
    local sendSwitch
    sendSwitch = Kit.feature(sendPage, "Auto Send", "send", false, function(on)
        if not on then
            return stopSending("Off")
        end
        sendSwitch:Set(false, false)
        if Orders.on then
            return notify("Orders Are On", "Turn off Auto Delivery on the Orders page first.", 5)
        elseif cfg.target == "" then
            return notify("No Player Chosen", "Choose the player who receives the items first.", 5)
        elseif planLeft() == 0 then
            return notify("Nothing to Send", "Set the amounts in the Items card first.", 5)
        end
        Shell.confirm("Send " .. planLeft() .. " items to @" .. cfg.target .. "?", "Check the username. A finished trade cannot be undone.", "Start Sending", function() startSending() end)
    end)
    local setSendTile = Kit.tiles(sendPage, { { "left", "Left to Send" }, { "sent", "Sent", "good" }, { "trades", "Trades Done" } })

    local reviewCard = Kit.card(sendPage, "Check the Last Trade", "shield")
    local reviewText = Kit.paragraph(reviewCard.body, "", 14, "warn")
    Kit.buttons(reviewCard.body, {
        { "It Was Sent", "check", function() credit() end },
        { "It Was Not Sent", "undo", function()
            if cfg.pending then
                log("cancelled", cfg.pending.userId, cfg.pending.name, "You marked this trade as not sent")
            end
            forgetPending()
        end },
    })
    reviewCard.frame.Visible = false

    local function cleanName(text)
        local name = tostring(text):gsub("^%s*@?", ""):gsub("%s+$", "")
        if not name:match("^[%w_]+$") or #name < 3 or #name > 20 then
            return nil, "Not a username: " .. name
        elseif string.lower(name) == string.lower(LocalPlayer.Name) then
            return nil, "That is this account."
        end
        local here = findPlayer(name)
        return here and here.Name or name
    end
    -- Chips of the players in this server plus chosen names that are not here
    local function playerChips(slot, card, chosen, isOn, onClick)
        if slot.holder then slot.holder:Destroy() end
        slot.holder = nil
        local options, seen = {}, {}
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer then
                seen[string.lower(player.Name)] = true
                local shown = player.DisplayName ~= player.Name and player.Name .. " (" .. player.DisplayName .. ")" or player.Name
                table.insert(options, { value = player.Name, label = shown })
            end
        end
        table.sort(options, function(a, b) return string.lower(a.value) < string.lower(b.value) end)
        for _, name in ipairs(chosen) do
            if name ~= "" and not seen[string.lower(name)] then
                table.insert(options, 1, { value = name, label = name .. " (not here)" })
            end
        end
        slot.empty.Visible = #options == 0
        if #options > 0 then
            local _, holder = Kit.chips(card.body, options, isOn, onClick)
            slot.holder = holder
        end
    end

    local targetCard = Kit.card(sendPage, "Send To", "user")
    local targetSlot = {}
    local function setTarget(name)
        if sending then
            return notify("Sending Is On", "Turn off Auto Send before you change the player.", 5)
        end
        cfg.target = name
        save()
        ui.lists = true
    end
    local targetField
    targetField = Kit.input(targetCard.body, "Username", "Type the @username, or tap a player below. One player at a time.", "", "Username", function(text)
        targetField.Text = ""
        if text:match("^%s*$") then return end
        local name, problem = cleanName(text)
        if name then setTarget(name) else notify("Not Added", problem, 5) end
    end)
    targetSlot.empty = Kit.label(targetCard.body, "No other player is here yet. You can still type the username.", 14, "muted")

    local itemsCard = Kit.card(sendPage, "Items", "package")
    Kit.paragraph(itemsCard.body, "Equipped items are never sent. Copies with the lowest grade and level go first.", 14, "muted")
    local function freeOf(id)
        local slot = Game.inv and Game.inv.items[id]
        return slot and slot.free or 0
    end
    local function setAmount(id, amount)
        if sending then
            return notify("Sending Is On", "Turn off Auto Send or Auto Delivery before you change the amounts.", 5)
        end
        amount = math.clamp(math.floor(tonumber(amount) or 0), 0, freeOf(id))
        cfg.plan[id] = amount > 0 and amount or nil
        save()
        ui.dirty = true
    end
    -- All or Clear for one category
    local function fillGroup(kind, on)
        if sending then
            return notify("Sending Is On", "Turn off Auto Send before you change the amounts.", 5)
        end
        for _, item in ipairs(Game.catalog) do
            if item.kind == kind then
                local free = on and freeOf(item.id) or 0
                cfg.plan[item.id] = free > 0 and free or nil
            end
        end
        save()
        ui.dirty = true
    end
    -- One folder per category with an amount for every item, used by the Send and the Exchange page.
    -- source: plan, free(id), set(id, amount), fill(kind, on), note(item, free), empty
    local function amountFolders(parent, source)
        local folders = {}
        for _, group in ipairs(GROUPS) do
            local folder = { rows = {} }
            folder.view = Kit.folder(parent, group.title, nil, function(body)
                folder.buttons = Kit.buttons(body, {
                    { "All " .. group.short, "check", function() source.fill(group.id, true) end },
                    { "Clear " .. group.short, "close", function() source.fill(group.id, false) end },
                })
                folder.empty = Kit.label(body, source.empty, 14, "muted")
                for _, item in ipairs(Game.catalog) do
                    if item.kind == group.id then
                        local field, row = Kit.stepper(body, item.name, item.rarity, function(step)
                            source.set(item.id, (source.plan[item.id] or 0) + step)
                        end, function(text)
                            source.set(item.id, text)
                            ui.repaint = true
                        end)
                        -- Make room for the icon: the texts are the row's first frame
                        local texts, note = row:FindFirstChildWhichIsA("Frame"), nil
                        texts.Position = UDim2.fromOffset(48, 0)
                        texts.Size = UDim2.new(1, -266, 0, 0)
                        field.Parent.Position = UDim2.new(1, -64, 0, 0)
                        itemIcon(row, item, 36)
                        -- One button per item: All, or Clear once everything is chosen
                        local fill = Kit.button(row, "All", nil, function()
                            local free = source.free(item.id)
                            source.set(item.id, (source.plan[item.id] or 0) >= free and 0 or free)
                        end)
                        Kit.set(fill.frame, "AnchorPoint", Vector2.new(1, 0))
                        Kit.set(fill.frame, "Position", UDim2.fromScale(1, 0))
                        Kit.set(fill.frame, "Size", UDim2.fromOffset(56, 34))
                        for _, child in ipairs(texts:GetChildren()) do
                            if child:IsA("TextLabel") and child.Text == item.rarity then note = child end
                        end
                        table.insert(folder.rows, { item = item, field = field, row = row, note = note, fill = fill })
                    end
                end
                ui.dirty = true
            end)
            folder.note = source.note
            folders[group.id] = folder
        end
        return folders
    end
    local sendFolders = amountFolders(itemsCard.body, {
        plan = cfg.plan, free = freeOf, set = setAmount, fill = fillGroup, empty = "Nothing here can be traded now.",
        note = function(item, free) return item.rarity .. ", " .. free .. " can be sent", "muted" end,
    })
    local function paintFolders(folders, plan, free)
        for _, group in ipairs(GROUPS) do
            local folder, names, count, shown = folders[group.id], {}, 0, 0
            for _, item in ipairs(Game.catalog) do
                local n = item.kind == group.id and plan[item.id] or 0
                if n > 0 then
                    count = count + n
                    table.insert(names, n .. "x " .. item.name)
                end
            end
            folder.view.info(count > 0 and table.concat(names, ", ") or "Nothing selected", tostring(count), count == 0 and "muted" or nil)
            for _, line in ipairs(folder.rows) do
                local most, n = free(line.item), plan[line.item.id] or 0
                local visible = most > 0 or n > 0
                Kit.set(line.row, "Visible", visible)
                if visible then shown = shown + 1 end
                if line.note then
                    local text, tone = folder.note(line.item, most)
                    Kit.set(line.note, "Text", text)
                    Kit.set(line.note, "TextColor3", Kit.color(tone))
                end
                line.fill.text(n > 0 and n >= most and "Clear" or "All")
                if not line.field:IsFocused() then Kit.set(line.field, "Text", tostring(n)) end
            end
            if folder.empty then
                Kit.set(folder.empty, "Visible", shown == 0)
                Kit.set(folder.buttons, "Visible", shown > 0)
            end
        end
    end

    -- Page 3: Receive
    local receivePage = Shell.page("receive", "Receive", "inbox")
    local acceptSwitch = Kit.feature(receivePage, "Auto Accept", "inbox", cfg.autoAccept, function(on)
        cfg.autoAccept = on
        save()
        if on and not anyone and #cfg.from == 0 then
            notify("No Player Chosen", "Choose whose requests are accepted in the card below.", 5)
        end
        ui.dirty = true
    end)
    local readyCard = Kit.card(receivePage)
    Kit.toggle(readyCard.body, "Auto Ready", "Gets ready when the other player's offer is complete. If you add items yourself, Ready is left to you", cfg.autoReady, function(on)
        cfg.autoReady = on
        save()
    end)
    Kit.toggle(readyCard.body, "Decline Other Players", "Says no to requests from players who are not chosen", cfg.declineOthers, function(on)
        cfg.declineOthers = on
        save()
    end)
    local fromCard = Kit.card(receivePage, "Accept From", "users")
    local fromSlot = {}
    local fromMode
    fromMode = Kit.segment(fromCard.body, nil, nil, { { value = "chosen", label = "Chosen Players" }, { value = "all", label = "Everyone Here" } }, "chosen", function(value)
        if value ~= "all" then
            anyone = false
            ui.dirty = true
            return
        end
        fromMode:Set("chosen", false)
        Shell.confirm("Accept everyone here?", "Requests from every player in this server are accepted. You never give items, and this switches off when the script restarts.", "Accept Everyone", function()
            anyone = true
            fromMode:Set("all", false)
            ui.dirty = true
        end)
    end)
    local function toggleFrom(name)
        local index = indexOf(cfg.from, name)
        if index then table.remove(cfg.from, index) else table.insert(cfg.from, name) end
        save()
        ui.lists = true
    end
    local fromField
    fromField = Kit.input(fromCard.body, "Usernames", "Type one or more @usernames, or tap players below. The list is saved.", "", "Username", function(text)
        fromField.Text = ""
        for word in text:gmatch("[^%s,;]+") do
            local name, problem = cleanName(word)
            if not name then
                notify("Not Added", problem, 5)
            elseif not indexOf(cfg.from, name) then
                table.insert(cfg.from, name)
            end
        end
        save()
        ui.lists = true
    end)
    fromSlot.empty = Kit.label(fromCard.body, "No other player is here yet. You can still type the username.", 14, "muted")

    -- Page 4: Exchange
    local exchangePage = Shell.page("exchange", "Exchange", "gavel")
    Market.switch = Kit.feature(exchangePage, "Auto Sell", "gavel", false, function(on)
        if not on then return Market.stop("Off") end
        Market.switch:Set(false, false)
        local listed = next(cfg.offers) ~= nil
        if not Game.Exchange then
            return notify("Exchange Not Found", "The game was updated. Selling is off until the script is updated.", 6)
        elseif Market.left() == 0 and not listed then
            return notify("Nothing to Sell", "Set the amounts in the Items to Sell card first.", 5)
        end
        Shell.confirm("Sell " .. Market.left() .. " items for Gems?", "Each offer costs a listing fee that is not given back, and the game keeps 10% of a sale. A sold item cannot be returned.", "Start Selling", function() Market.start() end)
    end)
    Market.tile = Kit.tiles(exchangePage, { { "gems", "Gems" }, { "slots", "Slots Used" }, { "sold", "Items Sold", "good" } })
    Market.sum = { card = Kit.card(exchangePage, "Sales Summary", "coins"), list = { view = "" } }
    do
        local sum = Market.sum
        local hero = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 58), BackgroundTransparency = 1 }, sum.card.body)
        Kit.label(hero, "Net Received", 14, "muted", nil, { Size = UDim2.new(0.6, 0, 0, 18) })
        sum.net = Kit.label(hero, "0", 30, "good", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(0, 20), Size = UDim2.new(0.6, 0, 0, 36) })
        local right = { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0.4, 0, 0, 18), TextXAlignment = Enum.TextXAlignment.Right }
        sum.coming = Kit.label(hero, "", 14, "muted", nil, right)
        right.Position, right.Size = UDim2.new(1, 0, 0, 27), UDim2.new(0.4, 0, 0, 24)
        sum.next = Kit.label(hero, "", 18, "text", Enum.FontWeight.SemiBold, right)
        local track = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 6), BackgroundColor3 = Kit.color("back") }, sum.card.body)
        Kit.corner(track, 3)
        sum.bar = Kit.make("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Kit.color("good") }, track)
        Kit.corner(sum.bar, 3)
        sum.tile = Kit.tiles(sum.card.body, { { "gross", "Gross Sales" }, { "tax", "Tax", "warn" }, { "fee", "Listing Fees", "warn" } }, 3, "back")
        sum.empty = Kit.label(sum.card.body, "No sales in this batch yet.", 14, "muted")
        sum.rows = { body = Kit.group(sum.card.body, 8) }
        Kit.buttons(sum.card.frame, { { "Start New Batch", "reset", function()
            Shell.confirm("Start a new batch?", "The summary goes back to zero. Your items, offers and Gems are not touched.", "Start New Batch", function()
                Market.batch(true)
                save()
                ui.dirty = true
            end)
        end } })
    end
    local priceCard = Kit.card(exchangePage, "Price", "coins")
    Kit.segment(priceCard.body, nil, nil, { { value = "smart", label = "Smart Price" }, { value = "instant", label = "Sell at Once" } }, cfg.sellMode, function(value)
        cfg.sellMode = value
        save()
        Market.held = {}
        ui.dirty = true
    end)
    Market.hint = Kit.paragraph(priceCard.body, "", 14, "muted")
    Kit.toggle(priceCard.body, "Follow the Market", "Lowers the price step by step when nobody buys for about 10 minutes. The listing fee is paid again each time, so it waits longer when the fee is a larger part of the price", cfg.follow, function(on)
        cfg.follow = on
        save()
    end)
    Kit.toggle(priceCard.body, "Keep the Best Copies", "Never sells S and X gear, A and S pets or shiny pets. They can be worth many times more", cfg.keepTop, function(on)
        cfg.keepTop = on
        save()
        Market.held = {}
        ui.dirty = true
    end)
    Market.itemsCard = Kit.card(exchangePage, "Items to Sell", "package")
    Kit.paragraph(Market.itemsCard.body, "Equipped and locked items are never sold. Copies with the lowest grade go first, each at the price of its own grade.", 14, "muted")
    Market.estimate = Kit.label(Market.itemsCard.body, "", 14, "good", Enum.FontWeight.SemiBold)
    function Market.set(id, amount)
        amount = math.clamp(math.floor(tonumber(amount) or 0), 0, Market.free(Game.byId[id]))
        cfg.sell[id] = amount > 0 and amount or nil
        Market.held[id] = nil
        save()
        ui.dirty = true
    end
    Market.folders = amountFolders(Market.itemsCard.body, {
        plan = cfg.sell, free = function(id) return Market.free(Game.byId[id]) end, set = Market.set,
        fill = function(kind, on)
            for _, item in ipairs(Game.catalog) do
                if item.kind == kind then
                    local free = on and Market.free(item) or 0
                    cfg.sell[item.id] = free > 0 and free or nil
                end
            end
            Market.held = {}
            save()
            ui.dirty = true
        end,
        empty = "Nothing here can be sold now.",
        note = function(item, free)
            local held, price = Market.held[item.id], Market.prices[item.id]
            if Market.on and held and os.clock() < held[1] and (cfg.sell[item.id] or 0) > 0 then return held[2], "warn" end
            return free .. " free" .. (price and "  ·  about " .. Logic.short(price) .. " each" or ""), "muted"
        end,
    })
    Market.offersCard = Kit.card(exchangePage, "Your Offers", "store")
    Market.offersEmpty = Kit.label(Market.offersCard.body, "No offers on the Exchange.", 14, "muted")
    Market.logCard = Kit.card(exchangePage, "This Session", "clock")
    Market.logEmpty = Kit.label(Market.logCard.body, "No sales yet.", 14, "muted")
    Kit.buttons(Market.offersCard.frame, { { "Claim Now", "inbox", function()
        STATE.spawn(function()
            if Work.blocked() then return notify("Please Wait", "A trade or another step is still running.", 4) end
            Work.ready(1)
            task.wait(1.5) -- the answer arrives a moment later
            if not Work.ready() then
                task.wait(1)
                if not Work.ready() then return notify("Please Wait", "The Exchange is still loading. Try again in a moment.", 4) end
            end
            Market.claim(true)
        end)
    end } })

    -- One line with an icon: title and text on the left, value and note on the right
    function Work.row(parent, info)
        local row = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 52), BackgroundColor3 = Kit.color("back") }, parent)
        Kit.corner(row, 11)
        Kit.pad(row, 10, 7, 12, 7)
        local side = info.side or 116
        ui.itemIcon(row, info.item or {}, 38)
        Kit.label(row, info.title, 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(50, 0), Size = UDim2.new(1, -54 - side, 0, 19) })
        Kit.label(row, info.text, 14, "muted", nil, { Position = UDim2.fromOffset(50, 20), Size = UDim2.new(1, -54 - side, 0, 17) })
        local right = { AnchorPoint = Vector2.new(1, 0), TextXAlignment = Enum.TextXAlignment.Right, Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(side, 19) }
        Kit.label(row, info.value or "", 15, info.valueTone or "text", Enum.FontWeight.Bold, right)
        right.Position, right.Size = UDim2.new(1, 0, 0, 20), UDim2.fromOffset(side, 17)
        Kit.label(row, info.note or "", 13, info.noteTone or "faint", nil, right)
    end
    -- Rebuilds a list only when something in it changed
    function Work.rows(owner, card, empty, rows)
        local parts = {}
        for _, info in ipairs(rows) do
            table.insert(parts, table.concat({ info.title, info.text, info.value or "", info.note or "" }, "|"))
        end
        local view = table.concat(parts, "\n")
        if owner.view == view then return end
        owner.view = view
        if owner.holder then owner.holder:Destroy() end
        owner.holder = nil
        empty.Visible = #rows == 0
        if #rows == 0 then return end
        owner.holder = Kit.group(card.body, 8)
        for _, info in ipairs(rows) do Work.row(owner.holder, info) end
    end
    local OFFER = {
        pending = { "Joining the market", "warn" }, placing = { "Placing", "muted" }, open = { "On the market", "good" }, closing = { "Closing", "warn" },
        hold = { "Held by the game", "warn" }, closed = { "Ready to claim", "accent" },
    }
    -- 1,250,000
    function Market.digits(value)
        return (string.format("%d", value):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
    end
    Market.offerList, Market.logList = { view = "" }, { view = "" }
    function Market.paint()
        local exchange = Market.seen
        Market.switch:Set(Market.on, false)
        Market.switch.status(Market.status, Market.tone)
        Market.tile("gems", Logic.short(Gacha.gems))
        Market.tile("slots", exchange and tostring(exchange.SlotsUsed) .. " / " .. tostring(exchange.SlotCap) or "-")
        local all, items = Market.totals(exchange)
        Market.tile("sold", all.total > 0 and all.sold .. " / " .. all.total or "-")
        local sum, coming, rows = Market.sum, 0, {}
        for _, row in ipairs(items) do
            coming = coming + Market.expect(row.item.id, row.total - row.sold, exchange)
            if row.sold > 0 or row.fee > 0 then
                table.insert(rows, {
                    item = row.item, title = row.item.name, text = row.sold .. " of " .. row.total .. " sold" .. (row.sold > 0 and ", " .. Logic.short(row.gross / row.sold) .. " each" or ""),
                    value = (row.net < 0 and "-" or "") .. Logic.short(math.abs(row.net)), valueTone = row.net < 0 and "warn" or "good",
                    note = "Tax " .. Logic.short(row.tax) .. "  ·  Fee " .. Logic.short(row.fee), noteTone = "muted", side = 176,
                })
            end
        end
        Kit.set(sum.card.note, "Text", cfg.batch.at and "Since " .. os.date(os.time() - cfg.batch.at < 72000 and "%H:%M" or "%d %b, %H:%M", cfg.batch.at) or "")
        Kit.set(sum.net, "Text", (all.net < 0 and "-" or "") .. Market.digits(math.abs(all.net)))
        Kit.set(sum.net, "TextColor3", Kit.color(all.net < 0 and "warn" or "good"))
        Kit.set(sum.coming, "Text", coming > 0 and "Still to come" or "")
        Kit.set(sum.next, "Text", coming > 0 and "about " .. Logic.short(coming) or "")
        Kit.set(sum.bar, "Size", UDim2.fromScale(all.total > 0 and all.sold / all.total or 0, 1))
        sum.tile("gross", Logic.short(all.gross))
        sum.tile("tax", (all.tax > 0 and "-" or "") .. Logic.short(all.tax))
        sum.tile("fee", (all.fee > 0 and "-" or "") .. Logic.short(all.fee))
        Work.rows(sum.list, sum.rows, sum.empty, rows)
        Kit.set(Market.hint, "Text", cfg.sellMode == "smart"
            and "For fighters, gear and pets. Sells to a waiting buyer when the offer is close, else just under the cheapest seller. Fast sales raise the next price, and an item nobody buys comes down step by step. The most valuable items go first."
            or "Sells to the highest waiting buyer. This is the fastest way, for a little less.")
        local worth, count = 0, 0
        for id, n in pairs(cfg.sell) do
            worth, count = worth + Market.expect(id, n, exchange), count + n
        end
        Kit.set(Market.itemsCard.note, "Text", count > 0 and count .. " selected" or "Nothing selected")
        Kit.set(Market.estimate, "Visible", worth > 0)
        Kit.set(Market.estimate, "Text", "About " .. Logic.short(worth) .. " after tax and listing fees")
        paintFolders(Market.folders, cfg.sell, Market.free)
        local offers = {}
        for _, offer in pairs(exchange and exchange.Offers or {}) do
            if offer.Side == "sell" then
                local id, state = Market.itemOf(offer.ItemKey), OFFER[offer.Status] or { "Checking", "muted" }
                local sold = tonumber(offer.Filled) or 0
                if offer.Status == "closed" and sold > 0 then state = { "Sold", "good" } end
                -- What this offer brings when all of it sells at its price
                local many, own = tonumber(offer.Qty) or 1, cfg.offers[offer.OfferId]
                local gross = offer.Price * many
                local tax, fee = math.floor(gross * (tonumber(exchange.TaxBps) or 1000) / 10000), own and tonumber(own.fee) or 0
                table.insert(offers, {
                    item = Game.byId[id], title = nameOf(id) .. (many > 1 and "  x" .. many or ""), order = tostring(offer.OfferId), valueTone = state[2],
                    text = state[1] .. (many > 1 and ", " .. sold .. " of " .. many .. " sold" or own and "" or ", by you") .. ", " .. Logic.short(offer.Price) .. (many > 1 and " each" or ""),
                    value = Logic.short(gross - tax - fee) .. " net", note = "Tax " .. Logic.short(tax) .. (own and "  ·  Fee " .. Logic.short(fee) or ""), noteTone = "muted", side = 160,
                })
            end
        end
        table.sort(offers, function(a, b) return a.order < b.order end)
        Work.rows(Market.offerList, Market.offersCard, Market.offersEmpty, offers)
        local lines = {}
        for _, entry in ipairs(Market.log) do
            table.insert(lines, {
                item = Game.byId[entry.item], title = nameOf(entry.item) .. ((entry.count or 1) > 1 and "  x" .. entry.count or ""), text = entry.text, valueTone = "good", side = 130,
                value = entry.gems and "+" .. Logic.short(entry.gems) or "", note = (entry.tax and "Tax " .. Logic.short(entry.tax) .. "  ·  " or "") .. entry.time,
            })
        end
        Work.rows(Market.logList, Market.logCard, Market.logEmpty, lines)
        if Market.logCard.note then
            Kit.set(Market.logCard.note, "Text", Market.worth > 0 and string.format("%d sold, %+.1f%% vs recent sales", Market.sold, (Market.paid / Market.worth - 1) * 100) or "")
        end
        Shell.navState("exchange", Market.on and "On" or "Off", Market.on)
    end

    -- Page 5: Snipe
    Snipe.page = Shell.page("snipe", "Snipe", "eye")
    Snipe.switch = Kit.feature(Snipe.page, "Auto Snipe", "eye", false, function(on)
        if not on then return Snipe.stop("Off") end
        Snipe.switch:Set(false, false)
        if not Game.Exchange then
            return notify("Exchange Not Found", "The game was updated. Buying is off until the script is updated.", 6)
        elseif Snipe.left() == 0 and not next(cfg.bids) then
            return notify("No Targets", "Add an item under Add a Target first.", 5)
        end
        Shell.confirm("Buy " .. Snipe.left() .. (Snipe.left() == 1 and " item" or " items") .. " with your Gems?", "It looks for the lowest price, pays at most 2% over the usual price, and always keeps " .. Logic.short(cfg.snipeKeep) .. " Gems. A waiting buy offer holds its Gems until it is filled or you turn this off. A bought item cannot be returned.", "Start Sniping", function() Snipe.start() end)
    end)
    Snipe.tile = Kit.tiles(Snipe.page, { { "use", "Gems to Use" }, { "bought", "Bought", "good" }, { "spent", "Gems Spent", "warn" } })
    Snipe.modeCard = Kit.card(Snipe.page, "Smart Snipe", "sliders")
    Kit.paragraph(Snipe.modeCard.body, "No maximum needed. A buy offer goes on the Exchange at once, at a low price. It goes up 1% every 3 minutes until you are first in line, at most 2% over the usual price. A seller far under the usual price is bought right away.", 14, "muted")
    Snipe.digits = Market.digits
    -- A typed amount to keep, never under the least. Without a number the old amount stays
    function Work.keep(text, old)
        local value = Logic.number(text)
        if not value then
            notify("Not a Number", "Type an amount like 1000000, 2.5m or 10m.", 5)
        elseif value < Logic.KEEP then
            notify("At Least 1M", "1M Gems are always kept, so it was set to 1M.", 5)
        end
        return value and math.max(Logic.KEEP, value) or old
    end
    Snipe.keep = Kit.input(Snipe.modeCard.body, "Always Keep", "Gems that are never used here, at least 1M. You can type 2.5m or 10m.", "", "1,000,000", function(text)
        cfg.snipeKeep = Work.keep(text, cfg.snipeKeep)
        save()
        ui.dirty = true
    end)

    Snipe.targets = Kit.card(Snipe.page, "Targets", "flag")
    Snipe.empty = Kit.label(Snipe.targets.body, "Nothing chosen yet. Add an item below.", 14, "muted")
    Snipe.back = Kit.buttons(Snipe.targets.body, { { "Take Gems Back", "undo", function() if not Snipe.on then Snipe.clear() end end } })
    function Snipe.want(id, amount)
        amount = math.clamp(math.floor(tonumber(amount) or 0), 0, 99)
        local target = cfg.snipe[id]
        if amount == 0 then
            cfg.snipe[id] = nil
        elseif target then
            target.want = amount
        else
            cfg.snipe[id] = { want = amount, grade = 0 }
        end
        Snipe.held[id], Snipe.notes[id] = nil, nil
        save()
        ui.dirty = true
    end
    function Snipe.build(parent, item)
        local row = { item = item }
        local box = Kit.box(parent, { BackgroundTransparency = 0, BackgroundColor3 = Kit.color("back") })
        Kit.corner(box, 12)
        Kit.stroke(box, TONES[item.rarity], 0.7)
        Kit.pad(box, 12, 11, 12, 12)
        Kit.stack(box, 10)
        local field, head = Kit.stepper(box, item.name, item.rarity, function(step)
            local target = cfg.snipe[item.id]
            Snipe.want(item.id, math.max(1, (target and target.want or 0) + step))
        end, function(text) Snipe.want(item.id, math.max(1, tonumber(text) or 1)) end)
        row.field = field
        field.Parent.BackgroundColor3 = Kit.color("panel")
        local texts = head:FindFirstChildWhichIsA("Frame")
        texts.Position, texts.Size = UDim2.fromOffset(48, 0), UDim2.new(1, -202, 0, 0)
        ui.itemIcon(head, item, 38)
        local cells = Kit.columns(box, 3, 46)
        row.price = {}
        for index, info in ipairs({ { "Ask", "Cheapest" }, { "Bid", "Top Buyer" }, { "Usual", "Usual" } }) do
            local cell = cells[index]
            cell.BackgroundTransparency, cell.BackgroundColor3 = 0, Kit.color("panel")
            Kit.corner(cell, 9)
            Kit.label(cell, info[2], 13, "muted", nil, { Position = UDim2.fromOffset(10, 5), Size = UDim2.new(1, -16, 0, 16) })
            row.price[info[1]] = Kit.label(cell, "-", 16, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(10, 22), Size = UDim2.new(1, -16, 0, 19) })
        end
        local line = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 36), BackgroundTransparency = 1 }, box)
        row.most = Kit.label(line, "", 14, "text", Enum.FontWeight.SemiBold, { Size = UDim2.new(1, -100, 1, 0) })
        local remove = Kit.button(line, "Remove", nil, function() Snipe.want(item.id, 0) end, "danger")
        remove.frame.AnchorPoint, remove.frame.Position, remove.frame.Size = Vector2.new(1, 0), UDim2.fromScale(1, 0), UDim2.fromOffset(90, 36)
        if item.kind ~= "egg" then
            local grades = {}
            for index, name in ipairs(item.kind == "gear" and { "Any Grade", "C+", "B+", "A+", "S+", "X" } or { "Any Grade", "C+", "B+", "A+", "S" }) do
                table.insert(grades, { value = index - 1, label = name })
            end
            Kit.chips(box, grades, function(value)
                return cfg.snipe[item.id] ~= nil and cfg.snipe[item.id].grade == value
            end, function(value)
                if not cfg.snipe[item.id] then return end
                cfg.snipe[item.id].grade = value
                Snipe.held[item.id], Snipe.notes[item.id], Snipe.books[item.id], Snipe.since[item.id] = nil, nil, nil, nil
                save()
                ui.dirty = true
            end)
        end
        row.note = Kit.paragraph(box, "", 14, "muted")
        return row
    end

    Snipe.addCard = Kit.card(Snipe.page, "Add a Target", "plus")
    Snipe.kind, Snipe.find = "egg", ""
    Kit.segment(Snipe.addCard.body, nil, nil, { { value = "egg", label = "Fighters" }, { value = "gear", label = "Gear" }, { value = "pet", label = "Pets" } }, "egg", function(value)
        Snipe.kind = value
        ui.dirty = true
    end)
    Snipe.search = Kit.field(Snipe.addCard.body, "", "Search by name, for example Soul King", function() end)
    STATE.connect(Snipe.search:GetPropertyChangedSignal("Text"), function()
        Snipe.find = string.lower(Snipe.search.Text):match("^%s*(.-)%s*$")
        ui.dirty = true
    end)
    Snipe.more = Kit.label(Snipe.addCard.body, "", 14, "muted", nil, { LayoutOrder = 100000 })
    Snipe.logCard = Kit.card(Snipe.page, "This Session", "clock")
    Snipe.logEmpty = Kit.label(Snipe.logCard.body, "Nothing bought yet.", 14, "muted")
    Snipe.logList = { view = "" }
    -- A search looks through every category
    function Snipe.paintChoices()
        local list, view = {}, { Snipe.kind, Snipe.find }
        for _, item in ipairs(Game.catalog) do
            local match = Snipe.find ~= "" and string.find(string.lower(item.name), Snipe.find, 1, true) or Snipe.find == "" and item.kind == Snipe.kind
            if match and item.buy and not cfg.snipe[item.id] then
                table.insert(list, item)
                if #list <= 8 then table.insert(view, item.id .. Logic.short(Snipe.usual[item.buy])) end
            end
        end
        view = table.concat(view, "|") .. #list
        if view == Snipe.view then return end
        Snipe.view = view
        if Snipe.holder then Snipe.holder:Destroy() end
        Snipe.holder = Kit.group(Snipe.addCard.body, 8)
        for index = 1, math.min(8, #list) do
            local item = list[index]
            local usual = Snipe.usual[item.buy]
            local row = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 52), BackgroundColor3 = Kit.color("back") }, Snipe.holder)
            Kit.corner(row, 11)
            Kit.pad(row, 10, 7, 10, 7)
            ui.itemIcon(row, item, 38)
            Kit.label(row, item.name, 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(50, 0), Size = UDim2.new(1, -140, 0, 19) })
            Kit.label(row, item.rarity .. (usual and "  ·  about " .. Logic.short(usual) or "  ·  no price yet"), 14, "muted", nil, { Position = UDim2.fromOffset(50, 20), Size = UDim2.new(1, -140, 0, 17) })
            local add = Kit.button(row, "Add", "plus", function() Snipe.want(item.id, 1) end)
            add.frame.AnchorPoint, add.frame.Position, add.frame.Size = Vector2.new(1, 0.5), UDim2.fromScale(1, 0.5), UDim2.fromOffset(78, 34)
        end
        Kit.set(Snipe.more, "Text", #list == 0 and "Nothing found." or #list > 8 and "Showing 8 of " .. #list .. ". Type a name to find the rest." or "")
        Kit.set(Snipe.more, "Visible", #list == 0 or #list > 8)
    end
    function Snipe.paint()
        Snipe.switch:Set(Snipe.on, false)
        Snipe.switch.status(Snipe.status, Snipe.tone)
        Snipe.tile("use", Logic.short(math.max(0, Gacha.gems - cfg.snipeKeep)))
        Snipe.tile("bought", Snipe.bought)
        Snipe.tile("spent", Logic.short(Snipe.spent))
        Shell.navState("snipe", Snipe.on and "On" or "Off", Snipe.on)
        if ui.page ~= "snipe" then return end
        if not Snipe.keep:IsFocused() then Kit.set(Snipe.keep, "Text", Snipe.digits(cfg.snipeKeep)) end
        local ids, count = {}, 0
        for _, item in ipairs(Game.catalog) do
            if cfg.snipe[item.id] then
                table.insert(ids, item)
                count = count + cfg.snipe[item.id].want
            end
        end
        local parts = {}
        for _, item in ipairs(ids) do table.insert(parts, item.id) end
        local view = table.concat(parts, "|")
        if view ~= Snipe.targetView then
            Snipe.targetView = view
            if Snipe.rowsHolder then Snipe.rowsHolder:Destroy() end
            Snipe.rowsHolder, Snipe.rows = Kit.group(Snipe.targets.body, 10), {}
            for _, item in ipairs(ids) do table.insert(Snipe.rows, Snipe.build(Snipe.rowsHolder, item)) end
        end
        Kit.set(Snipe.empty, "Visible", #ids == 0)
        Kit.set(Snipe.back, "Visible", not Snipe.on and next(cfg.bids) ~= nil)
        Kit.set(Snipe.targets.note, "Text", count > 0 and count .. " to buy" or "")
        for _, row in ipairs(Snipe.rows or {}) do
            local target, seen, note = cfg.snipe[row.item.id], Snipe.books[row.item.id], Snipe.notes[row.item.id]
            local book = seen and seen.book or {}
            local usual = Logic.usual(book)
            for name, label in pairs(row.price) do
                local value = name == "Usual" and usual or name ~= "Usual" and tonumber(book[name])
                Kit.set(label, "Text", value and Logic.short(value) or "-")
            end
            if not row.field:IsFocused() then Kit.set(row.field, "Text", tostring(target.want)) end
            local most = Logic.limit(book, Snipe.on and Snipe.waited(row.item.id) or 0)
            -- What the server really holds for this item, not what is planned
            local live
            for _, offer in pairs(Market.seen and Market.seen.Offers or {}) do
                local mine = cfg.bids[offer.OfferId]
                if mine and mine.item == row.item.id then live = offer end
            end
            Kit.set(row.most, "Text", live and "Buy offer: " .. Logic.short(live.Price) .. (live.Status == "open" and "  ·  on the market" or live.Status == "closed" and "  ·  closed" or "  ·  starting")
                or Snipe.on and "No buy offer yet" or most and "Starts at " .. Logic.short(most) .. " or less" or "Smart price")
            Kit.set(row.most, "TextColor3", Kit.color(live and live.Status == "open" and "good" or "text"))
            local full = Snipe.on and not live and Market.seen and Market.seen.SlotsUsed >= Market.seen.SlotCap
            Kit.set(row.note, "Text", full and "All Exchange slots are in use. Cancel one offer, or wait until one is sold"
                or Snipe.on and note and note[1] or Snipe.on and "Waiting for its turn" or "Ready")
            Kit.set(row.note, "TextColor3", Kit.color(full and "warn" or Snipe.on and note and note[2] or "muted"))
        end
        Snipe.paintChoices()
        local lines = {}
        for _, entry in ipairs(Snipe.log) do
            local back = entry.gems < 0
            table.insert(lines, { item = Game.byId[entry.item], title = nameOf(entry.item), text = entry.text, value = (back and "+" or "-") .. Logic.short(math.abs(entry.gems)), valueTone = back and "good" or "warn", note = entry.time })
        end
        Work.rows(Snipe.logList, Snipe.logCard, Snipe.logEmpty, lines)
    end

    -- Page 6: Summon
    local summonPage = Shell.page("summon", "Summon", "sparkles")
    Gacha.switch = Kit.feature(summonPage, "Auto Summon", "sparkles", false, function(on)
        if not on then return Gacha.stop("Off") end
        Gacha.switch:Set(false, false)
        if not Game.Banner or not Gacha.costs.standard then
            return notify("Summon Not Ready", "The summon prices are not loaded yet. Try again in a moment.", 5)
        end
        Shell.confirm("Summon with your Gems?", "Summons go on until " .. Logic.short(cfg.keepGems) .. " Gems are left, and again when you earn more. Spent Gems cannot be returned.", "Start Summoning", function() Gacha.start() end)
    end)
    Gacha.tile = Kit.tiles(summonPage, { { "use", "Gems to Use" }, { "pulls", "Summons" }, { "spent", "Gems Spent", "warn" } })
    local bannerCard = Kit.card(summonPage, "Banner", "layers")
    Kit.segment(bannerCard.body, nil, nil, { { value = "standard", label = "Standard x50" }, { value = "limited", label = "Limited x10" }, { value = "mix", label = "Mix Both" } }, cfg.summonMode, function(value)
        cfg.summonMode = value
        Gacha.turn = 1
        save()
        ui.dirty = true
    end)
    Gacha.hint = Kit.paragraph(bannerCard.body, "", 14, "muted")
    Gacha.lines = { standard = Kit.line(bannerCard.body, "Standard x50"), limited = Kit.line(bannerCard.body, "Limited x10"), name = Kit.line(bannerCard.body, "Limited banner") }
    local keepCard = Kit.card(summonPage, "Keep Gems", "shield")
    local KEEP = { 1e6, 2.5e6, 5e6, 1e7, 2.5e7, 5e7 }
    local function setKeep(value)
        cfg.keepGems = value
        save()
        ui.repaint = true
        ui.dirty = true
        if Gacha.paintKeep then Gacha.paintKeep() end
    end
    Gacha.field = Kit.input(keepCard.body, "Always Keep", "Summons never go below this amount, at least 1M. You can type 2.5m or 10m.", "", "1,000,000", function(text)
        setKeep(Work.keep(text, cfg.keepGems))
    end)
    local quick = {}
    for _, value in ipairs(KEEP) do table.insert(quick, { value = value, label = Logic.short(value) }) end
    Gacha.paintKeep = Kit.chips(keepCard.body, quick, function(value) return value == cfg.keepGems end, setKeep)
    local pullCard = Kit.card(summonPage, "Secret and Divine Pulls", "gift")
    local pullEmpty = Kit.label(pullCard.body, "None yet in this session.", 14, "muted")
    Gacha.list = { view = "" }
    function Gacha.paint()
        local costs = Gacha.costs
        Gacha.switch:Set(Gacha.on, false)
        Gacha.switch.status(Gacha.status, Gacha.tone)
        Gacha.tile("use", Logic.short(math.max(0, Gacha.gems - cfg.keepGems)))
        Gacha.tile("pulls", Gacha.pulls)
        Gacha.tile("spent", Logic.short(Gacha.spent))
        Kit.set(Gacha.hint, "Text", cfg.summonMode == "mix" and "One Standard x50, then one Limited x10, and so on. Without a live limited banner only Standard is used."
            or cfg.summonMode == "limited" and "Only the limited banner. It waits while no limited banner is live." or "Only the standard banner, 50 at a time.")
        Gacha.lines.standard(costs.standard and Logic.short(costs.standard) .. " Gems" or "-")
        Gacha.lines.limited(costs.limited and Logic.short(costs.limited) .. " Gems" or "Not live", costs.limited and "text" or "muted")
        Gacha.lines.name(Gacha.banner and nice(Gacha.banner.name or Gacha.banner.id) or "None now", Gacha.banner and "accent" or "muted")
        if not Gacha.field:IsFocused() then
            Kit.set(Gacha.field, "Text", (tostring(math.floor(cfg.keepGems)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")))
        end
        local lines = {}
        for _, entry in ipairs(Gacha.log) do
            table.insert(lines, { item = Game.byId[entry.item], title = entry.name, text = entry.text, note = entry.time })
        end
        Work.rows(Gacha.list, pullCard, pullEmpty, lines)
        Kit.set(pullCard.note, "Text", Gacha.best > 0 and Gacha.best .. " total" or "")
        Shell.navState("summon", Gacha.on and "On" or "Off", Gacha.on)
    end

    -- Page 7: Orders, only when the PC app left its key here
    if Orders.key then
        local page = Shell.page("orders", "Orders", "package")
        Orders.switch = Kit.feature(page, "Auto Delivery", "send", false, function(on)
            if not on then return stopSending("Off") end
            Orders.switch:Set(false, false)
            if sending then
                return notify("Auto Send Is On", "Turn off Auto Send on the Send page first.", 5)
            end
            Shell.confirm("Deliver orders from the PC app?", "Each buyer who joins gets a trade request with exactly the items of their order. A finished trade cannot be undone.", "Start Delivery", function()
                if not sending then startSending(true) end
            end)
        end)
        Orders.alert = Kit.card(page, "Needs Your Attention", "shield")
        Orders.alert.frame.Visible = false
        Orders.tile = Kit.tiles(page, { { "waiting", "Waiting" }, { "sent", "Items Sent", "good" }, { "trades", "Trades Done" } })
        Orders.card = Kit.card(page, "Current Order", "user")
        Orders.empty = Kit.label(Orders.card.body, "No buyer is being served now.", 14, "muted")
        local appCard = Kit.card(page, "PC App", "wifi")
        Orders.appText = Kit.paragraph(appCard.body, "", 14, "muted")
        Kit.paragraph(appCard.body, "Orders, messages and decisions are in the QuantumBlox Delivery page on this PC.", 14, "faint")
    end
    function Orders.paint()
        Orders.switch:Set(Orders.on, false)
        Orders.switch.status(Orders.on and sendStatus or "Off", Orders.on and sendTone or "muted")
        Orders.tile("waiting", Orders.waiting)
        Orders.tile("sent", Orders.sent)
        Orders.tile("trades", Orders.count)
        Kit.set(Orders.appText, "Text", Orders.app)
        Kit.set(Orders.appText, "TextColor3", Kit.color(Orders.tone))
        local held = #Orders.rows
        Shell.navState("orders", held > 0 and "Check" or Orders.on and "On" or "Off", Orders.on and held == 0)
        local parts = {}
        for _, entry in ipairs(Orders.rows) do table.insert(parts, entry.title .. "|" .. entry.text) end
        local rowView = table.concat(parts, "\n")
        if rowView ~= Orders.rowView then
            Orders.rowView = rowView
            if Orders.holder then Orders.holder:Destroy() end
            Orders.holder = held > 0 and Kit.group(Orders.alert.body, 10) or nil
            for _, entry in ipairs(Orders.rows) do
                local box = Kit.group(Orders.holder, 2)
                Kit.label(box, entry.title, 15, "text", Enum.FontWeight.SemiBold)
                Kit.paragraph(box, entry.text, 14, "warn")
            end
            Kit.set(Orders.alert.frame, "Visible", held > 0)
        end
        local job = Orders.job
        local view = job and job.orderId .. ":" .. job.amount or ""
        if view == Orders.view then return end
        Orders.view = view
        if Orders.row then Orders.row:Destroy() end
        Orders.row = nil
        Orders.empty.Visible = job == nil
        if not job then return end
        local item, player = Game.byId[job.item], Players:GetPlayerByUserId(job.userId)
        local row = Kit.box(Orders.card.body, { BackgroundTransparency = 0, BackgroundColor3 = Kit.color("back") })
        Orders.row = row
        Kit.corner(row, 11)
        Kit.pad(row, 12, 11)
        local face = Kit.make("ImageLabel", {
            Size = UDim2.fromOffset(42, 42), BackgroundColor3 = Kit.color("raised"), ScaleType = Enum.ScaleType.Crop,
            Image = "rbxthumb://type=AvatarHeadShot&id=" .. job.userId .. "&w=150&h=150",
        }, row)
        Kit.corner(face, 21)
        Kit.stroke(face, "accent", 0.35)
        local texts = Kit.box(row, { Position = UDim2.fromOffset(54, 0), Size = UDim2.new(1, -54, 0, 0) })
        Kit.stack(texts, 3)
        Kit.label(texts, (player and player.DisplayName or job.username) .. "  @" .. job.username, 15, "text", Enum.FontWeight.Bold)
        Kit.label(texts, "Order " .. job.orderId, 14, "muted")
        local line = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1 }, texts)
        Kit.stack(line, 8, true)
        ui.itemIcon(line, item, 28)
        Kit.label(line, job.amount .. "x " .. item.name .. (job.amount < job.total and " left of " .. job.total or ""), 15, "text", Enum.FontWeight.SemiBold, { Size = UDim2.new(1, -40, 1, 0) })
    end

    -- Page 8: Activity
    local activityPage = Shell.page("activity", "Activity", "activity")
    local setDone = Kit.tiles(activityPage, { { "sent", "Items Sent" }, { "got", "Items Received", "good" }, { "trades", "Trades Done" } })
    local logCard = Kit.card(activityPage, "This Session", "clock")
    local logEmpty = Kit.label(logCard.body, "No trades yet. Every trade is listed here with the player and the items.", 14, "muted")
    local logHolder = nil
    local ACTIONS = {
        sent = { "Sent", "send", "accent" }, got = { "Received", "inbox", "good" }, cancelled = { "Cancelled", "close", "muted" },
        declined = { "Declined", "close", "warn" }, failed = { "Failed", "close", "bad" },
    }
    local auto = { Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextTruncate = Enum.TextTruncate.None }
    local function logRow(parent, entry)
        local action = ACTIONS[entry.kind]
        local row = Kit.box(parent, { BackgroundTransparency = 0, BackgroundColor3 = Kit.color("back") })
        Kit.corner(row, 11)
        Kit.pad(row, 12, 11)
        local face = Kit.make("ImageLabel", {
            Size = UDim2.fromOffset(42, 42), BackgroundColor3 = Kit.color("raised"), ScaleType = Enum.ScaleType.Crop,
            Image = "rbxthumb://type=AvatarHeadShot&id=" .. entry.userId .. "&w=150&h=150",
        }, row)
        Kit.corner(face, 21)
        Kit.stroke(face, action[3], 0.35)

        local texts = Kit.box(row, { Position = UDim2.fromOffset(54, 0), Size = UDim2.new(1, -54, 0, 0) })
        Kit.stack(texts, 3)
        local names = Kit.make("Frame", { Size = UDim2.new(1, -108, 0, 20), BackgroundTransparency = 1, ClipsDescendants = true }, texts)
        Kit.stack(names, 6, true)
        Kit.label(names, entry.display, 15, "text", Enum.FontWeight.Bold, auto)
        Kit.label(names, "@" .. entry.name, 13, "muted", nil, auto)
        Kit.paragraph(texts, entry.text, 14, "muted", { Size = UDim2.new(1, -108, 0, 0) })

        -- Items as small chips: icon, amount and name
        local list = {}
        for id, n in pairs(entry.counts or {}) do
            table.insert(list, { item = Game.byId[id], n = n, name = nameOf(id) })
        end
        table.sort(list, function(a, b) return a.name < b.name end)
        if #list > 0 then
            local wrap = Kit.box(texts)
            Kit.pad(wrap, 0, 5, 0, 0)
            Kit.stack(wrap, 6, true, true)
            for _, part in ipairs(list) do
                local chip = Kit.make("Frame", { Size = UDim2.fromOffset(0, 32), AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = Kit.color("panel") }, wrap)
                Kit.corner(chip, 9)
                Kit.pad(chip, part.item and 4 or 9, 0, 10, 0)
                Kit.stack(chip, 7, true)
                if part.item then ui.itemIcon(chip, part.item, 24) else Kit.icon(chip, "package", 15, "muted") end
                Kit.label(chip, part.n .. "x", 14, "text", Enum.FontWeight.Bold, auto)
                Kit.label(chip, part.name, 14, "muted", nil, auto)
            end
        end

        local tag = Kit.make("Frame", {
            AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(0, 24),
            AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = Kit.color("raised"),
        }, row)
        Kit.corner(tag, 8)
        Kit.pad(tag, 8, 0, 9, 0)
        Kit.stack(tag, 5, true)
        Kit.icon(tag, action[2], 13, action[3])
        Kit.label(tag, action[1], 13, action[3], Enum.FontWeight.SemiBold, auto)
        Kit.label(row, entry.time, 13, "faint", nil, {
            AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 27), Size = UDim2.fromOffset(60, 16), TextXAlignment = Enum.TextXAlignment.Right,
        })
    end
    local function paintLog()
        if logHolder then logHolder:Destroy() end
        logHolder = nil
        logEmpty.Visible = #stats.log == 0
        if #stats.log > 0 then
            logHolder = Kit.group(logCard.body, 8)
            for _, entry in ipairs(stats.log) do logRow(logHolder, entry) end
        end
    end
    local moreCard = Kit.card(activityPage, "Settings", "settings")
    Kit.toggle(moreCard.body, "Anti AFK", "Stops the 20 minute idle disconnect while you wait", cfg.antiAfk, function(on)
        cfg.antiAfk = on
        save()
    end)
    Kit.paragraph(moreCard.body, "Right Shift hides or shows this window.", 14, "faint")
    Shell.select("checker")

    -- Rows are built once, on the executor thread, when the item list is known
    local function buildRows()
        for _, item in ipairs(Game.catalog) do
            local group = checkCards[item.kind]
            local set, row = itemRow(group.card.body, item)
            table.insert(group.rows, { item = item, set = set, row = row })
        end
    end
    local function paintChecker()
        local inv = Game.inv
        for _, group in ipairs(GROUPS) do
            local block = checkCards[group.id]
            local sums, shown, scythes = { Divine = 0, Secret = 0 }, 0, 0
            for _, line in ipairs(block.rows) do
                local slot = inv.items[line.item.id]
                sums[line.item.rarity] = sums[line.item.rarity] + slot.total
                if line.item.scythe then scythes = scythes + slot.total end
                local visible = slot.total > 0 or not cfg.ownedOnly or line.item.scythe == true
                Kit.set(line.row, "Visible", visible)
                if visible then shown = shown + 1 end
                line.set(slot)
            end
            setTotal("Divine" .. group.id, sums.Divine)
            setTotal("Secret" .. group.id, sums.Secret)
            Kit.set(block.empty, "Visible", shown == 0)
            Kit.set(block.empty, "Text", "You own no Secret or Divine " .. string.lower(group.short) .. ".")
            Kit.set(block.card.note, "Text", group.id == "gear" and scythes .. " scythes" or (sums.Divine + sums.Secret) .. " total")
        end
    end
    STATE.connect(Players.PlayerAdded, function() ui.lists = true end)
    STATE.connect(Players.PlayerRemoving, function() task.defer(function() ui.lists = true end) end)
    Shell.onOpen(function() ui.dirty = true end)
    local built, lastPaint = false, 0
    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() then return end
        local note = table.remove(ui.notes, 1)
        if note then Shell.toast(note[1], note[2], note[3]) end
        if Game.ready and not built then
            built = true
            buildRows()
            ui.dirty = true
        end
        local now = os.clock()
        if now - lastPaint < 0.1 or (not ui.dirty and not ui.lists and now - lastPaint < 0.5) then return end
        lastPaint = now
        ui.dirty = false
        local left = planLeft()
        if not Shell.open then
            ui.page = nil
            local worker = Market.on and { "Exchange: " .. Market.status, Market.sold .. " sold" } or Snipe.on and { "Snipe: " .. Snipe.status, Snipe.bought .. " bought" } or Gacha.on and { "Summon: " .. Gacha.status, tostring(Gacha.pulls) }
            if Orders.short and not Orders.job then
                return Shell.bar("Orders: " .. Orders.short, "warn", Orders.waiting .. " waiting")
            elseif worker and not sending then
                return Shell.bar(worker[1], "good", worker[2])
            end
            local text = sending and (Orders.on and "Orders: " or "Sending: ") .. sendStatus or cfg.autoAccept and receiveStatus or "APL Trade off"
            Shell.bar(text, (sending or cfg.autoAccept) and "good" or nil, Orders.on and Orders.waiting .. " waiting" or sending and left .. " left" or "+" .. stats.got)
            return
        end
        if ui.lists then
            ui.lists = false
            playerChips(targetSlot, targetCard, { cfg.target }, function(name) return string.lower(name) == string.lower(cfg.target) end, function(name)
                setTarget(string.lower(name) == string.lower(cfg.target) and "" or name)
            end)
            playerChips(fromSlot, fromCard, cfg.from, function(name) return indexOf(cfg.from, name) ~= nil end, toggleFrom)
        end
        if built and Game.inv then
            paintChecker()
            paintFolders(sendFolders, cfg.plan, function(item) return Game.inv.items[item.id].free end)
            ui.page = Shell.current()
            Market.paint()
            Gacha.paint()
            Snipe.paint()
        end
        sendSwitch:Set(sending and not Orders.on, false)
        sendSwitch.status(Orders.on and "Off while Auto Delivery is on" or sendStatus, Orders.on and "muted" or sendTone)
        if Orders.key and built then Orders.paint() end
        acceptSwitch.status(cfg.autoAccept and receiveStatus or "Off", cfg.autoAccept and "good" or "muted")
        setSendTile("left", left)
        setSendTile("sent", stats.sent)
        setSendTile("trades", stats.trades)
        setDone("sent", stats.sent)
        setDone("got", stats.got)
        setDone("trades", stats.trades)
        Kit.set(targetCard.note, "Text", cfg.target ~= "" and "@" .. cfg.target or "Nobody chosen")
        Kit.set(fromCard.note, "Text", anyone and "Everyone here" or #cfg.from .. " chosen")
        local review = cfg.pending ~= nil and not sending and not settling
        Kit.set(reviewCard.frame, "Visible", review)
        if review and Game.ready then
            Kit.set(reviewText, "Text", "This trade with @" .. tostring(cfg.pending.name) .. " could not be confirmed: " .. describe((countBatch(cfg.pending.items)))
                .. ". Look in your inventory, then choose. Nothing is sent before you do.")
        end
        if ui.log then
            ui.log = false
            paintLog()
        end
        Shell.navState("checker", Game.ready and "Live" or "...", Game.ready)
        Shell.navState("send", sending and not Orders.on and tostring(left) or "Off", sending and not Orders.on)
        Shell.navState("receive", cfg.autoAccept and "On" or "Off", cfg.autoAccept)
        Shell.navState("activity", tostring(stats.trades), stats.trades > 0)
    end)

    -- =========================================================================
    -- Start
    -- =========================================================================
    STATE.connect(LocalPlayer.Idled, function()
        if cfg.antiAfk then
            pcall(function()
                local user = game:GetService("VirtualUser")
                user:CaptureController()
                user:ClickButton2(Vector2.new())
            end)
        end
    end)
    STATE.spawn(function()
        local folder = ReplicatedStorage:WaitForChild("Remotes", 60)
        remotes.call = folder and folder:WaitForChild("Trade", 60)
        remotes.event = folder and folder:WaitForChild("TradeEv", 60)
        if not remotes.call or not remotes.event then
            return notify("Trade Not Found", "The game was updated. Trading is off until the script is updated.", 8)
        end
        STATE.connect(remotes.event.OnClientEvent, onTradeEvent)
        local ok, err = pcall(loadGame)
        if not ok then
            warn("[QBX] game data: " .. tostring(err))
            return notify("Inventory Not Loaded", "The game data could not be read. Run the script again.", 8)
        end
        if not refresh() then
            return notify("Inventory Not Loaded", "The game data could not be read. Run the script again.", 8)
        end
        Game.ready = true
        settling = true
        local settled = settleOld()
        settling = false
        if not settled then
            notify("Check Needed", "The last trade could not be confirmed. Open the Send page.", 8)
        end
        STATE.spawn(function()
            while STATE.alive() do
                local fine, problem = pcall(receiveStep)
                if not fine then warn("[QBX] receive: " .. tostring(problem)) end
                task.wait(0.2)
            end
        end)
        if Orders.key then STATE.spawn(Orders.background) end
        -- Gems, offers and prices for the two pages
        if Game.Exchange and Game.Banner then
            STATE.spawn(function()
                local priced, usual = -600, -600
                while STATE.alive() do
                    pcall(Gacha.look)
                    Market.seen = Market.data()
                    ui.dirty = true
                    if ui.page == "exchange" or ui.page == "snipe" then pcall(Work.ready, 20) end
                    if ui.page == "exchange" and os.clock() - priced > 90 then
                        priced = os.clock()
                        pcall(Market.preview)
                    end
                    if ui.page == "snipe" then
                        if os.clock() - usual > 180 then
                            usual = os.clock()
                            pcall(Snipe.preview)
                        end
                        -- Live prices of the targets, also while Auto Snipe is off
                        for id, target in pairs(not Snipe.on and table.clone(cfg.snipe) or {}) do
                            if Game.byId[id] and ui.page == "snipe" then pcall(Snipe.look, Game.byId[id], target, 20) end
                        end
                    end
                    task.wait(1)
                end
            end)
        end
        if next(cfg.bids) then
            notify("Buy Offer Still Open", "Turn on Auto Snipe to go on, or use Take Gems Back on the Snipe page.", 8)
        end
        while STATE.alive() do
            task.wait(2)
            if not sending then refresh() end
        end
    end)
    STATE.onCleanup(function()
        sending = false
        sendToken = sendToken + 1
        Market.on, Gacha.on, Snipe.on = false, false, false
        -- An open send trade is cancelled; the saved batch is checked on the next start
        if live() and session.role == "send" and remotes.call then
            task.spawn(function() pcall(function() remotes.call:InvokeServer("cancel") end) end)
        end
    end)
end

-- Standalone Execution Guard
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
