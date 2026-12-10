-- QUANTUMBLOXHUB — Anime Pixel Legends W Service SDK Runtime State & Remotes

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
}

M.dataReady = false
M.invDirty = true
M.actionsCount = 0
M.cooldowns = {}
M.crestRarityById = {}
M.redeemedCodes = {}
M.codeReqLevel = {}
M.sessionSummons = 0
M.sessionNewFighters = 0
M.sessionTrades = 0
M.lossStreak = 0
M.restUntil = 0
M.pendingDefeat = false
M.activeBattleOwner = nil
M.activeModeLabel = "Idle"
M.lastGuildBossView = nil

local statCache = {}
local lastStatus = ""
local lastInfo = ""
local lastActionsFlush = 0
local remoteCache = {}

function M.trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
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

function M.setInfo(text)
    local clean = tostring(text or ""):sub(1, 100)
    if clean == lastInfo then
        return
    end
    lastInfo = clean
    pcall(api.set_info, clean)
end

function M.bumpActions()
    M.actionsCount = M.actionsCount + 1
    local now = api.now()
    if (now - lastActionsFlush) >= 1.5 then
        lastActionsFlush = now
        M.setStat("Actions", M.actionsCount)
    end
end

function M.flushActions()
    M.setStat("Actions", M.actionsCount)
end

function M.isCooling(key)
    return (M.cooldowns[key] or 0) > api.now()
end

function M.setCooldown(key, sec)
    M.cooldowns[key] = api.now() + (tonumber(sec) or 5)
end

local PRESET_OVERRIDES = {
    ["Basic Rotation"] = {
        finishTutorial = true,
        autoClaimCodes = true,
        autoStory = true,
        keepAutoBattleOn = true,
        retryDefeat = true,
        autoFreeSummon = true,
        autoClaimRewards = true,
        autoEquipSmartTeam = true,
        autoSpendDuplicates = true,
        autoUseXpScrolls = true,
        autoAwakenTeam = true,
        autoEquipBestGear = true,
        autoUpgradeGear = true,
        autoHatchPets = true,
        autoEquipBestPet = true,
        autoGuildClaimsCheckIn = true,
        autoOpenGuildAndWbBags = true,
        auctionAutoClaimMail = true,
    },
    ["Gem Farm"] = {
        finishTutorial = true,
        autoClaimCodes = true,
        autoStory = true,
        keepAutoBattleOn = true,
        retryDefeat = true,
        autoFreeSummon = true,
        autoSummonWithGems = false,
        autoClaimRewards = true,
        autoWorldBoss = true,
        autoBossRush = true,
        autoEquipSmartTeam = true,
        autoSpendDuplicates = true,
        autoUseXpScrolls = true,
        autoEquipBestGear = true,
        autoUpgradeGear = false,
        autoReforgeGear = false,
        autoEquipBestPet = true,
        autoGuildClaimsCheckIn = true,
        dailyGuildDonation = false,
        autoOpenGuildAndWbBags = true,
        auctionAutoClaimMail = true,
    },
    ["Summon Focus (Divine & Secret)"] = {
        finishTutorial = true,
        autoClaimCodes = true,
        autoStory = true,
        keepAutoBattleOn = true,
        retryDefeat = true,
        autoFreeSummon = true,
        autoSummonWithGems = true,
        autoClaimRewards = true,
        autoWorldBoss = true,
        autoBossRush = true,
        autoEquipSmartTeam = true,
        autoSpendDuplicates = true,
        autoUseXpScrolls = true,
        autoEquipBestGear = true,
        autoUpgradeGear = false,
        autoReforgeGear = false,
        autoEquipBestPet = true,
        autoGuildClaimsCheckIn = true,
        dailyGuildDonation = false,
        autoOpenGuildAndWbBags = true,
        auctionAutoClaimMail = true,
    },
}

function M.getProgressMode()
    return tostring(config.AutomationProgress or "Custom (Manual)")
end

function M.isAplEnabled(key, fallbackVal)
    local mode = M.getProgressMode()
    local preset = PRESET_OVERRIDES[mode]
    if preset and preset[key] ~= nil then
        return preset[key] == true
    end
    return fallbackVal == true
end

function M.getAplVal(_key, defaultVal)
    return defaultVal
end

function M.effectiveGemReserve(extraReserve)
    local baseRes = tonumber(M.getAplVal("keepGemsInReserve", config.KeepGemsReserve)) or 0
    local globRes = tonumber(M.getAplVal("globalGemReserve", 0)) or 0
    return math.max(globRes, baseRes, tonumber(extraReserve) or 0)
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
        M.bumpActions()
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
        M.bumpActions()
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

