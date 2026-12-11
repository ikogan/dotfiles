local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"

if not vim.uv.fs_stat(lazypath) then
    local out = vim.fn.system({
        "git",
        "clone",
        "--filter=blob:none",
        "--branch=stable",
        "https://github.com/folke/lazy.nvim.git",
        lazypath,
    })
    if vim.v.shell_error ~= 0 then
        error("Failed to clone lazy.nvim:\n" .. out)
    end
end

vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
    spec = { { import = "plugins" } },
    install = { missing = false, colorscheme = { "molokai" } },
    checker = { enabled = false },
    change_detection = { notify = false },
})

local in_container = vim.fn.filereadable("/.dockerenv") == 1
local stamp = vim.fn.stdpath("state") .. "/lazy-auto-update"
local interval = 24 * 60 * 60

local function update_due()
    local stat = vim.uv.fs_stat(stamp)
    return not stat or os.time() - stat.mtime.sec >= interval
end

local function auto_update()
    local fd = io.open(stamp, "w")
    if fd then
        fd:close()
    end
    local config = require("lazy.core.config")
    require("lazy").update({ show = false }):wait(function()
        local names = {}
        for name, plugin in pairs(config.plugins) do
            local updated = plugin._.updated
            if updated and updated.from ~= updated.to then
                table.insert(names, name)
            end
        end
        if #names > 0 then
            table.sort(names)
            vim.notify("Updated " .. table.concat(names, ", "), vim.log.levels.INFO, { title = "lazy.nvim" })
        end
    end)
end

if not in_container then
    vim.api.nvim_create_autocmd("VimEnter", {
        once = true,
        callback = function()
            if #vim.api.nvim_list_uis() == 0 then
                return
            end

            local missing = false
            for _, plugin in pairs(require("lazy.core.config").plugins) do
                if not plugin._.installed then
                    missing = true
                    break
                end
            end

            if missing then
                require("lazy").install({ show = false }):wait(function()
                    if update_due() then
                        auto_update()
                    end
                end)
            elseif update_due() then
                auto_update()
            end
        end,
    })
end
