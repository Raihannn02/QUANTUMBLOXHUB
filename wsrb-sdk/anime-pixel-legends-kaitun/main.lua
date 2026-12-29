-- QUANTUMBLOXHUB — W Service (wsrb.org) Native SDK Bundle: Anime Pixel Legends KAITUN (Secret Hunter)
-- Isolated Track B Cloud Native SDK (1.0 tab, 0 game LocalScripts, Secret Hunter + Safe Trade to Main).

local S = require("./state")
local F = require("./features")
local T = require("./trade")
local DATA = S.DATA

-- 1. Bind Game Remotes Immediately Before Any Yield
S.bindRemotes()

-- 2. Presence ping for the dashboard bot counter (max 1x per 20m across rejoins, the script never waits for it)
api.spawn(function()
    local username = S.lp and S.lp:name() or "Player"
    local seed = 0
    for i = 1, #username do
        seed = seed + string.byte(username, i) * i
    end
    api.wait(5 + (seed % 120))
    local now = math.floor(api.time())
    if now - (tonumber(api.recall("qbx_ping_ts")) or 0) < 1200 then
        return
    end
    api.remember("qbx_ping_ts", tostring(now))
    pcall(api.http, {
        url = "https://quantumbloxhub.my.id/api/sdk/ping",
        method = "POST",
        headers = { ["Content-Type"] = "application/json", ["x-qbh-client"] = "wsrb-sdk" },
        body = api.json_encode({ username = username, gameId = "anime-pixel-legends-kaitun" }),
    })
end)

S.setStat("HealthStatus", "Healthy")

-- 3. Track Stats Telemetry Updater (15 Stats <= 16 W Service Limit)
local function updateTrackStats()
    local d = S.d
    local lv = S.getLevel(d)
    local storyStage = math.max(S.getWorld1StoryStage(d), tonumber(S.localClearedStage) or 0)
    local gems = math.floor(tonumber(d.gems) or 0)
    local beastEggs = math.floor(tonumber(d.beastEggs) or 0)
    local petEggs = math.floor(tonumber(d.petEggs) or 0)

    local soulKingTotal = 0
    local secretFighterTotal = 0
    local countedOwned = {}
    if type(d.owned) == "table" then
        for fid, _ in pairs(d.owned) do
            local key = tostring(fid)
            if not countedOwned[key] then
                countedOwned[key] = true
                if S.resolveDivineName(fid) then
                    soulKingTotal = soulKingTotal + 1
                elseif S.resolveSecretFighterName(fid) then
                    secretFighterTotal = secretFighterTotal + 1
                end
            end
        end
    end
    if type(d.dupes) == "table" then
        for fid, cnt in pairs(d.dupes) do
            local n = math.floor(tonumber(cnt) or 0)
            if n > 0 then
                if S.resolveDivineName(fid) then
                    soulKingTotal = soulKingTotal + n
                elseif S.resolveSecretFighterName(fid) then
                    secretFighterTotal = secretFighterTotal + n
                end
            end
        end
    end
    if type(d.packs) == "table" then
        for pk, cnt in pairs(d.packs) do
            local n = math.floor(tonumber(cnt) or 0)
            if n > 0 then
                if S.resolveDivineName(pk) then
                    soulKingTotal = soulKingTotal + n
                elseif S.resolveSecretFighterName(pk) then
                    secretFighterTotal = secretFighterTotal + n
                end
            end
        end
    end

    local secretPets = 0
    if type(d.petBag) == "table" then
        for pid, p in pairs(d.petBag) do
            if type(p) == "table" and S.resolveSecretPetName(p, pid) ~= nil then
                secretPets = secretPets + 1
            end
        end
    end

    local mythicGear = 0
    local scytheMaw = 0
    if type(d.gear) == "table" then
        local worn = S.getWornGearSet(d)
        local pendingId = type(d.smithPending) == "table" and d.smithPending.id or nil
        for gid, piece in pairs(d.gear) do
            if type(piece) == "table" then
                if S.isScytheOrMawGear(piece) or (tonumber(piece.r) or 0) >= 6 then
                    scytheMaw = scytheMaw + 1
                end
                if not piece.lk and not worn[tostring(gid)] and tostring(gid) ~= tostring(pendingId or "") then
                    local rName = string.lower(DATA.RARITY_NAMES[tonumber(piece.r) or 1] or "common")
                    if DATA.MYTHIC_PLUS_RARITY_SET[rName] or S.isSpecialGearPiece(piece) then
                        mythicGear = mythicGear + 1
                    end
                end
            end
        end
    end

    local rareHoldings = secretFighterTotal + soulKingTotal + secretPets + scytheMaw

    S.setStat("Level", lv)
    S.setStat("StoryStage", storyStage)
    S.setStat("TradeReady", lv >= 25 and "Yes" or "No")
    S.setStat("Gems", gems)
    S.setStat("Summons", S.sessionSummons)
    S.setStat("RareHoldings", rareHoldings)
    S.setStat("SoulKing", soulKingTotal)
    S.setStat("SecretFighter", secretFighterTotal)
    S.setStat("SecretPets", secretPets)
    S.setStat("BeastEggs", beastEggs)
    S.setStat("PetEggs", petEggs)
    S.setStat("ScytheMaw", scytheMaw)
    S.setStat("MythicGear", mythicGear)
    S.setStat("Deliveries", S.sessionDeliveries)

    if not S.tradeSession.active then
        S.setStatus("Secret Hunter · Lv " .. tostring(lv) .. " · S" .. tostring(storyStage))
    end
end

-- 4. Wait briefly for initial Data replication
S.setStatus("Syncing APL Data...")
for _ = 1, 20 do
    if S.dataReady then
        break
    end
    api.wait(0.5)
end

-- 5. Main Autonomous Loop (Secret Hunter + Trade to Main)
local lastStatsAt = 0
while true do
    local tradingNow = false
    local okT, resT = pcall(T.step)
    if okT and resT == true then
        tradingNow = true
    end

    if not tradingNow then
        pcall(F.step)
    end

    local nowT = api.now()
    if (nowT - lastStatsAt) >= 4 then
        lastStatsAt = nowT
        pcall(updateTrackStats)
    end

    api.wait(tradingNow and 1.5 or 2.5)
end

T.releaseQueueSlot()
