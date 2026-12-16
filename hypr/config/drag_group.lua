local mainMod = "SUPER"

local function field(obj, key)
    local ok, value = pcall(function() return obj[key] end)
    if ok then
        return value
    end
    return nil
end

local function workspace_of(w)
    local ws = field(w, "workspace")
    if ws == nil then
        return nil
    end
    return field(ws, "id")
end

local function rect(w)
    local ok, x, y = pcall(function() return w.at.x, w.at.y end)
    local ok2, width, height = pcall(function() return w.size.x, w.size.y end)
    if ok and ok2 and x and y and width and height then
        return x, y, width, height
    end
    return nil
end

local function window_under_cursor(dragged, cursor)
    local active_ws = workspace_of(dragged)
    for _, w in pairs(hl.get_windows()) do
        if w.address ~= dragged.address and field(w, "visible") and workspace_of(w) == active_ws then
            local x, y, width, height = rect(w)
            if x and cursor.x >= x and cursor.x <= x + width and cursor.y >= y and cursor.y <= y + height then
                return w
            end
        end
    end
    return nil
end

local function by_address(address)
    for _, w in pairs(hl.get_windows()) do
        if w.address == address then
            return w
        end
    end
    return nil
end

hl.window_rule({
    name = "dragging-window",
    match = { tag = "dragging" },
    opacity = "0.4 override 0.4 override 0.4 override",
    no_blur = true,
})

local function set_dragging(w, on)
    hl.dispatch(hl.dsp.window.tag({ tag = (on and "+" or "-") .. "dragging", window = "address:" .. w.address }))
end

local function clear_dragging()
    for _, w in pairs(hl.get_windows({ tag = "dragging" })) do
        set_dragging(w, false)
    end
end

-- input:follow_mouse = 1 means the window under the cursor is already active on press.
-- A missed release (modifier let go first) leaves a stale tag, so each press clears it.
local dragged_address
local function start_fade()
    clear_dragging()
    local w = hl.get_active_window()
    dragged_address = w and w.address
    if w then
        set_dragging(w, true)
    end
end

for _, drag_bind in ipairs({ mainMod .. " + mouse:272", mainMod .. " + SHIFT + mouse:272" }) do
    hl.bind(drag_bind, start_fade)
    hl.bind(drag_bind, clear_dragging, { release = true })
end

-- The target is sampled during the drag: by the time the release bind runs, a
-- tiled window may already have been dropped into the layout under the cursor.
local target_address
local sampler = hl.timer(function()
    local dragged = dragged_address and by_address(dragged_address)
    local cursor = hl.get_cursor_pos()
    local target = dragged and cursor and window_under_cursor(dragged, cursor)
    target_address = target and target.address
end, { timeout = 50, type = "repeat" })
sampler:set_enabled(false)

hl.bind(mainMod .. " + SHIFT + mouse:272", hl.dsp.window.drag())

hl.bind(mainMod .. " + SHIFT + mouse:272", function()
    target_address = nil
    sampler:set_enabled(true)
end)

hl.bind(mainMod .. " + SHIFT + mouse:272", function()
    sampler:set_enabled(false)
    local dragged = dragged_address and by_address(dragged_address)
    local target = target_address and by_address(target_address)
    if not dragged or not target or (target.group and dragged.group == target.group) then
        return
    end
    if dragged.group then
        dragged.group:remove(dragged)
    end
    if not target.group then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. target.address }))
        hl.dispatch(hl.dsp.group.toggle())
        target = by_address(target.address)
    end
    target.group:add(dragged)
    hl.dispatch(hl.dsp.focus({ window = "address:" .. dragged.address }))
end, { release = true })