local function isWhitelistedTrader(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    local target = M.trim(tostring(config.TargetUsername or ""))
    if target ~= "" and string.lower(name) == string.lower(target) then
        return true
    end
    local raw = tostring(M.getAplVal("tradeWhitelistUsernames", ""))
    if raw == "" then
        return false
    end
    local lowName = string.lower(name)
    for tok in raw:gmatch("[^,%s;]+") do
        if string.lower(tok) == lowName then
            return true
        end
    end
    return false
end

local function listHasOption(list, opt)
    if type(list) ~= "table" then return false end
    local want = string.lower(tostring(opt or ""))
    for _, v in ipairs(list) do
        if string.lower(tostring(v or "")) == want then
            return true
        end
    end
    return false
end

local function stageSelectedTradeItems()
    local sel = config.TradeItemsToSend
    if type(sel) ~= "table" or #sel == 0 then return end
    local d = M.d
    local added = 0
    local maxAdds = 6

    if listHasOption(sel, "Unopened Secret Items") and type(d.packs) == "table" then
        for pk, cnt in pairs(d.packs) do
            if added >= maxAdds then break end
            local n = tonumber(cnt) or 0
            if n > 0 then
                M.safeInvoke("Trade", "add", "egg", tostring(pk), math.floor(n))
                added = added + 1
                api.wait(0.2)
            end
        end
    end
    if listHasOption(sel, "Eggs") then
        if added < maxAdds and (tonumber(d.petEggs) or 0) > 0 then
            M.safeInvoke("Trade", "add", "egg", "pet", math.floor(tonumber(d.petEggs)))
            added = added + 1
            api.wait(0.2)
        end
        if added < maxAdds and (tonumber(d.beastEggs) or 0) > 0 then
            M.safeInvoke("Trade", "add", "egg", "beast", math.floor(tonumber(d.beastEggs)))
            added = added + 1
            api.wait(0.2)
        end
    end
    if (listHasOption(sel, "Divine (Soul King)") or listHasOption(sel, "Secret Fighters")) and type(d.owned) == "table" then
        for fid in pairs(d.owned) do
            if added >= maxAdds then break end
            local norm = string.lower((tostring(fid):gsub("[%s%-_]+", "")))
            local isSK = DATA.SOUL_KING_IDS[norm] or norm:find("soulking", 1, true) ~= nil
            local isSec = (not isSK) and (DATA.SECRET_FIGHTER_IDS[norm] or norm:find("secret", 1, true) ~= nil)
            if (isSK and listHasOption(sel, "Divine (Soul King)")) or (isSec and listHasOption(sel, "Secret Fighters")) then
                M.safeInvoke("Trade", "add", "char", tostring(fid))
                added = added + 1
                api.wait(0.2)
            end
        end
    end
    if listHasOption(sel, "Pets") and type(d.petBag) == "table" then
        for pid in pairs(d.petBag) do
            if added >= maxAdds then break end
            if tostring(pid) ~= tostring(d.petId or "") then
                M.safeInvoke("Trade", "add", "pet", tostring(pid))
                added = added + 1
                api.wait(0.2)
            end
        end
    end
    if listHasOption(sel, "Gear") and type(d.gear) == "table" then
        local eq = {}
        if type(d.equip) == "table" then
            for _, slots in pairs(d.equip) do
                if type(slots) == "table" then
                    for _, gid in pairs(slots) do eq[tostring(gid)] = true end
                end
            end
        end
        for gid in pairs(d.gear) do
            if added >= maxAdds then break end
            if not eq[tostring(gid)] then
                M.safeInvoke("Trade", "add", "gear", tostring(gid))
                added = added + 1
                api.wait(0.2)
            end
        end
    end
end

function M.bindRemotes()
    local remotes = rs and rs:wait_for_child("Remotes", 60)
    if not remotes then
        error("[QBX-SDK] ReplicatedStorage.Remotes missing")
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
            if evType == "request" and type(payload) == "table" and payload.fromId then
                local fromName = tostring(payload.from or "")
                local acceptMode = string.lower(tostring(M.getAplVal("tradeAcceptFrom", "Whitelist")))
                local allowed = (acceptMode == "anyone" or acceptMode == "all") or isWhitelistedTrader(fromName)
                if M.isAplEnabled("tradeAutoAccept", config.AutoAcceptTrade) and allowed then
                    api.spawn(function()
                        api.wait(0.35)
                        M.safeInvoke("Trade", "yes", payload.fromId)
                    end)
                elseif M.isAplEnabled("tradeAutoDeclineOutsideWhitelist", false) and not allowed then
                    api.spawn(function()
                        api.wait(0.35)
                        M.safeInvoke("Trade", "no", payload.fromId)
                    end)
                end
            elseif (evType == "open" or evType == "update") and type(payload) == "table" then
                local maxTrades = math.max(0, math.floor(tonumber(M.getAplVal("tradeTradesBeforeReset", 0)) or 0))
                local underCap = (maxTrades == 0) or (M.sessionTrades < maxTrades)
                if evType == "open" and config.AutoSendTrade == true and underCap then
                    local partner = tostring(payload.other or payload.with or payload.partner or "")
                    local target = M.trim(tostring(config.TargetUsername or ""))
                    if target == "" or partner == "" or string.lower(partner) == string.lower(target) then
                        api.spawn(function()
                            api.wait(0.35)
                            pcall(stageSelectedTradeItems)
                            api.wait(0.35)
                            M.safeInvoke("Trade", "ready", true)
                        end)
                    end
                elseif (M.isAplEnabled("tradeAutoReady", config.AutoAcceptTrade) or config.AutoSendTrade == true) and underCap and payload.youReady == false then
                    api.spawn(function()
                        api.wait(0.45)
                        M.safeInvoke("Trade", "ready", true)
                    end)
                end
            elseif evType == "done" then
                M.sessionTrades = M.sessionTrades + 1
                M.setStat("Trades", M.sessionTrades)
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

function M.formatNumber(n)
    local v = tonumber(n) or 0
    if v >= 1e9 then
        return string.format("%.2fB", v / 1e9)
    elseif v >= 1e6 then
        return string.format("%.2fM", v / 1e6)
    elseif v >= 1e3 then
        return string.format("%.1fK", v / 1e3)
    end
    return tostring(math.floor(v))
end

return M
