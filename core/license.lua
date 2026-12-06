--[[
    QUANTUMBLOXHUB — Mandatory License Gate & Verification Core (v1.0.0)
    Verifies user license keys (_G.qbh_key / getgenv().qbh_key) against
    https://quantumbloxhub-dashboard.vercel.app/api/licenses/verify.

    If missing, invalid, or revoked, opens an in-game WindUI License Gate
    where users can either:
      1. Enter their existing license key directly and launch immediately, or
      2. View / copy the link to obtain a license.
]]

local HttpService = game:GetService("HttpService")

local DASHBOARD_URL = "https://quantumbloxhub-dashboard.vercel.app"
local VERIFY_ENDPOINT = DASHBOARD_URL .. "/api/licenses/verify"
local TELEMETRY_ENDPOINT = DASHBOARD_URL .. "/api/telemetry/push"

local License = {}

local function getRequestFn()
    return request
        or http_request
        or (syn and syn.request)
        or (fluxus and fluxus.request)
end

local function trim(s)
    if type(s) ~= "string" then
        return ""
    end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

function License.readProvidedKey()
    local genv = type(getgenv) == "function" and getgenv() or _G
    local candidates = {
        _G.qbh_key,
        genv.qbh_key,
        _G.QBH_KEY,
        genv.QBH_KEY,
        type(genv.QBH_CONFIG) == "table" and genv.QBH_CONFIG.LicenseKey or nil,
        type(genv.QBH_CONFIG) == "table" and genv.QBH_CONFIG.ApiKey or nil,
        type(_G.QBH_CONFIG) == "table" and _G.QBH_CONFIG.LicenseKey or nil,
        type(_G.QBH_CONFIG) == "table" and _G.QBH_CONFIG.ApiKey or nil,
    }
    for _, c in ipairs(candidates) do
        local clean = trim(c)
        if clean ~= "" and clean ~= "QBH-YOUR-LICENSE-KEY" and clean ~= "YOUR-LICENSE-KEY" then
            return clean
        end
    end
    return ""
end

function License.applyVerifiedKey(validKey, gameId)
    local genv = type(getgenv) == "function" and getgenv() or _G
    _G.qbh_key = validKey
    genv.qbh_key = validKey
    local existing = type(genv.QBH_CONFIG) == "table" and genv.QBH_CONFIG or {}
    existing.ApiKey = validKey
    existing.Endpoint = existing.Endpoint or TELEMETRY_ENDPOINT
    existing.GameId = gameId or existing.GameId
    existing.HeartbeatInterval = math.max(20, tonumber(existing.HeartbeatInterval) or 30)
    existing.IdleInterval = math.max(existing.HeartbeatInterval, tonumber(existing.IdleInterval) or 60)
    genv.QBH_CONFIG = existing
end

function License.verify(rawKey)
    local key = trim(rawKey)
    if key == "" or key == "QBH-YOUR-LICENSE-KEY" or key == "YOUR-LICENSE-KEY" then
        return false, "MISSING_KEY", "No license key provided. Please enter your license key below or get a license."
    end

    local requestFn = getRequestFn()
    if not requestFn then
        return false, "NO_HTTP", "Your executor does not support HTTP requests required for license verification."
    end

    local okEncode, body = pcall(HttpService.JSONEncode, HttpService, { key = key })
    if not okEncode then
        return false, "ENCODE_ERROR", "Failed to encode verification request."
    end

    local okReq, res = pcall(requestFn, {
        Url = VERIFY_ENDPOINT,
        Method = "POST",
        Headers = {
            ["Content-Type"] = "application/json",
            ["x-license-key"] = key,
        },
        Body = body,
    })

    if not okReq or type(res) ~= "table" then
        return false, "NETWORK_ERROR", "Unable to reach the license server. Please check your connection and try again."
    end

    local rawBody = res.Body or res.body or ""
    local okDec, parsed = pcall(HttpService.JSONDecode, HttpService, rawBody)
    local data = (okDec and type(parsed) == "table") and parsed or {}

    if data.valid == true then
        return true, "OK", data
    end

    local reason = tostring(data.reason or "INVALID_KEY")
    local message = tostring(data.message or "Invalid or unregistered license key. Please check your key.")
    return false, reason, message
end

