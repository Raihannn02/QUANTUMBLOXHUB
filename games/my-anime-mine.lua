--[[
    QUANTUMBLOXHUB — My Anime Mine Module (v1.0.0)
    Terisolasi penuh untuk My Anime Mine (PlaceId: 79389059854988 / GameId: 10740316645).
    Mendukung pemanggilan via router main.lua (M.init(ctx)) maupun standalone loadstring.

    Arsitektur & Keamanan:
      - Zero hookmetamethod / __namecall (aman terhadap Adonis anti-cheat).
      - Menggunakan modul resmi game (GameState, MineConfig, MineInventory, MineCharacterCatalog).
      - Auto Trade Index: membandingkan unit milik sendiri, menyaring duplikat / equipped / rarity,
        lalu melakukan batch trade (hingga TradeMaxStacks = 8 unit unik per sesi) ke user target
        secara aman dengan rate-limit, timeout, dan pelacakan progres index per target.
      - History: mencatat seluruh transaksi trade (unit, target DisplayName/@Username/UserId,
        status, waktu) + sinkronisasi otomatis dengan RecentTrades bawaan game.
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

    local HUB_VERSION = ctx.version or "v1.0.0"

    -- State terisolasi khusus My Anime Mine
    STATE.mam = STATE.mam or {}
    local mam = STATE.mam
    mam.fps = mam.fps or 0
    mam.ping = mam.ping or 0
    mam.players = mam.players or 0

    -- Konfigurasi Auto Trade Index
    mam.autoTradeIndex = false
    mam.autoAcceptFromTarget = mam.autoAcceptFromTarget == true
    mam.targetUserId = mam.targetUserId or nil
    mam.targetLabel = mam.targetLabel or "None"
    mam.keepDuplicatesOnly = (mam.keepDuplicatesOnly == nil) and true or (mam.keepDuplicatesOnly == true)
    mam.skipEquipped = (mam.skipEquipped == nil) and true or (mam.skipEquipped == true)
    mam.skipAlreadyTraded = (mam.skipAlreadyTraded == nil) and true or (mam.skipAlreadyTraded == true)
    mam.rarityFilter = mam.rarityFilter or "All"
    mam.batchSize = math.clamp(tonumber(mam.batchSize) or 8, 1, 8)
    mam.tradeDelay = math.clamp(tonumber(mam.tradeDelay) or 2.5, 1.0, 15.0)
    mam.requestTimeout = math.clamp(tonumber(mam.requestTimeout) or 25, 10, 60)

    -- Tracking progres index & history trade (dipertahankan lintas soft-reload jika ada)
    mam.sentIndexByTarget = mam.sentIndexByTarget or {}
    mam.history = mam.history or {}
    mam.historyFilter = mam.historyFilter or "All"
    mam.statusText = "Idle — Pilih target player untuk memulai."

    -- =========================================================================
    -- Safe Game Module Loader (Tanpa Hook / Tanpa Anti-Cheat Risk)
    -- =========================================================================
    local cachedModules = {}
    local function getModule(name)
        if cachedModules[name] ~= nil then
            return cachedModules[name] or nil
        end
        local modulesFolder = ReplicatedStorage:FindFirstChild("Modules")
        local modScript = modulesFolder and modulesFolder:FindFirstChild(name)
        if not modScript then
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
        return (v and v >= 1) and math.floor(v) or 8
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
                local zoneName = (type(cfg.TradeZoneName) == "function" and select(2, pcall(cfg.TradeZoneName))) or "Trade Zone"
                return false, "Trade belum terbuka (capai " .. tostring(zoneName) .. ")."
            end
        end
        if mg.PendingTrade ~= nil and mg.PendingTrade ~= false then
            return false, "Trade sebelumnya masih dalam proses resolve."
        end
        return true, nil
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
        local catalogCount = 0
        local cat = getModule("MineCharacterCatalog")
        if cat and type(cat.Characters) == "table" then
            for _ in pairs(cat.Characters) do
                catalogCount = catalogCount + 1
            end
        end
        return foundCount, catalogCount
    end

    -- Sinkronkan unit yang sudah pernah diberikan ke target dari RecentTrades game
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

    local function matchesRarityFilter(rarity)
        local filter = mam.rarityFilter or "All"
        if filter == "All" then
            return true
        end
        local r = tostring(rarity or "Common")
        if filter:sub(-1) == "+" then
            local minName = filter:sub(1, -2)
            local minRank = RARITY_ORDER[minName] or 1
            local curRank = RARITY_ORDER[r] or 1
            return curRank >= minRank
        end
        return r == filter
    end

    -- Mengumpulkan daftar unit unik yang siap di-trade untuk melengkapi index target
    local function collectTradeableUnitsForTarget(targetUserId)
        local mg = getMineData()
        local inv = getModule("MineInventory")
        local cfg = getModule("MineConfig")
        if not mg or not inv or type(inv.Collect) ~= "function" then
            return {}, 0
        end

        local ok, entries = pcall(inv.Collect, mg, "All")
        if not ok or type(entries) ~= "table" then
            return {}, 0
        end

        local equippedSet = mam.skipEquipped and getEquippedKeySet(mg) or {}
        local sentBucket = (targetUserId and mam.skipAlreadyTraded) and getTargetBucket(targetUserId) or {}

        -- Kelompokkan per unit unik (Name) agar tiap jenis unit hanya ditrade 1x untuk index.
        -- Pilih stack dengan jumlah spare terbanyak (dan tidak equipped) untuk keamanan.
        local byUnitName = {}
        local totalOwnedUnique = 0
        local seenOwned = {}

        for _, e in ipairs(entries) do
            if type(e) == "table" and e.Kind == "Character" and type(e.Key) == "string" then
                local unitName = tostring(e.Name or e.Display or e.Key)
                if not seenOwned[unitName] then
                    seenOwned[unitName] = true
                    totalOwnedUnique = totalOwnedUnique + 1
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
                    and matchesRarityFilter(e.Rarity)
                then
                    local existing = byUnitName[unitName]
                    -- Prefer plain/base stack (Key == Name) atau stack dengan tradeable count lebih besar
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
                            tier = tonumber(e.Tier) or 0,
                            zone = tonumber(e.Zone) or 0,
                            isPlain = isPlain,
                        }
                    end
                end
            end
        end

        local list = {}
        for _, item in pairs(byUnitName) do
            table.insert(list, item)
        end

        -- Urutkan: rarity rendah -> tinggi, lalu nama A-Z agar stabil & terukur
        table.sort(list, function(a, b)
            if a.rarityRank ~= b.rarityRank then
                return a.rarityRank < b.rarityRank
            end
            if a.zone ~= b.zone then
                return a.zone < b.zone
            end
            return a.display < b.display
        end)

        return list, totalOwnedUnique
    end

    -- =========================================================================
    -- History System (Session Log + Game RecentTrades Sync)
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
            if i <= 6 then
                local label = tostring(u.display or u.name or u.key or "Unit")
                if (tonumber(u.count) or 1) > 1 then
                    label = label .. " x" .. tostring(u.count)
                end
                table.insert(names, label)
            end
        end
        if #units > 6 then
            table.insert(names, string.format("+%d lainnya", #units - 6))
        end
        return table.concat(names, ", ")
    end

    local function updateHistoryUI()
        local totalCount = #mam.history
        local okCount, failCount, totalUnitsSent = 0, 0, 0
        for _, h in ipairs(mam.history) do
            if h.status == "Success" then
                okCount = okCount + 1
                totalUnitsSent = totalUnitsSent + (tonumber(h.unitCount) or 0)
            elseif h.status == "Cancelled" or h.status == "Timeout" or h.status == "Failed" or h.status == "Declined" then
                failCount = failCount + 1
            end
        end

        if historySummaryPara and historySummaryPara.SetDesc then
            pcall(function()
                historySummaryPara:SetDesc(string.format(
                    "Total Sesi: %d  •  Sukses: %d  •  Unit Ter-trade: %d  •  Gagal/Cancel: %d",
                    totalCount, okCount, totalUnitsSent, failCount
                ))
            end)
        end

        if historyListPara and historyListPara.SetDesc then
            local lines = {}
            local filter = mam.historyFilter or "All"
            for i = #mam.history, 1, -1 do
                local h = mam.history[i]
                local pass = (filter == "All")
                    or (filter == "Success Only" and h.status == "Success")
                    or (filter == "Failed/Cancel" and h.status ~= "Success")
                    or (filter == "Current Target" and mam.targetUserId and tostring(h.targetUserId) == tostring(mam.targetUserId))
                if pass then
                    local badge = h.status == "Success" and "[OK]"
                        or (h.status == "Timeout" and "[TIMEOUT]")
                        or (h.status == "Declined" and "[DECLINED]")
                        or (h.status == "Cancelled" and "[CANCEL]")
                        or "[FAIL]"
                    local who = h.targetDisplay and h.targetDisplay ~= h.targetName
                        and string.format("%s (@%s)", h.targetDisplay, tostring(h.targetName))
                        or ("@" .. tostring(h.targetName or "Unknown"))
                    local notePart = (type(h.note) == "string" and h.note ~= "") and (" — " .. h.note) or ""
                    table.insert(lines, string.format(
                        "#%d [%s] %s -> %s (ID:%s)\n    Units (%d): %s%s",
                        h.id or i,
                        tostring(h.time or "--:--:--"),
                        badge,
                        who,
                        tostring(h.targetUserId or 0),
                        tonumber(h.unitCount) or 0,
                        formatUnitSummary(h.units),
                        notePart
                    ))
                    if #lines >= 20 then
                        break
                    end
                end
            end
            pcall(function()
                historyListPara:SetDesc(#lines > 0 and table.concat(lines, "\n\n") or "Belum ada riwayat trade pada sesi ini.")
            end)
        end

        if gameHistoryPara and gameHistoryPara.SetDesc then
            local mg = getMineData()
            local histCfg = getModule("MineTradeHistoryConfig")
            local dataKey = (histCfg and histCfg.DataKey) or "RecentTrades"
            local receipts = mg and mg[dataKey]
            local lines = {}
            if type(receipts) == "table" and #receipts > 0 then
                for i = #receipts, math.max(1, #receipts - 10 + 1), -1 do
                    local r = receipts[i]
                    if type(r) == "table" then
                        local ts = "--:--:--"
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
                            "[%s] Partner: @%s (ID:%s)\n    Gave: %s | Got: %s",
                            ts,
                            tostring(r.PartnerName or "Unknown"),
                            tostring(r.PartnerUserId or 0),
                            #gaveList > 0 and table.concat(gaveList, ", ") or "-",
                            #gotList > 0 and table.concat(gotList, ", ") or "-"
                        ))
                    end
                end
            end
            pcall(function()
                gameHistoryPara:SetDesc(#lines > 0 and table.concat(lines, "\n\n") or "Belum ada data RecentTrades dari server game.")
            end)
        end
    end

    local function recordTradeHistory(targetInfo, units, status, note)
        local entry = {
            id = #mam.history + 1,
            time = os.date("%H:%M:%S"),
            targetDisplay = targetInfo and targetInfo.displayName or "Unknown",
            targetName = targetInfo and targetInfo.name or "Unknown",
            targetUserId = targetInfo and targetInfo.userId or 0,
            units = units or {},
            unitCount = type(units) == "table" and #units or 0,
            status = status or "Failed",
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

    -- Deteksi incoming trade request (jika opsi Auto Accept From Target diaktifkan)
    bindGameEvent("MineTradeInvite", function(reqId, senderUserId)
        pendingIncomingReqId = reqId
        pendingIncomingSenderId = tonumber(senderUserId)
        if mam.autoAcceptFromTarget and mam.targetUserId and pendingIncomingSenderId == mam.targetUserId and reqId then
            task.delay(0.35, function()
                if STATE.alive() and mam.autoAcceptFromTarget and pendingIncomingReqId == reqId then
                    sendGameEvent("MineTradeRespond", true, reqId)
                end
            end)
        end
    end)

    bindGameEvent("MineTradeRequest", function(reqId, senderUserId)
        if type(reqId) == "string" or type(reqId) == "number" then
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
    end)

    -- =========================================================================
    -- Auto Trade Index Engine (Run-Token, Rate-Limited, Safe State Machine)
    -- =========================================================================
    local autoTradeRunToken = 0
    local statusPara = nil
    local queuePara = nil

    local function setTradeStatus(msg)
        mam.statusText = tostring(msg or "Idle")
        if statusPara and statusPara.SetDesc then
            pcall(function()
                statusPara:SetDesc(mam.statusText)
            end)
        end
    end

    local function refreshQueuePreview()
        if not queuePara or not queuePara.SetDesc then
            return
        end
        if not mam.targetUserId then
            pcall(function()
                queuePara:SetDesc("Pilih target player terlebih dahulu untuk melihat antrian unit.")
            end)
            return
        end
        local list, totalOwned = collectTradeableUnitsForTarget(mam.targetUserId)
        local bucket = getTargetBucket(mam.targetUserId)
        local indexedCount = 0
        for _ in pairs(bucket) do
            indexedCount = indexedCount + 1
        end
        local preview = {}
        for i = 1, math.min(6, #list) do
            table.insert(preview, string.format("%s [%s, x%d]", list[i].display, list[i].rarity, list[i].tradeable))
        end
        if #list > 6 then
            table.insert(preview, string.format("... +%d unit lainnya", #list - 6))
        end
        pcall(function()
            queuePara:SetDesc(string.format(
                "Target: %s\nOwned Unik: %d  •  Sudah Ter-index: %d  •  Sisa Antrian: %d\nNext Batch: %s",
                tostring(mam.targetLabel),
                totalOwned,
                indexedCount,
                #list,
                #preview > 0 and table.concat(preview, ", ") or "Semua unit eligible sudah ter-index!"
            ))
        end)
    end

    local function stopAutoTrade(reason)
        autoTradeRunToken = autoTradeRunToken + 1
        mam.autoTradeIndex = false
        if reason then
            setTradeStatus("Stopped — " .. tostring(reason))
        end
    end

    local function executeOneTradeBatch(targetPlayer, batch, token)
        local targetInfo = {
            userId = targetPlayer.UserId,
            name = targetPlayer.Name,
            displayName = targetPlayer.DisplayName,
        }

        local function isStillValid()
            return STATE.alive() and mam.autoTradeIndex and autoTradeRunToken == token and targetPlayer.Parent ~= nil
        end

        -- 1. Jika belum ada sesi aktif dengan target, kirim MineTradeRequest
        if not (currentSession and currentSession.PartnerUserId == targetPlayer.UserId) then
            local okPlayer, playerReason = getPlayerTradeStatus(targetPlayer)
            if not okPlayer then
                setTradeStatus("Menunggu target siap: " .. tostring(playerReason))
                return "wait", playerReason
            end

            setTradeStatus(string.format("Mengirim trade request ke %s (%d unit)...", formatPlayerTag(targetPlayer), #batch))
            local sentOk, sendErr = sendGameEvent("MineTradeRequest", targetPlayer.UserId)
            if not sentOk then
                recordTradeHistory(targetInfo, batch, "Failed", tostring(sendErr))
                return "failed", tostring(sendErr)
            end

            -- Tunggu target menerima trade (dengan timeout)
            local deadline = os.clock() + mam.requestTimeout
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
                recordTradeHistory(targetInfo, batch, "Timeout", "Target tidak merespon dalam " .. tostring(mam.requestTimeout) .. "s")
                setTradeStatus("Timeout — target tidak menerima request.")
                return "timeout", "Request timeout"
            end
        end

        local activeSessionId = currentSession.SessionId
        sessionReachedSaving = false
        lastClosedReason = nil

        -- 2. Tahap Negotiate: masukkan unit batch (1x per unit unik)
        setTradeStatus(string.format("Menambahkan %d unit ke jendela trade...", #batch))
        local lastSentEditId = editSeq
        for idx, unit in ipairs(batch) do
            if not isStillValid() or not currentSession or currentSession.SessionId ~= activeSessionId then
                recordTradeHistory(targetInfo, batch, "Cancelled", "Sesi tertutup saat menambah unit")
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

        -- Tunggu server mengonfirmasi LastEditId dan timer ReadyAfter selesai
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
            recordTradeHistory(targetInfo, batch, "Cancelled", "Sesi dibatalkan sebelum Ready")
            return "cancelled", "Dibatalkan sebelum Ready"
        end

        -- 3. Klik Ready pada tahap Negotiate
        if currentSession.Stage == "negotiate" and not currentSession.MeReady then
            setTradeStatus("Mengirim Ready — menunggu partner Ready...")
            sendGameEvent("MineTradeReady", true, activeSessionId, currentSession.Revision)
        end

        -- Tunggu transisi ke tahap confirm / countdown / selesai
        local confirmSentRev = nil
        local sessionDeadline = os.clock() + 90
        while isStillValid() and currentSession and currentSession.SessionId == activeSessionId do
            local stage = currentSession.Stage
            if stage == "negotiate" then
                if not currentSession.MeReady and os.clock() >= (sessionReadyAfterAt + 0.2) then
                    sendGameEvent("MineTradeReady", true, activeSessionId, currentSession.Revision)
                end
                setTradeStatus("Negotiate — menunggu partner klik Ready...")
            elseif stage == "confirm" then
                if not currentSession.MeConfirmed then
                    if os.clock() >= (sessionConfirmAfterAt + 0.15) and confirmSentRev ~= currentSession.Revision then
                        confirmSentRev = currentSession.Revision
                        setTradeStatus("Tahap Confirm — mengirim konfirmasi trade...")
                        sendGameEvent("MineTradeConfirm", activeSessionId, currentSession.Revision)
                    else
                        setTradeStatus("Tahap Confirm — menunggu timer review...")
                    end
                else
                    setTradeStatus("Confirmed — menunggu partner klik Confirm...")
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
                recordTradeHistory(targetInfo, batch, "Timeout", "Partner terlalu lama di layar trade")
                return "timeout", "Trade session timeout"
            end
            task.wait(0.25)
        end

        -- 4. Evaluasi hasil penutupan sesi
        task.wait(0.45) -- beri jeda singkat agar Data2 & RecentTrades ter-sync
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
            recordTradeHistory(targetInfo, batch, "Success", "Index batch selesai")
            setTradeStatus(string.format("Sukses trade %d unit ke %s!", #batch, formatPlayerTag(targetPlayer)))
            return "success", nil
        else
            local reasonText = type(lastClosedReason) == "string" and lastClosedReason ~= "" and lastClosedReason or "Trade dibatalkan"
            recordTradeHistory(targetInfo, batch, "Cancelled", reasonText)
            setTradeStatus("Trade dibatalkan: " .. reasonText)
            return "cancelled", reasonText
        end
    end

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
                    setTradeStatus("Menunggu — Pilih target player terlebih dahulu.")
                    task.wait(1.5)
                else
                    local targetPlayer = findPlayerByUserId(mam.targetUserId)
                    if not targetPlayer then
                        setTradeStatus("Target player tidak ditemukan di server. Auto Trade dihentikan.")
                        STATE.notify("Auto Trade Index", "Target player keluar dari server.", 3)
                        stopAutoTrade("Target keluar server")
                        break
                    end

                    local eligible = collectTradeableUnitsForTarget(targetPlayer.UserId)
                    refreshQueuePreview()

                    if #eligible == 0 then
                        setTradeStatus("Selesai! Tidak ada unit tersisa untuk di-trade ke " .. formatPlayerTag(targetPlayer))
                        STATE.notify("Auto Trade Index", "Semua unit eligible sudah selesai di-trade!", 4)
                        stopAutoTrade("Antrian index selesai")
                        break
                    end

                    local maxStacks = math.min(mam.batchSize, getTradeMaxStacks())
                    local batch = {}
                    for i = 1, math.min(maxStacks, #eligible) do
                        table.insert(batch, eligible[i])
                    end

                    local outcome = executeOneTradeBatch(targetPlayer, batch, token)
                    refreshQueuePreview()

                    if outcome == "success" then
                        consecutiveFails = 0
                        task.wait(mam.tradeDelay)
                    elseif outcome == "stopped" then
                        break
                    elseif outcome == "wait" then
                        task.wait(2.0)
                    else
                        consecutiveFails = consecutiveFails + 1
                        local backoff = math.min(12, mam.tradeDelay + consecutiveFails * 1.5)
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
        fps = TabDashboard:Paragraph({ Title = "Performance (FPS)", Desc = "0 FPS", Image = "gauge", ImageSize = 20 }),
        ping = TabDashboard:Paragraph({ Title = "Network Latency", Desc = "0 ms", Image = "wifi", ImageSize = 20 }),
        players = TabDashboard:Paragraph({ Title = "Server Population", Desc = "0 / 0 players", Image = "users", ImageSize = 20 }),
    }

    local function setCardDesc(key, text)
        local card = statCards[key]
        if card and card.SetDesc then
            pcall(function() card:SetDesc(text) end)
        end
    end

    -- TAB 2: AUTO TRADE INDEX
    local TabTrade = Window:Tab({ Title = "Auto Trade Index", Icon = "repeat" })
    TabTrade:Section({ Title = "Target & Execution", Icon = "users" })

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
                refreshQueuePreview()
                updateHistoryUI()
                setTradeStatus("Target dipilih: " .. selected)
            else
                mam.targetUserId = nil
                mam.targetLabel = "None"
                refreshQueuePreview()
            end
        end,
    })

    local function refreshPlayerList()
        local vals = buildPlayerDropdownValues()
        if targetDropdown and targetDropdown.Refresh then
            pcall(function() targetDropdown:Refresh(vals) end)
        end
        refreshQueuePreview()
    end

    TabTrade:Button({
        Title = "Refresh Player List",
        Desc = "Perbarui daftar pemain aktif di server saat ini.",
        Icon = "refresh-cw",
        Callback = function()
            refreshPlayerList()
            STATE.notify("Player List", "Daftar pemain diperbarui.", 2)
        end,
    })

    local autoTradeToggle
    autoTradeToggle = TabTrade:Toggle({
        Title = "Auto Trade Index",
        Desc = "Otomatis mengirim unit unik ke target secara bertahap (aman & anti-spam).",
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
                setTradeStatus("Memulai Auto Trade Index ke " .. tostring(mam.targetLabel) .. "...")
                startAutoTradeLoop()
            else
                stopAutoTrade("Dimatikan oleh user")
            end
        end,
    })

    TabTrade:Toggle({
        Title = "Auto Accept Incoming Trade (Target)",
        Desc = "Otomatis menerima permintaan trade yang masuk dari Target Player terpilih.",
        Value = mam.autoAcceptFromTarget,
        Callback = function(v)
            mam.autoAcceptFromTarget = v == true
        end,
    })

    statusPara = TabTrade:Paragraph({
        Title = "Live Trade Status",
        Desc = mam.statusText,
        Image = "activity",
        ImageSize = 18,
    })

    queuePara = TabTrade:Paragraph({
        Title = "Index Queue Preview",
        Desc = "Pilih target player terlebih dahulu untuk melihat antrian unit.",
        Image = "list-checks",
        ImageSize = 18,
    })

    TabTrade:Section({ Title = "Unit Filter & Safety", Icon = "shield-check" })

    TabTrade:Toggle({
        Title = "Keep At Least 1 Copy (Duplicates Only)",
        Desc = "Hanya trade unit yang jumlahnya >= 2 agar koleksi milikmu tidak habis.",
        Value = mam.keepDuplicatesOnly,
        Callback = function(v)
            mam.keepDuplicatesOnly = v == true
            refreshQueuePreview()
        end,
    })

    TabTrade:Toggle({
        Title = "Skip Equipped / Hotbar / Ace Units",
        Desc = "Lindungi unit yang sedang dipakai di Hotbar, Holder, atau Ace slot.",
        Value = mam.skipEquipped,
        Callback = function(v)
            mam.skipEquipped = v == true
            refreshQueuePreview()
        end,
    })

    TabTrade:Toggle({
        Title = "Skip Already Indexed (Per Target)",
        Desc = "Lewati jenis unit yang sudah sukses di-trade ke target tersebut.",
        Value = mam.skipAlreadyTraded,
        Callback = function(v)
            mam.skipAlreadyTraded = v == true
            refreshQueuePreview()
        end,
    })

    TabTrade:Dropdown({
        Title = "Rarity Filter",
        Desc = "Saring unit berdasarkan rarity sebelum dimasukkan ke antrian trade.",
        Values = { "All", "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic", "Secret", "Rare+", "Epic+", "Legendary+", "Mythic+" },
        Value = mam.rarityFilter,
        Callback = function(v)
            mam.rarityFilter = v or "All"
            refreshQueuePreview()
        end,
    })

    TabTrade:Slider({
        Title = "Units Per Trade (Batch Size)",
        Desc = "Jumlah unit unik per sesi trade (maksimal sesuai limit server: 8).",
        Step = 1,
        Value = { Min = 1, Max = getTradeMaxStacks(), Default = mam.batchSize },
        Callback = function(v)
            mam.batchSize = math.clamp(math.floor(tonumber(v) or 8), 1, getTradeMaxStacks())
        end,
    })

    TabTrade:Slider({
        Title = "Delay Between Trades (Seconds)",
        Desc = "Jeda aman antar sesi trade agar tidak spam / rate-limit.",
        Step = 0.5,
        Value = { Min = 1.0, Max = 15.0, Default = mam.tradeDelay },
        Callback = function(v)
            mam.tradeDelay = math.clamp(tonumber(v) or 2.5, 1.0, 15.0)
        end,
    })

    TabTrade:Slider({
        Title = "Request Timeout (Seconds)",
        Desc = "Batas waktu tunggu jika target belum menerima permintaan trade.",
        Step = 5,
        Value = { Min = 10, Max = 60, Default = mam.requestTimeout },
        Callback = function(v)
            mam.requestTimeout = math.clamp(math.floor(tonumber(v) or 25), 10, 60)
        end,
    })

    TabTrade:Button({
        Title = "Reset Target Index Progress",
        Desc = "Hapus catatan unit yang sudah ditrade ke target saat ini agar bisa diulang.",
        Icon = "rotate-ccw",
        Callback = function()
            if mam.targetUserId then
                mam.sentIndexByTarget[tostring(mam.targetUserId)] = {}
                refreshQueuePreview()
                STATE.notify("Index Progress", "Catatan unit untuk target saat ini direset.", 2)
            else
                STATE.notify("Index Progress", "Pilih target player terlebih dahulu.", 2)
            end
        end,
    })

    -- TAB 3: HISTORY
    local TabHistory = Window:Tab({ Title = "History", Icon = "history" })
    TabHistory:Section({ Title = "Trade History Overview", Icon = "clipboard-list" })

    historySummaryPara = TabHistory:Paragraph({
        Title = "Ringkasan Transaksi",
        Desc = "Total Sesi: 0  •  Sukses: 0  •  Unit Ter-trade: 0  •  Gagal/Cancel: 0",
        Image = "bar-chart-2",
        ImageSize = 18,
    })

    TabHistory:Dropdown({
        Title = "Filter History",
        Desc = "Tampilkan semua log, hanya sukses, gagal/cancel, atau khusus target aktif.",
        Values = { "All", "Success Only", "Failed/Cancel", "Current Target" },
        Value = mam.historyFilter,
        Callback = function(v)
            mam.historyFilter = v or "All"
            updateHistoryUI()
        end,
    })

    TabHistory:Button({
        Title = "Refresh History",
        Desc = "Muat ulang log sesi & sinkronkan RecentTrades dari server.",
        Icon = "refresh-cw",
        Callback = function()
            syncSentFromRecentTrades()
            updateHistoryUI()
            refreshQueuePreview()
            STATE.notify("History", "Riwayat trade diperbarui.", 2)
        end,
    })

    TabHistory:Button({
        Title = "Copy History to Clipboard",
        Desc = "Salin catatan riwayat trade ke clipboard dalam format teks rapi.",
        Icon = "copy",
        Callback = function()
            local lines = { "=== QUANTUMBLOXHUB — My Anime Mine Trade History ===" }
            for _, h in ipairs(mam.history) do
                table.insert(lines, string.format(
                    "#%d [%s] [%s] -> %s (@%s | ID:%s) | Units(%d): %s %s",
                    h.id or 0,
                    tostring(h.time or ""),
                    tostring(h.status or ""),
                    tostring(h.targetDisplay or ""),
                    tostring(h.targetName or ""),
                    tostring(h.targetUserId or 0),
                    tonumber(h.unitCount) or 0,
                    formatUnitSummary(h.units),
                    (h.note and h.note ~= "") and ("(" .. h.note .. ")") or ""
                ))
            end
            local payload = table.concat(lines, "\n")
            if type(setclipboard) == "function" then
                pcall(setclipboard, payload)
                STATE.notify("History", "Riwayat berhasil disalin ke clipboard.", 2)
            else
                STATE.notify("History", "Executor tidak mendukung setclipboard.", 3)
            end
        end,
    })

    TabHistory:Button({
        Title = "Clear Session History",
        Desc = "Bersihkan daftar riwayat trade pada sesi hub ini (tidak menghapus data server).",
        Icon = "trash-2",
        Callback = function()
            table.clear(mam.history)
            updateHistoryUI()
            STATE.notify("History", "Riwayat trade sesi ini dibersihkan.", 2)
        end,
    })

    TabHistory:Section({ Title = "Session Trade Log (Terbaru di Atas)", Icon = "scroll-text" })
    historyListPara = TabHistory:Paragraph({
        Title = "Riwayat Auto Trade",
        Desc = "Belum ada riwayat trade pada sesi ini.",
        Image = "file-text",
        ImageSize = 18,
    })

    TabHistory:Section({ Title = "Game Server RecentTrades", Icon = "database" })
    gameHistoryPara = TabHistory:Paragraph({
        Title = "Sinkronisasi RecentTrades Game",
        Desc = "Memuat data RecentTrades dari server...",
        Image = "server",
        ImageSize = 18,
    })

    -- TAB 4: CHANGELOGS
    local TabChangelogs = Window:Tab({ Title = "Changelogs", Icon = "file-clock" })
    TabChangelogs:Section({ Title = "Release Notes", Icon = "sparkles" })
    TabChangelogs:Paragraph({
        Title = HUB_VERSION .. " — Initial My Anime Mine Release",
        Desc = table.concat({
            "• Integrasi modul terisolasi games/my-anime-mine.lua (PlaceId 79389059854988 / GameId 10740316645).",
            "• Auto Trade Index: batch trade hingga 8 unit unik/sesi memakai GameState.SendEvent tanpa hookmetamethod.",
            "• Filter keamanan: Keep Duplicates Only, Skip Equipped/Hotbar/Ace, Rarity Filter, Rate-Limit Delay, dan Request Timeout.",
            "• History Tab: pencatatan unit, target (DisplayName/@Username/UserId), status, waktu, export clipboard, dan sinkronisasi RecentTrades game.",
        }, "\n"),
        Image = "check-circle",
        ImageSize = 18,
    })

    -- TAB 5: SETTINGS (Shared Common Settings)
    local TabSettings = Window:Tab({ Title = "Settings", Icon = "settings" })
    UI.attachCommonSettings(TabSettings, Window, STATE, mam)

    -- =========================================================================
    -- Live Telemetry Loop & Player Events
    -- =========================================================================
    local fpsFrames = 0
    local fpsLastCheck = os.clock()
    STATE.connect(RunService.RenderStepped, function()
        fpsFrames = fpsFrames + 1
        local now = os.clock()
        if now - fpsLastCheck >= 1 then
            mam.fps = math.floor(fpsFrames / (now - fpsLastCheck) + 0.5)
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

    local function readPing()
        local ok, val = pcall(function()
            local item = Stats.Network.ServerStatsItem["Data Ping"]
            return item and tonumber(item:GetValue()) or 0
        end)
        return (ok and val) and math.floor(val + 0.5) or 0
    end

    local function updateDashboard()
        pcall(function()
            local dn = LocalPlayer.DisplayName
            local un = LocalPlayer.Name
            local idStr = (dn and dn ~= un)
                and string.format("%s (@%s)  •  ID %s", dn, un, tostring(LocalPlayer.UserId))
                or string.format("@%s  •  ID %s", un, tostring(LocalPlayer.UserId))
            setCardDesc("identity", idStr)
        end)

        pcall(function()
            local foundCount, catalogCount = getIndexStats()
            local _, totalOwned = collectTradeableUnitsForTarget(mam.targetUserId)
            local idxPart = catalogCount > 0
                and string.format("%d / %d Index", foundCount, catalogCount)
                or string.format("%d Discovered", foundCount)
            setCardDesc("inventory", string.format("%d Unit Unik Dimiliki  •  %s", totalOwned, idxPart))
        end)

        pcall(function()
            local modeStr = mam.autoTradeIndex and "RUNNING" or "IDLE"
            setCardDesc("tradeState", string.format("[%s] %s", modeStr, tostring(mam.statusText)))
        end)

        pcall(function()
            local label = mam.fps >= 55 and "Smooth" or (mam.fps >= 30 and "Stable" or "Low")
            setCardDesc("fps", string.format("%d FPS  •  %s", mam.fps, label))
        end)

        pcall(function()
            mam.ping = readPing()
            local label = mam.ping <= 90 and "Optimal" or (mam.ping <= 160 and "Moderate" or "High")
            setCardDesc("ping", string.format("%d ms  •  %s", mam.ping, label))
        end)

        pcall(function()
            mam.players = #Players:GetPlayers()
            local maxP = Players.MaxPlayers or 0
            setCardDesc("players", maxP > 0 and string.format("%d / %d players", mam.players, maxP) or string.format("%d players", mam.players))
        end)
    end

    syncSentFromRecentTrades()
    task.defer(function()
        if STATE.alive() then
            updateDashboard()
            refreshQueuePreview()
            updateHistoryUI()
        end
    end)

    STATE.spawn(function()
        while STATE.alive() do
            updateDashboard()
            task.wait(1.5)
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
