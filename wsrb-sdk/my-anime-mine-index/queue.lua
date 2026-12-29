-- QUANTUMBLOXHUB — Complete Index SDK: files the accounts of one folder share
-- main.json          written by the main account only: whose turn it is and the next trade
-- senders/<uid>.json written by that bot only: what it misses, what is registered, what it owns
-- loans/<uid>.json   written by the main account only: units out with that bot
-- One writer per file, so two accounts never overwrite each other.

local S = require("./state")

local Q = {}

local ROOT = "complete-index"
local MAIN = ROOT .. "/main.json"

Q.HEARTBEAT = 20
Q.OFFLINE = 120

local lastText = {}
local lastWrite = {}

local function read(path)
    local ok, text = pcall(api.read_file, path)
    if not ok or type(text) ~= "string" or text == "" then
        return nil
    end
    local okJson, data = pcall(api.json_decode, text)
    return okJson and type(data) == "table" and data or nil
end

-- The same content always gives the same text, whatever order the table is walked in
local function fingerprint(v)
    if type(v) ~= "table" then
        return tostring(v)
    end
    local parts = {}
    for k, x in pairs(v) do
        table.insert(parts, tostring(k) .. "=" .. fingerprint(x))
    end
    table.sort(parts)
    return "{" .. table.concat(parts, ",") .. "}"
end

-- Writes when something changed, or as a sign of life every 20 s. Returns false when the write failed.
local function write(path, data, stamp)
    local prevHb = data.hb
    data.hb = nil
    local body = fingerprint(data)
    local now = api.now()
    if lastText[path] == body and (not stamp or now - (lastWrite[path] or -math.huge) < Q.HEARTBEAT) then
        data.hb = prevHb
        return true
    end
    data.hb = math.floor(api.time())
    local ok, err = pcall(api.write_file, path, api.json_encode(data))
    if ok then
        lastText[path] = body
        lastWrite[path] = now
        return true
    end
    S.log("Could not save " .. path .. ": " .. tostring(err))
    return false
end

function Q.isAlive(data)
    return type(data) == "table" and api.time() - (tonumber(data.hb) or 0) < Q.OFFLINE
end

function Q.readMain()
    return read(MAIN)
end

function Q.writeMain(data)
    return write(MAIN, data, true)
end

function Q.readSender(uid)
    return read(ROOT .. "/senders/" .. tostring(uid) .. ".json")
end

function Q.writeSender(uid, data)
    return write(ROOT .. "/senders/" .. tostring(uid) .. ".json", data, true)
end

function Q.readLoan(uid)
    return read(ROOT .. "/loans/" .. tostring(uid) .. ".json")
end

function Q.writeLoan(uid, data)
    return write(ROOT .. "/loans/" .. tostring(uid) .. ".json", data, false)
end

function Q.listSenders()
    local out = {}
    local ok, files = pcall(api.list_files, ROOT .. "/senders")
    for _, path in ipairs(ok and type(files) == "table" and files or {}) do
        local uid = tonumber(tostring(path):match("(%d+)%.json$"))
        local data = uid and Q.readSender(uid) or nil
        if data then
            data.uid = uid
            table.insert(out, data)
        end
    end
    return out
end

-- The next bot to serve: bots that still hold units first, then the longest wait, skipped bots last.
function Q.pick(senders, main, run)
    local now = api.time()
    local best, bestRank, waiting, done = nil, nil, 0, 0
    for _, b in ipairs(senders) do
        local key = tostring(b.uid)
        local owes = (main.owes or {})[key] == true
        local skip = (main.skips or {})[key] or {}
        if b.run == run and b.state == "done" and not owes then
            done = done + 1
        elseif Q.isAlive(b) and b.run == run then
            waiting = waiting + 1
            if (b.state == "waiting" or b.state == "serving") and now >= (tonumber(skip.till) or 0) then
                local rank = { owes and 0 or 1, tonumber(skip.n) or 0, tonumber(b.q) or 0, b.uid }
                local better = best == nil
                for i = 1, 4 do
                    if better or rank[i] ~= bestRank[i] then
                        better = better or rank[i] < bestRank[i]
                        break
                    end
                end
                if better then
                    best, bestRank = b, rank
                end
            end
        end
    end
    return best, waiting, done
end

return Q
