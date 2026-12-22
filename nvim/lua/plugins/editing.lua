return {
    {
        "echasnovski/mini.nvim",
        version = false,
        event = "VeryLazy",
        config = function()
            require("mini.align").setup()
            require("mini.pairs").setup()
            -- Close a quote only when the rest of the line is blank, so quoting existing text
            -- doesn't leave the closing quote next to the opening one.
            for quote, neigh_pattern in pairs({ ['"'] = "^[^\\]", ["'"] = "^[^%a\\]", ["`"] = "^[^\\]" }) do
                vim.keymap.set("i", quote, function()
                    local rest = vim.api.nvim_get_current_line():sub(vim.fn.col("."))
                    if rest:sub(1, 1) ~= quote and rest:find("%S") then
                        return quote
                    end
                    return require("mini.pairs").closeopen(quote .. quote, neigh_pattern)
                end, { expr = true, replace_keycodes = false, desc = "Pair " .. quote .. " at end of line" })
            end
            require("mini.trailspace").setup()
            require("mini.bufremove").setup()
        end,
    },
    {
        "editorconfig/editorconfig-vim",
        lazy = false,
        init = function()
            vim.g.EditorConfig_exclude_patterns = { "fugitive://.*" }
            vim.g.EditorConfig_max_line_indicator = "none"
        end,
    },
    {
        "folke/persistence.nvim",
        lazy = false,
        opts = {},
        config = function(_, opts)
            require("persistence").setup(opts)
            vim.api.nvim_create_autocmd("VimEnter", {
                group = vim.api.nvim_create_augroup("dotfiles-persistence", { clear = true }),
                nested = true,
                callback = function()
                    if vim.fn.argc(-1) == 0 then
                        require("persistence").load()
                    end
                end,
            })
        end,
    },
}
