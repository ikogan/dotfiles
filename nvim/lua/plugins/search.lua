return {
    {
        "ibhagwan/fzf-lua",
        cmd = "FzfLua",
        dependencies = { "nvim-tree/nvim-web-devicons" },
        keys = {
            { "<leader>ff", "<cmd>FzfLua files<cr>", desc = "Find files" },
            { "<leader>fg", "<cmd>FzfLua live_grep<cr>", desc = "Live grep" },
            { "<leader>fb", "<cmd>FzfLua buffers<cr>", desc = "Buffers" },
            { "<leader>fr", "<cmd>FzfLua oldfiles<cr>", desc = "Recent files" },
            { "<leader>fh", "<cmd>FzfLua help_tags<cr>", desc = "Help" },
        },
    },
    {
        "folke/flash.nvim",
        event = "VeryLazy",
        opts = {},
        config = function(_, opts)
            require("flash").setup(opts)
            -- molokai links FlashLabel and FlashMatch to the same Search colour, so labels vanish into matches.
            local function label_colour()
                vim.api.nvim_set_hl(0, "FlashLabel", { fg = "#000000", bg = "#F92672", bold = true })
            end
            label_colour()
            vim.api.nvim_create_autocmd("ColorScheme", {
                group = vim.api.nvim_create_augroup("dotfiles-flash-label", { clear = true }),
                callback = label_colour,
            })
        end,
        keys = {
            {
                "s",
                function()
                    require("flash").jump()
                end,
                mode = { "n", "x", "o" },
                desc = "Flash jump",
            },
        },
    },
}
