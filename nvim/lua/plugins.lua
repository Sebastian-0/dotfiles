-- NOTE: Regarding plugins:
-- - The 'keys' lazy loading option does not work for vimscript plugins
-- - Setting 'config = true' does not work for vimscript plugins since the default config 
--   can't find and load vimscript plugins
-- - Either 'config = true', 'opts = {}' or 'config = function() ... end' are required if
--   the plugin requires 'setup()' to be called (for registering commands, etc...). I think
--   this is true but I'm not sure, sometimes it still works evern without these calls...
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
    local out = vim.fn.system({
        "git",
        "clone",
        "--filter=blob:none",
        "https://github.com/folke/lazy.nvim.git",
        "--branch=stable", -- latest stable release
        lazypath
    })
    if vim.v.shell_error ~= 0 then
        vim.api.nvim_echo({
            {"Failed to clone lazy.nvim:\n", "ErrorMsg"},
            {out, "WarningMsg"},
            {"\nPress any key to exit..."}
        }, true, {})
        vim.fn.getchar()
        os.exit(1)
    end
end
vim.opt.rtp:prepend(lazypath)

local function catppuccin_opts()
    local ok, theme = pcall(dofile, vim.fn.expand("~/.config/theme/nvim.lua"))
    if not ok then
        theme = {}
    end
    return {
        flavour = theme.flavour,
        color_overrides = {all = theme.colors},
        integrations = {
            telescope = {
                enabled = true
                -- style = "nvchad"
            }
        }
        -- custom_highlights = function(colors)
        --     return {
        --         CursorColumn = { bg = colors.surface0 }
        --     }
        -- end
    }
end

