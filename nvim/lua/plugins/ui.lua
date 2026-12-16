return {
    {
        "tomasr/molokai",
        lazy = false,
        priority = 1000,
        config = function()
            vim.cmd.colorscheme("molokai")
        end,
    },
    { "nvim-tree/nvim-web-devicons", lazy = true },
    {
        "nvim-lualine/lualine.nvim",
        event = "VeryLazy",
        dependencies = { "nvim-tree/nvim-web-devicons" },
        opts = {
            options = { theme = "molokai", globalstatus = true },
        },
    },
    {
        "akinsho/bufferline.nvim",
        version = "*",
        event = "VeryLazy",
        dependencies = { "nvim-tree/nvim-web-devicons" },
        opts = {
            options = {
                mode = "buffer",
                close_command = function(buf)
                    require("mini.bufremove").delete(buf, false)
                end,
                right_mouse_command = function(buf)
                    require("mini.bufremove").delete(buf, false)
                end,
                separator_style = "thin",
                offsets = {
                    { filetype = "neo-tree", text = "Files", highlight = "Directory", text_align = "left" },
                },
            },
        },
    },
    {
        "nvim-neo-tree/neo-tree.nvim",
        branch = "v3.x",
        lazy = false,
        dependencies = {
            "nvim-lua/plenary.nvim",
            "MunifTanjim/nui.nvim",
            "nvim-tree/nvim-web-devicons",
        },
        keys = {
            { "<leader>n", "<cmd>Neotree toggle<cr>", desc = "File tree" },
        },
        opts = {
            filesystem = {
                follow_current_file = { enabled = true },
                use_libuv_file_watcher = true,
                hijack_netrw_behavior = "disabled",
                filtered_items = { visible = true },
            },
        },
        config = function(_, opts)
            require("neo-tree").setup(opts)

            local min_columns = 120

            local function tree_open()
                for _, win in ipairs(vim.api.nvim_list_wins()) do
                    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "neo-tree" then
                        return true
                    end
                end
                return false
            end

            local function sync_tree()
                local wide = vim.o.columns >= min_columns
                if wide and not tree_open() then
                    vim.cmd("Neotree show")
                elseif not wide and tree_open() then
                    vim.cmd("Neotree close")
                end
            end

            local function open_directory_argument()
                if vim.fn.argc() ~= 1 then
                    return nil
                end
                local dir = vim.fn.fnamemodify(vim.fn.argv(0), ":p")
                if vim.fn.isdirectory(dir) ~= 1 then
                    return nil
                end
                local placeholder = vim.api.nvim_get_current_buf()
                if vim.fn.isdirectory(vim.api.nvim_buf_get_name(placeholder)) ~= 1 then
                    return nil
                end
                vim.cmd.cd(vim.fn.fnameescape(dir))
                return placeholder
            end

            local group = vim.api.nvim_create_augroup("dotfiles-tree-width", { clear = true })
            vim.api.nvim_create_autocmd("VimEnter", {
                group = group,
                callback = function()
                    local placeholder = open_directory_argument()
                    sync_tree()
                    if placeholder and vim.api.nvim_buf_is_valid(placeholder) then
                        pcall(vim.api.nvim_buf_delete, placeholder, { force = true })
                    end
                end,
            })
            vim.api.nvim_create_autocmd("VimResized", {
                group = group,
                callback = sync_tree,
            })
            vim.api.nvim_create_autocmd("QuitPre", {
                group = group,
                callback = function()
                    local current = vim.api.nvim_get_current_win()
                    local others = vim.tbl_filter(function(win)
                        return win ~= current
                    end, vim.api.nvim_list_wins())
                    local has_editor = vim.iter(others):any(function(win)
                        return vim.bo[vim.api.nvim_win_get_buf(win)].filetype ~= "neo-tree"
                    end)
                    if not has_editor then
                        for _, win in ipairs(others) do
                            pcall(vim.api.nvim_win_close, win, true)
                        end
                    end
                end,
            })
        end,
    },
    {
        "folke/which-key.nvim",
        event = "VeryLazy",
        opts = {
            spec = {
                { "<leader>f", group = "find" },
                { "<leader>g", group = "git" },
                { "<leader>d", group = "diagnostics" },
                { "<leader>c", group = "code" },
                { "<leader>m", group = "markdown" },
            },
        },
    },
    {
        "lukas-reineke/indent-blankline.nvim",
        main = "ibl",
        event = "BufReadPost",
        opts = {},
        keys = {
            { "<leader>ig", "<cmd>IBLToggle<cr>", desc = "Toggle indent guides" },
        },
    },
    {
        "HiPhish/rainbow-delimiters.nvim",
        event = "BufReadPost",
    },
    {
        "brianhuster/live-preview.nvim",
        cmd = "LivePreview",
        dependencies = { "ibhagwan/fzf-lua" },
        keys = function()
            local function preview_in(browser)
                return function()
                    require("livepreview.config").set({ browser = browser })
                    vim.cmd("LivePreview start")
                end
            end
            local zen = "zen-browser --new-window"
            local edge = "flatpak run com.microsoft.Edge --new-window"
            return {
                { "<leader>mp", preview_in(zen), desc = "Preview in Zen (personal)" },
                { "<leader>mw", preview_in(edge), desc = "Preview in Edge (work)" },
                { "<leader>mq", "<cmd>LivePreview close<cr>", desc = "Stop browser preview" },
            }
        end,
        config = function()
            require("livepreview.config").set({ picker = "fzf-lua" })
            require("config.live_preview_mermaid").setup()
        end,
    },
}
