local util = require("config/window_util")
local field, has_tag, workspace_of = util.field, util.has_tag, util.workspace_of

local M = {}

-- Hyprland can't blur a window's own pixels, only what's behind it. A
-- near-zero opacity leaves just that blurred backdrop: at 0.001 the window adds
-- less than one colour level to any pixel. no_screen_share blacks it out in
-- screenshots and screen sharing.
hl.window_rule({
    name = "window-ignore-blurred",
    match = { tag = "blurred" },
    opacity = "0.001 override 0.001 override 0.001 override",
    no_screen_share = true,
})

local function hovered(w, cx, cy)
    return field(w, "mapped") and not field(w, "hidden") and util.contains(w, cx, cy)
end

local function fullscreen_mode(w)
    -- Hyprland reports 0=normal, 1=maximized, 2=fullscreen. Accept the
    -- boolean form too, in case the Lua binding exposes fullscreen as a bool.
    local raw = field(w, "fullscreen")
    if raw == nil then
        raw = field(w, "fullscreenState") or field(w, "fullscreen_state")
    end
    local mode = tonumber(raw)
    if mode == 2 or raw == "fullscreen" then
        return "fullscreen"
    elseif mode == 1 or raw == "maximized" then
        return "maximized"
    elseif raw == true then
        local alternate = tonumber(field(w, "fullscreenMode") or field(w, "fullscreen_mode"))
        return alternate == 1 and "maximized" or "fullscreen"
    end
    return nil
end

-- Focuses a restored window. While it was no_focus the pointer never entered
-- it, and a game grabs the pointer as soon as it gets keyboard focus; unless the
-- mouse happens to move in between, the game's blank cursor is dropped and the
-- desktop cursor stays drawn over it. A 1 px move and back makes Hyprland
-- re-check the pointer target before that grab. The cursor is already over the
-- window, so the usual warp to its centre is skipped.
local function focus_without_warp(addr_str)
    local cursor = hl.get_cursor_pos()
    if cursor then
        local x, y = math.floor(cursor.x), math.floor(cursor.y)
        hl.dispatch(hl.dsp.cursor.move({ x = x + 1, y = y }))
        hl.dispatch(hl.dsp.cursor.move({ x = x, y = y }))
    end
    hl.config({ cursor = { no_warps = true } })
    hl.dispatch(hl.dsp.focus({ window = addr_str }))
    hl.timer(function()
        hl.config({ cursor = { no_warps = false } })
    end, { timeout = 100, type = "oneshot" })
end

local function restore(w)
    local addr_str = "address:" .. w.address
    local mode = has_tag(w, "ghosted-fullscreen") and "fullscreen"
        or (has_tag(w, "ghosted-maximized") and "maximized" or nil)
    hl.dispatch(hl.dsp.window.set_prop({ window = addr_str, prop = "no_focus", value = "0" }))
    for _, tag in ipairs({ "ghosted", "ghosted-fullscreen", "ghosted-maximized" }) do
        util.set_tag(w, tag, false)
    end
    focus_without_warp(addr_str)
    if mode then
        hl.dispatch(hl.dsp.window.fullscreen({ mode = mode, action = "set" }))
    end
end

local function ghost(w, target)
    local mode = fullscreen_mode(w)
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen", action = "unset" }))
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "unset" }))
    hl.dispatch(hl.dsp.window.set_prop({ window = "address:" .. w.address, prop = "no_focus", value = "1" }))
    util.set_tag(w, "ghosted", true)
    if mode then
        util.set_tag(w, "ghosted-" .. mode, true)
    end
    if target.monitor then
        hl.dispatch(hl.dsp.focus({ monitor = target.monitor }))
    else
        hl.dispatch(hl.dsp.focus({ window = "address:" .. target.window }))
    end
end

local function get_monitor_bounds()
    local ok, mon = pcall(hl.get_monitor_at_cursor)
    if not ok or not mon then
        return nil
    end
    -- width/height are mode pixels; window geometry is in logical pixels.
    local scale = tonumber(field(mon, "scale")) or 1
    local width, height = mon.width / scale, mon.height / scale
    if (tonumber(field(mon, "transform")) or 0) % 2 == 1 then
        width, height = height, width
    end
    return mon.x, mon.y, width, height
end

-- Inactive group members share the group's geometry, and focusing one switches
-- the group's tab. `visible` can't tell them apart: it's also false for every
-- window behind a fullscreen one.
local function is_inactive_group_member(w)
    local group = field(w, "group")
    if group == nil then
        return false
    end
    local current = field(group, "current")
    return current ~= nil and current.address ~= w.address
end