-- Load plugins
require("lazy").setup({
    {"folke/lazy.nvim", commit = "306a055"}, -- main @ 2025-12-17 (after v11.17.5)
    {
        'nvim-telescope/telescope.nvim',
        -- version = '0.1.x',
        commit = '1e1bab7', -- master @ 2026-11-08 (after v0.2.2)
        dependencies = {
            {'nvim-lua/plenary.nvim', commit = '74b06c6'}, -- master @ 2026-04-10 (after v0.1.4)
            {"nvim-telescope/telescope-live-grep-args.nvim", commit = "53e9df5"} -- master @ 2026-04-08
        },
        config = function()
            local builtin = require('telescope.builtin')
            local previewers = require("telescope.previewers")

            -- File search keymaps
            vim.keymap.set('n', '<leader>ff', builtin.find_files, {desc = "Search files"})
            vim.keymap.set('n', '<leader>fF', function()
                builtin.find_files({no_ignore = true})
            end, {desc = "Search files (include ignored)"})
            vim.keymap.set("n", "<leader>fg", require('telescope').extensions.live_grep_args.live_grep_args,
                           {desc = "Search fuzzy"})
            vim.keymap.set("n", "<leader>fG", function()
                require('telescope').extensions.live_grep_args.live_grep_args({additional_args = {'--no-ignore'}})
            end, {desc = "Search fuzzy (include ignored)"})
            vim.keymap.set('n', '<leader>fb', builtin.buffers, {desc = "Search buffers"})

            -- LSP keymaps
            vim.keymap.set("n", "grr", builtin.lsp_references, {desc = "LSP references"})
            vim.keymap.set("n", "gD", builtin.lsp_type_definitions, {desc = "LSP type definitions"})
            vim.keymap.set("n", "gd", builtin.lsp_definitions, {desc = "LSP definitions"})
            vim.keymap.set("n", "gh", builtin.lsp_incoming_calls, {desc = "LSP incoming calls"})
            vim.keymap.set("n", "gO", builtin.lsp_document_symbols, {desc = "LSP symbols"})
            vim.keymap.set("n", "<leader>gl", function()
                builtin.diagnostics({bufnr = 0})
            end, {desc = "Diagnostics all"})
            vim.keymap.set("n", "<leader>k", function()
                builtin.lsp_definitions({jump_type = "never", layout_strategy = 'vertical'})
            end, {desc = "Documentation hover"})

            -- Git keymaps
            local git_bcommits_with_header = function(opts)
                opts = opts or {}

                -- Also include the commit header with Author, timestamp, etc...
                opts.previewer = previewers.new_termopen_previewer({
                    get_command = function(entry)
                        return {
                            "git",
                            "--no-pager",
                            "show",
                            "--color=always",
                            "--pretty=format:%C(yellow)%h%Creset  %C(cyan)%an%Creset  %C(green)%ad%Creset%n%n%C(white)%s%Creset%n%n",
                            "--date=local",
                            entry.value,
                            "--",
                            entry.current_file
                        }
                    end
                })

                builtin.git_bcommits(opts)
            end

            vim.keymap.set("n", "<leader>gs", builtin.git_stash, {desc = "Git stash view"})
            vim.keymap.set("n", "<leader>gb", builtin.git_branches, {desc = "Git branches view"})
            vim.keymap.set("n", "<leader>gh", git_bcommits_with_header, {desc = "Git history"})

            -- Misc
            vim.keymap.set('n', '<leader>fh', builtin.help_tags, {desc = "Search help files"})
            vim.keymap.set('n', '<leader>fr', builtin.resume, {desc = "Resume search"})

            local prompt_toggle = function(option)
                local action_state = require("telescope.actions.state")
                return function(prompt_bufnr)
                    local picker = action_state.get_current_picker(prompt_bufnr)
                    local prompt = picker:_get_prompt()
                    prompt = vim.trim(prompt)

                    if prompt:find("\"") == nil and prompt:find("'") == nil then
                        local helpers = require("telescope-live-grep-args.helpers")
                        prompt = helpers.quote(prompt, {quote_char = "\""})
                    end

                    local idx = prompt:find(option, 1, true)
                    if idx then
                        prompt = prompt:sub(1, idx - 1) .. prompt:sub(idx + option:len())
                    else
                        prompt = prompt .. " " .. option
                    end

                    picker:set_prompt(vim.trim(prompt))
                end
            end

            local telescope = require('telescope')
            local lga_actions = require("telescope-live-grep-args.actions")
            telescope.setup {
                pickers = {
                    find_files = {
                        hidden = true,
                        find_command = {"rg", "--files", "--color", "never", "--glob", "!**/.git/*"},
                        mappings = {i = {["<C-Space>"] = require('telescope.actions').to_fuzzy_refine}}
                    },
                    live_grep = { -- Currently not used because we use live_grep_args
                        glob_pattern = {"!**/.git/*", "!*.lock"},
                        additional_args = {"--hidden"},
                        mappings = {i = {["<C-Space>"] = require('telescope.actions').to_fuzzy_refine}}
                    }
                },
                extensions = {
                    live_grep_args = {
                        mappings = {
                            i = {
                                ["<C-a>"] = lga_actions.quote_prompt(),
                                ["<C-h>"] = prompt_toggle("--no-hidden"),
                                ["<C-i>"] = prompt_toggle("--no-ignore"),
                                ["<C-Space>"] = require('telescope.actions').to_fuzzy_refine
                            }
                        },
                        additional_args = {"--hidden", "--glob", "!**/.git/*", "--glob", "!*.lock"}
                    }
                }
            }
            telescope.load_extension("live_grep_args")
        end
    },
    {
        "nvim-treesitter/nvim-treesitter",
        branch = "main",
        commit = "52773f0", -- main @ 2026-11-21
        lazy = false,
        build = ":TSUpdate",
        config = function()
            require("nvim-treesitter").install({
                "bash",
                "c",
                "c_sharp",
                "cmake",
                "cpp",
                "cuda",
                "dockerfile",
                "glsl",
                "http",
                "java",
                "javascript",
                "jinja",
                "just",
                "lua",
                "python",
                "rust",
                "tsx",
                "typescript",
                "vim",
                "yaml",
                "zig"
            })

            vim.api.nvim_create_autocmd("FileType", {
                group = vim.api.nvim_create_augroup("TreesitterStart", {clear = true}),
                callback = function(args)
                    local lang = vim.treesitter.language.get_lang(args.match)
                    if not lang or not vim.treesitter.language.add(lang) then
                        return
                    end
                    vim.treesitter.start(args.buf, lang)
                    -- Python regex highlight is a fix for https://github.com/nvim-treesitter/nvim-treesitter/discussions/1951
                    if vim.bo[args.buf].filetype == "python" then
                        vim.bo[args.buf].syntax = "on"
                    end
                    -- vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
                end
            })
        end
    },
    {
        "catppuccin/nvim",
        commit = "605b460", -- v2.0.0
        name = "catppuccin",
        priority = 1000,
        opts = catppuccin_opts
    },
    {
        'nvim-lualine/lualine.nvim',
        commit = '221ce6b', -- master @ 2026-05-31
        dependencies = {{'nvim-tree/nvim-web-devicons', commit = '0dc0cfb'}}, -- master @ 2026-11-06
        opts = {
            options = {theme = "catppuccin-nvim"},
            sections = {
                lualine_a = {'mode'},
                lualine_b = {'diff', 'diagnostics'},
                lualine_c = {'filename'},
                lualine_x = {'os.date("%d %b %H:%M")', 'encoding', 'fileformat', {'filetype', icon_only = true}},
                lualine_y = {'progress'},
                lualine_z = {'location'}
            }
        }
    },
    {"kylechui/nvim-surround", commit = "2e93e15", event = "VeryLazy", opts = {}}, -- v4.0.5
    {
        "nvim-neo-tree/neo-tree.nvim",
        branch = "v3.x",
        commit = "1a14083", -- v3.x @ 2026-09-01
        dependencies = {
            {'nvim-lua/plenary.nvim', commit = '74b06c6'}, -- master @ 2026-04-10 (after v0.1.4)
            {'nvim-tree/nvim-web-devicons', commit = '0dc0cfb'}, -- master @ 2026-11-06
            {"MunifTanjim/nui.nvim", commit = 'f535005'} -- 0.4.0
        },
        lazy = false,
        opts = {
            window = {position = "current", mappings = {["l"] = "open"}},
            filesystem = {hijack_netrw_behavior = "open_default"},
            event_handlers = {
                {
                    event = "neo_tree_buffer_enter",
                    handler = function(_)
                        vim.opt.relativenumber = true
                        vim.opt.number = true
                    end
                }
            }
        },
        init = function()
            vim.api.nvim_create_user_command("Ex", "Neotree", {}) -- Unclear why this is needed... I thought the hijack setting should deal with this...
        end
    },
    {
        "lewis6991/gitsigns.nvim",
        commit = "a462f41", -- v2.1.0
        opts = {
            current_line_blame = true,
            current_line_blame_opts = {delay = 500},
            on_attach = function(_)
                local gs = package.loaded.gitsigns
                vim.keymap.set('n', '<leader>gd', gs.preview_hunk_inline, {desc = "Git diff line"})
                vim.keymap.set('n', '<leader>gD', gs.diffthis, {desc = "Git diff all"})
                vim.keymap.set('n', '<leader>gw', gs.toggle_word_diff, {desc = "Git diff highlight"})
                vim.keymap.set('n', '<leader>gn', function()
                    gs.nav_hunk('next')
                end, {desc = "Git hunk next"})
                vim.keymap.set('n', '<leader>gN', function()
                    gs.nav_hunk('prev')
                end, {desc = "Git hunk previous"})
                vim.keymap.set('n', '<leader>gr', gs.reset_hunk, {desc = "Git hunk reset"})
            end
        }
    },
    {
        "rhysd/git-messenger.vim",
        commit = 'fd12445', -- master @ 2025-05-30
        event = "VeryLazy",
        init = function()
            vim.g.git_messenger_no_default_mappings = true
            vim.g.git_messenger_always_into_popup = true
            vim.keymap.set('n', '<leader>gH', ':GitMessenger<CR>', {desc = "Git history line"})
        end
    },
    {
        "mbbill/undotree",
        commit = '6fa6b57', -- master @ 2026-03-07
        event = "VeryLazy",
        init = function()
            vim.keymap.set('n', '<leader>u', vim.cmd.UndotreeToggle, {desc = "Undotree toggle"})
            vim.g.undotree_SetFocusWhenToggle = true
        end
    },
    {"folke/lazydev.nvim", commit = "ff2cbcb", ft = "lua", opts = {}}, -- main @ 2026-03-14 (after v1.10.0)
    {
        'mason-org/mason.nvim',
        commit = '2a6940a', -- v2.3.1
        dependencies = {{'WhoIsSethDaniel/mason-tool-installer.nvim', commit = '443f1ef'}}, -- main @ 2026-01-22
        config = function()
            require('mason').setup({})
            require('mason-tool-installer').setup {
                -- NOTE: These must be configured and enabled in lsp.lua
                ensure_installed = {
                    'bash-language-server',
                    'clangd',
                    'cmake-language-server',
                    'dockerfile-language-server',
                    'glslls',
                    'html-lsp',
                    'jdtls',
                    'lua-language-server',
                    'python-lsp-server',
                    'rust-analyzer',
                    'starpls',
                    'typescript-language-server',
                    'zls'
                }
            }
        end
    },
    {'neovim/nvim-lspconfig', commit = '4648fd8', lazy = false}, -- v2.13.0
    {
        'hrsh7th/nvim-cmp',
        commit = 'fe29aba', -- main @ 2026-11-05
        dependencies = {
            {'hrsh7th/cmp-path', commit = 'c642487'}, -- main @ 2025-07-30
            {'hrsh7th/cmp-nvim-lsp', commit = 'cd4ee08'}, -- main @ 2026-11-05
            {'saadparwaiz1/cmp_luasnip', commit = '98d9cb5'}, -- master @ 2024-11-04
            {'L3MON4D3/LuaSnip', commit = '642b0c5'} -- v2.5.0
        },
        event = "VeryLazy",
        config = function()
            local has_words_before = function()
                unpack = unpack or table.unpack
                local line, col = unpack(vim.api.nvim_win_get_cursor(0))
                return col ~= 0 and vim.api.nvim_buf_get_lines(0, line - 1, line, true)[1]:sub(col, col):match("%s") ==
                           nil
            end
            local luasnip = require('luasnip')
            local cmp = require('cmp')
            local compare = require('cmp.config.compare')
            cmp.setup({
                sources = cmp.config.sources({{name = "nvim_lsp"}, {name = "luasnip"}, {name = 'path'}}),
                mapping = cmp.mapping.preset.insert({
                    ["<Tab>"] = cmp.mapping(function(fallback)
                        if cmp.visible() then
                            cmp.select_next_item()
                            -- You could replace the expand_or_jumpable() calls with expand_or_locally_jumpable()
                            -- they way you will only jump inside the snippet region
                        elseif luasnip.expand_or_jumpable() then
                            luasnip.expand_or_jump()
                        elseif has_words_before() then
                            cmp.complete()
                        else
                            fallback()
                        end
                    end, {"i", "s"}),
                    ["<S-Tab>"] = cmp.mapping(function(fallback)
                        if cmp.visible() then
                            cmp.select_prev_item()
                        elseif luasnip.jumpable(-1) then
                            luasnip.jump(-1)
                        else
                            fallback()
                        end
                    end, {"i", "s"}),
                    ['<CR>'] = cmp.mapping.confirm({select = true}),
                    ['<C-Space>'] = cmp.mapping.complete(),
                    ['<C-d>'] = cmp.mapping.scroll_docs(4),
                    ['<C-u>'] = cmp.mapping.scroll_docs(-4)
                }),
                snippet = { -- I don't know when this is useful...
                    expand = function(args)
                        require('luasnip').lsp_expand(args.body)
                    end
                },
                -- NOTE: Use default sorting, but remove 'locality' to improve performance on files with very long lines.
                -- nvim-cmp fixed this in da88697 (#2187), so 'locality' could probably be put back.
                -- The sorting config block is copied from:
                -- https://github.com/hrsh7th/nvim-cmp/blob/d97d85e01339f01b842e6ec1502f639b080cb0fc/lua/cmp/config/default.lua#L67
                sorting = {
                    priority_weight = 2,
                    comparators = {
                        compare.offset,
                        compare.exact,
                        -- compare.scopes, -- Removed in the default settings
                        compare.score,
                        compare.recently_used,
                        -- compare.locality, -- Removed due to above reason
                        compare.kind,
                        compare.sort_text,
                        compare.length,
                        compare.order
                    }
                }
            })

            require("luasnip.loaders.from_lua").load({paths = "./lua/snippets"})
        end
    },
    {
        "saecki/live-rename.nvim",
        commit = "205bdde", -- main @ 2026-06-01
        keys = {{"grn", ":lua require('live-rename').rename()<CR>", desc = "LSP rename"}}
    },
    {"rest-nvim/rest.nvim", commit = "714d551", ft = "http"}, -- main @ 2025-12-12 (after v3.13.0)
    {
        'rmagatti/auto-session',
        commit = '02a5588', -- main @ 2026-09-08
        lazy = false,
        opts = {args_allow_single_directory = false, close_unsupported_windows = false}
    },
    {
        "karb94/neoscroll.nvim",
        commit = 'c8d2997', -- master @ 2025-12-31
        opts = {stop_eof = false, easing_function = "quadratic"},
        event = "VeryLazy"
    },
    {"lambdalisue/suda.vim", commit = "c492741", cmd = {"SudaWrite", "SudaRead"}}, -- master @ 2025-10-29 (after v1.2.4)
    {"Vimjas/vim-python-pep8-indent", commit = '60ba5e1', ft = "python"}, -- master @ 2020-03-20
    {"lukas-reineke/indent-blankline.nvim", commit = "f1e186e", main = "ibl", opts = {}}, -- v3.10.1
    {
        "jupyter-vim/jupyter-vim",
        commit = "91eef96", -- master @ 2024-06-27
        -- NOTE: File type needs to be set here to make sure the plugin is loaded early,
        -- because vimscript plugins cannot be loaded on keybinds
        ft = "python",
        keys = {
            {ft = "python", '<leader>jrc', ":JupyterSendCell<CR>", desc = "Jupyter run cell"},
            {ft = "python", '<leader>jrf', ":JupyterRunFile<CR>", desc = "Jupyter run file"},
            {ft = "python", '<leader>jb', ":PythonSetBreak<CR>", desc = "Jupyter set python breakpoint"},
            {
                ft = "python",
                '<leader>jrfv',
                ":JupyterRunFile %:p --verbose --plot <CR>",
                desc = "Jupyter run file (verbose)"
            },
            {ft = "python", '<leader>jcd', ":JupyterCd %:p:h<CR>", desc = "Jupyter cd to buffer"},
            {ft = "python", '<leader>jcc', ":JupyterConnect<CR>", desc = "Jupyter connect"}
        }
    },
    {
        "catgoose/nvim-colorizer.lua",
        commit = "72a05f6", -- master @ 2026-07-14
        event = "VeryLazy",
        config = function()
            require("colorizer").setup()
        end
    },
    {
        "vds2212/vim-remotions",
        commit = "6b5b9a8", -- main @ 2026-05-15 (after v2.03)
        event = {"BufRead", "BufWinEnter", "BufNewFile"},
        config = function()
            local motions = {
                line = {backward = "k", forward = "j", repeat_if_count = 1, repeat_count = 1},
                char = {backward = "h", forward = "l", repeat_if_count = 1, repeat_count = 1},
                word = {backward = "b", forward = "w", repeat_if_count = 1, repeat_count = 1},
                fullword = {backward = "B", forward = "W", repeat_if_count = 1, repeat_count = 1},
                wordend = {backward = "ge", forward = "e", repeat_if_count = 1, repeat_count = 1},
                vsplit = {backward = "<C-w><", forward = "<C-w>>", repeat_count = 1},
                hsplit = {backward = "<C-w>-", forward = "<C-w>+", repeat_count = 1},
                diagnostic = {backward = "[d", forward = "]d"}
            }
            vim.g.remotions_motions = motions
        end
    },
    {
        "nvim-contrib/nvim-coverage",
        commit = "b5c91d9", -- main @ 2026-04-22 (after v0.7.2)
        opts = {
            auto_reload = {enabled = true},
            file = {".cache/coverage/lcov.info", "lcov.info", "kcov-output/lcov.info"}
        },
        keys = {
            {"<leader>cl", ":CoverageLoad<CR>", desc = "Code coverage load"},
            {"<leader>ct", ":CoverageSigns toggle<CR>", desc = "Code coverage toggle"},
            {"<leader>cs", ":CoverageReport<CR>", desc = "Code coverage summary"},
            {"<leader>ch", ":CoverageHeatmap<CR>", desc = "Code coverage heatmap"}
        }
    },
    {
        "folke/which-key.nvim",
        commit = "3aab214", -- main @ 2025-10-28 (after v3.17.0)
        event = "VeryLazy",
        opts = {preset = "helix", icons = {rules = {{pattern = "lsp", icon = " ", color = "azure"}}}},
        keys = {
            {
                "<leader>?",
                function()
                    require("which-key").show({global = false})
                end,
                desc = "Buffer Local Keymaps (which-key)"
            }
        }
    },
    {
        "https://codeberg.org/andyg/leap.nvim",
        commit = "5af48b7", -- main @ 2026-11-19
        keys = {{"<leader>s", "<Plug>(leap)", desc = "Leap.nvim"}}
    }
})

-- Enable theme
vim.cmd.colorscheme "catppuccin-nvim"

vim.api.nvim_create_user_command("ThemeReload", function()
    require("catppuccin").setup(catppuccin_opts())
    vim.cmd.colorscheme "catppuccin-nvim"
end, {})
