--[[
    QUANTUMBLOXHUB - Anime Pixel Legends: Checker & Trade (v1.1.0)
    Windows & Mobile Executor

    Checker   Counts Secret and Divine fighters in the Bag, gear (scythes first) and pets.
    Send      Sends the amounts you choose to one player.
    Receive   Accepts and readies trades from the players you choose. Never gives items.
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

    Thread rule: requiring game modules lowers the thread identity, so the GUI is only touched
    from RenderStepped and from clicks. Everything else stores plain Lua values.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local MODULE_VERSION = "v1.1.0"
local TARGET_PLACE_ID = 127888232241302
local TARGET_GAME_ID = 10774764208
local MAX_THINGS = 8 -- server limit: "Up to 8 things per trade"

local M = {}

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
                if key == "pending" and type(value) == "table" then
                    cfg.pending = value
                elseif cfg[key] ~= nil and type(cfg[key]) == type(value) then
                    cfg[key] = value
                end
            end
        end)
    end

    -- =========================================================================
    -- Game data (official modules, read only)
    -- =========================================================================
    local Game = { ready = false, catalog = {}, byId = {}, names = {}, inv = nil }
    local GROUPS = {
        { id = "egg", title = "Bag Fighters", short = "Fighters", icon = "users" },
        { id = "gear", title = "Heroes Gear", short = "Gear", icon = "swords" },
        { id = "pet", title = "Pets", short = "Pets", icon = "leaf" },
    }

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
    local function safe(fn, ...)
        local ok, value = pcall(fn, ...)
        return ok, value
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
                    table.insert(slot.units, { id = id, rank = tonumber(piece.l) or 0 })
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
                    table.insert(slot.units, { id = id, rank = tonumber(pet.st) or 0 })
                end
            end
        end
        for _, item in ipairs(Game.catalog) do
            local slot = inv.items[item.id]
            if item.kind ~= "egg" then
                -- Lowest level or star first, so upgraded copies stay as long as possible
                table.sort(slot.units, function(a, b)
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
    local Orders = { on = false, job = nil, tries = {}, app = "Looking for the PC app", tone = "muted", mode = nil, waiting = 0, sent = 0, count = 0, view = "" }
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
    Kit.paragraph(itemsCard.body, "Equipped items are never sent. Copies with the lowest level or stars go first.", 14, "muted")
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
    local sendFolders = {}
    for _, group in ipairs(GROUPS) do
        local folder = { rows = {} }
        folder.view = Kit.folder(itemsCard.body, group.title, nil, function(body)
            folder.buttons = Kit.buttons(body, {
                { "All " .. group.short, "check", function() fillGroup(group.id, true) end },
                { "Clear " .. group.short, "close", function() fillGroup(group.id, false) end },
            })
            folder.empty = Kit.label(body, "Nothing here can be traded now.", 14, "muted")
            for _, item in ipairs(Game.catalog) do
                if item.kind == group.id then
                    local field, row = Kit.stepper(body, item.name, item.rarity, function(step)
                        setAmount(item.id, (cfg.plan[item.id] or 0) + step)
                    end, function(text)
                        setAmount(item.id, text)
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
                        local free = freeOf(item.id)
                        setAmount(item.id, (cfg.plan[item.id] or 0) >= free and 0 or free)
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
        sendFolders[group.id] = folder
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

    -- Page 4: Orders, only when the PC app left its key here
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
        Shell.navState("orders", Orders.on and "On" or "Off", Orders.on)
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

    -- Page 5: Activity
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
    local function paintSend()
        for _, group in ipairs(GROUPS) do
            local folder, names, count, shown = sendFolders[group.id], {}, 0, 0
            for _, item in ipairs(Game.catalog) do
                local n = item.kind == group.id and cfg.plan[item.id] or 0
                if n > 0 then
                    count = count + n
                    table.insert(names, n .. "x " .. item.name)
                end
            end
            folder.view.info(count > 0 and table.concat(names, ", ") or "Nothing selected", tostring(count), count == 0 and "muted" or nil)
            for _, line in ipairs(folder.rows) do
                local slot, n = Game.inv.items[line.item.id], cfg.plan[line.item.id] or 0
                local visible = slot.free > 0 or n > 0
                Kit.set(line.row, "Visible", visible)
                if visible then shown = shown + 1 end
                if line.note then Kit.set(line.note, "Text", line.item.rarity .. ", " .. slot.free .. " can be sent") end
                line.fill.text(n > 0 and n >= slot.free and "Clear" or "All")
                if not line.field:IsFocused() then Kit.set(line.field, "Text", tostring(n)) end
            end
            if folder.empty then
                Kit.set(folder.empty, "Visible", shown == 0)
                Kit.set(folder.buttons, "Visible", shown > 0)
            end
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
            paintSend()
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
        Shell.navState("checker", Game.ready and "Live" or "Loading", Game.ready)
        Shell.navState("send", sending and not Orders.on and left .. " left" or "Off", sending and not Orders.on)
        Shell.navState("receive", cfg.autoAccept and "Auto accept on" or "Off", cfg.autoAccept)
        Shell.navState("activity", stats.trades .. (stats.trades == 1 and " trade" or " trades"), stats.trades > 0)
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
        while STATE.alive() do
            task.wait(2)
            if not sending then refresh() end
        end
    end)
    STATE.onCleanup(function()
        sending = false
        sendToken = sendToken + 1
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
