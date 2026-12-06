-- Explains focus leaving a cursor-watch window (see cursor_watch.lua): a
-- notification and a line in ~/.local/state/hypr-focus-watch.log with the
-- reason Hyprland gives, the target window, the cursor and the recent keys.
-- When a watched fullscreen window loses focus to the mouse rather than a
-- bind, the cursor is put back on its edge and focus returns to it.

local LOG_PATH = (os.getenv("HOME") or "") .. "/.local/state/hypr-focus-watch.log"
local MAX_KEYS = 8
local MOUSE_REASONS = 1 << 0 | 1 << 7
local DELIBERATE_REASONS = 1 << 1 | 1 << 2

-- Desktop::eFocusReason in src/desktop/state/FocusState.hpp (0.57).
local reasons = {
    { 1 << 0, "follow mouse (cursor moved onto it)" },
    { 1 << 1, "keybind" },
    { 1 << 2, "focus dispatcher (script, hyprctl or bind)" },
    { 1 << 3, "move window into group" },
    { 1 << 5 | 1 << 4, "mouse button down" },
    { 1 << 6 | 1 << 4, "mouse button up" },
    { 1 << 4, "mouse click" },
    { 1 << 7, "desktop state change" },
    { 1 << 8, "app activation (soft)" },
    { 1 << 9, "app activation (hard)" },
    { 1 << 10, "group tab changed" },
    { 1 << 11, "workspace change" },
    { 1 << 12, "special workspace toggled" },
    { 1 << 13, "tiled window closed" },
    { 1 << 14, "floating window closed" },
    { 1 << 15, "grouped window closed" },
    { 1 << 16, "new window opened" },
    { 1 << 17, "ghost window" },
    { 1 << 18, "other" },
}

local function field(obj, key)
    local ok, value = pcall(function() return obj[key] end)
    if ok then
        return value
    end
    return nil
end

local function has_tag(w, wanted)
    local tags = field(w, "tags") or {}
    if type(tags) == "string" then
        tags = { tags }
    end
    for _, tag in ipairs(tags) do
        if tag == wanted then
            return true
        end
    end
    return false
end

