--[[
    QUANTUMBLOXHUB - Shared In-Game HUD (v5.0.0)
    One look for every QuantumBlox script: dark plum window, orange accent, BuilderSans,
    left rail navigation with live state, cards, and a small bar at the top when minimized.
    Contains no game-specific code.

    HUD.create(STATE, UI, opts)   farm modules: Dashboard page + settings pages (core/settings.lua)
    HUD.window(STATE, UI, opts)   modules that build their own pages with the same parts

    Thread rule (Pure-Executor HUD Bridge): game-module threads may lose the right to touch the
    GUI. setStatTiles, setStats, setVersion and toast only store plain Lua values; they are drawn
    from RenderStepped, on the executor thread.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local FONT = "rbxasset://fonts/families/BuilderSans.json"
local PALETTE = {
    back = "#121015", rail = "#17141C", panel = "#1D1923", raised = "#282330", line = "#38313F",
    text = "#F6F2F8", muted = "#A89FB3", faint = "#7B7287",
    accent = "#FF9A56", ink = "#24120A", good = "#5BD6A2", warn = "#FFCE5A", bad = "#FF6F85", idle = "#6B6277",
}
local ICONS = {
    home = 98755624629571, trade = 131324733048447, pickaxe = 105888023317688, store = 90338129673705,
    users = 115398113982385, user = 81589895647169, sparkles = 138635884129147, progress = 81819858538839,
    gift = 109855212076373, settings = 80758916183665, sliders = 85538382643347, swords = 81872698913435,
    coins = 116510979641930, calendar = 114792700814035, castle = 119275077187784, gavel = 78952298198456,
    flag = 78183383236196, bell = 97392696311902, shield = 87354736164608, check = 93898873302694,
    close = 110786993356448, minus = 118026365011536, plus = 111774323017047, send = 127751956873796,
    inbox = 134814648082393, package = 97261141732706, reset = 110116685948665, undo = 113885292059932,
    down = 134243273101015, clock = 121808839832144, activity = 94212016861936, wifi = 104669375183960,
    layers = 81973586053257, game = 92483947987410, eye = 100033680381365, leaf = 119951075637174,
    power = 96479131758775,
}
-- Icon of a settings page when the page itself names none
local PAGE_ICONS = {
    dashboard = "home", trade = "trade", mining = "pickaxe", sell = "store", crew = "users", summon = "sparkles",
    progress = "progress", rewards = "gift", system = "settings", settings = "settings", starter = "flag",
    farm = "swords", economy = "coins", event = "calendar", heroes = "users", guild = "castle", auction = "gavel",
}
-- Accent names used by setStatTiles
local TILE_TONES = { success = "good", warn = "warn", danger = "bad" }

local HUD = {}

-- ============================================================================
-- Kit: every visual part. All connections go through STATE.connect.
-- ============================================================================
local function createKit(STATE)
    local Kit = { order = 0 }

    function Kit.color(name)
        return Color3.fromHex(PALETTE[name] or name)
    end
    local color = Kit.color
    local function assign(item, props)
        for key, value in pairs(props or {}) do
            item[key] = value
        end
        return item
    end
    function Kit.make(class, props, parent)
        local item = Instance.new(class)
        if item:IsA("GuiObject") then
            item.BorderSizePixel = 0
            Kit.order = Kit.order + 1
            item.LayoutOrder = Kit.order
        end
        assign(item, props)
        item.Parent = parent
        return item
    end
    local make = Kit.make
    function Kit.corner(parent, radius)
        return make("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
    end
    function Kit.stroke(parent, name, transparency)
        return make("UIStroke", {
            Color = color(name), Transparency = transparency or 0, Thickness = 1,
            ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        }, parent)
    end
    function Kit.pad(parent, left, top, right, bottom)
        return make("UIPadding", {
            PaddingLeft = UDim.new(0, left), PaddingTop = UDim.new(0, top or left),
            PaddingRight = UDim.new(0, right or left), PaddingBottom = UDim.new(0, bottom or top or left),
        }, parent)
    end
    function Kit.stack(parent, gap, horizontal, wraps)
        local layout = make("UIListLayout", {
            SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, gap),
            FillDirection = horizontal and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical,
        }, parent)
        if horizontal and not wraps then
            layout.VerticalAlignment = Enum.VerticalAlignment.Center
        end
        if wraps then
            layout.Wraps = true
        end
        return layout
    end
    -- Colorless box that grows with its content
    function Kit.box(parent, props)
        return assign(make("Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
        }, parent), props)
    end
    function Kit.group(parent, gap)
        local frame = Kit.box(parent)
        Kit.stack(frame, gap or 8)
        return frame
    end
    function Kit.label(parent, text, size, tone, weight, props)
        local label = make("TextLabel", {
            BackgroundTransparency = 1, Text = text, TextSize = size, TextColor3 = color(tone or "text"),
            TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 0, size + 4),
            TextTruncate = Enum.TextTruncate.AtEnd, FontFace = Font.new(FONT, weight or Enum.FontWeight.Medium),
        })
        assign(label, props)
        label.Parent = parent
        return label
    end
    function Kit.paragraph(parent, text, size, tone, props)
        return assign(Kit.label(parent, text, size, tone, nil, {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true,
            TextTruncate = Enum.TextTruncate.None,
        }), props)
    end
    function Kit.icon(parent, name, size, tone, props)
        local image = make("ImageLabel", {
            BackgroundTransparency = 1, Size = UDim2.fromOffset(size, size), ScaleType = Enum.ScaleType.Fit,
            Image = "rbxassetid://" .. tostring(ICONS[name] or ICONS.sliders), ImageColor3 = color(tone or "text"),
        })
        assign(image, props)
        image.Parent = parent
        return image
    end
    function Kit.tween(item, seconds, props)
        local tween = TweenService:Create(item, TweenInfo.new(seconds, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), props)
        tween:Play()
        return tween
    end
    function Kit.set(item, key, value)
        if item[key] ~= value then
            item[key] = value
        end
    end
    function Kit.click(button, fn)
        STATE.connect(button.Activated, function()
            if STATE.alive() then
                fn()
            end
        end)
    end
    function Kit.hover(button, normal, over)
        STATE.connect(button.MouseEnter, function() Kit.tween(button, 0.15, { BackgroundColor3 = color(over) }) end)
        STATE.connect(button.MouseLeave, function() Kit.tween(button, 0.15, { BackgroundColor3 = color(normal) }) end)
    end
    -- kind: nil, "primary" or "danger"
    function Kit.button(parent, title, icon, fn, kind)
        local fill = kind == "primary" and "accent" or "raised"
        local ink = kind == "primary" and "ink" or kind == "danger" and "bad" or "text"
        local button = make("TextButton", {
            Text = "", AutoButtonColor = false, BackgroundColor3 = color(fill), Size = UDim2.new(1, 0, 0, 34),
        }, parent)
        Kit.corner(button, 9)
        local inner = make("Frame", {
            BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X,
        }, button)
        Kit.stack(inner, 7, true)
        if icon then
            Kit.icon(inner, icon, 15, ink)
        end
        local label = Kit.label(inner, title, 14, ink, Enum.FontWeight.SemiBold, {
            Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextTruncate = Enum.TextTruncate.None,
        })
        if kind ~= "primary" then
            Kit.hover(button, fill, "line")
        end
        Kit.click(button, fn)
        return { frame = button, text = function(value) Kit.set(label, "Text", value) end }
    end
    -- Equal-width columns; without a height they grow with their content
    function Kit.columns(parent, count, height, gap)
        gap = gap or 8
        local auto = height and Enum.AutomaticSize.None or Enum.AutomaticSize.Y
        local row = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, height or 0), AutomaticSize = auto }, parent)
        Kit.stack(row, gap, true).VerticalAlignment = Enum.VerticalAlignment.Top
        local cells = {}
        for index = 1, count do
            cells[index] = make("Frame", {
                BackgroundTransparency = 1, Size = UDim2.new(1 / count, -gap * (count - 1) / count, 0, height or 0), AutomaticSize = auto,
            }, row)
        end
        return cells, row
    end
    function Kit.buttons(parent, list)
        local cells, row = Kit.columns(parent, #list, 34)
        for index, info in ipairs(list) do
            Kit.button(cells[index], info[1], info[2], info[3], info[4])
        end
        return row
    end

    function Kit.card(parent, title, icon)
        local frame = Kit.box(parent, { BackgroundTransparency = 0, BackgroundColor3 = color("panel") })
        Kit.corner(frame, 13)
        Kit.pad(frame, 14, 12, 14, 14)
        Kit.stack(frame, 11)
        local card = { frame = frame, body = frame }
        if title then
            local bar = make("Frame", { Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1 }, frame)
            Kit.icon(bar, icon or "sliders", 17, "accent", { Position = UDim2.fromOffset(0, 3) })
            Kit.label(bar, title, 16, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(26, 0), Size = UDim2.new(0.62, -26, 1, 0) })
            card.note = Kit.label(bar, "", 14, "muted", nil, {
                AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0.38, 0, 1, 0),
                TextXAlignment = Enum.TextXAlignment.Right,
            })
            card.body = Kit.group(frame, 13)
        end
        return card
    end

    -- Title and description on the left, `side` pixels free on the right
    function Kit.row(parent, title, desc, side, class)
        local row = make(class or "Frame", {
            Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
        }, parent)
        if class == "TextButton" then
            row.Text, row.AutoButtonColor = "", false
        end
        local texts = Kit.box(row, { Size = UDim2.new(1, -side, 0, 0) })
        Kit.stack(texts, 1)
        Kit.paragraph(texts, title, 15, "text")
        if desc and desc ~= "" then
            Kit.paragraph(texts, desc, 14, "muted")
        end
        return row
    end

    local function knob(parent, props)
        local track = assign(make("Frame", { Size = UDim2.fromOffset(42, 24), BackgroundColor3 = color("line") }, parent), props)
        Kit.corner(track, 12)
        local dot = make("Frame", { Position = UDim2.fromOffset(3, 3), Size = UDim2.fromOffset(18, 18), BackgroundColor3 = color("muted") }, track)
        Kit.corner(dot, 9)
        return function(on)
            Kit.tween(track, 0.2, { BackgroundColor3 = color(on and "accent" or "line") })
            Kit.tween(dot, 0.2, { Position = UDim2.fromOffset(on and 21 or 3, 3), BackgroundColor3 = color(on and "ink" or "muted") })
        end
    end
    -- Set(value) runs the callback; Set(value, false) only repaints. The paint comes first because
    -- a callback may reach game modules and lose the right to touch the GUI.
    local function switchObject(paint, value, fn)
        local object = { Value = value == true }
        function object:Set(on, fire)
            on = on == true
            if on ~= self.Value or fire ~= false then
                self.Value = on
                paint(on)
            end
            if fire ~= false then
                fn(on)
            end
        end
        paint(object.Value)
        return object
    end

    function Kit.toggle(parent, title, desc, value, fn)
        local row = Kit.row(parent, title, desc, 56, "TextButton")
        local object = switchObject(knob(row, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 1) }), value, fn)
        Kit.click(row, function() object:Set(not object.Value) end)
        object.frame = row
        return object
    end

    -- Main switch of a feature: title, live status and switch in one card
    function Kit.feature(parent, title, icon, value, fn)
        local frame = make("TextButton", {
            Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = color("panel"),
        }, parent)
        Kit.corner(frame, 13)
        local edge = Kit.stroke(frame, "accent", 1)
        Kit.pad(frame, 14, 13, 14, 13)
        local badge = make("Frame", { Size = UDim2.fromOffset(38, 38), BackgroundColor3 = color("raised") }, frame)
        Kit.corner(badge, 11)
        local image = Kit.icon(badge, icon, 19, "muted", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
        local texts = Kit.box(frame, { Position = UDim2.fromOffset(50, 0), Size = UDim2.new(1, -106, 0, 0) })
        Kit.stack(texts, 1)
        Kit.label(texts, title, 17, "text", Enum.FontWeight.Bold)
        local status = Kit.paragraph(texts, "Off", 14, "muted")
        local slide = knob(frame, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 7) })
        local object = switchObject(function(on)
            slide(on)
            Kit.tween(edge, 0.25, { Transparency = on and 0.35 or 1 })
            Kit.tween(badge, 0.25, { BackgroundColor3 = color(on and "accent" or "raised") })
            image.ImageColor3 = color(on and "ink" or "muted")
        end, value, fn)
        Kit.click(frame, function() object:Set(not object.Value) end)
        function object.status(text, tone)
            Kit.set(status, "Text", text)
            Kit.set(status, "TextColor3", color(tone or "muted"))
        end
        object.frame = frame
        return object
    end

    -- options: { { value =, label = } }
    function Kit.segment(parent, title, desc, options, value, fn)
        local box = Kit.group(parent, 6)
        if title then
            Kit.row(box, title, desc, 0)
        end
        local track = make("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = color("back") }, box)
        Kit.corner(track, 9)
        Kit.stroke(track, "line")
        local thumb = make("Frame", { Size = UDim2.new(1 / #options, -6, 1, -6), Position = UDim2.fromOffset(3, 3), BackgroundColor3 = color("raised") }, track)
        Kit.corner(thumb, 7)
        local labels, object = {}, { frame = box }
        function object:Set(picked, fire)
            local index = 1
            for place, option in ipairs(options) do
                if option.value == picked then
                    index = place
                end
            end
            self.Value = options[index].value
            Kit.tween(thumb, 0.2, { Position = UDim2.new((index - 1) / #options, 3, 0, 3) })
            for place, label in ipairs(labels) do
                label.TextColor3 = color(place == index and "text" or "muted")
            end
            if fire ~= false then
                fn(self.Value)
            end
        end
        for index, option in ipairs(options) do
            local button = make("TextButton", {
                Text = "", BackgroundTransparency = 1, Position = UDim2.fromScale((index - 1) / #options, 0), Size = UDim2.fromScale(1 / #options, 1), ZIndex = 2,
            }, track)
            labels[index] = Kit.label(button, option.label, 14, "muted", Enum.FontWeight.SemiBold, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center })
            Kit.click(button, function()
                if object.Value ~= option.value then
                    object:Set(option.value)
                end
            end)
        end
        object:Set(value, false)
        return object
    end

    -- Bare text field; fn(text) runs when typing ends
    function Kit.field(parent, value, placeholder, fn, props)
        local field = make("TextBox", {
            Size = UDim2.new(1, 0, 0, 36), BackgroundColor3 = color("back"), Text = value, PlaceholderText = placeholder or "",
            PlaceholderColor3 = color("faint"), TextColor3 = color("text"), TextSize = 15, ClearTextOnFocus = false,
            TextXAlignment = Enum.TextXAlignment.Left, ClipsDescendants = true, FontFace = Font.new(FONT, Enum.FontWeight.Medium),
        }, parent)
        assign(field, props)
        Kit.corner(field, 9)
        Kit.pad(field, 12, 0)
        local edge = Kit.stroke(field, "line")
        STATE.connect(field.Focused, function() edge.Color = color("accent") end)
        STATE.connect(field.FocusLost, function()
            edge.Color = color("line")
            fn(field.Text)
        end)
        return field
    end
    function Kit.input(parent, title, desc, value, placeholder, fn)
        local box = Kit.group(parent, 6)
        if title then
            Kit.row(box, title, desc, 0)
        end
        return Kit.field(box, value, placeholder, fn), box
    end

    -- Number with minus and plus. paint(text) sets the text; onStep(-1 or 1), onText(text)
    function Kit.stepper(parent, title, desc, onStep, onText)
        local row = Kit.row(parent, title, desc, 154)
        local frame = make("Frame", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(140, 34), BackgroundColor3 = color("back") }, row)
        Kit.corner(frame, 9)
        local edge = Kit.stroke(frame, "line")
        for side, icon in ipairs({ "minus", "plus" }) do
            local button = make("TextButton", {
                Text = "", AutoButtonColor = false, Position = side == 1 and UDim2.fromOffset(3, 3) or UDim2.new(1, -31, 0, 3),
                Size = UDim2.fromOffset(28, 28), BackgroundColor3 = color("raised"),
            }, frame)
            Kit.corner(button, 7)
            Kit.icon(button, icon, 14, "text", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
            Kit.hover(button, "raised", "line")
            Kit.click(button, function() onStep(side == 1 and -1 or 1) end)
        end
        local field = make("TextBox", {
            Text = "", Position = UDim2.fromOffset(33, 0), Size = UDim2.new(1, -66, 1, 0), BackgroundTransparency = 1, ClearTextOnFocus = false,
            TextSize = 14, TextColor3 = color("text"), ClipsDescendants = true, FontFace = Font.new(FONT, Enum.FontWeight.SemiBold),
        }, frame)
        STATE.connect(field.Focused, function() edge.Color = color("accent") end)
        STATE.connect(field.FocusLost, function()
            edge.Color = color("line")
            onText(field.Text)
        end)
        return field, row
    end

    -- Chips that wrap. isOn(value), onClick(value). Returns paint().
    function Kit.chips(parent, options, isOn, onClick)
        local wrap = Kit.box(parent)
        Kit.stack(wrap, 6, true, true)
        local chips = {}
        local function paint()
            for _, chip in ipairs(chips) do
                local on = isOn(chip.value) == true
                Kit.set(chip.frame, "BackgroundColor3", color(on and "raised" or "back"))
                Kit.set(chip.edge, "Color", color(on and "accent" or "line"))
                Kit.set(chip.label, "TextColor3", color(on and "text" or "muted"))
            end
        end
        for _, option in ipairs(options) do
            local frame = make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.fromOffset(0, 32), AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = color("back") }, wrap)
            Kit.corner(frame, 9)
            Kit.pad(frame, 12, 0)
            table.insert(chips, {
                value = option.value, frame = frame, edge = Kit.stroke(frame, "line"),
                label = Kit.label(frame, option.label, 14, "muted", nil, { Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextTruncate = Enum.TextTruncate.None }),
            })
            Kit.click(frame, function()
                onClick(option.value)
                paint()
            end)
        end
        paint()
        return paint, wrap
    end

    -- Folded picker: a head with title, summary and count, and a body built on the first opening
    function Kit.folder(parent, title, desc, build)
        local box = Kit.group(parent, 9)
        local head = make("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = color("raised") }, box)
        Kit.corner(head, 10)
        Kit.hover(head, "raised", "line")
        Kit.pad(head, 13, 8, 13, 8)
        local texts = Kit.box(head, { Size = UDim2.new(1, -96, 0, 0) })
        Kit.stack(texts, 1)
        Kit.paragraph(texts, title, 15, "text")
        if desc and desc ~= "" then
            Kit.paragraph(texts, desc, 14, "muted")
        end
        local summary = Kit.label(texts, "", 14, "accent")
        local count = Kit.label(head, "", 14, "accent", Enum.FontWeight.SemiBold, {
            AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -26, 0.5, 0), Size = UDim2.fromOffset(66, 18), TextXAlignment = Enum.TextXAlignment.Right,
        })
        local arrow = Kit.icon(head, "down", 16, "muted", { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5) })
        local body = Kit.group(box, 9)
        body.Visible = false
        local object, built = { frame = box, head = head, body = body }, false
        function object.info(text, number, tone)
            Kit.set(summary, "Text", text)
            Kit.set(summary, "TextColor3", color(tone or "accent"))
            Kit.set(count, "Text", number or "")
            Kit.set(count, "TextColor3", color(tone or "accent"))
        end
        function object.open(on)
            if on and not built then
                built = true
                build(body)
            end
            body.Visible = on
            Kit.tween(arrow, 0.2, { Rotation = on and 180 or 0 })
        end
        Kit.click(head, function() object.open(not body.Visible) end)
        return object
    end

    -- Picker for many options kept in a set { [value] = true }. changed() runs after each change.
    -- empty: summary text when nothing is selected, emptyTone: its color
    function Kit.setPicker(parent, title, options, set, changed, empty, emptyTone)
        local paintChips, folder = nil, nil
        local function paint()
            local names = {}
            for _, option in ipairs(options) do
                if set[option.value] == true then
                    table.insert(names, option.label)
                end
            end
            local all = #names == #options
            folder.info(#names == 0 and empty or all and "Everything selected" or table.concat(names, ", "),
                all and "All" or #names .. "/" .. #options, #names == 0 and emptyTone or nil)
            if paintChips then
                paintChips()
            end
        end
        local function store()
            paint()
            changed()
        end
        folder = Kit.folder(parent, title, nil, function(body)
            Kit.buttons(body, {
                { "Select All", "check", function()
                    for _, option in ipairs(options) do
                        set[option.value] = true
                    end
                    store()
                end },
                { "Clear", "close", function()
                    table.clear(set)
                    store()
                end },
            })
            paintChips = Kit.chips(body, options, function(value) return set[value] end, function(value)
                set[value] = not set[value] or nil
                store()
            end)
        end)
        paint()
        return folder
    end

    -- Number tiles. defs: { { id, label, tone } }; fill "back" for tiles inside a card. Returns set(id, text, tone)
    function Kit.tiles(parent, defs, perRow, fill)
        perRow = perRow or #defs
        local grid = Kit.group(parent, 8)
        local values, cells = {}, nil
        for index, def in ipairs(defs) do
            local place = (index - 1) % perRow + 1
            if place == 1 then
                cells = Kit.columns(grid, perRow, 60)
            end
            local cell = cells[place]
            cell.BackgroundTransparency = 0
            cell.BackgroundColor3 = color(fill or "panel")
            Kit.corner(cell, 12)
            values[def[1]] = {
                cell = cell,
                label = Kit.label(cell, def[2], 14, "muted", nil, { Position = UDim2.fromOffset(13, 9), Size = UDim2.new(1, -20, 0, 16) }),
                value = Kit.label(cell, "-", 20, def[3] or "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(13, 28), Size = UDim2.new(1, -20, 0, 23) }),
            }
        end
        return function(id, text, tone)
            local item = values[id]
            text = tostring(text)
            Kit.set(item.value, "Text", text)
            Kit.set(item.value, "TextSize", #text > 11 and 15 or 20)
            if tone then
                Kit.set(item.value, "TextColor3", color(tone))
            end
        end, values, grid
    end

    -- Small line: label left, live value right. Returns set(text, tone)
    function Kit.line(parent, title)
        local row = make("Frame", { Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1 }, parent)
        Kit.label(row, title, 15, "muted", nil, { Size = UDim2.fromScale(0.4, 1) })
        local value = Kit.label(row, "-", 15, "text", Enum.FontWeight.SemiBold, {
            Position = UDim2.fromScale(0.4, 0), Size = UDim2.fromScale(0.6, 1), TextXAlignment = Enum.TextXAlignment.Right,
        })
        return function(text, tone)
            Kit.set(value, "Text", tostring(text))
            Kit.set(value, "TextColor3", color(tone or "text"))
        end
    end

    return Kit
end

-- ============================================================================
-- Shell: window, rail, pages, messages, dialog and the small bar
-- ============================================================================
local function guiParent()
    if type(gethui) == "function" then
        local ok, hui = pcall(gethui)
        if ok and hui then
            return hui
        end
    end
    return game:GetService("CoreGui")
end

-- opts: guiName, version, startMinimized, dense (one-line navigation for many pages)
local function createShell(STATE, UI, Kit, opts)
    local make, color = Kit.make, Kit.color
    local RAIL = 176
    local WIDTH, HEIGHT = 740, 480
    local maxHeight = opts.dense and 520 or 480
    local Shell = { open = true }

    local parent = guiParent()
    local old = parent:FindFirstChild(opts.guiName)
    if old then
        pcall(function() old:Destroy() end)
    end
    local gui = make("ScreenGui", {
        Name = opts.guiName, ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 950,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    })
    STATE.onCleanup(function()
        pcall(function() gui:Destroy() end)
    end)
    gui.Parent = parent
    Shell.gui = gui

    local function screen()
        local size = gui.AbsoluteSize
        if size.X < 50 and workspace.CurrentCamera then
            size = workspace.CurrentCamera.ViewportSize
        end
        return size
    end
    Shell.screen = screen

    -- ---------- Window ----------
    local window = make("Frame", {
        Name = "Window", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        BackgroundColor3 = color("back"), Active = true, ClipsDescendants = true,
    }, gui)
    Kit.corner(window, 16)
    Kit.stroke(window, "line")
    local scale = make("UIScale", {}, window)
    -- Small screens: the window gets shorter first so the text stays readable, then it shrinks
    local function fit()
        local view = screen()
        WIDTH, HEIGHT = math.clamp(view.X - 24, 620, 740), math.clamp(view.Y - 24, 366, maxHeight)
        window.Size = UDim2.fromOffset(WIDTH, HEIGHT)
        return math.clamp(math.min((view.X - 24) / WIDTH, (view.Y - 24) / HEIGHT), 0.3, 1)
    end
    scale.Scale = fit()

    local rail = make("Frame", { Size = UDim2.new(0, RAIL, 1, 0), BackgroundColor3 = color("rail"), Active = true }, window)
    Kit.corner(rail, 16)
    make("Frame", { Position = UDim2.new(1, -16, 0, 0), Size = UDim2.new(0, 16, 1, 0), BackgroundColor3 = color("rail") }, rail)
    make("Frame", { Position = UDim2.new(1, -1, 0, 0), Size = UDim2.new(0, 1, 1, 0), BackgroundColor3 = color("line") }, rail)

    local logo, isCustom = nil, false
    pcall(function() logo, isCustom = UI.loadHubLogo() end)
    local function brandMark(holder, size, position)
        if isCustom and type(logo) == "string" and logo ~= "" then
            make("ImageLabel", {
                Image = logo, Size = UDim2.fromOffset(size, size), Position = position, BackgroundTransparency = 1, ScaleType = Enum.ScaleType.Fit,
            }, holder)
        else
            Kit.icon(holder, "layers", size, "accent", { Position = position })
        end
    end
    brandMark(rail, 34, UDim2.fromOffset(16, 16))
    Kit.label(rail, "QuantumBlox", 16, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(59, 16), Size = UDim2.new(1, -66, 0, 18) })
    local versionLabel = Kit.label(rail, opts.version, 13, "muted", nil, { Position = UDim2.fromOffset(59, 34), Size = UDim2.new(1, -66, 0, 15) })
    function Shell.version(text)
        Kit.set(versionLabel, "Text", text)
    end

    local nav = make("ScrollingFrame", {
        Position = UDim2.fromOffset(10, 66), Size = UDim2.new(1, -18, 1, -146), BackgroundTransparency = 1, CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 2, ScrollBarImageColor3 = color("line"),
        ScrollingDirection = Enum.ScrollingDirection.Y,
    }, rail)
    Kit.pad(nav, 0, 0, 2, 0)
    Kit.stack(nav, opts.dense and 2 or 4)

    local footer = make("Frame", {
        AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 10, 1, -10), Size = UDim2.new(1, -20, 0, 62), BackgroundColor3 = color("panel"),
    }, rail)
    Kit.corner(footer, 11)
    -- Two live values: { icon, tone } each. Returns set(first, second)
    function Shell.wallet(first, second)
        local labels = {}
        for index, info in ipairs({ first, second }) do
            local y = index == 1 and 9 or 34
            Kit.icon(footer, info[1], 15, info[2], { Position = UDim2.fromOffset(12, y + 2) })
            labels[index] = Kit.label(footer, "-", 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(35, y), Size = UDim2.new(1, -45, 0, 19) })
        end
        return function(one, two)
            Kit.set(labels[1], "Text", one)
            Kit.set(labels[2], "Text", two)
        end
    end
    function Shell.profile(player)
        local face = make("ImageLabel", {
            Position = UDim2.fromOffset(11, 12), Size = UDim2.fromOffset(38, 38), BackgroundColor3 = color("raised"), ScaleType = Enum.ScaleType.Crop,
            Image = "rbxthumb://type=AvatarHeadShot&id=" .. player.UserId .. "&w=150&h=150",
        }, footer)
        Kit.corner(face, 19)
        Kit.label(footer, player.DisplayName, 15, "text", Enum.FontWeight.SemiBold, { Position = UDim2.fromOffset(58, 13), Size = UDim2.new(1, -64, 0, 19) })
        Kit.label(footer, "@" .. player.Name, 13, "muted", nil, { Position = UDim2.fromOffset(58, 32), Size = UDim2.new(1, -64, 0, 16) })
    end

    -- ---------- Page head ----------
    local head = make("Frame", { Position = UDim2.fromOffset(RAIL, 0), Size = UDim2.new(1, -RAIL, 0, 54), BackgroundTransparency = 1, Active = true }, window)
    local heading = Kit.label(head, "", 20, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(18, 16), Size = UDim2.new(1, -110, 0, 24) })
    local function headButton(name, offset, icon, fn)
        local button = make("TextButton", {
            Name = name, Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, offset, 0, 12),
            Size = UDim2.fromOffset(32, 32), BackgroundColor3 = color("back"),
        }, head)
        Kit.corner(button, 9)
        Kit.icon(button, icon, 16, "muted", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
        Kit.hover(button, "back", "raised")
        Kit.click(button, fn)
    end

    -- ---------- Pages ----------
    local pages, current = {}, nil
    function Shell.select(id)
        local chosen = pages[id]
        if not chosen or current == id then
            return
        end
        current = id
        for name, page in pairs(pages) do
            local on = name == id
            page.view.Visible = on
            Kit.tween(page.button, 0.2, { BackgroundTransparency = on and 0 or 1 })
            page.icon.ImageColor3 = color(on and "accent" or "muted")
            page.title.TextColor3 = color(on and "text" or "muted")
            page.mark.Visible = on
        end
        heading.Text = chosen.name
        if chosen.build then
            local build = chosen.build
            chosen.build = nil
            build(chosen.view)
        end
        chosen.view.Position = UDim2.fromOffset(RAIL, 62)
        Kit.tween(chosen.view, 0.25, { Position = UDim2.fromOffset(RAIL, 54) })
    end
    function Shell.current()
        return current
    end
    -- build(view) is optional and runs the first time the page opens
    function Shell.page(id, name, icon, build)
        local dense = opts.dense
        local button = make("TextButton", {
            Name = "Nav_" .. id, Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, dense and 35 or 48),
            BackgroundColor3 = color("raised"), BackgroundTransparency = 1,
        }, nav)
        Kit.corner(button, dense and 10 or 11)
        local mark = make("Frame", {
            Position = UDim2.new(0, 0, 0.5, -9), Size = UDim2.fromOffset(3, 18), BackgroundColor3 = color("accent"), Visible = false,
        }, button)
        Kit.corner(mark, 2)
        local view = make("ScrollingFrame", {
            Name = "Page_" .. id, Position = UDim2.fromOffset(RAIL, 54), Size = UDim2.new(1, -RAIL, 1, -54), BackgroundTransparency = 1, Visible = false,
            CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 4,
            ScrollBarImageColor3 = color("line"), ScrollingDirection = Enum.ScrollingDirection.Y,
        }, window)
        Kit.pad(view, 18, 4, 18, 18)
        Kit.stack(view, 12)
        pages[id] = {
            name = name, button = button, mark = mark, view = view, build = build,
            icon = Kit.icon(button, icon, 18, "muted", { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 13, 0.5, 0) }),
            title = Kit.label(button, name, 15, "muted", Enum.FontWeight.SemiBold, dense
                and { Position = UDim2.fromOffset(42, 0), Size = UDim2.new(1, -86, 1, 0) }
                or { Position = UDim2.fromOffset(42, 7), Size = UDim2.new(1, -46, 0, 18) }),
            state = Kit.label(button, "", 13, "faint", nil, dense
                and { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -10, 0, 0), Size = UDim2.new(0, 40, 1, 0), TextXAlignment = Enum.TextXAlignment.Right }
                or { Position = UDim2.fromOffset(42, 25), Size = UDim2.new(1, -46, 0, 15) }),
        }
        Kit.click(button, function() Shell.select(id) end)
        return view
    end
    function Shell.navState(id, text, on)
        local page = pages[id]
        if page then
            Kit.set(page.state, "Text", text)
            Kit.set(page.state, "TextColor3", color(on and "good" or "faint"))
        end
    end

    -- ---------- Messages ----------
    local toasts = make("Frame", {
        AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -16, 1, -16), Size = UDim2.new(0, 290, 1, -32),
        BackgroundTransparency = 1, ZIndex = 50,
    }, gui)
    Kit.stack(toasts, 8).VerticalAlignment = Enum.VerticalAlignment.Bottom
    local queue, live = {}, {}
    -- Safe from any thread: only stores the message
    function Shell.toast(title, content, seconds)
        if #queue < 5 then
            table.insert(queue, { tostring(title or "QuantumBlox"), tostring(content or ""), math.clamp(tonumber(seconds) or 4, 2, 8) })
        end
    end
    local function showToast(item)
        if #live >= 3 then
            table.remove(live, 1):Destroy()
        end
        local slot = Kit.box(toasts)
        local box = Kit.box(slot, { Position = UDim2.fromOffset(320, 0), BackgroundTransparency = 0, BackgroundColor3 = color("panel") })
        Kit.corner(box, 12)
        Kit.stroke(box, "line")
        Kit.pad(box, 14, 11)
        Kit.stack(box, 2)
        Kit.label(box, item[1], 15, "accent", Enum.FontWeight.SemiBold)
        Kit.paragraph(box, item[2], 14, "text")
        table.insert(live, slot)
        Kit.tween(box, 0.35, { Position = UDim2.new() })
        task.delay(item[3], function()
            local index = table.find(live, slot)
            if not index then
                return
            end
            table.remove(live, index)
            Kit.tween(box, 0.25, { Position = UDim2.fromOffset(320, 0) })
            task.wait(0.25)
            slot:Destroy()
        end)
    end
    STATE.connect(RunService.RenderStepped, function()
        if queue[1] and STATE.alive() then
            showToast(table.remove(queue, 1))
        end
    end)

    -- ---------- Dialog ----------
    local shade = make("TextButton", {
        Text = "", AutoButtonColor = false, Size = UDim2.fromScale(1, 1), BackgroundColor3 = color("back"),
        BackgroundTransparency = 0.25, Visible = false, ZIndex = 20,
    }, window)
    Kit.corner(shade, 16)
    local dialog = nil
    local function closeDialog(run)
        if dialog then
            dialog:Destroy()
            dialog = nil
        end
        shade.Visible = false
        if run then
            run()
        end
    end
    function Shell.confirm(title, content, action, accept)
        closeDialog()
        shade.Visible = true
        dialog = make("Frame", {
            Name = "Dialog", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 10), Size = UDim2.fromOffset(360, 0),
            AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = color("panel"), Active = true, ZIndex = 21,
        }, shade)
        Kit.corner(dialog, 14)
        Kit.stroke(dialog, "line")
        Kit.pad(dialog, 18)
        Kit.stack(dialog, 10)
        Kit.label(dialog, title, 18, "text", Enum.FontWeight.Bold, { Size = UDim2.new(1, 0, 0, 22) })
        Kit.paragraph(dialog, content, 15, "muted")
        make("Frame", { Size = UDim2.new(1, 0, 0, 2), BackgroundTransparency = 1 }, dialog)
        Kit.buttons(dialog, {
            { "Cancel", nil, function() closeDialog() end },
            { action, nil, function() closeDialog(accept) end, "primary" },
        })
        Kit.tween(dialog, 0.25, { Position = UDim2.fromScale(0.5, 0.5) })
    end
    Kit.click(shade, function() closeDialog() end)

    -- ---------- Dragging ----------
    local function drag(handle, begin, move)
        local held = nil
        STATE.connect(handle.InputBegan, function(input)
            local kind = input.UserInputType
            if not held and (kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch) then
                held = { input = input, from = input.Position, moved = false }
                begin()
            end
        end)
        STATE.connect(UserInputService.InputChanged, function(input)
            if held and (input == held.input or input.UserInputType == Enum.UserInputType.MouseMovement) then
                local delta = input.Position - held.from
                if held.moved or delta.Magnitude > 6 then
                    held.moved = true
                    move(delta)
                end
            end
        end)
        STATE.connect(UserInputService.InputEnded, function(input)
            if held and (input == held.input or input.UserInputType == Enum.UserInputType.MouseButton1) then
                held = nil
            end
        end)
    end
    -- Part of the window may leave the screen, but its head always stays within reach
    local function keep(x, y)
        local view = screen()
        local w, h = WIDTH * scale.Scale / 2, HEIGHT * scale.Scale / 2
        return UDim2.new(0.5, math.clamp(x, -view.X / 2 - w + 160, view.X / 2 + w - 160), 0.5,
            math.clamp(y, math.min(0, h - view.Y / 2), view.Y / 2 + h - 60))
    end
    local home, origin = window.Position, window.Position
    for _, handle in ipairs({ head, rail }) do
        drag(handle, function() origin = window.Position end, function(delta)
            window.Position = keep(origin.X.Offset + delta.X, origin.Y.Offset + delta.Y)
            home = window.Position
        end)
    end

    -- ---------- Bar at the top while minimized ----------
    local pill = make("TextButton", {
        Name = "Bar", Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(0.5, 0), Size = UDim2.fromOffset(0, 44),
        AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = color("rail"), Visible = false,
    }, gui)
    Kit.corner(pill, 22)
    local pillEdge = Kit.stroke(pill, "line")
    Kit.pad(pill, 9, 0, 16, 0)
    Kit.stack(pill, 10, true)
    local pillScale = make("UIScale", {}, pill)
    brandMark(pill, 28, UDim2.new())
    local pulse = make("Frame", { Size = UDim2.fromOffset(8, 8), BackgroundColor3 = color("idle") }, pill)
    Kit.corner(pulse, 4)
    local function pillText()
        return Kit.label(pill, "", 15, "text", Enum.FontWeight.SemiBold, {
            Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, TextTruncate = Enum.TextTruncate.None,
        })
    end
    local pillStatus = pillText()
    make("Frame", { Size = UDim2.fromOffset(1, 18), BackgroundColor3 = color("line") }, pill)
    Kit.icon(pill, opts.barIcon or "clock", 15, "accent")
    local pillValue = pillText()
    -- tone: "good", "warn" or nil for idle
    function Shell.bar(text, tone, value)
        text = tostring(text)
        Kit.set(pillStatus, "Text", #text > 40 and text:sub(1, 37) .. "..." or text)
        Kit.set(pulse, "BackgroundColor3", color(tone or "idle"))
        Kit.set(pillValue, "Text", tostring(value))
    end
    -- Nearly see-through bar for people who run many windows
    function Shell.ghost(on)
        pill.BackgroundTransparency = on and 0.8 or 0
        pillEdge.Transparency = on and 0.7 or 0
        for _, item in ipairs(pill:GetDescendants()) do
            if item:IsA("TextLabel") then
                item.TextTransparency = on and 0.55 or 0
            elseif item:IsA("ImageLabel") then
                item.ImageTransparency = on and 0.55 or 0
            end
        end
    end
    local barX, barY = 0, 8
    local function place(x, y)
        local view, size = screen(), pill.AbsoluteSize
        local reach = math.max(0, (view.X - size.X) / 2)
        return UDim2.new(0.5, math.clamp(x, -reach, reach), 0, math.clamp(y, 0, math.max(0, view.Y - size.Y)))
    end
    local function fitBar()
        pillScale.Scale = math.clamp(screen().X / 420, 0.55, 1)
    end
    fitBar()

    local listeners = {}
    -- fn(open) runs after the window opens or closes
    function Shell.onOpen(fn)
        table.insert(listeners, fn)
    end
    local function announce()
        for _, fn in ipairs(listeners) do
            task.spawn(fn, Shell.open)
        end
    end
    function Shell.minimize(instant)
        if not Shell.open then
            return
        end
        Shell.open = false
        closeDialog()
        local target = place(barX, barY)
        pill.Visible = true
        if instant == true then
            window.Visible = false
            pill.Position = target
        else
            pill.Position = target - UDim2.fromOffset(0, 60)
            Kit.tween(pill, 0.35, { Position = target })
            Kit.tween(scale, 0.2, { Scale = 0.2 })
            Kit.tween(window, 0.2, { Position = UDim2.new(0.5, target.X.Offset, 0, 30) })
            task.delay(0.2, function()
                if not Shell.open then
                    window.Visible = false
                end
            end)
        end
        announce()
    end
    function Shell.restore()
        if Shell.open then
            return
        end
        Shell.open = true
        pill.Visible = false
        window.Visible = true
        Kit.tween(scale, 0.3, { Scale = fit() })
        Kit.tween(window, 0.3, { Position = home })
        announce()
    end
    local at, slid = pill.Position, false
    drag(pill, function() at, slid = pill.Position, false end, function(delta)
        slid = true
        pill.Position = place(at.X.Offset + delta.X, at.Y.Offset + delta.Y)
        barX, barY = pill.Position.X.Offset, pill.Position.Y.Offset
    end)
    Kit.click(pill, function()
        if not slid then
            Shell.restore()
        end
    end)
    STATE.connect(gui:GetPropertyChangedSignal("AbsoluteSize"), function()
        fitBar()
        if Shell.open then
            scale.Scale = fit()
            home = keep(home.X.Offset, home.Y.Offset)
            window.Position = home
        else
            pill.Position = place(barX, barY)
        end
    end)
    STATE.connect(UserInputService.InputBegan, function(input, handled)
        if not handled and input.KeyCode == Enum.KeyCode.RightShift then
            if Shell.open then
                Shell.minimize()
            else
                Shell.restore()
            end
        end
    end)

    headButton("Close", -14, "close", function()
        Shell.confirm("Close QuantumBlox?", opts.closeText or "All features stop and the window closes. Use the minus button to hide the window instead.", "Close", function()
            STATE.cleanup()
        end)
    end)
    headButton("Minimize", -50, "minus", function() Shell.minimize() end)
    if opts.startMinimized then
        Shell.minimize(true)
    end
    return Shell
end

-- For modules that build their own pages: returns kit, shell
function HUD.window(STATE, UI, opts)
    local Kit = createKit(STATE)
    return Kit, createShell(STATE, UI, Kit, opts)
end

-- ============================================================================
-- Farm HUD
-- ============================================================================
local function formatRuntime(seconds)
    local total = math.max(0, math.floor(seconds))
    local hours, minutes = math.floor(total / 3600), math.floor(total % 3600 / 60)
    if hours > 0 then
        return string.format("%d:%02d:%02d", hours, minutes, total % 60)
    end
    return string.format("%d:%02d", minutes, total % 60)
end

local function readPingMs(player)
    local ok, ping = pcall(function() return player:GetNetworkPing() * 1000 end)
    if not ok or type(ping) ~= "number" or ping <= 0 then
        ok, ping = pcall(function()
            return game:GetService("Stats").Network.ServerStatsItem["Data Ping"]:GetValue()
        end)
    end
    return ok and type(ping) == "number" and math.floor(ping + 0.5) or 0
end

local function createHeadlessHudStub()
    local noop = function() end
    return {
        setStatTiles = noop,
        setStats = noop,
        setWebStatus = noop,
        setVersion = noop,
        setMinimized = noop,
        isMinimized = function() return true end,
        isExpanded = function() return false end,
        onExpand = noop,
        toast = noop,
    }
end

local function isHeadlessEnvironment(opts)
    if opts and opts.headless == true then
        return true
    end
    local g = type(getgenv) == "function" and getgenv() or _G
    if g.QBH_HEADLESS == true or _G.QBH_HEADLESS == true then
        return true
    end
    if type(g.QBH_CONFIG) == "table" and g.QBH_CONFIG.Headless == true then
        return true
    end
    local hasGui = (type(gethui) == "function" and pcall(gethui))
        or pcall(function() return game:GetService("CoreGui").Name end)
    if not hasGui then
        return true
    end
    local cam = workspace.CurrentCamera
    local smallVp = (not cam) or (cam.ViewportSize.X <= 1 and cam.ViewportSize.Y <= 1)
    if smallVp and not UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled and not UserInputService.MouseEnabled then
        return true
    end
    return false
end

function HUD.create(STATE, UI, opts)
    opts = opts or {}
    if isHeadlessEnvironment(opts) then
        return createHeadlessHudStub()
    end
    local LocalPlayer = Players.LocalPlayer
    local startMinimized = opts.startMinimized
    if startMinimized == nil then
        local camera = workspace.CurrentCamera
        local view = camera and camera.ViewportSize or Vector2.new(1280, 720)
        startMinimized = UserInputService.TouchEnabled or view.X < 900 or view.Y < 560
    end
    local Kit, Shell = HUD.window(STATE, UI, {
        guiName = "QBX_MinimalHUD", version = tostring(opts.version or "v1.0.0"), dense = true, startMinimized = startMinimized == true,
    })
    local make, color = Kit.make, Kit.color
    Shell.profile(LocalPlayer)

    -- ---------- Dashboard ----------
    local page = Shell.page("dashboard", "Dashboard", "home")
    local card = Kit.card(page)
    local top = make("Frame", { Size = UDim2.new(1, 0, 0, 52), BackgroundTransparency = 1 }, card.body)
    local cover = make("ImageLabel", {
        Size = UDim2.fromOffset(52, 52), BackgroundColor3 = color("raised"), ScaleType = Enum.ScaleType.Crop,
        Image = "rbxthumb://type=GameIcon&id=" .. tostring(game.GameId) .. "&w=150&h=150",
    }, top)
    Kit.corner(cover, 12)
    Kit.label(top, tostring(opts.gameName or "Game"), 18, "text", Enum.FontWeight.Bold, { Position = UDim2.fromOffset(66, 6), Size = UDim2.new(1, -190, 0, 21) })
    local place = Kit.label(top, "", 14, "muted", nil, { Position = UDim2.fromOffset(66, 28), Size = UDim2.new(1, -190, 0, 17) })
    local running = Kit.label(top, "All off", 15, "faint", Enum.FontWeight.SemiBold, {
        AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0, 120, 1, 0), TextXAlignment = Enum.TextXAlignment.Right,
    })
    local setPerf = Kit.tiles(page, { { "fps", "FPS" }, { "ping", "Ping" }, { "time", "Session" } })
    local statDefs = {}
    for index = 1, 6 do
        statDefs[index] = { index, "" }
    end
    local setStat, statTiles, statGrid = Kit.tiles(page, statDefs, 3)
    statGrid.Visible = false
    local statCard = Kit.card(page, "Player Statistics", "activity")
    local statText = Kit.paragraph(statCard.body, "Loading your player data...", 14, "muted")

    local display = Kit.card(page, "Display", "eye")
    Kit.toggle(display.body, "Ghost Bar", "Makes the small bar almost see-through while the window is minimized", false, Shell.ghost)
    Kit.paragraph(display.body, "Right Shift hides or shows this window.", 14, "faint")
    Shell.select("dashboard")

    -- ---------- Live values, drawn only from RenderStepped ----------
    local startClock = os.clock()
    local pendingTiles, pendingText, pendingVersion = nil, nil, nil
    local badges, totalOn = {}, 0
    local frames, lastPerf, lastTick = 0, os.clock(), 0
    STATE.connect(RunService.RenderStepped, function()
        if not STATE.alive() then
            return
        end
        frames = frames + 1
        local now = os.clock()
        if pendingVersion then
            Shell.version(pendingVersion)
            pendingVersion = nil
        end
        if pendingTiles then
            local tiles = pendingTiles
            pendingTiles = nil
            statCard.frame.Visible = false
            statGrid.Visible = true
            for index = 1, 6 do
                local tile, item = tiles[index], statTiles[index]
                Kit.set(item.cell, "Visible", tile ~= nil)
                if tile then
                    Kit.set(item.label, "Text", tostring(tile.label or ""))
                    setStat(index, tile.value or "-", TILE_TONES[tile.accent] or "text")
                end
            end
        elseif pendingText then
            statCard.frame.Visible = true
            statGrid.Visible = false
            Kit.set(statText, "Text", pendingText)
            pendingText = nil
        end
        if now - lastTick >= 1 then
            lastTick = now
            local runtime = formatRuntime(now - startClock)
            if Shell.open then
                setPerf("time", runtime)
                Kit.set(place, "Text", string.format("%d of %d players", #Players:GetPlayers(), Players.MaxPlayers))
            else
                Shell.bar(totalOn > 0 and totalOn .. (totalOn == 1 and " feature on" or " features on") or "Standby", totalOn > 0 and "good" or nil, runtime)
            end
        end
        if now - lastPerf >= 1.5 then
            local fps = math.clamp(math.floor(frames / (now - lastPerf) + 0.5), 1, 240)
            frames, lastPerf = 0, now
            if Shell.open then
                setPerf("fps", fps, fps >= 45 and "good" or fps >= 25 and "warn" or "bad")
                local ping = readPingMs(LocalPlayer)
                setPerf("ping", ping .. " ms", ping <= 120 and "good" or ping <= 250 and "warn" or "bad")
            end
        end
    end)
    Shell.onOpen(function() lastTick = 0 end)

    -- ---------- API used by the game modules ----------
    local api = { kit = Kit, toast = Shell.toast, confirm = Shell.confirm }

    -- tiles: up to 6 { label, value, accent }
    function api.setStatTiles(tiles)
        if type(tiles) == "table" then
            pendingTiles = tiles
        end
    end
    function api.setStats(lines)
        pendingText = type(lines) == "table" and table.concat(lines, "\n") or type(lines) == "string" and lines or pendingText
    end
    -- Kept for modules that still call it
    function api.setWebStatus() end
    function api.setVersion(version)
        local clean = type(version) == "string" and version:match("^%s*(.-)%s*$") or ""
        if clean ~= "" then
            pendingVersion = clean:match("^[vV]") and clean or "v" .. clean
        end
    end
    function api.setMinimized(flag)
        if flag == true then
            Shell.minimize()
        else
            Shell.restore()
        end
    end
    function api.isMinimized()
        return not Shell.open
    end
    function api.isExpanded()
        return Shell.open
    end
    function api.onExpand(fn)
        if type(fn) == "function" then
            Shell.onOpen(function(open)
                if open then
                    fn()
                end
            end)
        end
    end
    -- pageList: { { id =, title =, icon = } }; render(view, pageId) fills view.frame once, when the page first opens
    function api.addPages(pageList, render)
        for _, info in ipairs(pageList) do
            Shell.page(info.id, info.title, info.icon or PAGE_ICONS[info.id] or "sliders", function(view)
                render({ frame = view }, info.id)
            end)
        end
        local pages = { show = Shell.select }
        function pages.setBadge(id, count)
            badges[id] = count
            totalOn = 0
            for _, on in pairs(badges) do
                totalOn = totalOn + on
            end
            Shell.navState(id, count > 0 and count .. " on" or "", true)
            Kit.set(running, "Text", totalOn > 0 and totalOn .. " on" or "All off")
            Kit.set(running, "TextColor3", color(totalOn > 0 and "good" or "faint"))
        end
        return pages
    end
    return api
end

return HUD
