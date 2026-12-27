--[[
    QUANTUMBLOXHUB - In-Game HUD Settings (v1.0.0)
    Generic, schema-driven settings store + settings pages for core/hud.lua.
    Contains no game-specific code: every game module passes its own schema.

    Settings.create(STATE, hudView, {
        gameId       = "my-game",               -- used in the settings file name
        schema       = { { id, title, sub, sections = { { title, fields = { ... } } } } },
        apply        = function(controls) end,  -- existing feature switchboard of the module
        toControls   = function(values) end,    -- optional: map stored values -> controls
        fromControls = function(controls) end,  -- optional: map old controls -> stored values (import)
        notify       = function(title, text, seconds) end,
    })

    Field kinds:
      toggle  { key, label, desc, default }
      choice  { key, label, options, default }          one option
      multi   { key, label, options, default, all }     many options ("all" = exclusive All value)
      number  { key, label, min, max, step, unit, zero, decimals, default }
      text    { key, label, max, placeholder }
      player  { key, label }                            username + players in this server
      items   { key, label, options, max }              { name, enabled, amount } rules
      action  { key, label, button }                    one-shot; never stored, fires only on click
      note    { label }
    options: { "A", "B" } or { { value =, label = } } or a function returning either.

    Files (executor workspace folder):
      qbh_settings_<gameId>_<UserId>.json   written here, one per Roblox account
      qbh_rc_<gameId>_<Username>.json       old web profile cache, read once and never changed
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")

local Settings = {}

local APPLY_DELAY = 0.25
local SAVE_DELAY = 0.6

-- ============================================================================
-- Value helpers
-- ============================================================================
local function deepCopy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = deepCopy(v)
    end
    return out
end

local function trim(text)
    return (tostring(text):gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function resolveOptions(field)
    local raw = field.options
    if type(raw) == "function" then
        local ok, result = pcall(raw)
        raw = ok and result or {}
    end
    local out = {}
    for _, opt in ipairs(type(raw) == "table" and raw or {}) do
        if type(opt) == "table" then
            table.insert(out, { value = tostring(opt.value), label = tostring(opt.label or opt.value) })
        else
            table.insert(out, { value = tostring(opt), label = tostring(opt) })
        end
    end
    return out
end

local function matchOption(field, raw)
    local text = trim(raw)
    if type(field.normalize) == "function" then
        text = tostring(field.normalize(text) or "")
    end
    if text == "" then
        return nil, false
    end
    local low = string.lower(text)
    for _, opt in ipairs(resolveOptions(field)) do
        if string.lower(opt.value) == low then
            return opt.value, true
        end
    end
    return text, false
end

local function defaultItems(field)
    local out = {}
    for _, opt in ipairs(resolveOptions(field)) do
        table.insert(out, { name = opt.value, enabled = false, amount = 0 })
    end
    return out
end

local function cleanAmount(raw)
    local n = tonumber(raw) or 0
    if n ~= n then
        n = 0
    end
    return math.max(0, math.min(1000000000, math.floor(n)))
end

local function cleanItems(field, raw)
    local out = defaultItems(field)
    local byName = {}
    for _, rule in ipairs(out) do
        byName[string.lower(rule.name)] = rule
    end
    for _, rule in ipairs(type(raw) == "table" and raw or {}) do
        if type(rule) == "table" and type(rule.name) == "string" then
            local name = trim(rule.name):sub(1, 48)
            if name ~= "" then
                local target = byName[string.lower(name)]
                if not target and #out < (field.max or 60) then
                    target = { name = name, custom = true }
                    byName[string.lower(name)] = target
                    table.insert(out, target)
                end
                if target then
                    target.enabled = rule.enabled == true
                    target.amount = cleanAmount(rule.amount)
                end
            end
        end
    end
    return out
end

local function defaultFor(field)
    if field.kind == "toggle" then
        return field.default == true
    elseif field.kind == "number" then
        return field.default or field.min or 0
    elseif field.kind == "multi" then
        return deepCopy(field.default or {})
    elseif field.kind == "items" then
        return defaultItems(field)
    end
    return field.default or ""
end

local function cleanNumber(field, raw)
    local n = tonumber(raw)
    if not n or n ~= n then
        return nil
    end
    if field.decimals then
        local m = 10 ^ field.decimals
        n = math.floor(n * m + 0.5) / m
    else
        n = math.floor(n)
    end
    return math.max(field.min or 0, math.min(field.max or 1000000000, n))
end

-- Returns a safe value for the field; anything unusable becomes the default.
local function cleanValue(field, raw)
    if raw == nil then
        return defaultFor(field)
    end
    if field.kind == "toggle" then
        if type(raw) == "boolean" then
            return raw
        end
    elseif field.kind == "number" then
        local n = cleanNumber(field, raw)
        if n then
            return n
        end
    elseif field.kind == "choice" then
        if type(raw) == "string" or type(raw) == "number" then
            local value, known = matchOption(field, raw)
            if value and (known or field.open) then
                return value
            end
        end
    elseif field.kind == "multi" then
        if type(raw) == "table" then
            local out, seen = {}, {}
            for _, item in ipairs(raw) do
                if type(item) == "string" and #out < (field.max or 60) then
                    local value = matchOption(field, item)
                    if value and value == field.all then
                        return { field.all }
                    end
                    if value and not seen[value] then
                        seen[value] = true
                        table.insert(out, value)
                    end
                end
            end
            return out
        end
    elseif field.kind == "items" then
        return cleanItems(field, raw)
    elseif field.kind == "player" then
        if type(raw) == "string" then
            return (trim(raw):gsub("^@+", "")):sub(1, field.max or 40)
        end
    elseif field.kind == "text" then
        if type(raw) == "string" or type(raw) == "number" then
            return trim(raw):sub(1, field.max or 64)
        end
    end
    return defaultFor(field)
end

local function readJson(fileName)
    if type(isfile) ~= "function" or type(readfile) ~= "function" then
        return nil, "missing"
    end
    local okExists, exists = pcall(isfile, fileName)
    if not okExists or not exists then
        return nil, "missing"
    end
    local okRead, raw = pcall(readfile, fileName)
    if not okRead or type(raw) ~= "string" then
        return nil, "broken"
    end
    local okDecode, decoded = pcall(function()
        return HttpService:JSONDecode(raw)
    end)
    if not okDecode or type(decoded) ~= "table" then
        return nil, "broken"
    end
    return decoded, "ok"
end

-- ============================================================================
-- Page renderer. Row positions are computed here (no AutomaticSize), so pages
-- stay correct under the HUD's UIScale. Rows are children of one scrolling
-- frame that is cleared on every render, so their connections die with them.
-- ============================================================================
local function textHeight(text, width, size)
    local perLine = math.max(8, math.floor(width / (size * 0.56)))
    local lines, used = 1, 0
    for word in tostring(text):gmatch("%S+") do
        local len = #word
        if used > 0 and used + 1 + len > perLine then
            lines = lines + 1
            used = len
        else
            used = used + (used > 0 and 1 or 0) + len
        end
    end
    return lines * (size + 3)
end

local function createRenderer(store, theme)
    local C, F = theme.COLORS, theme.FONTS
    local openPickers = {}
    local scrollPos = {}
    local renderer = {}

    local function make(class, props, parent)
        local o = Instance.new(class)
        if class == "Frame" or class == "TextButton" or class == "TextBox" then
            o.BorderSizePixel = 0
        end
        for k, v in pairs(props) do
            o[k] = v
        end
        o.Parent = parent
        return o
    end

    local function label(parent, text, font, size, color, x, y, w, h, align)
        local l = make("TextLabel", {
            BackgroundTransparency = 1,
            Text = text,
            Size = UDim2.fromOffset(w, h),
            Position = UDim2.fromOffset(x, y),
            TextWrapped = true,
            TextXAlignment = align or Enum.TextXAlignment.Left,
            TextYAlignment = Enum.TextYAlignment.Center,
        }, parent)
        theme.applyFont(l, font, size, color)
        return l
    end

    local function button(parent, text, x, y, w, h, color)
        local b = make("TextButton", {
            Text = text,
            Size = UDim2.fromOffset(w, h),
            Position = UDim2.fromOffset(x, y),
            BackgroundColor3 = C.Inset,
            AutoButtonColor = false,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, parent)
        theme.applyFont(b, F.SemiBold, 12, color or C.TextSecondary)
        theme.addCorner(b, 8)
        local stroke = theme.addStroke(b, C.Border, 1, 0.15)
        return b, stroke
    end

    local function textBox(parent, text, placeholder, x, y, w, h)
        local b = make("TextBox", {
            Text = text,
            PlaceholderText = placeholder or "",
            PlaceholderColor3 = C.TextDim,
            ClearTextOnFocus = false,
            Size = UDim2.fromOffset(w, h),
            Position = UDim2.fromOffset(x, y),
            BackgroundColor3 = C.Inset,
            ClipsDescendants = true,
        }, parent)
        theme.applyFont(b, F.SemiBold, 13, C.TextPrimary)
        theme.addCorner(b, 8)
        theme.addStroke(b, C.Border, 1, 0.15)
        return b
    end

    local function paintChip(chip, stroke, on)
        chip.BackgroundColor3 = on and C.CardHover or C.Inset
        chip.TextColor3 = on and C.AccentCyan or C.TextSecondary
        stroke.Color = on and C.AccentCyan or C.Border
    end

    -- Draws options as a grid of chips; returns the height used.
    local function chipGrid(parent, options, x, y, width, isOn, onClick)
        local longest = 6
        for _, opt in ipairs(options) do
            longest = math.max(longest, #opt.label)
        end
        local cols = math.max(1, math.floor((width + 6) / (math.min(width, longest * 7 + 22) + 6)))
        cols = math.min(cols, 6)
        local chipW = math.floor((width - (cols - 1) * 6) / cols)
        local painters = {}
        for i, opt in ipairs(options) do
            local col = (i - 1) % cols
            local row = math.floor((i - 1) / cols)
            local chip, stroke = button(parent, opt.label, x + col * (chipW + 6), y + row * 38, chipW, 32)
            local function paint()
                paintChip(chip, stroke, isOn(opt.value))
            end
            table.insert(painters, paint)
            paint()
            chip.MouseButton1Click:Connect(function()
                onClick(opt.value)
                for _, fn in ipairs(painters) do
                    fn()
                end
            end)
        end
        return math.ceil(#options / cols) * 38
    end

    function renderer.render(view, tab)
        local scroll = view.frame
        if renderer.tabId then
            scrollPos[renderer.tabId] = scroll.CanvasPosition
        end
        renderer.tabId = tab.id
        for _, child in ipairs(scroll:GetChildren()) do
            child:Destroy()
        end

        local W = view.width
        local y = 0
        local rerender = function()
            renderer.render(view, tab)
        end

        -- Card with a title/description on the left and `rightW` px free on the right
        local function row(field, rightW)
            local textW = W - 24 - rightW - (rightW > 0 and 10 or 0)
            local titleH = textHeight(field.label, textW, 13)
            local descH = field.desc and textHeight(field.desc, textW, 11) or 0
            local h = math.max(46, titleH + descH + 18)
            local card = make("Frame", {
                Size = UDim2.fromOffset(W, h),
                Position = UDim2.fromOffset(0, y),
                BackgroundColor3 = C.Card,
            }, scroll)
            theme.addCorner(card, 10)
            local stroke = theme.addStroke(card, C.Border, 1, 0.25)
            local top = math.floor((h - titleH - descH) / 2)
            label(card, field.label, F.SemiBold, 13, C.TextPrimary, 12, top, textW, titleH)
            if field.desc then
                label(card, field.desc, F.Medium, 11, C.TextMuted, 12, top + titleH, textW, descH)
            end
            return card, h, stroke
        end

        local function finish(card, h)
            card.Size = UDim2.fromOffset(W, h)
            y = y + h + 6
        end

        local draw = {}

        function draw.toggle(field)
            local card, h, stroke = row(field, 46)
            local track = make("Frame", {
                Size = UDim2.fromOffset(46, 24),
                Position = UDim2.fromOffset(W - 58, math.floor((h - 24) / 2)),
            }, card)
            theme.addCorner(track, 12)
            local knob = make("Frame", { Size = UDim2.fromOffset(18, 18) }, track)
            theme.addCorner(knob, 9)
            local function paint()
                local on = store.get(field.key) == true
                track.BackgroundColor3 = on and C.Success or C.Border
                knob.BackgroundColor3 = on and C.TextPrimary or C.TextMuted
                knob.Position = UDim2.fromOffset(on and 25 or 3, 3)
                stroke.Color = on and C.Success or C.Border
            end
            paint()
            local hit = make("TextButton", {
                Name = "Toggle_" .. field.key,
                Size = UDim2.fromScale(1, 1),
                BackgroundTransparency = 1,
                Text = "",
            }, card)
            hit.MouseButton1Click:Connect(function()
                store.set(field.key, not store.get(field.key))
                paint()
            end)
            finish(card, h)
        end

        function draw.number(field)
            local card, h = row(field, 172)
            local top = math.floor((h - 32) / 2)
            local x = W - 184
            local minus = button(card, "-", x, top, 34, 32, C.AccentCyan)
            local plus = button(card, "+", x + 138, top, 34, 32, C.AccentCyan)
            local box = textBox(card, "", "", x + 38, top, 96, 32)
            local function paint()
                local v = store.get(field.key)
                if v == 0 and field.zero then
                    box.Text = field.zero
                else
                    box.Text = tostring(v) .. (field.unit and (" " .. field.unit) or "")
                end
            end
            local function commit(v)
                local n = cleanNumber(field, v)
                if n and n ~= store.get(field.key) then
                    store.set(field.key, n)
                end
                paint()
            end
            paint()
            local step = field.step or 1
            minus.MouseButton1Click:Connect(function()
                commit(store.get(field.key) - step)
            end)
            plus.MouseButton1Click:Connect(function()
                commit(store.get(field.key) + step)
            end)
            box.Focused:Connect(function()
                box.Text = tostring(store.get(field.key))
            end)
            box.FocusLost:Connect(function()
                commit((box.Text:gsub(",", ""):match("%-?[%d%.]+")))
            end)
            finish(card, h)
        end

        function draw.text(field)
            local card, h = row(field, 0)
            local box = textBox(card, store.get(field.key), field.placeholder, 12, h - 4, W - 24, 34)
            box.FocusLost:Connect(function()
                local v = cleanValue(field, box.Text)
                box.Text = v
                if v ~= store.get(field.key) then
                    store.set(field.key, v)
                end
            end)
            finish(card, h + 40)
            return box
        end

        function draw.player(field)
            local box = draw.text(field)
            local card = box.Parent
            local h = card.Size.Y.Offset
            local options = {}
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= Players.LocalPlayer and #options < 24 then
                    table.insert(options, { value = p.Name, label = p.Name })
                end
            end
            if #options > 0 then
                local extra = chipGrid(card, options, 12, h, W - 24, function(v)
                    return string.lower(v) == string.lower(store.get(field.key))
                end, function(v)
                    local same = string.lower(v) == string.lower(store.get(field.key))
                    store.set(field.key, same and "" or v)
                    box.Text = store.get(field.key)
                end)
                y = y - h - 6
                finish(card, h + extra + 4)
            end
        end

        function draw.choice(field)
            local options = resolveOptions(field)
            local card, h = row(field, 190)
            local current = store.get(field.key)
            local shown = current == "" and "None selected" or current
            for _, opt in ipairs(options) do
                if opt.value == current then
                    shown = opt.label
                end
            end
            local isOpen = openPickers[field.key]
            local pick = button(card, shown, W - 202, math.floor((h - 32) / 2), 190, 32, C.AccentCyan)
            pick.Name = "Pick_" .. field.key
            pick.MouseButton1Click:Connect(function()
                openPickers[field.key] = not isOpen or nil
                rerender()
            end)
            if isOpen then
                h = h + 4 + chipGrid(card, options, 12, h, W - 24, function(v)
                    return v == store.get(field.key)
                end, function(v)
                    if field.clearable and v == store.get(field.key) then
                        v = ""
                    end
                    store.set(field.key, v)
                    openPickers[field.key] = nil
                    rerender()
                end)
            end
            finish(card, h)
        end

        function draw.multi(field)
            local options = resolveOptions(field)
            local known = {}
            for _, opt in ipairs(options) do
                known[opt.value] = opt.label
            end
            -- Saved values the current list no longer has stay visible so they can be removed
            for _, v in ipairs(store.get(field.key)) do
                if not known[v] then
                    known[v] = v
                    table.insert(options, { value = v, label = v })
                end
            end
            local function summary()
                local list = store.get(field.key)
                if #list == 0 then
                    return field.empty or "None selected"
                elseif #list == 1 then
                    return known[list[1]] or list[1]
                end
                return tostring(#list) .. " selected"
            end
            local card, h = row(field, 190)
            local isOpen = openPickers[field.key]
            local pick = button(card, summary(), W - 202, math.floor((h - 32) / 2), 190, 32, C.AccentCyan)
            pick.Name = "Pick_" .. field.key
            pick.MouseButton1Click:Connect(function()
                openPickers[field.key] = not isOpen or nil
                rerender()
            end)
            if isOpen then
                local all = button(card, "Select all", 12, h, 110, 32, C.TextPrimary)
                local none = button(card, "Clear", 128, h, 90, 32, C.TextPrimary)
                all.MouseButton1Click:Connect(function()
                    local list = {}
                    if field.all then
                        list = { field.all }
                    else
                        for _, opt in ipairs(options) do
                            table.insert(list, opt.value)
                        end
                    end
                    store.set(field.key, list)
                    rerender()
                end)
                none.MouseButton1Click:Connect(function()
                    store.set(field.key, {})
                    rerender()
                end)
                h = h + 40
                h = h + 4 + chipGrid(card, options, 12, h, W - 24, function(v)
                    return table.find(store.get(field.key), v) ~= nil
                end, function(v)
                    local list = deepCopy(store.get(field.key))
                    local at = table.find(list, v)
                    if at then
                        table.remove(list, at)
                    elseif v == field.all then
                        list = { v }
                    else
                        local allAt = field.all and table.find(list, field.all)
                        if allAt then
                            table.remove(list, allAt)
                        end
                        table.insert(list, v)
                    end
                    store.set(field.key, list)
                    pick.Text = summary()
                end)
            end
            finish(card, h)
        end

        function draw.items(field)
            local card, h = row(field, 190)
            local isOpen = openPickers[field.key]
            local function summary()
                local n = 0
                for _, rule in ipairs(store.get(field.key)) do
                    n = n + (rule.enabled and 1 or 0)
                end
                return n == 0 and "None selected" or (tostring(n) .. " selected")
            end
            local pick = button(card, summary(), W - 202, math.floor((h - 32) / 2), 190, 32, C.AccentCyan)
            pick.Name = "Pick_" .. field.key
            pick.MouseButton1Click:Connect(function()
                openPickers[field.key] = not isOpen or nil
                rerender()
            end)
            if isOpen then
                for index, rule in ipairs(store.get(field.key)) do
                    local nameW = W - 24 - 106 - (rule.custom and 40 or 0)
                    local chip, stroke = button(card, rule.name, 12, h, nameW, 32)
                    paintChip(chip, stroke, rule.enabled)
                    chip.MouseButton1Click:Connect(function()
                        local list = deepCopy(store.get(field.key))
                        list[index].enabled = not list[index].enabled
                        store.set(field.key, list)
                        paintChip(chip, stroke, list[index].enabled)
                        pick.Text = summary()
                    end)
                    local box = textBox(card, rule.amount == 0 and "All" or tostring(rule.amount), "All", 12 + nameW + 6, h, 100, 32)
                    box.FocusLost:Connect(function()
                        local list = deepCopy(store.get(field.key))
                        list[index].amount = cleanAmount((box.Text:gsub("[,%s]", "")))
                        if list[index].amount ~= store.get(field.key)[index].amount then
                            store.set(field.key, list)
                        end
                        box.Text = list[index].amount == 0 and "All" or tostring(list[index].amount)
                    end)
                    if rule.custom then
                        local del = button(card, "X", W - 12 - 34, h, 34, 32, C.Danger)
                        del.MouseButton1Click:Connect(function()
                            local list = deepCopy(store.get(field.key))
                            table.remove(list, index)
                            store.set(field.key, list)
                            rerender()
                        end)
                    end
                    h = h + 38
                end
                local addBox = textBox(card, "", "Other item name", 12, h, W - 24 - 106, 32)
                local add = button(card, "Add item", W - 112, h, 100, 32, C.AccentCyan)
                add.MouseButton1Click:Connect(function()
                    local list = deepCopy(store.get(field.key))
                    table.insert(list, { name = addBox.Text, enabled = true, amount = 0 })
                    store.set(field.key, cleanItems(field, list))
                    rerender()
                end)
                h = h + 42
            end
            finish(card, h)
        end

        function draw.action(field)
            local card, h = row(field, 150)
            local b = button(card, field.button or "Run", W - 162, math.floor((h - 32) / 2), 150, 32, C.AccentCyan)
            b.Name = "Action_" .. field.key
            local busy = false
            b.MouseButton1Click:Connect(function()
                if busy then
                    return
                end
                busy = true
                store.fire(field.key)
                b.Text = "Sent"
                task.delay(1, function()
                    busy = false
                    if b.Parent then
                        b.Text = field.button or "Run"
                    end
                end)
            end)
            finish(card, h)
        end

        function draw.note(field)
            local h = textHeight(field.label, W - 24, 11) + 8
            label(scroll, field.label, F.Medium, 11, C.TextMuted, 12, y, W - 24, h)
            y = y + h + 6
        end

        for i, section in ipairs(tab.sections) do
            if i > 1 then
                y = y + 8
            end
            label(scroll, string.upper(section.title), F.Bold, 11, C.AccentCyan, 2, y, W, 20)
            y = y + 24
            for _, field in ipairs(section.fields) do
                draw[field.kind](field)
            end
        end

        -- Reset needs a second tap, so one accidental touch never wipes a page
        local reset = button(scroll, "Reset " .. tab.title .. " to default", 0, y + 8, W, 36, C.TextMuted)
        local armed = false
        reset.MouseButton1Click:Connect(function()
            if armed then
                store.resetTab(tab)
                rerender()
                return
            end
            armed = true
            reset.Text = "Tap again to reset " .. tab.title
            reset.TextColor3 = C.Danger
            task.delay(3, function()
                armed = false
                if reset.Parent then
                    reset.Text = "Reset " .. tab.title .. " to default"
                    reset.TextColor3 = C.TextMuted
                end
            end)
        end)
        y = y + 52

        scroll.CanvasSize = UDim2.fromOffset(0, y)
        scroll.CanvasPosition = scrollPos[tab.id] or Vector2.new(0, 0)
    end

    return renderer
end

-- ============================================================================
-- Store
-- ============================================================================
function Settings.create(STATE, hudView, opts)
    local LocalPlayer = Players.LocalPlayer
    local schema = opts.schema
    local gameId = tostring(opts.gameId):gsub("[^%w_-]", "")
    local fileName = "qbh_settings_" .. gameId .. "_" .. tostring(LocalPlayer and LocalPlayer.UserId or 0) .. ".json"
    local notify = opts.notify or function() end

    local fields = {}
    for _, tab in ipairs(schema) do
        for _, section in ipairs(tab.sections) do
            for _, field in ipairs(section.fields) do
                if field.key and field.kind ~= "action" then
                    fields[field.key] = field
                end
            end
        end
    end

    local values = {}
    local store = {}
    local pages = nil

    local function fillFrom(source)
        for key, field in pairs(fields) do
            values[key] = cleanValue(field, source[key])
        end
    end

    -- ---- Saving -----------------------------------------------------------
    local saveDirty, saveScheduled, saveWarned = false, false, false

    local function saveNow()
        saveDirty = false
        if type(writefile) ~= "function" then
            return
        end
        local ok, err = pcall(function()
            writefile(fileName, HttpService:JSONEncode({ version = 1, game = gameId, values = values }))
        end)
        if not ok and not saveWarned then
            saveWarned = true
            warn("[QBX] Could not save settings: " .. tostring(err))
            notify("Settings", "Your executor could not save the settings file.", 5)
        end
    end

    local function scheduleSave()
        saveDirty = true
        if saveScheduled then
            return
        end
        saveScheduled = true
        task.delay(SAVE_DELAY, function()
            saveScheduled = false
            if saveDirty and STATE.alive() then
                saveNow()
            end
        end)
    end

    STATE.onCleanup(function()
        if saveDirty then
            saveNow()
        end
    end)

    -- ---- Applying ---------------------------------------------------------
    -- One worker applies changes in order. The game module always receives a
    -- fresh copy, so it can keep the table without sharing it with the HUD.
    local applyDue, working = false, false
    local lastChange = 0
    local lastNonce = 0
    local actions = {}

    local function applyOnce(actionKey)
        local flat = deepCopy(values)
        if actionKey then
            lastNonce = math.max(lastNonce + 1, os.time())
            flat[actionKey] = lastNonce
        end
        local ok, err = pcall(function()
            opts.apply(opts.toControls and opts.toControls(flat) or flat)
        end)
        if not ok then
            warn("[QBX] Could not apply settings: " .. tostring(err))
            notify("Settings", "A setting could not be applied. Run the script again.", 5)
        end
    end

    local function wake()
        if working then
            return
        end
        working = true
        STATE.spawn(function()
            while STATE.alive() and (applyDue or #actions > 0) do
                if #actions > 0 then
                    applyDue = false
                    applyOnce(table.remove(actions, 1))
                elseif os.clock() - lastChange < APPLY_DELAY then
                    task.wait(0.05)
                else
                    applyDue = false
                    applyOnce(nil)
                end
            end
            working = false
        end)
    end

    -- ---- Public store API -------------------------------------------------
    local function refreshBadges()
        if not pages then
            return
        end
        for _, tab in ipairs(schema) do
            local on = 0
            for _, section in ipairs(tab.sections) do
                for _, field in ipairs(section.fields) do
                    if field.kind == "toggle" and values[field.key] == true and not field.guard then
                        on = on + 1
                    end
                end
            end
            pages.setBadge(tab.id, on)
        end
    end

    local function changed()
        lastChange = os.clock()
        applyDue = true
        refreshBadges()
        scheduleSave()
        wake()
    end

    function store.get(key)
        return values[key]
    end

    function store.set(key, value)
        if fields[key] then
            values[key] = cleanValue(fields[key], value)
            changed()
        end
    end

    function store.fire(key)
        table.insert(actions, key)
        wake()
    end

    function store.resetTab(tab)
        for _, section in ipairs(tab.sections) do
            for _, field in ipairs(section.fields) do
                if fields[field.key] then
                    values[field.key] = defaultFor(field)
                end
            end
        end
        changed()
    end

    store.fileName = fileName

    -- ---- Load, or import the old web profile the first time ----------------
    local saved, state = readJson(fileName)
    store.source = "default"
    if saved and type(saved.values) == "table" then
        fillFrom(saved.values)
        store.source = "saved"
    elseif state == "missing" then
        local old = readJson("qbh_rc_" .. gameId .. "_" .. tostring(LocalPlayer and LocalPlayer.Name or "player"):gsub("[^%w_-]", "") .. ".json")
        if old and type(old.controls) == "table" then
            -- One-shot "...Nonce" fields are actions, never stored fields, so they cannot fire here
            local ok, flat = pcall(function()
                return opts.fromControls and opts.fromControls(old.controls) or old.controls
            end)
            if ok and type(flat) == "table" then
                fillFrom(flat)
                store.source = "imported"
            end
        end
    else
        store.source = "broken"
    end
    if store.source == "default" or store.source == "broken" then
        fillFrom({})
    end
    if store.source == "imported" then
        saveNow()
        notify("Settings", "Your last web settings were copied to this HUD.", 6)
    elseif store.source == "broken" then
        notify("Settings", "The saved settings file is damaged. Everything is off until you set it again.", 8)
    end

    -- ---- Pages --------------------------------------------------------------
    if hudView and type(hudView.addPages) == "function" then
        local renderer = createRenderer(store, hudView.theme)
        local byId = {}
        for _, tab in ipairs(schema) do
            byId[tab.id] = tab
        end
        pages = hudView.addPages(schema, function(view, pageId)
            renderer.render(view, byId[pageId])
        end)
        refreshBadges()
    end

    applyDue = true
    wake()
    return store
end

return Settings
