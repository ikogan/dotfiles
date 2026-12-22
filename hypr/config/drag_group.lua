local mainMod = "SUPER"

local util = require("config/window_util")

local function window_under_cursor(dragged, cursor)
    local active_ws = util.workspace_of(dragged)
    for _, w in pairs(hl.get_windows()) do
        if w.address ~= dragged.address and util.field(w, "visible") and util.workspace_of(w) == active_ws
            and util.contains(w, cursor.x, cursor.y) then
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

local function clear_dragging()
    for _, w in pairs(hl.get_windows({ tag = "dragging" })) do
        util.set_tag(w, "dragging", false)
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
        util.set_tag(w, "dragging", true)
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
    local dragged = dragged_address and util.find(dragged_address)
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
    local dragged = dragged_address and util.find(dragged_address)
    local target = target_address and util.find(target_address)
    if not dragged or not target or (target.group and dragged.group == target.group) then
        return
    end
    if dragged.group then
        dragged.group:remove(dragged)
    end
    if not target.group then
        hl.dispatch(hl.dsp.focus({ window = "address:" .. target.address }))
        hl.dispatch(hl.dsp.group.toggle())
        target = util.find(target.address)
    end
    target.group:add(dragged)
    hl.dispatch(hl.dsp.focus({ window = "address:" .. dragged.address }))
end, { release = true })
