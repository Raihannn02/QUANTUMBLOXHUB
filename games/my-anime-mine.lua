--[[
    QUANTUMBLOXHUB — My Anime Mine Module (v1.1.0)
    Terisolasi penuh untuk My Anime Mine (PlaceId: 79389059854988 / GameId: 10740316645).
    Mendukung pemanggilan via router main.lua (M.init(ctx)) maupun standalone loadstring.

    Arsitektur & Keamanan:
      - Zero hookmetamethod / __namecall (aman terhadap Adonis anti-cheat).
      - Menggunakan modul resmi game (GameState, MineConfig, MineInventory, MineTradeHistoryConfig).
      - Live Telemetry terpisah (1s fast loop untuk FPS/Ping/Players + 3s async sync untuk Inventory/Index/RecentTrades).
      - Auto Trade Index dengan filter Zone resmi (Z1-Z16 / All Zones), pengaman otomatis di latar belakang,
        batch trade hingga 8 unit unik per sesi, rate-limit, timeout, dan pelacakan progres per target.
      - History tab profesional & ringkas: statistik, filter, log terstruktur (Target, Zone, Unit, Status, Waktu),
        serta sinkronisasi langsung RecentTrades server.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"

local M = {}

function M.init(ctx)
    ctx = ctx or {}
    local STATE = ctx.STATE
    local UI = ctx.UI
    local WindUI = ctx.WindUI

    if not STATE then
        local initLifecycle = loadstring(game:HttpGet(BASE_URL .. "/core/lifecycle.lua?t=" .. tostring(os.time())))()
        STATE = initLifecycle(_G.STATE)
    end
    if not UI then
        UI = loadstring(game:HttpGet(BASE_URL .. "/core/ui.lua?t=" .. tostring(os.time())))()
    end
    if not WindUI then
        WindUI = UI.loadWindUI()
    end
    UI.attachNotify(STATE, WindUI)

    local HUB_VERSION = ctx.version or "v1.1.0"

    -- State terisolasi khusus My Anime Mine
    STATE.mam = STATE.mam or {}
    local mam = STATE.mam
    mam.fps = mam.fps or 60
    mam.ping = mam.ping or 0
    mam.players = mam.players or #Players:GetPlayers()

    -- Konfigurasi Auto Trade Index (ringkas & aman secara default)
    mam.autoTradeIndex = false
    mam.autoAcceptFromTarget = mam.autoAcceptFromTarget == true
    mam.targetUserId = mam.targetUserId or nil
    mam.targetLabel = mam.targetLabel or "Belum dipilih"
    mam.selectedZoneKey = mam.selectedZoneKey or "ALL"
    mam.selectedZoneLabel = mam.selectedZoneLabel or "All Zones"
    mam.keepDuplicatesOnly = (mam.keepDuplicatesOnly == nil) and true or (mam.keepDuplicatesOnly == true)
    mam.skipEquipped = (mam.skipEquipped == nil) and true or (mam.skipEquipped == true)

    -- Pengaman default di latar belakang (anti-spam & anti-stuck)
    local DEFAULT_BATCH_SIZE = 8
    local DEFAULT_TRADE_DELAY = 2.5
    local DEFAULT_REQUEST_TIMEOUT = 25

    -- Pure-executor UI bridge: membaca ModuleScript game menurunkan thread identity ke 2
    -- sehingga panggilan WindUI:SetDesc() pada thread yang sama gagal (lacking capability Plugin).
    -- Semua teks UI ditulis ke antrian plain table ini, lalu di-flush oleh thread executor murni.
    local pendingUI = {}
    local appliedUI = {}
    local uiTargets = {}

    local function queueUI(key, text)
        if type(text) == "string" then
            pendingUI[key] = text
        end
    end

    local function flushPendingUI()
        for key, text in pairs(pendingUI) do
            local target = uiTargets[key]
            if target and target.SetDesc then
                if appliedUI[key] ~= text then
                    local ok = pcall(function()
                        target:SetDesc(text)
                    end)
                    if ok then
                        appliedUI[key] = text
                    end
                end
                pendingUI[key] = nil
            end
        end
    end

    -- Tracking progres index & history trade
    mam.sentIndexByTarget = mam.sentIndexByTarget or {}
    mam.history = mam.history or {}
    mam.historyFilter = mam.historyFilter or "Semua"
    mam.statusText = "Idle — Pilih Target Player & Zone untuk memulai."

    -- =========================================================================
    -- Safe Game Module Pre-Loader (Sequential, Zero Concurrent Require)
    -- =========================================================================
    local cachedModules = {}
    local function getModule(name)
        if cachedModules[name] ~= nil then
            return cachedModules[name] or nil
        end
        local modulesFolder = ReplicatedStorage:FindFirstChild("Modules")
        local modScript = modulesFolder and modulesFolder:FindFirstChild(name)
        if not modScript then
            cachedModules[name] = false
            return nil
        end
        local ok, result = pcall(require, modScript)
        if ok and result then
            cachedModules[name] = result
            return result
        end
        cachedModules[name] = false
        return nil
    end

    -- Pre-load modul inti satu per satu agar tidak pernah race di loop telemetry
    getModule("GameState")
    getModule("MineConfig")
    getModule("MineInventory")
    getModule("MineTradeHistoryConfig")

    local function getMineData()
        local gs = getModule("GameState")
        if not gs or type(gs.GetData2) ~= "function" then
            return nil
        end
        local ok, data = pcall(gs.GetData2)
        if not ok or type(data) ~= "table" then
            return nil
        end
        return type(data.MineGame) == "table" and data.MineGame or nil
    end

    local function sendGameEvent(eventName, ...)
        local gs = getModule("GameState")
        if not gs or type(gs.SendEvent) ~= "function" then
            return false, "GameState.SendEvent tidak tersedia"
        end
        local ok, err = pcall(gs.SendEvent, eventName, ...)
        if not ok then
            return false, tostring(err)
        end
        return true, nil
    end

    local function getTradeMaxStacks()
        local cfg = getModule("MineConfig")
        local v = cfg and tonumber(cfg.TradeMaxStacks)
        return (v and v >= 1) and math.floor(v) or DEFAULT_BATCH_SIZE
    end

    local function isTradingReady()
        local modulesFolder = ReplicatedStorage:FindFirstChild("Modules")
        local cfgInst = modulesFolder and modulesFolder:FindFirstChild("MineConfig")
        if cfgInst and cfgInst:GetAttribute("TradingEnabled") ~= true then
            return false, "Trading sedang dinonaktifkan oleh server."
        end
        local mg = getMineData()
        if not mg then
            return false, "Data MineGame belum dimuat."
        end
        if mg.TutorialDone ~= true then
            return false, "Selesaikan tutorial terlebih dahulu."
        end
        local cfg = getModule("MineConfig")
        if cfg and type(cfg.TradeUnlocked) == "function" then
            local ok, unlocked = pcall(cfg.TradeUnlocked, mg)
            if ok and not unlocked then
                local okZ, zName = pcall(cfg.TradeZoneName)
                return false, "Trade belum terbuka (capai " .. tostring(okZ and zName or "Trade Zone") .. ")."
            end
        end
        if mg.PendingTrade ~= nil and mg.PendingTrade ~= false then
            return false, "Trade sebelumnya masih diselesaikan server."
        end
        return true, nil
    end

    -- =========================================================================
    -- Zone Catalog Builder (Dari MineConfig.ZoneKeys & MineConfig.Zones)
    -- =========================================================================
    local zoneList = {}       -- { { key = "Z1", index = 1, displayName = "The Underground", label = "Z1 — The Underground", poolSet = {}, poolCount = 5 }, ... }
    local zoneByLabel = {}    -- [label] = zoneInfo
    local zoneByKey = {}      -- ["Z1"] = zoneInfo
    local unitToZoneKey = {}  -- [unitName] = "Z1"
    local totalZoneCatalogUnits = 0

    local function buildZoneCatalog()
        table.clear(zoneList)
        table.clear(zoneByLabel)
        table.clear(zoneByKey)
        table.clear(unitToZoneKey)
        totalZoneCatalogUnits = 0

        local cfg = getModule("MineConfig")
        if not cfg or type(cfg.ZoneKeys) ~= "table" or type(cfg.Zones) ~= "table" then
            return
        end

        for i, zk in ipairs(cfg.ZoneKeys) do
            local z = cfg.Zones[zk] or cfg.Zones[i]
            if type(z) == "table" then
                local displayName = tostring(z.DisplayName or z.Display or z.Name or zk)
                local label = string.format("%s — %s", tostring(zk), displayName)
                local poolSet = {}
                local poolCount = 0
                if type(z.CharacterPool) == "table" then
                    for k, v in pairs(z.CharacterPool) do
                        local uName = type(v) == "table" and (v.Name or v.ItemName or v.Id or k) or tostring(v)
                        if type(uName) == "string" and uName ~= "" then
                            if not poolSet[uName] then
                                poolSet[uName] = true
                                poolCount = poolCount + 1
                                unitToZoneKey[uName] = tostring(zk)
                            end
                        end
                    end
                end
                totalZoneCatalogUnits = totalZoneCatalogUnits + poolCount
                local info = {
                    key = tostring(zk),
                    index = i,
                    displayName = displayName,
                    label = label,
                    poolSet = poolSet,
                    poolCount = poolCount,
                }
                table.insert(zoneList, info)
                zoneByLabel[label] = info
                zoneByKey[tostring(zk)] = info
            end
        end
    end

    buildZoneCatalog()

    local function getZoneDropdownValues()
        local values = { "All Zones" }
        for _, z in ipairs(zoneList) do
            table.insert(values, z.label)
        end
        table.insert(values, "Special / Other")
        return values
    end

    local function resolveEntryZoneKey(entry, unitName)
        if unitToZoneKey[unitName] then
            return unitToZoneKey[unitName]
        end
        local zNum = tonumber(entry and entry.Zone)
        if zNum and zNum >= 1 and zoneList[zNum] then
            return zoneList[zNum].key
        end
        return "OTHER"
    end

    -- =========================================================================
    -- Helper Formatting & Player Lookup
    -- =========================================================================
    local RARITY_ORDER = {
        Common = 1,
        Uncommon = 2,
        Rare = 3,
        Epic = 4,
        Legendary = 5,
        Mythic = 6,
        Secret = 7,
        Exclusive = 8,
        Celestial = 9,
        Divine = 10,
    }

    local function formatPlayerTag(player)
        if not player then
            return "Unknown"
        end
        local dn = player.DisplayName
        local un = player.Name
        if dn and dn ~= "" and dn ~= un then
            return string.format("%s (@%s)", dn, un)
        end
        return "@" .. tostring(un)
    end

    local function formatPlayerOption(player)
        return string.format("%s [%d]", formatPlayerTag(player), player.UserId)
    end

    local function findPlayerByUserId(uid)
        if not uid then
            return nil
        end
        for _, p in ipairs(Players:GetPlayers()) do
            if p.UserId == uid then
                return p
            end
        end
        return nil
    end

    local function getPlayerTradeStatus(player)
        if not player or not player.Parent then
            return false, "Offline / keluar server"
        end
        local cfg = getModule("MineConfig")
        local attrOpen = (cfg and cfg.TradeOpenAttribute) or "MineTradeOpen"
        local attrBusy = (cfg and cfg.TradeBusyAttribute) or "MineTradeBusy"
        local attrQuiet = (cfg and cfg.TradeQuietAttribute) or "MineTradeQuiet"

        if player:GetAttribute(attrOpen) ~= true then
            return false, "Belum unlock trade"
        end
        if player:GetAttribute(attrQuiet) == true then
            return false, "Menolak trade (Quiet)"
        end
        if player:GetAttribute(attrBusy) == true then
            return false, "Sedang dalam trade lain"
        end
        return true, "Ready"
    end

    local function getTargetBucket(userId)
        local key = tostring(userId)
        if type(mam.sentIndexByTarget[key]) ~= "table" then
            mam.sentIndexByTarget[key] = {}
        end
        return mam.sentIndexByTarget[key]
    end

    -- =========================================================================
    -- Inventory, Equipped, Index & RecentTrades Inspection
    -- =========================================================================
    local function getEquippedKeySet(mg)
        local set = {}
        if type(mg) ~= "table" then
            return set
        end
        for _, field in ipairs({ "Hotbar", "Aces" }) do
            local tbl = mg[field]
            if type(tbl) == "table" then
                for _, v in pairs(tbl) do
                    if type(v) == "string" and v ~= "" then
                        set[v] = true
                    end
                end
            end
        end
        if type(mg.Holders) == "table" then
            for _, h in pairs(mg.Holders) do
                if type(h) == "table" then
                    local k = h.Key or h.Name or h.Char or h.Unit
                    if type(k) == "string" and k ~= "" then
                        set[k] = true
                    end
                elseif type(h) == "string" and h ~= "" then
                    set[h] = true
                end
            end
        end
        return set
    end

    local function getIndexStats()
        local mg = getMineData()
        local foundCount = 0
        if mg and type(mg.Found) == "table" then
            for _, v in pairs(mg.Found) do
                if v then
                    foundCount = foundCount + 1
                end
            end
        end
        return foundCount, totalZoneCatalogUnits
    end

    local function syncSentFromRecentTrades()
        local mg = getMineData()
        if not mg then
            return
        end
        local histCfg = getModule("MineTradeHistoryConfig")
        local dataKey = (histCfg and histCfg.DataKey) or "RecentTrades"
        local receipts = mg[dataKey]
        if type(receipts) ~= "table" then
            return
        end
        local cfg = getModule("MineConfig")
        for _, r in ipairs(receipts) do
            if type(r) == "table" and r.PartnerUserId and type(r.Gave) == "table" then
                local bucket = getTargetBucket(r.PartnerUserId)
                for rawKey, cnt in pairs(r.Gave) do
                    if (tonumber(cnt) or 0) > 0 and type(rawKey) == "string" then
                        local baseName = rawKey
                        if cfg and type(cfg.CharStackName) == "function" then
                            local ok, n = pcall(cfg.CharStackName, rawKey)
                            if ok and type(n) == "string" and n ~= "" then
                                baseName = n
                            end
                        else
                            baseName = rawKey:match("^([^|]+)") or rawKey
                        end
                        bucket[baseName] = true
                    end
                end
            end
        end
    end

    -- Mengumpulkan unit unik yang siap di-trade untuk Zone terpilih & Target terpilih
    local function collectTradeableUnits(targetUserId, zoneKeyFilter)
        local mg = getMineData()
        local inv = getModule("MineInventory")
        local cfg = getModule("MineConfig")
        if not mg or not inv or type(inv.Collect) ~= "function" then
            return {}, 0, 0
        end

        local ok, entries = pcall(inv.Collect, mg, "All")
        if not ok or type(entries) ~= "table" then
            return {}, 0, 0
        end

        zoneKeyFilter = zoneKeyFilter or mam.selectedZoneKey or "ALL"
        local equippedSet = mam.skipEquipped and getEquippedKeySet(mg) or {}
        local sentBucket = targetUserId and getTargetBucket(targetUserId) or {}

        local byUnitName = {}
        local seenOwnedAll = {}
        local seenOwnedInZone = {}
        local totalOwnedAll = 0
        local totalOwnedInZone = 0

        for _, e in ipairs(entries) do
            if type(e) == "table" and e.Kind == "Character" and type(e.Key) == "string" then
                local unitName = tostring(e.Name or e.Display or e.Key)
                local entryZoneKey = resolveEntryZoneKey(e, unitName)

                if not seenOwnedAll[unitName] then
                    seenOwnedAll[unitName] = true
                    totalOwnedAll = totalOwnedAll + 1
                end

                local matchesZone = (zoneKeyFilter == "ALL") or (entryZoneKey == zoneKeyFilter)
                if matchesZone then
                    if not seenOwnedInZone[unitName] then
                        seenOwnedInZone[unitName] = true
                        totalOwnedInZone = totalOwnedInZone + 1
                    end

                    local canStack = true
                    if cfg and type(cfg.TradeStack) == "function" then
                        local okS, resS = pcall(cfg.TradeStack, e.Key)
                        canStack = okS and (resS ~= nil and resS ~= false)
                    end

                    local totalCount = tonumber(e.Count) or 0
                    local untradeable = tonumber(e.Untradeable) or 0
                    local tradeable = math.max(0, totalCount - untradeable)
                    local minNeeded = mam.keepDuplicatesOnly and 2 or 1

                    if canStack
                        and tradeable >= minNeeded
                        and not equippedSet[e.Key]
                        and not sentBucket[unitName]
                    then
                        local existing = byUnitName[unitName]
                        local isPlain = (e.Key == unitName)
                        if not existing
                            or (isPlain and not existing.isPlain)
                            or (isPlain == existing.isPlain and tradeable > existing.tradeable)
                        then
                            byUnitName[unitName] = {
                                key = e.Key,
                                name = unitName,
                                display = tostring(e.Display or unitName),
                                rarity = tostring(e.Rarity or "Common"),
                                rarityRank = RARITY_ORDER[tostring(e.Rarity or "Common")] or 1,
                                tradeable = tradeable,
                                zone = tonumber(e.Zone) or 0,
                                zoneKey = entryZoneKey,
                                isPlain = isPlain,
                            }
                        end
                    end
                end
            end
        end

        local list = {}
        for _, item in pairs(byUnitName) do
            table.insert(list, item)
        end

        table.sort(list, function(a, b)
            if a.zone ~= b.zone then
                return a.zone < b.zone
            end
            if a.rarityRank ~= b.rarityRank then
                return a.rarityRank < b.rarityRank
            end
            return a.display < b.display
        end)

        return list, totalOwnedAll, totalOwnedInZone
    end

    -- =========================================================================
    -- History System (Profesional, Kompak & Sync Server RecentTrades)
    -- =========================================================================
    local MAX_HISTORY_ENTRIES = 100
    local historySummaryPara = nil
    local historyListPara = nil
    local gameHistoryPara = nil

    local function formatUnitSummary(units)
        if type(units) ~= "table" or #units == 0 then
            return "-"
        end
        local names = {}
        for i, u in ipairs(units) do
            if i <= 5 then
                local label = tostring(u.display or u.name or u.key or "Unit")
                if (tonumber(u.count) or 1) > 1 then
                    label = label .. " x" .. tostring(u.count)
                end
                table.insert(names, label)
            end
        end
        if #units > 5 then
            table.insert(names, string.format("+%d lainnya", #units - 5))
        end
        return table.concat(names, ", ")
    end

    local function updateHistoryUI()
        local totalCount = #mam.history
        local okCount, failCount, totalUnitsSent = 0, 0, 0
        for _, h in ipairs(mam.history) do
            if h.status == "Sukses" or h.status == "Success" then
                okCount = okCount + 1
                totalUnitsSent = totalUnitsSent + (tonumber(h.unitCount) or 0)
            else
                failCount = failCount + 1
            end
        end

        queueUI("historySummary", string.format(
            "Sesi: %d  •  Sukses: %d  •  Unit Terkirim: %d  •  Gagal/Cancel: %d",
            totalCount, okCount, totalUnitsSent, failCount
        ))

        do
            local lines = {}
            local filter = mam.historyFilter or "Semua"
            for i = #mam.history, 1, -1 do
                local h = mam.history[i]
                local isOk = (h.status == "Sukses" or h.status == "Success")
                local pass = (filter == "Semua")
                    or (filter == "Sukses" and isOk)
                    or (filter == "Gagal / Cancel" and not isOk)
                    or (filter == "Target Aktif" and mam.targetUserId and tostring(h.targetUserId) == tostring(mam.targetUserId))
                if pass then
                    local statusBadge = isOk and "SUKSES"
                        or (h.status == "Timeout" and "TIMEOUT")
                        or (h.status == "Cancel" or h.status == "Cancelled") and "CANCEL"
                        or "GAGAL"
                    local who = (h.targetDisplay and h.targetDisplay ~= "" and h.targetDisplay ~= h.targetName)
                        and string.format("%s (@%s)", h.targetDisplay, tostring(h.targetName))
                        or ("@" .. tostring(h.targetName or "Unknown"))
                    local zoneStr = tostring(h.zoneLabel or "All Zones")
                    local notePart = (type(h.note) == "string" and h.note ~= "" and not isOk) and ("  •  " .. h.note) or ""
                    table.insert(lines, string.format(
                        "[%s] %s  •  %s (ID: %s)\nZone: %s  |  Units (%d): %s%s",
                        tostring(h.time or "--:--:--"),
                        statusBadge,
                        who,
                        tostring(h.targetUserId or 0),
                        zoneStr,
                        tonumber(h.unitCount) or 0,
                        formatUnitSummary(h.units),
                        notePart
                    ))
                    if #lines >= 15 then
                        break
                    end
                end
            end
            queueUI("historyList", #lines > 0 and table.concat(lines, "\n\n") or "Belum ada transaksi Auto Trade pada sesi ini.")
        end

        do
            local mg = getMineData()
            local histCfg = getModule("MineTradeHistoryConfig")
            local dataKey = (histCfg and histCfg.DataKey) or "RecentTrades"
            local receipts = mg and mg[dataKey]
            local lines = {}
            if type(receipts) == "table" and #receipts > 0 then
                for i = #receipts, math.max(1, #receipts - 7), -1 do
                    local r = receipts[i]
                    if type(r) == "table" then
                        local ts = "--:--"
                        if type(r.At) == "number" then
                            local okT, fmt = pcall(function()
                                return DateTime.fromUnixTimestamp(math.floor(r.At)):FormatLocalTime("DD MMM HH:mm", "en-us")
                            end)
                            if okT and fmt then
                                ts = fmt
                            end
                        end
                        local gaveList = {}
                        if type(r.Gave) == "table" then
                            for k, v in pairs(r.Gave) do
                                local n = tostring(k):match("^([^|]+)") or tostring(k)
                                table.insert(gaveList, n .. " x" .. tostring(v))
                            end
                        end
                        local gotList = {}
                        if type(r.Got) == "table" then
                            for k, v in pairs(r.Got) do
                                local n = tostring(k):match("^([^|]+)") or tostring(k)
                                table.insert(gotList, n .. " x" .. tostring(v))
                            end
                        end
                        table.insert(lines, string.format(
                            "[%s] @%s (ID: %s)\nGave: %s  |  Got: %s",
                            ts,
                            tostring(r.PartnerName or "Unknown"),
                            tostring(r.PartnerUserId or 0),
                            #gaveList > 0 and table.concat(gaveList, ", ") or "-",
                            #gotList > 0 and table.concat(gotList, ", ") or "-"
                        ))
                    end
                end
            end
            queueUI("gameHistory", #lines > 0 and table.concat(lines, "\n\n") or "Belum ada riwayat trade tersimpan di server.")
        end
    end

    local function recordTradeHistory(targetInfo, zoneLabel, units, status, note)
        local entry = {
            id = #mam.history + 1,
            time = os.date("%H:%M:%S"),
            targetDisplay = targetInfo and targetInfo.displayName or "Unknown",
            targetName = targetInfo and targetInfo.name or "Unknown",
            targetUserId = targetInfo and targetInfo.userId or 0,
            zoneLabel = zoneLabel or mam.selectedZoneLabel or "All Zones",
            units = units or {},
            unitCount = type(units) == "table" and #units or 0,
            status = status or "Gagal",
            note = note or "",
        }
        table.insert(mam.history, entry)
        while #mam.history > MAX_HISTORY_ENTRIES do
            table.remove(mam.history, 1)
        end
        updateHistoryUI()
        return entry
    end

    -- =========================================================================
    -- Live Trade Session Listener (GameState.ListenToEvent)
    -- =========================================================================
    local currentSession = nil
    local sessionReadyAfterAt = 0
    local sessionConfirmAfterAt = 0
    local sessionReachedSaving = false
    local lastClosedSessionId = 0
    local lastClosedReason = nil
    local editSeq = 0
    local pendingIncomingReqId = nil
    local pendingIncomingSenderId = nil
    local eventUnsubscribes = {}

    local function bindGameEvent(eventName, handler)
        local gs = getModule("GameState")
        if not gs or type(gs.ListenToEvent) ~= "function" then
            return
        end
        local ok, ret = pcall(gs.ListenToEvent, eventName, function(...)
            if not STATE.alive() then
                return
            end
            pcall(handler, ...)
        end)
        if ok and ret ~= nil then
            table.insert(eventUnsubscribes, ret)
        end
    end

    bindGameEvent("MineTradeSync", function(session)
        if type(session) ~= "table" or type(session.SessionId) ~= "number" then
            return
        end
        if session.SessionId <= lastClosedSessionId then
            return
        end
        local isNew = (not currentSession) or (currentSession.SessionId ~= session.SessionId)
        if isNew then
            editSeq = tonumber(session.LastEditId) or 0
            sessionReachedSaving = false
        else
            editSeq = math.max(editSeq, tonumber(session.LastEditId) or 0)
        end
        currentSession = session
        sessionReadyAfterAt = os.clock() + (tonumber(session.ReadyAfter) or 0)
        sessionConfirmAfterAt = os.clock() + (tonumber(session.ConfirmAfter) or 0)
        if session.Stage == "saving" or session.Stage == "countdown" then
            sessionReachedSaving = true
        end
    end)

    bindGameEvent("MineTradeClosed", function(reason, sessionId)
        if type(sessionId) ~= "number" then
            return
        end
        lastClosedSessionId = math.max(lastClosedSessionId, sessionId)
        lastClosedReason = reason
        if currentSession and currentSession.SessionId == sessionId then
            currentSession = nil
        end
    end)

    local function handleIncomingInvite(reqId, senderUserId)
        if not reqId then
            return
        end
        pendingIncomingReqId = reqId
        pendingIncomingSenderId = tonumber(senderUserId)
        if mam.autoAcceptFromTarget and mam.targetUserId and pendingIncomingSenderId == mam.targetUserId then
            task.delay(0.35, function()
                if STATE.alive() and mam.autoAcceptFromTarget and pendingIncomingReqId == reqId then
                    sendGameEvent("MineTradeRespond", true, reqId)
                end
            end)
        end
    end

    bindGameEvent("MineTradeInvite", handleIncomingInvite)
    bindGameEvent("MineTradeRequest", handleIncomingInvite)

    -- =========================================================================
    -- Auto Trade Index Engine (Run-Token, Zone-Filtered, Safe State Machine)
    -- =========================================================================
    local autoTradeRunToken = 0
    local statusQueuePara = nil

    local function updateStatusQueueCard()
        local eligible, totalOwnedAll, totalOwnedInZone = collectTradeableUnits(mam.targetUserId, mam.selectedZoneKey)
        local zoneInfo = zoneByKey[mam.selectedZoneKey]
        local poolInfo = zoneInfo and string.format("%d/%d dimiliki", totalOwnedInZone, zoneInfo.poolCount)
            or string.format("%d dimiliki", totalOwnedInZone)

        local preview = {}
        for i = 1, math.min(5, #eligible) do
            table.insert(preview, eligible[i].display)
        end
        if #eligible > 5 then
            table.insert(preview, string.format("+%d lagi", #eligible - 5))
        end

        local targetLine = mam.targetUserId and tostring(mam.targetLabel) or "Belum dipilih"
        local nextLine = #eligible > 0 and table.concat(preview, ", ")
            or (mam.targetUserId and "Semua unit eligible di zone ini sudah selesai." or "Pilih Target Player untuk memulai.")

        queueUI("statusQueue", string.format(
            "Status: %s\nTarget: %s  •  Zone: %s\nSiap Kirim: %d unit (%s, Total Owned: %d)\nAntrian: %s",
            tostring(mam.statusText),
            targetLine,
            tostring(mam.selectedZoneLabel),
            #eligible,
            poolInfo,
            totalOwnedAll,
            nextLine
        ))
    end

    local function setTradeStatus(msg)
        mam.statusText = tostring(msg or "Idle")
        updateStatusQueueCard()
    end

    local function stopAutoTrade(reason)
        autoTradeRunToken = autoTradeRunToken + 1
        mam.autoTradeIndex = false
        if reason then
            setTradeStatus("Stopped — " .. tostring(reason))
        end
    end

    local function executeOneTradeBatch(targetPlayer, zoneLabel, batch, token)
        local targetInfo = {
            userId = targetPlayer.UserId,
            name = targetPlayer.Name,
            displayName = targetPlayer.DisplayName,
        }

        local function isStillValid()
            return STATE.alive() and mam.autoTradeIndex and autoTradeRunToken == token and targetPlayer.Parent ~= nil
        end

        -- 1. Kirim MineTradeRequest jika belum ada sesi aktif dengan target
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            local okPlayer, playerReason = getPlayerTradeStatus(targetPlayer)
            if not okPlayer then
                setTradeStatus("Menunggu target siap: " .. tostring(playerReason))
                return "wait", playerReason
            end

            setTradeStatus(string.format("Mengirim request ke %s (%d unit)...", formatPlayerTag(targetPlayer), #batch))
            local sentOk, sendErr = sendGameEvent("MineTradeRequest", targetPlayer.UserId)
            if not sentOk then
                recordTradeHistory(targetInfo, zoneLabel, batch, "Gagal", tostring(sendErr))
                return "failed", tostring(sendErr)
            end

            local deadline = os.clock() + DEFAULT_REQUEST_TIMEOUT
            while isStillValid() and os.clock() < deadline do
                if currentSession and currentSession.PartnerUserId == targetPlayer.UserId then
                    break
                end
                task.wait(0.25)
            end

            if not isStillValid() then
                return "stopped", "Dihentikan user / target keluar"
            end

            if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
                recordTradeHistory(targetInfo, zoneLabel, batch, "Timeout", "Target tidak merespon (" .. DEFAULT_REQUEST_TIMEOUT .. "s)")
                setTradeStatus("Timeout — target tidak menerima request.")
                return "timeout", "Request timeout"
            end
        end

        local activeSessionId = currentSession.SessionId
        sessionReachedSaving = false
        lastClosedReason = nil

        -- 2. Tahap Negotiate: tambahkan unit batch (1x per unit unik)
        setTradeStatus(string.format("Menambahkan %d unit ke jendela trade...", #batch))
        local lastSentEditId = editSeq
        for idx, unit in ipairs(batch) do
            if not isStillValid() or not currentSession or currentSession.SessionId ~= activeSessionId then
                recordTradeHistory(targetInfo, zoneLabel, batch, "Cancel", "Sesi tertutup saat menambah unit")
                return "cancelled", "Sesi tertutup"
            end
            if currentSession.Stage ~= "negotiate" then
                break
            end
            editSeq = editSeq + 1
            lastSentEditId = editSeq
            sendGameEvent("MineTradeSetItem", unit.key, 1, activeSessionId, editSeq)
            setTradeStatus(string.format("Menambahkan unit %d/%d: %s", idx, #batch, unit.display))
            task.wait(0.2)
        end

        -- Tunggu server ack LastEditId & timer ReadyAfter selesai
        local ackDeadline = os.clock() + 10
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId and currentSession.Stage == "negotiate" do
            local acked = (tonumber(currentSession.LastEditId) or 0) >= lastSentEditId
            local reviewDone = os.clock() >= (sessionReadyAfterAt + 0.15)
            if acked and reviewDone then
                break
            end
            if os.clock() > ackDeadline then
                break
            end
            task.wait(0.15)
        end

        if not isStillValid() then
            return "stopped", "Dihentikan user"
        end
        if not currentSession or currentSession.SessionId ~= activeSessionId then
            recordTradeHistory(targetInfo, zoneLabel, batch, "Cancel", "Dibatalkan sebelum Ready")
            return "cancelled", "Dibatalkan sebelum Ready"
        end

        -- 3. Ready & Confirm
        if currentSession.Stage == "negotiate" and not currentSession.MeReady then
            setTradeStatus("Ready dikirim — menunggu partner Ready...")
            sendGameEvent("MineTradeReady", true, activeSessionId, currentSession.Revision)
        end

        local confirmSentRev = nil
        local sessionDeadline = os.clock() + 90
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId do
            local stage = currentSession.Stage
            if stage == "negotiate" then
                if not currentSession.MeReady and os.clock() >= (sessionReadyAfterAt + 0.2) then
                    sendGameEvent("MineTradeReady", true, activeSessionId, currentSession.Revision)
                end
                setTradeStatus("Negotiate — menunggu partner Ready...")
            elseif stage == "confirm" then
                if not currentSession.MeConfirmed then
                    if os.clock() >= (sessionConfirmAfterAt + 0.15) and confirmSentRev ~= currentSession.Revision then
                        confirmSentRev = currentSession.Revision
                        setTradeStatus("Confirm — mengirim konfirmasi trade...")
                        sendGameEvent("MineTradeConfirm", activeSessionId, currentSession.Revision)
                    else
                        setTradeStatus("Confirm — menunggu timer review...")
                    end
                else
                    setTradeStatus("Confirmed — menunggu partner Confirm...")
                end
            elseif stage == "countdown" then
                sessionReachedSaving = true
                setTradeStatus("Countdown — menyelesaikan trade...")
            elseif stage == "saving" then
                sessionReachedSaving = true
                setTradeStatus("Saving — server sedang menyimpan trade...")
            end

            if os.clock() > sessionDeadline then
                sendGameEvent("MineTradeCancel", activeSessionId)
                recordTradeHistory(targetInfo, zoneLabel, batch, "Timeout", "Partner terlalu lama di layar trade")
                return "timeout", "Trade session timeout"
            end
            task.wait(0.25)
        end

        -- 4. Evaluasi hasil penutupan sesi
        task.wait(0.45)
        local succeeded = sessionReachedSaving
        if not succeeded and type(lastClosedReason) == "string" then
            local low = string.lower(lastClosedReason)
            if low:find("complete", 1, true) or low:find("success", 1, true) or low:find("done", 1, true) then
                succeeded = true
            end
        end

        if succeeded then
            local bucket = getTargetBucket(targetPlayer.UserId)
            for _, u in ipairs(batch) do
                bucket[u.name] = true
            end
            syncSentFromRecentTrades()
            recordTradeHistory(targetInfo, zoneLabel, batch, "Sukses", "")
            setTradeStatus(string.format("Sukses trade %d unit (%s) ke %s!", #batch, zoneLabel, formatPlayerTag(targetPlayer)))
            return "success", nil
        else
            local reasonText = (type(lastClosedReason) == "string" and lastClosedReason ~= "") and lastClosedReason or "Dibatalkan"
            recordTradeHistory(targetInfo, zoneLabel, batch, "Cancel", reasonText)
            setTradeStatus("Trade dibatalkan: " .. reasonText)
            return "cancelled", reasonText
        end
    end

    local autoTradeToggle
    local function startAutoTradeLoop()
        autoTradeRunToken = autoTradeRunToken + 1
        local token = autoTradeRunToken

        STATE.spawn(function()
            local consecutiveFails = 0
            syncSentFromRecentTrades()

            while STATE.alive() and mam.autoTradeIndex and autoTradeRunToken == token do
                local ready, readyErr = isTradingReady()
                if not ready then
                    setTradeStatus("Paused — " .. tostring(readyErr))
                    task.wait(2.5)
                elseif not mam.targetUserId then
                    setTradeStatus("Menunggu — Pilih Target Player terlebih dahulu.")
                    task.wait(1.5)
                else
                    local targetPlayer = findPlayerByUserId(mam.targetUserId)
                    if not targetPlayer then
                        setTradeStatus("Target keluar dari server. Auto Trade dihentikan.")
                        STATE.notify("Auto Trade Index", "Target player keluar dari server.", 3)
                        stopAutoTrade("Target keluar server")
                        if autoTradeToggle and autoTradeToggle.Set then
                            pcall(function() autoTradeToggle:Set(false) end)
                        end
                        break
                    end

                    local activeZoneKey = mam.selectedZoneKey
                    local activeZoneLabel = mam.selectedZoneLabel
                    local eligible = collectTradeableUnits(targetPlayer.UserId, activeZoneKey)
                    updateStatusQueueCard()

                    if #eligible == 0 then
                        setTradeStatus("Selesai! Tidak ada unit tersisa di " .. tostring(activeZoneLabel))
                        STATE.notify("Auto Trade Index", "Semua unit di " .. tostring(activeZoneLabel) .. " sudah selesai di-trade!", 4)
                        stopAutoTrade("Antrian zone selesai")
                        if autoTradeToggle and autoTradeToggle.Set then
                            pcall(function() autoTradeToggle:Set(false) end)
                        end
                        break
                    end

                    local maxStacks = math.min(DEFAULT_BATCH_SIZE, getTradeMaxStacks())
                    local batch = {}
                    for i = 1, math.min(maxStacks, #eligible) do
                        table.insert(batch, eligible[i])
                    end

                    local outcome = executeOneTradeBatch(targetPlayer, activeZoneLabel, batch, token)
                    updateStatusQueueCard()

                    if outcome == "success" then
                        consecutiveFails = 0
                        task.wait(DEFAULT_TRADE_DELAY)
                    elseif outcome == "stopped" then
                        break
                    elseif outcome == "wait" then
                        task.wait(2.0)
                    else
                        consecutiveFails = consecutiveFails + 1
                        local backoff = math.min(12, DEFAULT_TRADE_DELAY + consecutiveFails * 1.5)
                        setTradeStatus(string.format("Jeda %.1fs sebelum percobaan berikutnya...", backoff))
                        task.wait(backoff)
                    end
                end
            end
        end)
    end

    -- =========================================================================
    -- WindUI Window & Tabs (Tema QuantumBlue Konsisten dengan QUANTUMBLOXHUB)
    -- =========================================================================
    local Window = UI.createWindow(STATE, WindUI, {
        title = "QUANTUMBLOXHUB",
        author = "My Anime Mine",
        version = HUB_VERSION,
        size = UDim2.fromOffset(630, 500),
    })

    -- TAB 1: DASHBOARD
    local TabDashboard = Window:Tab({ Title = "Dashboard", Icon = "layout-dashboard" })
    TabDashboard:Section({ Title = "Live Telemetry", Icon = "activity" })

    local statCards = {
        identity = TabDashboard:Paragraph({ Title = "Player Account", Desc = "Loading...", Image = "user", ImageSize = 20 }),
        inventory = TabDashboard:Paragraph({ Title = "Unit Inventory & Index", Desc = "Syncing...", Image = "book-open", ImageSize = 20 }),
        tradeState = TabDashboard:Paragraph({ Title = "Trade Status", Desc = "Idle", Image = "arrow-left-right", ImageSize = 20 }),
        fps = TabDashboard:Paragraph({ Title = "Performance (FPS)", Desc = "Calculating...", Image = "gauge", ImageSize = 20 }),
        ping = TabDashboard:Paragraph({ Title = "Network Latency", Desc = "Measuring...", Image = "wifi", ImageSize = 20 }),
        players = TabDashboard:Paragraph({ Title = "Server Population", Desc = "Checking...", Image = "users", ImageSize = 20 }),
    }

    local function setCardDesc(key, text)
        queueUI(key, text)
    end

    for k, card in pairs(statCards) do
        uiTargets[k] = card
    end

    -- TAB 2: AUTO TRADE INDEX (Ringkas, Fokus Alur Inti + Filter Zone)
    local TabTrade = Window:Tab({ Title = "Auto Trade Index", Icon = "repeat" })
    TabTrade:Section({ Title = "Auto Trade Index", Icon = "users" })

    local playerOptionMap = {}
    local function buildPlayerDropdownValues()
        playerOptionMap = {}
        local values = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer then
                local opt = formatPlayerOption(p)
                playerOptionMap[opt] = p.UserId
                table.insert(values, opt)
            end
        end
        table.sort(values)
        if #values == 0 then
            table.insert(values, "No other players in server")
        end
        return values
    end

    local targetDropdown = TabTrade:Dropdown({
        Title = "Target Player",
        Desc = "Pilih pemain tujuan untuk melengkapi Index Unit mereka.",
        Values = buildPlayerDropdownValues(),
        Value = nil,
        Callback = function(selected)
            local uid = playerOptionMap[selected]
            if uid then
                mam.targetUserId = uid
                mam.targetLabel = selected
                syncSentFromRecentTrades()
                mam.statusText = "Target siap: " .. selected
                updateStatusQueueCard()
                updateHistoryUI()
            else
                mam.targetUserId = nil
                mam.targetLabel = "Belum dipilih"
                updateStatusQueueCard()
            end
        end,
    })

    TabTrade:Dropdown({
        Title = "Select Zone",
        Desc = "Pilih Zone spesifik untuk trade index (hanya mengirim unit di Zone terpilih).",
        Values = getZoneDropdownValues(),
        Value = mam.selectedZoneLabel,
        Callback = function(selected)
            if selected == "All Zones" then
                mam.selectedZoneKey = "ALL"
                mam.selectedZoneLabel = "All Zones"
            elseif selected == "Special / Other" then
                mam.selectedZoneKey = "OTHER"
                mam.selectedZoneLabel = "Special / Other"
            else
                local info = zoneByLabel[selected]
                if info then
                    mam.selectedZoneKey = info.key
                    mam.selectedZoneLabel = info.label
                else
                    mam.selectedZoneKey = "ALL"
                    mam.selectedZoneLabel = "All Zones"
                end
            end
            updateStatusQueueCard()
        end,
    })

    autoTradeToggle = TabTrade:Toggle({
        Title = "Start Auto Trade Index",
        Desc = "Kirim batch unit unik (maks 8/sesi) secara otomatis & anti-spam.",
        Value = false,
        Callback = function(enabled)
            mam.autoTradeIndex = enabled == true
            if mam.autoTradeIndex then
                if not mam.targetUserId then
                    mam.autoTradeIndex = false
                    STATE.notify("Auto Trade Index", "Pilih Target Player terlebih dahulu!", 3)
                    setTradeStatus("Gagal mulai — Target Player belum dipilih.")
                    if autoTradeToggle and autoTradeToggle.Set then
                        pcall(function() autoTradeToggle:Set(false) end)
                    end
                    return
                end
                setTradeStatus("Memulai Auto Trade Index (" .. tostring(mam.selectedZoneLabel) .. ")...")
                startAutoTradeLoop()
            else
                stopAutoTrade("Dimatikan oleh user")
            end
        end,
    })

    TabTrade:Toggle({
        Title = "Auto Accept Trade (Target)",
        Desc = "Otomatis terima trade masuk dari Target Player terpilih.",
        Value = mam.autoAcceptFromTarget,
        Callback = function(v)
            mam.autoAcceptFromTarget = v == true
        end,
    })

    statusQueuePara = TabTrade:Paragraph({
        Title = "Status & Antrian Zone",
        Desc = "Menyiapkan ringkasan antrian...",
        Image = "list-checks",
        ImageSize = 18,
    })
    uiTargets.statusQueue = statusQueuePara

    TabTrade:Section({ Title = "Safety & Quick Actions", Icon = "shield-check" })

    TabTrade:Toggle({
        Title = "Keep 1 Copy (Duplicates Only)",
        Desc = "Hanya kirim unit dengan jumlah >= 2 agar koleksi milikmu tetap aman.",
        Value = mam.keepDuplicatesOnly,
        Callback = function(v)
            mam.keepDuplicatesOnly = v == true
            updateStatusQueueCard()
        end,
    })

    TabTrade:Toggle({
        Title = "Skip Equipped Units",
        Desc = "Lindungi unit yang dipakai di Hotbar, Holder, atau Ace slot.",
        Value = mam.skipEquipped,
        Callback = function(v)
            mam.skipEquipped = v == true
            updateStatusQueueCard()
        end,
    })

    local function refreshPlayerList()
        local vals = buildPlayerDropdownValues()
        if targetDropdown and targetDropdown.Refresh then
            pcall(function() targetDropdown:Refresh(vals) end)
        end
        updateStatusQueueCard()
    end

    TabTrade:Button({
        Title = "Refresh Players & Queue",
        Desc = "Perbarui daftar pemain server & hitung ulang unit siap kirim.",
        Icon = "refresh-cw",
        Callback = function()
            syncSentFromRecentTrades()
            refreshPlayerList()
            STATE.notify("Auto Trade Index", "Daftar pemain & antrian zone diperbarui.", 2)
        end,
    })

    TabTrade:Button({
        Title = "Reset Target Index Progress",
        Desc = "Hapus catatan unit yang sudah ditrade ke target saat ini agar bisa dikirim ulang.",
        Icon = "rotate-ccw",
        Callback = function()
            if mam.targetUserId then
                mam.sentIndexByTarget[tostring(mam.targetUserId)] = {}
                updateStatusQueueCard()
                STATE.notify("Index Progress", "Progres target saat ini direset.", 2)
            else
                STATE.notify("Index Progress", "Pilih Target Player terlebih dahulu.", 2)
            end
        end,
    })

    -- TAB 3: HISTORY (Ringkas, Terstruktur & Profesional)
    local TabHistory = Window:Tab({ Title = "History", Icon = "history" })
    TabHistory:Section({ Title = "Ringkasan & Filter", Icon = "bar-chart-2" })

    historySummaryPara = TabHistory:Paragraph({
        Title = "Statistik Trade",
        Desc = "Sesi: 0  •  Sukses: 0  •  Unit Terkirim: 0  •  Gagal/Cancel: 0",
        Image = "clipboard-list",
        ImageSize = 18,
    })
    uiTargets.historySummary = historySummaryPara

    TabHistory:Dropdown({
        Title = "Tampilkan Log",
        Desc = "Saring log transaksi sesi ini.",
        Values = { "Semua", "Sukses", "Gagal / Cancel", "Target Aktif" },
        Value = mam.historyFilter,
        Callback = function(v)
            mam.historyFilter = v or "Semua"
            updateHistoryUI()
        end,
    })

    TabHistory:Section({ Title = "Riwayat Auto Trade (Terbaru di Atas)", Icon = "scroll-text" })
    historyListPara = TabHistory:Paragraph({
        Title = "Log Transaksi Sesi",
        Desc = "Belum ada transaksi Auto Trade pada sesi ini.",
        Image = "file-text",
        ImageSize = 18,
    })
    uiTargets.historyList = historyListPara

    TabHistory:Section({ Title = "Server RecentTrades", Icon = "database" })
    gameHistoryPara = TabHistory:Paragraph({
        Title = "Riwayat Server Game",
        Desc = "Belum ada riwayat trade tersimpan di server.",
        Image = "server",
        ImageSize = 18,
    })
    uiTargets.gameHistory = gameHistoryPara

    TabHistory:Section({ Title = "Actions", Icon = "wrench" })

    TabHistory:Button({
        Title = "Refresh History",
        Desc = "Sinkronkan ulang log sesi dan RecentTrades server.",
        Icon = "refresh-cw",
        Callback = function()
            syncSentFromRecentTrades()
            updateHistoryUI()
            updateStatusQueueCard()
            STATE.notify("History", "Riwayat trade diperbarui.", 2)
        end,
    })

    TabHistory:Button({
        Title = "Copy History to Clipboard",
        Desc = "Salin catatan riwayat sesi ini ke clipboard.",
        Icon = "copy",
        Callback = function()
            local lines = { "=== QUANTUMBLOXHUB — My Anime Mine Trade History ===" }
            for _, h in ipairs(mam.history) do
                table.insert(lines, string.format(
                    "[%s] [%s] -> %s (@%s | ID:%s) | Zone: %s | Units(%d): %s",
                    tostring(h.time or ""),
                    tostring(h.status or ""),
                    tostring(h.targetDisplay or ""),
                    tostring(h.targetName or ""),
                    tostring(h.targetUserId or 0),
                    tostring(h.zoneLabel or "All Zones"),
                    tonumber(h.unitCount) or 0,
                    formatUnitSummary(h.units)
                ))
            end
            if type(setclipboard) == "function" then
                pcall(setclipboard, table.concat(lines, "\n"))
                STATE.notify("History", "Riwayat disalin ke clipboard.", 2)
            else
                STATE.notify("History", "Executor tidak mendukung setclipboard.", 3)
            end
        end,
    })

    TabHistory:Button({
        Title = "Clear Session History",
        Desc = "Bersihkan log sesi lokal (tidak menghapus data server).",
        Icon = "trash-2",
        Callback = function()
            table.clear(mam.history)
            updateHistoryUI()
            STATE.notify("History", "Log sesi dibersihkan.", 2)
        end,
    })

    -- TAB 4: CHANGELOGS
    local TabChangelogs = Window:Tab({ Title = "Changelogs", Icon = "file-clock" })
    TabChangelogs:Section({ Title = "Release Notes", Icon = "sparkles" })
    TabChangelogs:Paragraph({
        Title = "v1.1.0 — Telemetry Fix, Zone Filter & UI Overhaul",
        Desc = table.concat({
            "• Fix Dashboard Live Telemetry: FPS, Ping (GetNetworkPing), Server Population, dan Unit Inventory & Index kini real-time dan tidak lagi macet.",
            "• Fitur Select Zone (Z1–Z16 + All Zones) di Auto Trade Index lengkap dengan ringkasan unit siap kirim per Zone.",
            "• Penyederhanaan UI Auto Trade Index agar ringkas, intuitif, dan bebas scroll panjang.",
            "• Perombakan Tab History: fix sinkronisasi RecentTrades server, format log terstruktur (Target, Zone, Unit, Status, Waktu), dan tata letak lebih profesional.",
        }, "\n"),
        Image = "check-circle",
        ImageSize = 18,
    })
    TabChangelogs:Paragraph({
        Title = "v1.0.0 — Initial Release",
        Desc = "• Modul terisolasi My Anime Mine dengan Auto Trade Index & History berbasis GameState.",
        Image = "history",
        ImageSize = 18,
    })

    -- TAB 5: SETTINGS (Shared Common Settings)
    local TabSettings = Window:Tab({ Title = "Settings", Icon = "settings" })
    UI.attachCommonSettings(TabSettings, Window, STATE, mam)

    -- =========================================================================
    -- Live Telemetry (Fast 1s Loop + Separate 3s Inventory/History Sync)
    -- =========================================================================
    local fpsFrames = 0
    local fpsLastCheck = os.clock()
    local fpsSampled = false

    STATE.connect(RunService.RenderStepped, function(dt)
        if not fpsSampled and type(dt) == "number" and dt > 0 then
            fpsSampled = true
            mam.fps = math.clamp(math.floor(1 / dt + 0.5), 1, 999)
        end
        fpsFrames = fpsFrames + 1
        local now = os.clock()
        if now - fpsLastCheck >= 0.75 then
            mam.fps = math.clamp(math.floor(fpsFrames / (now - fpsLastCheck) + 0.5), 1, 999)
            fpsFrames = 0
            fpsLastCheck = now
        end
    end)

    STATE.connect(Players.PlayerAdded, function()
        task.delay(0.5, function()
            if STATE.alive() then
                refreshPlayerList()
            end
        end)
    end)

    STATE.connect(Players.PlayerRemoving, function(leaving)
        if leaving and mam.targetUserId == leaving.UserId and mam.autoTradeIndex then
            stopAutoTrade("Target keluar dari server")
            if autoTradeToggle and autoTradeToggle.Set then
                pcall(function() autoTradeToggle:Set(false) end)
            end
        end
        task.delay(0.25, function()
            if STATE.alive() then
                refreshPlayerList()
            end
        end)
    end)

    local function readPingMs()
        -- Primary: LocalPlayer:GetNetworkPing() (bekerja penuh tanpa Plugin capability)
        local okLP, lpPing = pcall(function()
            return LocalPlayer:GetNetworkPing()
        end)
        if okLP and type(lpPing) == "number" and lpPing > 0 then
            return math.floor(lpPing * 1000 + 0.5)
        end
        -- Fallback: Stats Data Ping
        local okSt, stPing = pcall(function()
            local item = Stats.Network.ServerStatsItem["Data Ping"]
            return item and tonumber(item:GetValue()) or 0
        end)
        if okSt and type(stPing) == "number" and stPing > 0 then
            return math.floor(stPing + 0.5)
        end
        return 0
    end

    local function updateFastTelemetry()
        pcall(function()
            local dn = LocalPlayer.DisplayName
            local un = LocalPlayer.Name
            local idStr = (dn and dn ~= un)
                and string.format("%s (@%s)  •  ID %s", dn, un, tostring(LocalPlayer.UserId))
                or string.format("@%s  •  ID %s", un, tostring(LocalPlayer.UserId))
            setCardDesc("identity", idStr)
        end)

        pcall(function()
            local modeStr = mam.autoTradeIndex and "RUNNING" or "IDLE"
            setCardDesc("tradeState", string.format("[%s] %s", modeStr, tostring(mam.statusText)))
        end)

        pcall(function()
            local fpsVal = tonumber(mam.fps) or 0
            local label = fpsVal >= 55 and "Smooth" or (fpsVal >= 30 and "Stable" or "Low")
            setCardDesc("fps", string.format("%d FPS  •  %s", fpsVal, label))
        end)

        pcall(function()
            mam.ping = readPingMs()
            local label = mam.ping <= 90 and "Optimal" or (mam.ping <= 160 and "Moderate" or "High")
            setCardDesc("ping", string.format("%d ms  •  %s", mam.ping, label))
        end)

        pcall(function()
            mam.players = #Players:GetPlayers()
            local maxP = Players.MaxPlayers or 0
            setCardDesc("players", maxP > 0
                and string.format("%d / %d players", mam.players, maxP)
                or string.format("%d players", mam.players))
        end)
    end

    local function updateInventoryAndHistory()
        pcall(function()
            local foundCount, zoneCatalogCount = getIndexStats()
            local eligible, totalOwnedAll = collectTradeableUnits(mam.targetUserId, mam.selectedZoneKey)
            local idxPart = zoneCatalogCount > 0
                and string.format("%d Found (%d Zone Pool)", foundCount, zoneCatalogCount)
                or string.format("%d Discovered", foundCount)
            queueUI("inventory", string.format(
                "%d Unit Unik Dimiliki  •  %s  •  %d Siap Trade (%s)",
                totalOwnedAll,
                idxPart,
                #eligible,
                tostring(mam.selectedZoneLabel)
            ))
        end)
        pcall(updateStatusQueueCard)
        pcall(updateHistoryUI)
    end

    -- Loop 1 (Pure Executor Thread): Telemetry ringan + UI Flush (identity selalu 8)
    STATE.spawn(function()
        local lastFastAt = 0
        while STATE.alive() do
            local now = os.clock()
            if now - lastFastAt >= 1 then
                lastFastAt = now
                updateFastTelemetry()
            end
            flushPendingUI()
            task.wait(0.25)
        end
    end)

    -- Loop 2 (Game Data Thread): Sinkronisasi Inventory, Index & RecentTrades (3 detik)
    STATE.spawn(function()
        syncSentFromRecentTrades()
        while STATE.alive() do
            updateInventoryAndHistory()
            task.wait(3)
        end
    end)

    STATE.onCleanup(function()
        stopAutoTrade("Module cleanup")
        currentSession = nil
        pendingIncomingReqId = nil
        pendingIncomingSenderId = nil
        for _, unsub in ipairs(eventUnsubscribes) do
            if type(unsub) == "function" then
                pcall(unsub)
            elseif typeof(unsub) == "RBXScriptConnection" then
                pcall(function() unsub:Disconnect() end)
            end
        end
        table.clear(eventUnsubscribes)
        table.clear(cachedModules)
    end)

    TabDashboard:Select()
    print(string.format("[QBX] My Anime Mine %s initialized PlaceId=%s GameId=%s", HUB_VERSION, tostring(game.PlaceId), tostring(game.GameId)))
end

-- Standalone compatibility: jika dieksekusi langsung tanpa router main.lua
local genv = type(getgenv) == "function" and getgenv() or _G
if not genv.__QBX_ROUTER_LOADING then
    M.init()
end

return M
