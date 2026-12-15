-- QUANTUMBLOXHUB — Anime Pixel Legends KAITUN SDK (Secret Hunter) Runtime State & Protections

local DATA = require("./data")

local M = {}

local rs = api.service("ReplicatedStorage")
local playersSvc = api.service("Players")
local lp = api.local_player()

M.rs = rs
M.playersSvc = playersSvc
M.lp = lp
M.DATA = DATA

M.d = {
    gems = 0,
    ore = 0,
    level = 1,
    wave = 0,
    tut = 0,
    auto = false,
    speed = 1,
    owned = {},
    team = {},
    dupes = {},
    scrolls = {},
    equip = {},
    gear = {},
    petBag = {},
    crests = {},
    medals = {},
    evo = {},
    frags = {},
    foods = {},
    story = {},
    storyAuto = false,
    inStory = false,
    defeated = false,
    smithPending = nil,
    crestPending = nil,
    guild = "",
    wb = nil,
    wbBags = 0,
    lootBags = 0,
    reviveTokens = 0,
    freeAt = 0,
    now = 0,
    crestTokens = 0,
    petEggs = 0,
    beastEggs = 0,
    petId = nil,
    world = 1,
    packs = {},
}

M.dataReady = false
M.invDirty = true
M.licenseRevoked = false
M.cooldowns = {}
M.redeemedCodes = {}
M.codeReqLevel = {}
M.sessionSummons = tonumber(api.recall("qbx_aplk_summons")) or 0
M.sessionDeliveries = tonumber(api.recall("qbx_aplk_deliveries")) or 0
M.lossStreak = 0
M.restUntil = 0
M.pendingDefeat = false
M.activeBattleOwner = nil
M.eventStartedAt = 0

-- Trade session runtime state (managed by trade.lua)
M.tradeSession = {
    active = false,
    partner = "",
    stagedCount = 0,
    stagedHighPriority = false,
    confirmed = false,
    lastEventAt = 0,
}

local statCache = {}
local lastStatus = ""
local remoteCache = {}

function M.trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.normKey(raw)
    return string.lower((tostring(raw or ""):gsub("[%s%-_]+", "")))
end

function M.setStat(name, val)
    if statCache[name] == val then
        return
    end
    statCache[name] = val
    pcall(api.set_stat, name, val)
end

function M.setStatus(text)
    local clean = tostring(text or ""):sub(1, 80)
    if clean == "" or clean == lastStatus then
        return
    end
    lastStatus = clean
    pcall(api.set_status, clean)
end

function M.isCooling(key)
    return (M.cooldowns[key] or 0) > api.now()
end

function M.setCooldown(key, sec)
    M.cooldowns[key] = api.now() + (tonumber(sec) or 5)
end

function M.listContainsCI(list, val)
    if type(list) ~= "table" or not val then
        return false
    end
    local q = string.lower(tostring(val))
    for _, v in ipairs(list) do
        if string.lower(tostring(v or "")) == q then
            return true
        end
    end
    return false
end

function M.hasReceiversConfigured()
    local raw = M.trim(tostring(config.MainAccountUsernames or ""))
    return raw ~= ""
end

function M.isDeliveryCategoryEnabled(catName)
    if not M.hasReceiversConfigured() then
        return false
    end
    return M.listContainsCI(config.ItemsToSend, catName)
end

function M.resolveDivineName(fid)
    local low = string.lower(tostring(fid or ""))
    local norm = M.normKey(fid)
    if DATA.DIVINE_FIGHTER_ALIASES[low] then
        return DATA.DIVINE_FIGHTER_ALIASES[low]
    end
    if DATA.DIVINE_FIGHTER_ALIASES[norm] then
        return DATA.DIVINE_FIGHTER_ALIASES[norm]
    end
    if norm:find("soulking", 1, true) ~= nil then
        return "Soul King"
    end
    return nil
end

function M.resolveSecretFighterName(fid)
    if M.resolveDivineName(fid) ~= nil then
        return nil
    end
    local low = string.lower(tostring(fid or ""))
    local norm = M.normKey(fid)
    if DATA.SECRET_FIGHTER_ALIASES[low] then
        return DATA.SECRET_FIGHTER_ALIASES[low]
    end
    if DATA.SECRET_FIGHTER_ALIASES[norm] then
        return DATA.SECRET_FIGHTER_ALIASES[norm]
    end
    if norm:find("secret", 1, true) ~= nil then
        return tostring(fid)
    end
    return nil
end

function M.resolveSecretPetName(petObj, pid)
    local candidates = {}
    if type(petObj) == "table" then
        if petObj.name then table.insert(candidates, tostring(petObj.name)) end
        if petObj.id then table.insert(candidates, tostring(petObj.id)) end
    end
    if pid then table.insert(candidates, tostring(pid)) end
    for _, raw in ipairs(candidates) do
        local low = string.lower(raw)
        local norm = M.normKey(raw)
        if DATA.SECRET_PET_ALIASES[low] then
            return DATA.SECRET_PET_ALIASES[low]
        end
        if DATA.SECRET_PET_ALIASES[norm] then
            return DATA.SECRET_PET_ALIASES[norm]
        end
    end
    if type(petObj) == "table" and (tonumber(petObj.r) or 0) >= 6 then
        return tostring(petObj.name or petObj.id or pid or "Secret Pet")
    end
    return nil
end

function M.isFighterCopyReservedForTrade(fid)
    if not M.isDeliveryCategoryEnabled("Secret and Divine copies") then
        return false
    end
    local canon = M.resolveDivineName(fid) or M.resolveSecretFighterName(fid)
    if not canon then
        return false
    end
    local sel = config.SecretDivineCopiesToSend
    if type(sel) ~= "table" or #sel == 0 then
        return false
    end
    return M.listContainsCI(sel, canon) or M.listContainsCI(sel, tostring(fid))
