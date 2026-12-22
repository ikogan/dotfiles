-- Helpers for HL.Window userdata, shared by the window scripts. Reading a
-- field Hyprland doesn't expose raises an error, so every read goes through
-- field().
local M = {}

function M.field(obj, key)
    local ok, value = pcall(function() return obj[key] end)
    if ok then
        return value
    end
    return nil
end

function M.has_tag(w, wanted)
    local tags = M.field(w, "tags") or {}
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

function M.set_tag(w, tag, on)
    hl.dispatch(hl.dsp.window.tag({ tag = (on and "+" or "-") .. tag, window = "address:" .. w.address }))
end

function M.workspace_of(w)
    local ws = M.field(w, "workspace")
    if ws == nil then
        return nil
    end
    return M.field(ws, "id")
end

function M.find(address)
    for _, w in pairs(hl.get_windows() or {}) do
        if w.address == address then
            return w
        end
    end
    return nil
end

function M.geometry(w)
    local ok, x, y, width, height = pcall(function() return w.at.x, w.at.y, w.size.x, w.size.y end)
    if ok and type(x) == "number" and type(y) == "number" and type(width) == "number" and type(height) == "number" then
        return x, y, width, height
    end
    return nil
end

function M.contains(w, px, py)
    local x, y, width, height = M.geometry(w)
    return x ~= nil and px >= x and px <= x + width and py >= y and py <= y + height
end

return M
