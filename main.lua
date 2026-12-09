--[[
    QUANTUMBLOXHUB — Central Multi-Map Router & Loader
    UI: WindUI | Toggle: RightShift

    Alur kerja:
      1. Memuat core/lifecycle.lua & membersihkan instance sebelumnya (anti-duplikat).
      2. Memuat core/ui.lua & core/registry.lua, lalu memvalidasi kecocokan map/PlaceId (Wrong Loader check).
      3. Memvalidasi lisensi wajib via core/license.lua (menampilkan UI Get/Input License jika belum valid).
      4. Memuat core/telemetry.lua (adaptive 30s/60s) & modul map terisolasi (games/<map>.lua).
]]

local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local HUB_VERSION = "v1.6.8"

local function safeLoad(src, chunkName)
    if type(src) ~= "string" then
        return nil, "Source is not a string"
    end
    -- Strip UTF-8 BOM if present
    src = src:gsub("^\239\187\191", "")
    local genv = type(getgenv) == "function" and getgenv() or nil
    local loader = loadstring
        or (genv and genv.loadstring)
        or _G.loadstring
        or load
        or (genv and genv.load)
    if type(loader) ~= "function" then
        return nil, "Executor does not expose loadstring/load"
    end
    return loader(src, chunkName)
end

local function fetchModule(relPathOrUrl)
    local url = relPathOrUrl
    if not tostring(url):match("^https?://") then
        url = BASE_URL .. "/" .. tostring(relPathOrUrl):gsub("^/+", "")
    end
    local sep = url:find("?", 1, true) and "&" or "?"
    local src = game:HttpGet(url .. sep .. "t=" .. tostring(os.time()))
    local fn, compileErr = safeLoad(src, "@" .. tostring(relPathOrUrl))
    if not fn then
        error("Compile error (" .. tostring(relPathOrUrl) .. "): " .. tostring(compileErr))
    end
    return fn()
end

local genv = type(getgenv) == "function" and getgenv() or _G

-- Capture & consume any expected game set by per-map loader (/api/loader/<game>)
local expectedGameId = genv.__QBX_EXPECTED_GAME__
local expectedPlaceId = genv.__QBX_EXPECTED_PLACE_ID__
local expectedGameName = genv.__QBX_EXPECTED_NAME__
genv.__QBX_EXPECTED_GAME__ = nil
genv.__QBX_EXPECTED_PLACE_ID__ = nil
genv.__QBX_EXPECTED_NAME__ = nil

-- 1. Lifecycle & Cleanup (selalu dijalankan pertama sebelum modul lain dimuat)
local initLifecycle = fetchModule("core/lifecycle.lua")
local STATE = initLifecycle(STATE)

-- 2. Shared UI & Map Registry (Lazy-load WindUI ONLY for maps that actually need it — saves 30-60MB RAM per cloud-phone instance!)
local UI = fetchModule("core/ui.lua")
local WindUI = nil
UI.attachNotify(STATE, nil)

local Registry = fetchModule("core/registry.lua")
local License = fetchModule("core/license.lua")

-- 3. Deteksi Map Aktif & Validasi Wrong Loader (PlaceId / GameId mismatch)
local placeId = game.PlaceId
local gameId = game.GameId
local entry = Registry.resolve(placeId, gameId)

if type(expectedGameId) == "string" and expectedGameId ~= "" then
    local matchedExpected = (entry ~= nil and entry.id == expectedGameId)
    if not matchedExpected then
        local expName = tostring(expectedGameName or expectedGameId)
        local expPid = expectedPlaceId and tostring(expectedPlaceId) or "N/A"
        local wrongMsg = "Wrong loader used for this game/map. Please check and use the correct loader for your current map."

        License.showWrongLoaderUI(STATE, UI, {
            expectedGameId = expectedGameId,
            expectedName = expName,
            expectedPlaceId = expPid,
            currentName = entry and entry.name or "Unrecognized Map",
            currentPlaceId = placeId,
            currentGameId = gameId,
        })
        STATE.notify("Wrong Loader", wrongMsg, 6)
        warn(string.format("[QBX] Wrong loader: expected=%s (PlaceId=%s), actual PlaceId=%s GameId=%s", expectedGameId, expPid, tostring(placeId), tostring(gameId)))
        return
    end