end

function M.getWornGearSet(d)
    local worn = {}
    local eq = type(d and d.equip) == "table" and d.equip or {}
    for _, slots in pairs(eq) do
        if type(slots) == "table" then
            for _, gid in pairs(slots) do
                if type(gid) == "string" and gid ~= "" then
                    worn[gid] = true
                end
            end
        end
    end
    return worn
end

function M.isGearReservedForTrade(gid, g, d, wornSet)
    if type(g) ~= "table" then
        return false
    end
    if not M.isDeliveryCategoryEnabled("Gear") then
        return false
    end
    -- Locked, worn, and pending-reforge pieces always stay protected
    if g.lk == true then
        return false
    end
    local worn = wornSet or M.getWornGearSet(d or M.d)
    if worn[tostring(gid)] then
        return false
    end
    local pendingId = type((d or M.d).smithPending) == "table" and (d or M.d).smithPending.id or nil
    if pendingId and tostring(pendingId) == tostring(gid) then
        return false
    end
    local rName = DATA.RARITY_NAMES[tonumber(g.r) or 1] or "Common"
    return M.listContainsCI(config.GearRaritiesToSend, rName)
end

function M.isPetReservedForTrade(pid, p)
    if type(p) ~= "table" or p.lk == true then
        return false
    end
    if not M.isDeliveryCategoryEnabled("Pets") then
        return false
    end
    local canon = M.resolveSecretPetName(p, pid)
    if not canon then
        return false
    end
    local sel = config.PetsToSend
    if type(sel) ~= "table" or #sel == 0 then
        return false
    end
    return M.listContainsCI(sel, canon) or M.listContainsCI(sel, tostring(p.id or ""))
end

function M.getLevel(d)
    local g = d or M.d
    local lv = tonumber(g.level) or 0
    if lv <= 0 and M.lp then
        local ok, attr = pcall(api.get_attribute, M.lp, "Level")
        if ok and tonumber(attr) then
            lv = tonumber(attr)
        end
    end
    return math.max(1, math.floor(lv))
end

function M.getWorld1StoryStage(d)
    local g = d or M.d
    if type(g.story) ~= "table" then
        return 0
    end
    local prog = g.story[1] or g.story["1"]
    if type(prog) ~= "table" then
        return 0
    end
    local cleared = 0
    for i = 1, 60 do
        if (tonumber(prog[i]) or 0) > 0 then
            cleared = i
        end
    end
    return cleared
end

function M.getRemote(name)
    if remoteCache[name] then
        return remoteCache[name]
    end
    if M.remotes then
        local r = M.remotes:child(name)
        if r then
            remoteCache[name] = r
            return r
        end
    end
    return nil
end

function M.safeFire(name, ...)
    local rem = M.getRemote(name)
    if not rem then
        return false, "RemoteEvent missing: " .. tostring(name)
    end
    local ok, err = pcall(api.fire_server, rem, ...)
    if ok then
        return true, nil
    end
    return false, tostring(err)
end

function M.safeInvoke(name, ...)
    local rem = M.getRemote(name)
    if not rem then
        return false, "RemoteFunction missing: " .. tostring(name)
    end
    local ok, res = pcall(api.invoke_server, rem, ...)
    if ok then
        return true, res
    end
    return false, tostring(res)
end

local function mergeData(dst, src)
    if type(dst) ~= "table" or type(src) ~= "table" then
        return src
    end
    for k, v in pairs(src) do
        if type(v) == "table" and type(dst[k]) == "table" then
            mergeData(dst[k], v)
        else
            dst[k] = v
        end
    end
    return dst
end

function M.registerTradeEventHandler(fn)
    M._tradeEventHandler = fn
end

function M.bindRemotes()
    local remotes = rs and rs:wait_for_child("Remotes", 60)
    if not remotes then
        error("[QBX-APL-KAITUN] ReplicatedStorage.Remotes missing")
    end
    M.remotes = remotes

    local dataRem = remotes:child("Data")
    if dataRem then
        dataRem:on(function(payload)
            if type(payload) == "table" then
                mergeData(M.d, payload)
                M.dataReady = true
                M.invDirty = true
                if M.d.defeated == false or M.d.inStory == true then
                    M.pendingDefeat = false
                end
            end
        end)
    end

    local battleRem = remotes:child("Battle")
    if battleRem then
        battleRem:on(function(evType, payload)
            local evLow = string.lower(tostring(evType or ""))
            if evLow == "defeat" or evLow == "revive" or evLow == "lost" or (type(payload) == "table" and payload.lost == true) then
                M.pendingDefeat = true
            elseif evLow == "win" or evLow == "start" or evLow == "wave" then
                M.pendingDefeat = false
                if evLow == "win" then
                    M.lossStreak = 0
                end
            end
        end)
    end

    local tradeEv = remotes:child("TradeEv")
    if tradeEv then
        tradeEv:on(function(evType, payload)
            if type(M._tradeEventHandler) == "function" then
                pcall(M._tradeEventHandler, evType, payload)
            end
        end)
    end

    api.spawn(function()
        api.wait(0.8)
        for _ = 1, 2 do
            if M.dataReady then
                break
            end
            local resyncRem = remotes:child("Resync")
            if resyncRem then
                pcall(api.fire_server, resyncRem)
            end
            api.wait(2.5)
        end
    end)

    return remotes
end

function M.countTable(t)
    if type(t) ~= "table" then
        return 0
    end
    local n = 0
    for _ in pairs(t) do
        n = n + 1
    end
    return n
end

return M