local function describe_reason(code)
    code = tonumber(code)
    if not code or code == 0 then
        return "unknown"
    end
    for _, r in ipairs(reasons) do
        if code == r[1] then
            return r[2]
        end
    end
    local names = {}
    local covered = 0
    for _, r in ipairs(reasons) do
        if code & r[1] == r[1] and covered & r[1] ~= r[1] then
            names[#names + 1] = r[2]
            covered = covered | r[1]
        end
    end
    return #names > 0 and table.concat(names, " + ") .. " (" .. code .. ")" or tostring(code)
end

local function describe_window(w)
    if not w then
        return "nothing (empty monitor)"
    end
    local class = field(w, "class") or "?"
    local title = field(w, "title") or ""
    if #title > 40 then
        title = title:sub(1, 40) .. "…"
    end
    return title ~= "" and class .. " \"" .. title .. "\"" or class
end

-- input.keyboard.key passes the xkb keycode, once on press and once on
-- release. Keys are named by physical position, as `code:N` binds are.
local key_names = {
    [9] = "Escape", [22] = "BackSpace", [23] = "Tab", [36] = "Return", [65] = "space",
    [37] = "CONTROL", [105] = "CONTROL", [50] = "SHIFT", [62] = "SHIFT",
    [64] = "ALT", [108] = "ALT", [133] = "SUPER", [134] = "SUPER",
    [111] = "Up", [113] = "Left", [114] = "Right", [116] = "Down",
}
for i = 1, 10 do
    key_names[66 + i] = "F" .. i
end
key_names[95], key_names[96] = "F11", "F12"

local modifier_order = { "SUPER", "CONTROL", "SHIFT", "ALT" }

local held = {}
local recent_keys = {}

local function keycode_of(ev)
    if type(ev) == "number" then
        return ev
    end
    return tonumber(field(ev, "keycode") or field(ev, "key") or field(ev, "code"))
end

-- An explicit state wins; otherwise a keycode that isn't held is a press.
local function is_press(ev, state, code)
    local pressed = state
    if pressed == nil and type(ev) ~= "number" then
        pressed = field(ev, "pressed")
        if pressed == nil then
            pressed = field(ev, "state")
        end
    end
    if type(pressed) == "boolean" then
        return pressed
    elseif pressed == 0 or pressed == 1 then
        return pressed == 1
    end
    return not held[code]
end

hl.on("input.keyboard.key", function(ev, state)
    local code = keycode_of(ev)
    if not code then
        return
    end
    if not is_press(ev, state, code) then
        held[code] = nil
        return
    end
    held[code] = true

    local name = key_names[code] or ("code:" .. code)
    local combo = {}
    for _, mod in ipairs(modifier_order) do
        for c in pairs(held) do
            if c ~= code and key_names[c] == mod then
                combo[#combo + 1] = mod
                break
            end
        end
    end
    combo[#combo + 1] = name
    recent_keys[#recent_keys + 1] = table.concat(combo, " + ")
    if #recent_keys > MAX_KEYS then
        table.remove(recent_keys, 1)
    end
end)

local previous = nil

local function snapshot(w)
    if not w then
        return nil
    end
    return {
        address = w.address,
        label = describe_window(w),
        watched = has_tag(w, "cursor-watch"),
    }
end

local function find_window(address)
    for _, w in pairs(hl.get_windows() or {}) do
        if w.address == address then
            return w
        end
    end
    return nil
end

local function xy(v)
    if type(v) ~= "table" and type(v) ~= "userdata" then
        return nil
    end
    return field(v, "x") or field(v, 1), field(v, "y") or field(v, 2)
end

local function should_bounce(left, reason)
    reason = tonumber(reason) or 0
    if reason & MOUSE_REASONS == 0 or reason & DELIBERATE_REASONS ~= 0 then
        return nil
    end
    local w = find_window(left.address)
    if not w or (tonumber(field(w, "fullscreen")) or 0) == 0 or has_tag(w, "ghosted") then
        return nil
    end
    return w
end

local pending_bounce = nil

-- Deferred so the focus change that triggered it finishes first.
local function bounce(w, cursor)
    local x, y = xy(field(w, "at"))
    local width, height = xy(field(w, "size"))
    local address = w.address
    pending_bounce = hl.timer(function()
        if x and width and cursor then
            local cx = math.min(math.max(cursor.x, x + 2), x + width - 3)
            local cy = math.min(math.max(cursor.y, y + 2), y + height - 3)
            hl.dispatch(hl.dsp.cursor.move({ x = math.floor(cx), y = math.floor(cy) }))
        end
        hl.dispatch(hl.dsp.focus({ window = "address:" .. address }))
    end, { timeout = 1, type = "oneshot" })
end

previous = snapshot(hl.get_active_window())

local function on_active(w, reason)
    local current = snapshot(w)
    local left = previous
    previous = current

    if not left or not left.watched or (current and current.address == left.address) then
        return
    end

    local cursor = hl.get_cursor_pos()
    local monitor = hl.get_monitor_at_cursor()
    local where = cursor and string.format("%.0f,%.0f", cursor.x, cursor.y) or "?"
    if monitor and field(monitor, "name") then
        where = where .. " on " .. field(monitor, "name")
    end
    local keys = #recent_keys > 0 and table.concat(recent_keys, ", ") or "none"
    local cause = describe_reason(reason)
    local game = should_bounce(left, reason)
    if game then
        bounce(game, cursor)
    end

    -- Pop-up for every focus change away from a watched game, with the same
    -- details as the log line below. Off because it fired too often; the log
    -- still records every event. Uncomment to see causes as they happen.
    -- hl.notification.create({
    --     text = (game and "Bounced back to " or "Focus left ") .. left.label
    --         .. "\n→ " .. describe_window(w) .. "\nCause: " .. cause .. "\nKeys: " .. keys,
    --     timeout = 10000,
    -- })

    local f = io.open(LOG_PATH, "a")
    if f then
        f:write(string.format("%s  %s -> %s  cause=%s  cursor=%s  keys=%s%s\n",
            os.date("%Y-%m-%d %H:%M:%S"), left.label, describe_window(w), cause, where, keys,
            game and "  bounced" or ""))
        f:close()
    end
    recent_keys = {}
end

local function log_error(err)
    local f = io.open(LOG_PATH, "a")
    if f then
        f:write(os.date("%Y-%m-%d %H:%M:%S") .. "  ERROR " .. tostring(err) .. "\n")
        f:close()
    end
end

-- Errors go to the log instead of Hyprland's runtime-error pop-up.
hl.on("window.active", function(...)
    local ok, err = pcall(on_active, ...)
    if not ok then
        log_error(err)
    end
end)
