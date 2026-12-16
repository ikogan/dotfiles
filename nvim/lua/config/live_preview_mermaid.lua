-- live-preview.nvim bundles Mermaid 11.3, which can't parse architecture
-- labels with quotes, dots or line breaks, or `align`. Until the plugin ships a
-- newer Mermaid, its URL for the bundled file is answered with a pinned
-- release kept outside the plugin, so lazy's git checkout stays clean.
local M = {}

local VERSION = "12.4.1"
local SHA256 = "9b5293fd4b93ee841010d1089147c585d2a29a7f9605070d2a0d8d3c32f90820"
local URL = "https://cdn.jsdelivr.net/npm/mermaid@" .. VERSION .. "/dist/mermaid.min.js"
local ROUTE = "/live-preview.nvim/static/mermaid/mermaid.min.js"

local function read(path)
    local file = io.open(path, "rb")
    if not file then
        return nil
    end
    local data = file:read("*a")
    file:close()
    return data
end

-- The minified bundle has no fixed version marker, so take the highest
-- quoted 11.x-99.x version string; the bundled libraries are all below 11.
local function bundled_version(path)
    local data = read(path)
    if not data then
        return nil
    end
    local best
    for text in data:gmatch('"(%d%d%.%d+%.%d+)"') do
        local version = vim.version.parse(text)
        if version and (not best or vim.version.gt(version, best)) then
            best = version
        end
    end
    return best
end

local function fetch(path)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local partial = path .. ".part"
    local result = vim.system({ "curl", "-sfL", "-o", partial, URL }):wait()
    if result.code ~= 0 then
        os.remove(partial)
        return false, "download failed: " .. URL
    end
    if vim.fn.sha256(read(partial) or "") ~= SHA256 then
        os.remove(partial)
        return false, "checksum mismatch for " .. URL
    end
    os.rename(partial, path)
    return true
end

function M.setup()
    local plugin = require("livepreview.utils").get_plugin_path()
    local bundled = bundled_version(vim.fs.joinpath(plugin, "static/mermaid/mermaid.min.js"))
    if not bundled then
        error("live-preview.nvim: can't read the bundled Mermaid version; check config/live_preview_mermaid.lua")
    end
    if vim.version.ge(bundled, VERSION) then
        error(string.format(
            "live-preview.nvim now bundles Mermaid %s (override pins %s): "
                .. "delete config/live_preview_mermaid.lua and its setup() call",
            tostring(bundled), VERSION))
    end

    local path = vim.fs.joinpath(vim.fn.stdpath("data"), "live-preview-mermaid", "mermaid-" .. VERSION .. ".min.js")
    if not vim.uv.fs_stat(path) then
        local ok, err = fetch(path)
        if not ok then
            vim.notify("live-preview Mermaid " .. VERSION .. ": " .. err .. "; using the bundled " .. tostring(bundled),
                vim.log.levels.WARN)
            return
        end
    end

    local Server = require("livepreview.server").Server
    local routes = Server.routes
    Server.routes = function(self, request_path)
        if request_path == ROUTE then
            return path
        end
        return routes(self, request_path)
    end
end

return M