local function collect_candidates(windows, active_addr, active_ws, mx, my, mw, mh)
    local list = {}
    for _, w in pairs(windows) do
        if w.address ~= active_addr and field(w, "mapped") and not field(w, "hidden") and not is_inactive_group_member(w) and not has_tag(w, "ghosted") and workspace_of(w) == active_ws then
            local x, y, width, height = util.geometry(w)
            if x and y and width and height then
                local center_x, center_y = x + width / 2, y + height / 2
                if center_x >= mx and center_x < mx + mw and center_y >= my and center_y < my + mh then
                    table.insert(list, {
                        address = w.address, x = x, y = y, w = width, h = height,
                        history = tonumber(field(w, "focus_history_id")),
                    })
                end
            end
        end
    end
    return list
end

local function find_side_neighbor(ax, ay, aw, ah, candidates, dir)
    local best, best_gap = nil, nil
    for _, c in ipairs(candidates) do
        local gap
        if dir == "r" then
            gap = c.x - (ax + aw)
        else
            gap = ax - (c.x + c.w)
        end

        local overlaps = c.y < ay + ah and c.y + c.h > ay
        if overlaps and gap >= -2 and (best_gap == nil or gap < best_gap) then
            best, best_gap = c, gap
        end
    end
    return best
end

local function other_monitor_id(active_win)
    local current = field(field(active_win, "monitor"), "id")
    local ok, monitors = pcall(hl.get_monitors)
    if not ok or type(monitors) ~= "table" then
        return nil
    end

    for _, m in ipairs(monitors) do
        local id = field(m, "id")
        if id ~= nil and id ~= current then
            return id
        end
    end
    return nil
end

local function choose_target(active_win, windows, cx)
    local mx, my, mw, mh = get_monitor_bounds()
    local ax, ay, aw, ah = util.geometry(active_win)

    if mx and ax and ay and aw and ah then
        local candidates = collect_candidates(windows, active_win.address, workspace_of(active_win), mx, my, mw, mh)
        local target = nil

        if fullscreen_mode(active_win) then
            -- The other windows sit under a fullscreen or maximized window, not
            -- beside it, so hand focus to the most recently used one.
            for _, c in ipairs(candidates) do
                if c.history and (target == nil or c.history < target.history) then
                    target = c
                end
            end
            target = target or candidates[1]
        elseif field(active_win, "floating") then
            local acx, acy = ax + aw / 2, ay + ah / 2
            local best_dist = nil
            for _, c in ipairs(candidates) do
                local dist = (c.x + c.w / 2 - acx) ^ 2 + (c.y + c.h / 2 - acy) ^ 2
                if best_dist == nil or dist < best_dist then
                    target, best_dist = c, dist
                end
            end
        else
            local near = (cx > ax + aw / 2) and "r" or "l"
            local far = (near == "r") and "l" or "r"
            target = find_side_neighbor(ax, ay, aw, ah, candidates, near)
                or find_side_neighbor(ax, ay, aw, ah, candidates, far)
        end

        if target then
            return { window = target.address }
        end
    end

    local monitor_id = other_monitor_id(active_win)
    if monitor_id then
        return { monitor = monitor_id }
    end
    return nil
end

function M.toggle()
    local cursor = hl.get_cursor_pos()
    local windows = hl.get_windows()
    if not cursor or type(windows) ~= "table" then
        return
    end
    local cx, cy = cursor.x, cursor.y
    local active_win = hl.get_active_window()

    -- Restore an ignored window before considering the active window. The
    -- active window can overlap a ghosted window, and checking it first would
    -- otherwise select the active window again instead of reaching the restore
    -- branch below. Do not restrict this lookup to the active workspace: a
    -- no-focus window cannot become active to satisfy that condition.
    for _, w in pairs(windows) do
        if has_tag(w, "ghosted") and hovered(w, cx, cy) then
            restore(w)
            return
        end
    end

    local target = active_win and hovered(active_win, cx, cy) and active_win or nil
    if not target then
        local active_ws = active_win and workspace_of(active_win)
        for _, w in pairs(windows) do
            if field(w, "visible") and workspace_of(w) == active_ws and hovered(w, cx, cy) then
                target = w
                break
            end
        end
    end
    if not target then
        return
    end

    if active_win and target.address == active_win.address then
        local next_focus = choose_target(active_win, windows, cx)
        if next_focus then
            ghost(active_win, next_focus)
        end
    else
        restore(target)
    end
end

function M.toggle_blur()
    local cursor = hl.get_cursor_pos()
    local active_win = hl.get_active_window()
    local windows = hl.get_windows()
    local target = active_win

    if cursor and type(windows) == "table" and not (active_win and hovered(active_win, cursor.x, cursor.y)) then
        local active_ws = active_win and workspace_of(active_win)
        for _, w in pairs(windows) do
            if field(w, "visible") and workspace_of(w) == active_ws and hovered(w, cursor.x, cursor.y) then
                target = w
                break
            end
        end
    end

    if target then
        util.set_tag(target, "blurred", not has_tag(target, "blurred"))
    end
end

return M
