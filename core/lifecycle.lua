--[[
    QUANTUMBLOXHUB — Core Lifecycle & Cleanup Manager
    Menangani state, koneksi event, __namecall hook, dan cleanup aman
    untuk standalone loadstring, execute-file, maupun live-reload.
]]

local function initLifecycle(hostState)
    local genv = type(getgenv) == "function" and getgenv() or _G
    if type(genv.__QBX_CLEANUP) == "function" then
        pcall(genv.__QBX_CLEANUP)
        genv.__QBX_CLEANUP = nil
    end

    local localAlive = true
    local localConns = {}
    local localCleanups = {}
    local STATE = hostState

    if type(STATE) ~= "table" or not STATE.alive then
        local hooks = {}
        STATE = { _hooks = hooks }

        function STATE.alive()
            return localAlive
        end

        function STATE.connect(signal, fn)
            local c = signal:Connect(fn)
            table.insert(localConns, c)
            return c
        end

        function STATE.onCleanup(fn)
            table.insert(localCleanups, fn)
        end

        function STATE.namecallHook(methodName, fn)
            hooks[methodName] = fn
            if STATE._hookInstalled then
                return
            end
            if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
                return
            end

            STATE._hookInstalled = true
            local old
            old = hookmetamethod(game, "__namecall", function(self, ...)
                if localAlive then
                    local m = getnamecallmethod()
                    local h = hooks[m]
                    if h then
                        local r = h(self, m, ...)
                        if r ~= nil then
                            return r
                        end
                    end
                end
                return old(self, ...)
            end)
        end
    else
        local hostAlive = STATE.alive
        local hostConnect = STATE.connect
        local hostOnCleanup = STATE.onCleanup

        function STATE.alive()
            return localAlive and hostAlive()
        end

        function STATE.connect(signal, fn)
            local c = hostConnect(signal, fn)
            table.insert(localConns, c)
            return c
        end

        function STATE.onCleanup(fn)
            table.insert(localCleanups, fn)
            hostOnCleanup(fn)
        end
    end

    function STATE.spawn(fn)
        return task.spawn(function()
            if not STATE.alive() then
                return
            end
            local ok, err = pcall(fn)
            if not ok then
                warn("[QBX] task error: " .. tostring(err))
            end
        end)
    end

    local function runCleanup()
        if not localAlive then
            return
        end
        localAlive = false
        for _, c in ipairs(localConns) do
            pcall(function() c:Disconnect() end)
        end
        for _, fn in ipairs(localCleanups) do
            pcall(fn)
        end
        pcall(function()
            if STATE.window and STATE.window.Destroy then
                STATE.window:Destroy()
                STATE.window = nil
            end
        end)
    end

    STATE.cleanup = runCleanup
    genv.__QBX_CLEANUP = runCleanup

    return STATE
end

return initLifecycle
