--[[
    QUANTUMBLOXHUB - In-Game HUD Settings (v2.0.0)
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
-- Page renderer, made of the shared HUD parts (hudView.kit). Every page is built
-- once, when it first opens; each control has a paint function that reads the store.
-- ============================================================================
local function createRenderer(STATE, store, hudView)
    local Kit = hudView.kit
    local painters = {} -- [tab id] = { paint, ... }
    local renderer = {}

    -- Chips whose options may change while the script runs (zones, saved values)
    local function liveChips(body, listOptions, isOn, onClick)
        local holder, paintChips, signature = nil, nil, nil
        return function()
            local options = listOptions()
            local parts = {}
            for _, opt in ipairs(options) do
                table.insert(parts, opt.value .. "=" .. opt.label)
            end
            local now = table.concat(parts, "|")
            if now ~= signature then
                signature = now
                if holder then
                    holder:Destroy()
                end
                paintChips, holder = Kit.chips(body, options, isOn, onClick)
            end
            paintChips()
        end
    end

    local draw = {}

    function draw.toggle(field, parent, bind)
        local object = Kit.toggle(parent, field.label, field.desc, store.get(field.key), function(on)
            store.set(field.key, on)
        end)
        object.frame.Name = "Toggle_" .. field.key
        bind(function() object:Set(store.get(field.key), false) end)
    end

    function draw.number(field, parent, bind)
        local box, paint = nil, nil
        local function commit(raw)
            local n = cleanNumber(field, raw)
            if n and n ~= store.get(field.key) then
                store.set(field.key, n)
            end
            paint()
        end
        box = Kit.stepper(parent, field.label, field.desc, function(direction)
            commit(store.get(field.key) + direction * (field.step or 1))
        end, function(text)
            commit((text:gsub(",", ""):match("%-?[%d%.]+")))
        end)
        box.Name = "Number_" .. field.key
        function paint()
            local v = store.get(field.key)
            box.Text = v == 0 and field.zero or tostring(v) .. (field.unit and (" " .. field.unit) or "")
        end
        STATE.connect(box.Focused, function()
            box.Text = tostring(store.get(field.key))
        end)
        bind(paint)
    end

    function draw.text(field, parent, bind)
        local box, group
        box, group = Kit.input(parent, field.label, field.desc, store.get(field.key), field.placeholder, function(text)
            local v = cleanValue(field, text)
            box.Text = v
            if v ~= store.get(field.key) then
                store.set(field.key, v)
            end
        end)
        box.Name = "Text_" .. field.key
        bind(function() box.Text = store.get(field.key) end)
        return box, group
    end

    function draw.player(field, parent, bind)
        local box, group = draw.text(field, parent, bind)
        local paint = liveChips(group, function()
            local options = {}
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= Players.LocalPlayer and #options < 24 then
                    table.insert(options, { value = p.Name, label = p.Name })
                end
            end
            return options
        end, function(v)
            return string.lower(v) == string.lower(store.get(field.key))
        end, function(v)
            local same = string.lower(v) == string.lower(store.get(field.key))
            store.set(field.key, same and "" or v)
            box.Text = store.get(field.key)
        end)
        bind(paint)
        STATE.connect(box.FocusLost, function() task.defer(paint) end)
        STATE.connect(Players.PlayerAdded, paint)
        STATE.connect(Players.PlayerRemoving, function() task.defer(paint) end)
    end

    function draw.choice(field, parent, bind)
        local options = resolveOptions(field)
        local letters = 0
        for _, opt in ipairs(options) do
            letters = letters + #opt.label + 4
        end
        if type(field.options) ~= "function" and not field.clearable and not field.open and #options <= 4 and letters <= 56 then
            local segment = Kit.segment(parent, field.label, field.desc, options, store.get(field.key), function(v)
                store.set(field.key, v)
            end)
            segment.frame.Name = "Pick_" .. field.key
            bind(function() segment:Set(store.get(field.key), false) end)
            return
        end
        local folder, paintChips = nil, nil
        local function paint()
            local current = store.get(field.key)
            local shown = current == "" and "None selected" or current
            for _, opt in ipairs(resolveOptions(field)) do
                if opt.value == current then
                    shown = opt.label
                end
            end
            folder.info(shown, nil, current == "" and "muted" or nil)
            if paintChips then
                paintChips()
            end
        end
        folder = Kit.folder(parent, field.label, field.desc, function(body)
            paintChips = liveChips(body, function() return resolveOptions(field) end, function(v)
                return v == store.get(field.key)
            end, function(v)
                if field.clearable and v == store.get(field.key) then
                    v = ""
                end
                store.set(field.key, v)
                paint()
                folder.open(false)
            end)
            paintChips()
        end)
        folder.head.Name = "Pick_" .. field.key
        bind(paint)
    end

    function draw.multi(field, parent, bind)
        local function listOptions()
            local options, known = resolveOptions(field), {}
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
            return options, known
        end
        local folder, paintChips = nil, nil
        local function paint()
            local list = store.get(field.key)
            local options, known = listOptions()
            local names = {}
            for _, v in ipairs(list) do
                table.insert(names, known[v] or v)
            end
            local all = (field.all and table.find(list, field.all) ~= nil) or #list == #options
            folder.info(#list == 0 and (field.empty or "None selected") or table.concat(names, ", "),
                all and #list > 0 and "All" or #list > 0 and #list .. "/" .. (#options - (field.all and 1 or 0)) or "", #list == 0 and "muted" or nil)
            if paintChips then
                paintChips()
            end
        end
        folder = Kit.folder(parent, field.label, field.desc, function(body)
            Kit.buttons(body, {
                { "Select All", "check", function()
                    local list = {}
                    if field.all then
                        list = { field.all }
                    else
                        for _, opt in ipairs(listOptions()) do
                            table.insert(list, opt.value)
                        end
                    end
                    store.set(field.key, list)
                    paint()
                end },
                { "Clear", "close", function()
                    store.set(field.key, {})
                    paint()
                end },
            })
            paintChips = liveChips(body, listOptions, function(v)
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
                -- Deferred: painting may replace the chip that is still handling this click
                task.defer(paint)
            end)
            paintChips()
        end)
        folder.head.Name = "Pick_" .. field.key
        bind(paint)
    end

    function draw.items(field, parent, bind)
        local folder, rows, holder, signature = nil, {}, nil, nil
        local list = nil
        local paint
        local function change(edit)
            local copy = deepCopy(store.get(field.key))
            edit(copy)
            store.set(field.key, copy)
            task.defer(paint)
        end
        local function buildRows(rules)
            if holder then
                holder:Destroy()
            end
            holder = Kit.group(list, 6)
            holder.LayoutOrder = 0
            rows = {}
            for index, rule in ipairs(rules) do
                local frame = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1 }, holder)
                local side = rule.custom and 142 or 102
                local chip = Kit.make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(1, -side, 1, 0), BackgroundColor3 = Kit.color("back") }, frame)
                Kit.corner(chip, 9)
                local row = {
                    chip = chip, edge = Kit.stroke(chip, "line"),
                    label = Kit.label(chip, rule.name, 14, "muted", nil, { Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -20, 1, 0) }),
                }
                Kit.click(chip, function()
                    change(function(copy) copy[index].enabled = not copy[index].enabled end)
                end)
                row.box = Kit.field(frame, "", "All", function(text)
                    local amount = cleanAmount((text:gsub("[,%s]", "")))
                    if amount ~= store.get(field.key)[index].amount then
                        change(function(copy) copy[index].amount = amount end)
                    else
                        paint()
                    end
                end, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, rule.custom and -40 or 0, 0, 0), Size = UDim2.new(0, 96, 1, 0) })
                if rule.custom then
                    local side_ = Kit.make("Frame", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0, 34, 1, 0), BackgroundTransparency = 1 }, frame)
                    Kit.button(side_, "", "close", function()
                        change(function(copy) table.remove(copy, index) end)
                    end, "danger")
                end
                rows[index] = row
            end
        end
        function paint()
            local rules = store.get(field.key)
            local on, names = {}, {}
            for _, rule in ipairs(rules) do
                table.insert(names, rule.name)
                if rule.enabled then
                    table.insert(on, rule.name)
                end
            end
            folder.info(#on == 0 and "None selected" or table.concat(on, ", "), #on > 0 and #on .. "/" .. #rules or "", #on == 0 and "muted" or nil)
            if not list then
                return
            end
            local now = table.concat(names, "|")
            if now ~= signature then
                signature = now
                buildRows(rules)
            end
            for index, rule in ipairs(rules) do
                local row = rows[index]
                Kit.set(row.chip, "BackgroundColor3", Kit.color(rule.enabled and "raised" or "back"))
                Kit.set(row.edge, "Color", Kit.color(rule.enabled and "accent" or "line"))
                Kit.set(row.label, "TextColor3", Kit.color(rule.enabled and "text" or "muted"))
                row.box.Text = rule.amount == 0 and "All" or tostring(rule.amount)
            end
        end
        folder = Kit.folder(parent, field.label, field.desc, function(body)
            list = Kit.group(body, 6)
            local addRow = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1 }, body)
            local addBox = Kit.field(addRow, "", "Other item name", function() end, { Size = UDim2.new(1, -102, 1, 0) })
            local side = Kit.make("Frame", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0, 96, 1, 0), BackgroundTransparency = 1 }, addRow)
            Kit.button(side, "Add", "plus", function()
                local copy = deepCopy(store.get(field.key))
                table.insert(copy, { name = addBox.Text, enabled = true, amount = 0 })
                store.set(field.key, cleanItems(field, copy))
                addBox.Text = ""
                paint()
            end)
            paint()
        end)
        folder.head.Name = "Pick_" .. field.key
        bind(paint)
    end

    function draw.action(field, parent)
        local row = Kit.row(parent, field.label, field.desc, 154)
        local side = Kit.make("Frame", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(140, 34), BackgroundTransparency = 1 }, row)
        local busy, button = false, nil
        button = Kit.button(side, field.button or "Run", nil, function()
            if busy then
                return
            end
            busy = true
            button.text("Sent")
            store.fire(field.key)
            task.delay(1, function()
                busy = false
                if STATE.alive() then
                    button.text(field.button or "Run")
                end
            end)
        end)
        button.frame.Name = "Action_" .. field.key
    end

    function draw.note(field, parent)
        Kit.paragraph(parent, field.label, 14, "muted")
    end

    function renderer.render(view, tab)
        local list = {}
        painters[tab.id] = list
        for _, section in ipairs(tab.sections) do
            local card = Kit.card(view.frame, section.title, section.icon)
            for _, field in ipairs(section.fields) do
                draw[field.kind](field, card.body, function(paint)
                    table.insert(list, paint)
                    paint()
                end)
            end
            local function count()
                local on, any = 0, false
                for _, field in ipairs(section.fields) do
                    if field.kind == "toggle" and not field.guard then
                        any = true
                        on = on + (store.get(field.key) == true and 1 or 0)
                    end
                end
                Kit.set(card.note, "Text", any and (on > 0 and on .. " on" or "Off") or "")
                Kit.set(card.note, "TextColor3", Kit.color(on > 0 and "good" or "faint"))
            end
            table.insert(list, count)
            list.counts = list.counts or {}
            table.insert(list.counts, count)
            count()
        end
        local holder = Kit.make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1 }, view.frame)
        Kit.button(holder, "Reset " .. tab.title .. " to Default", "reset", function()
            hudView.confirm("Reset " .. tab.title .. "?", "Every setting on this page goes back to its default. Features on this page turn off.", "Reset", function()
                store.resetTab(tab)
                for _, paint in ipairs(list) do
                    paint()
                end
            end)
        end)
    end

    -- Cheap refresh of the "n on" notes after any change
    function renderer.refreshCounts()
        for _, list in pairs(painters) do
            for _, count in ipairs(list.counts or {}) do
                count()
            end
        end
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
    local renderer = nil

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
        renderer.refreshCounts()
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
    if hudView and type(hudView.addPages) == "function" and type(hudView.kit) == "table" then
        renderer = createRenderer(STATE, store, hudView)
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
