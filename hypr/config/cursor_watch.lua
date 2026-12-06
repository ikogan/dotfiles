local M = {}

-- A watched fullscreen window dims once it loses focus. With
-- input:follow_mouse = 1 that happens as soon as the cursor leaves it.
-- Fullscreen windows only use the third (fullscreen) opacity value, never the
-- inactive one, so focus is tracked with the cursor-away tag instead.
-- Loaded before window_ignore so its blur opacity still wins.
hl.window_rule({
    name = "cursor-watch",
    match = { fullscreen = true, tag = "cursor-away" },
    opacity = "1.0 override 1.0 override 0.6 override",
})

-- Lua patterns matched against the window class. Windows that report the
-- "game" content type are watched as well.
local watched_classes = {
    "^steam_app",
    "^gamescope$",
    "^GeForceNOW$",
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

local function is_game(w)
    if field(w, "content_type") == "game" then
        return true
    end
    local class = field(w, "class") or ""
    for _, pattern in ipairs(watched_classes) do
        if class:match(pattern) then
            return true
        end
    end
    return false
end

local function set_tag(w, tag, on)
    hl.dispatch(hl.dsp.window.tag({ tag = (on and "+" or "-") .. tag, window = "address:" .. w.address }))
end

-- cursor-free records an opt-out, so a game the user switched off isn't
-- tagged again when its class changes or the config reloads.
local function auto_tag(w)
    if w and is_game(w) and not has_tag(w, "cursor-watch") and not has_tag(w, "cursor-free") then
        set_tag(w, "cursor-watch", true)
    end
end

local function refresh_away()
    local active = hl.get_active_window()
    local active_addr = active and active.address
    local windows = hl.get_windows()
    if type(windows) ~= "table" then
        return
    end
    for _, w in pairs(windows) do
        local away = has_tag(w, "cursor-watch") and w.address ~= active_addr
        if away ~= has_tag(w, "cursor-away") then
            set_tag(w, "cursor-away", away)
        end
    end
end

hl.on("window.open", auto_tag)
hl.on("window.class", auto_tag)
hl.on("window.active", refresh_away)

local windows = hl.get_windows()
if type(windows) == "table" then
    for _, w in pairs(windows) do
        auto_tag(w)
    end
end
refresh_away()

function M.toggle()
    local w = hl.get_active_window()
    if not w then
        return
    end

    local watched = not has_tag(w, "cursor-watch")
    set_tag(w, "cursor-watch", watched)
    set_tag(w, "cursor-free", not watched and is_game(w))
    refresh_away()
    hl.notification.create({
        text = watched and "Cursor watch on" or "Cursor watch off",
        timeout = 1500,
    })
end

return M