-- Runs mandatory license verification; if missing/invalid, opens an in-game WindUI License Gate.
-- Calls onSuccess(validKey, meta) once verified.
function License.requireLicense(STATE, UI, WindUI, gameEntry, onSuccess)
    local initialKey = License.readProvidedKey()
    if initialKey ~= "" then
        local ok, _, metaOrMsg = License.verify(initialKey)
        if ok then
            License.applyVerifiedKey(initialKey, gameEntry and gameEntry.id or nil)
            onSuccess(initialKey, metaOrMsg)
            return
        end
        -- Invalid/revoked initial key -> fall through to interactive License Gate UI
        License.showGateUI(STATE, UI, WindUI, gameEntry, tostring(metaOrMsg), initialKey, onSuccess)
        return
    end

    License.showGateUI(
        STATE,
        UI,
        WindUI,
        gameEntry,
        "No license key detected. Enter your license key below to unlock QUANTUMBLOXHUB, or get a license from the dashboard.",
        "",
        onSuccess
    )
end

function License.showGateUI(STATE, UI, WindUI, gameEntry, initialMsg, initialKey, onSuccess)
    local Window = UI.createWindow(STATE, WindUI, {
        title = "QUANTUMBLOXHUB",
        author = "License Verification Required",
        version = gameEntry and gameEntry.version or "Auth",
        size = UDim2.fromOffset(520, 390),
    })

    local TabAuth = Window:Tab({ Title = "License", Icon = "key-round" })
    TabAuth:Section({ Title = "Enter Your License Key", Icon = "shield-check" })

    local statusPara = TabAuth:Paragraph({
        Title = "Verification Status",
        Desc = tostring(initialMsg or "Please enter a valid license key to continue."),
        Image = "lock",
        ImageSize = 18,
    })

    local enteredKey = tostring(initialKey or "")
    local verifying = false

    TabAuth:Input({
        Title = "License Key",
        Desc = "Paste your QUANTUMBLOXHUB license key (format: QBH-XXXX-XXXX-XXXX).",
        Value = enteredKey,
        Placeholder = "QBH-XXXX-XXXX-XXXX",
        Callback = function(val)
            enteredKey = trim(val)
        end,
    })

    TabAuth:Button({
        Title = "Verify & Launch",
        Desc = "Validate your license key and load " .. tostring(gameEntry and gameEntry.name or "QUANTUMBLOXHUB") .. ".",
        Icon = "check-circle",
        Callback = function()
            if verifying then
                return
            end
            if enteredKey == "" then
                pcall(function() statusPara:SetDesc("Please enter your license key first.") end)
                STATE.notify("License Required", "Please enter your license key first.", 3)
                return
            end
            verifying = true
            pcall(function() statusPara:SetDesc("Verifying license key with server...") end)
            task.spawn(function()
                local ok, _, metaOrMsg = License.verify(enteredKey)
                verifying = false
                if not STATE.alive() then
                    return
                end
                if ok then
                    License.applyVerifiedKey(enteredKey, gameEntry and gameEntry.id or nil)
                    STATE.notify("License Verified", "Access granted! Loading " .. tostring(gameEntry and gameEntry.name or "Hub") .. "...", 2.5)
                    pcall(function()
                        if STATE.window and STATE.window.Destroy then
                            STATE.window:Destroy()
                            STATE.window = nil
                        end
                    end)
                    onSuccess(enteredKey, metaOrMsg)
                else
                    local errText = tostring(metaOrMsg or "Invalid license key.")
                    pcall(function() statusPara:SetDesc("Verification failed: " .. errText) end)
                    STATE.notify("Invalid License", errText, 3.5)
                end
            end)
        end,
    })

    TabAuth:Section({ Title = "Need a License?", Icon = "external-link" })
    TabAuth:Paragraph({
        Title = "How to Get a License",
        Desc = "1. Sign in at " .. DASHBOARD_URL .. "\n2. Open the License Keys tab to generate or view your key.\n3. Paste your key above and click Verify & Launch.",
        Image = "info",
        ImageSize = 18,
    })

    TabAuth:Button({
        Title = "Copy Get License Link",
        Desc = "Copy " .. DASHBOARD_URL .. " to your clipboard.",
        Icon = "copy",
        Callback = function()
            if type(setclipboard) == "function" then
                pcall(setclipboard, DASHBOARD_URL)
                STATE.notify("Get License", "Dashboard link copied to clipboard!", 2.5)
            else
                STATE.notify("Get License", "Visit: " .. DASHBOARD_URL, 4)
            end
        end,
    })

    TabAuth:Select()
end

return License
