--[[
    QUANTUMBLOXHUB — Local FPS & Ping Reader (v2.0.0)
    Nothing is sent to a server. The game modules read FPS and ping here for the in-game HUD.
    registerProvider, onVersionSync, pushEvent and pushNow stay as empty functions because the game modules call them.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")

local function createTelemetry(STATE, defaultGameId)
    local LocalPlayer = Players.LocalPlayer
    local telemetry = { active = false, gameId = defaultGameId }
    local currentFps = 60
    local fpsFrames = 0
    local fpsLastCheck = os.clock()
    local started = false

    local function ignore() end
    telemetry.registerProvider = ignore
    telemetry.onVersionSync = ignore
    telemetry.pushEvent = ignore
    telemetry.pushNow = ignore

    function telemetry.getFps()
        return currentFps
    end

    function telemetry.getPing()
        local okLP, lpPing = pcall(function()
            return LocalPlayer:GetNetworkPing()
        end)
        if okLP and type(lpPing) == "number" and lpPing > 0 then
            return math.floor(lpPing * 1000 + 0.5)
        end
        local okSt, stPing = pcall(function()
            local item = Stats.Network.ServerStatsItem["Data Ping"]
            return item and tonumber(item:GetValue()) or 0
        end)
        if okSt and type(stPing) == "number" and stPing > 0 then
            return math.floor(stPing + 0.5)
        end
        return 0
    end

    function telemetry.start()
        if started then
            return
        end
        started = true
        telemetry.active = true
        STATE.connect(RunService.RenderStepped, function(dt)
            fpsFrames = fpsFrames + 1
            local now = os.clock()
            if now - fpsLastCheck >= 1 then
                currentFps = math.clamp(math.floor(fpsFrames / (now - fpsLastCheck) + 0.5), 1, 240)
                fpsFrames = 0
                fpsLastCheck = now
            elseif dt and dt > 0 and fpsFrames == 1 then
                currentFps = math.clamp(math.floor(1 / dt + 0.5), 1, 240)
            end
        end)
        STATE.onCleanup(function()
            telemetry.active = false
            started = false
        end)
    end

    return telemetry
end

return createTelemetry
