--[[
    QUANTUMBLOXHUB — Central Multi-Map Router & Loader
    UI: WindUI | Toggle: RightShift

    Alur kerja:
      1. Memuat core/lifecycle.lua & membersihkan instance sebelumnya (anti-duplikat).
      2. Memuat core/registry.lua & mendeteksi map aktif (PlaceId -> GameId).
      3. Memuat modul map yang sesuai secara terisolasi (games/<map>.lua atau URL khusus).
      4. Jika map belum didukung, tampilkan fallback UI informatif tanpa error.
]]

local BASE_URL = "https://raw.githubusercontent.com/Raihannn02/QUANTUMBLOXHUB/main"
local HUB_VERSION = "v1.6.8"

local function fetchModule(relPathOrUrl)
    local url = relPathOrUrl
    if not tostring(url):match("^https?://") then
        url = BASE_URL .. "/" .. tostring(relPathOrUrl):gsub("^/+", "")
    end
    local sep = url:find("?", 1, true) and "&" or "?"
    local src = game:HttpGet(url .. sep .. "t=" .. tostring(os.time()))
    local fn, compileErr = loadstring(src)
    if not fn then
        error("Compile error (" .. tostring(relPathOrUrl) .. "): " .. tostring(compileErr))
    end
    return fn()
end

-- 1. Lifecycle & Cleanup (selalu dijalankan pertama sebelum modul lain dimuat)
local initLifecycle = fetchModule("core/lifecycle.lua")
local STATE = initLifecycle(STATE)

-- 2. Shared UI & Map Registry
local UI = fetchModule("core/ui.lua")
local WindUI = UI.loadWindUI()
UI.attachNotify(STATE, WindUI)

local Registry = fetchModule("core/registry.lua")

-- 3. Deteksi Map Aktif
local placeId = game.PlaceId
local gameId = game.GameId
local entry = Registry.resolve(placeId, gameId)

if not entry then
    -- Fallback aman untuk map yang belum didukung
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

-- 4. Shared Telemetry Sender (standby 0-request jika getgenv().QBH_CONFIG.ApiKey tidak diset)
local okTel, createTelemetry = pcall(fetchModule, "core/telemetry.lua")
if okTel and type(createTelemetry) == "function" then
    STATE.telemetry = createTelemetry(STATE, entry.id)
    STATE.telemetry.start()
end

-- 5. Muat & Inisialisasi Modul Map Terisolasi
local genv = type(getgenv) == "function" and getgenv() or _G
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
        version = entry.version or HUB_VERSION,
        gameEntry = entry,
        debug = true,
    })
    if not initOk then
        STATE.notify("QUANTUMBLOXHUB Error", "Init failed for " .. tostring(entry.name), 4)
        warn("[QBX] Map module init error '" .. tostring(entry.id) .. "': " .. tostring(initErr))
    end
end