end

if not entry then
    -- Fallback aman untuk map yang belum didukung (lazy-load WindUI hanya saat dibutuhkan)
    WindUI = WindUI or UI.loadWindUI()
    UI.attachNotify(STATE, WindUI)
    local Window = UI.createWindow(STATE, WindUI, {
        title = "QUANTUMBLOXHUB",
        author = "Unsupported Game",
        version = HUB_VERSION,
    })

    local TabInfo = Window:Tab({
        Title = "Game Status",
        Icon = "alert-circle",
    })

    TabInfo:Section({ Title = "Unsupported Map / Game", Icon = "compass" })
    TabInfo:Paragraph({
        Title = "This game is not supported yet",
        Desc = string.format(
            "PlaceId: %s\nGameId (UniverseId): %s\n\nNo game-specific modules were loaded.",
            tostring(placeId),
            tostring(gameId)
        ),
    })

    local supported = {}
    for _, g in ipairs(Registry.GAMES) do
        table.insert(supported, "• " .. tostring(g.name) .. " (" .. tostring(g.version or "") .. ")")
    end
    TabInfo:Paragraph({
        Title = "Supported Games",
        Desc = #supported > 0 and table.concat(supported, "\n") or "None registered.",
    })

    STATE.notify("QUANTUMBLOXHUB", "Unsupported game (PlaceId: " .. tostring(placeId) .. ")", 4)
    print(string.format("[QBX] Unsupported game PlaceId=%s GameId=%s", tostring(placeId), tostring(gameId)))
    return
end

-- 4. Fungsi Launch Modul Setelah Lisensi Terverifikasi
local function launchVerifiedGame()
    if not STATE.alive() then
        return
    end

    -- Shared Telemetry Sender (adaptive heartbeat + piggybacked Remote Config sync)
    local okTel, createTelemetry = pcall(fetchModule, "core/telemetry.lua")
    if okTel and type(createTelemetry) == "function" then
        STATE.telemetry = createTelemetry(STATE, entry.id)
        STATE.telemetry.start()
    end

    -- Lazy-load WindUI only if the resolved game module is not a Minimalist HUD module
    if entry.minimalistHud ~= true and not WindUI then
        WindUI = UI.loadWindUI()
        UI.attachNotify(STATE, WindUI)
    end

    -- Minimalist In-Game HUD
    local okHud, HUD = pcall(fetchModule, "core/hud.lua")
    if not okHud then
        HUD = nil
    end

    -- Muat & Inisialisasi Modul Map Terisolasi
    genv.__QBX_ROUTER_LOADING = true
    local ok, modOrErr = pcall(fetchModule, Registry.getModuleUrl(entry, BASE_URL))
    genv.__QBX_ROUTER_LOADING = nil

    if not ok then
        STATE.notify("QUANTUMBLOXHUB Error", "Failed to load " .. tostring(entry.name), 4)
        warn("[QBX] Failed to load map module '" .. tostring(entry.id) .. "': " .. tostring(modOrErr))
        return
    end

    if type(modOrErr) == "table" and type(modOrErr.init) == "function" then
        local initOk, initErr = pcall(modOrErr.init, {
            STATE = STATE,
            UI = UI,
            WindUI = WindUI,
            Telemetry = STATE.telemetry,
            HUD = HUD,
            version = entry.version or HUB_VERSION,
            gameEntry = entry,
            debug = true,
        })
        if not initOk then
            STATE.notify("QUANTUMBLOXHUB Error", "Init failed for " .. tostring(entry.name), 4)
            warn("[QBX] Map module init error '" .. tostring(entry.id) .. "': " .. tostring(initErr))
        end
    end
end

-- 5. Validasi Lisensi Wajib (Menampilkan UI Get License / Input License jika belum valid)
License.requireLicense(STATE, UI, WindUI, entry, function()
    launchVerifiedGame()
end)
