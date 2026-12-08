-- I want to keep all of the key bindings in one file so that it is easy to see
-- what is being used and ensure nothing being overwritten by accident.

local U = require("alex.utils")

local n, i, v, t = "n", "i", "v", "t"
local ex_t = { n, i, v }
local n_i = { n, i }
local n_v = { n, v }

local keymap = vim.keymap.set
local default_settings = { noremap = true, silent = true }
local allow_remap = { noremap = false, silent = true }
local default_expr = { noremap = true, expr = true }

local M = {}

local function save_file()
    if U.current_buffer_name() == "" then
        return
    end
    if not U.current_buffer_modified() then
        return
    end
    vim.cmd("w!")
end

local function delete_buffer()
    vim.cmd([[:bdelete]])
end

local function toggle_oil()
    if U.current_buffer_filetype() == "oil" then
        pcall(vim.api.nvim_command, "b#")
    else
        vim.cmd("Oil")
    end
end

function M.init()
    M.native()
    M.editing()
    M.lsp()
    M.pack()
end

function M.lsp()
    keymap(n, "RR", function()
        pcall(vim.lsp.buf.rename)
    end, default_settings)
    keymap(n, "gh", function()
        pcall(vim.lsp.buf.hover)
    end, default_settings)
    keymap(n_i, "<C-\\>", function()
        pcall(vim.lsp.buf.signature_help, { anchor_bias = "above" })
    end, default_settings)
    keymap(n_v, "ca", function()
        pcall(vim.lsp.buf.code_action)
    end, default_settings)
end

function M.lang()
    keymap(n, "ge", function()
        require("lang").open_diagnostics_float()
    end, default_settings)
    keymap(n, "[d", function()
        require("lang").prev_diagnostic()
    end, default_settings)
    keymap(n, "]d", function()
        require("lang").next_diagnostic()
    end, default_settings)
    keymap(n, "[D", function()
        require("lang").prev_error()
    end, default_settings)
    keymap(n, "]D", function()
        require("lang").next_error()
    end, default_settings)
    keymap(n, "<leader>d", function()
        require("lang").toggle_virtual_diagnostics()
    end, default_settings)
    keymap(n, "<leader>f", function()
        require("lang").toggle_format_on_save()
    end, default_settings)
end

function M.pack()
    keymap(n, "<leader>l", function()
        vim.pack.update()
    end, default_settings)
    keymap(n, "<leader>p", "<Cmd>Pack<CR>", default_settings)
end

function M.tmux()
    local tmux = require("tmux")
    for _, direction in ipairs({ "h", "j", "k", "l" }) do
        keymap(n, "<C-" .. direction .. ">", function()
            tmux.navigate(direction)
        end, default_settings)
        keymap(t, "<C-" .. direction .. ">", function()
            vim.cmd.stopinsert()
            tmux.navigate(direction)
        end, default_settings)
        keymap(n, "<A-" .. direction .. ">", function()
            tmux.resize(direction)
        end, default_settings)
    end
end

function M.no_neck_pain()
    keymap(n, "<leader>n", require("alex.plugins.no-neck-pain").toggle, default_settings)
end

function M.native()
    -- Windows
    keymap(n, "<C-w><C-c>", "<Cmd>wincmd c<CR>", default_settings)
    keymap(t, "<C-w><C-c>", "<Cmd>wincmd c<CR>", default_settings)

    -- Misc
    keymap(n, "<leader>b", function()
        require("alex.native.git").show_line_commit()
    end, default_settings)
    keymap(n, "<leader>i", "<Cmd>Inspect<CR>", default_settings)
    keymap(n, "<Esc>", "<Cmd>noh<CR>", allow_remap)
    keymap(n_v, "<C-e>", "j<C-e>", default_settings)
    keymap(n_v, "<C-y>", "k<C-y>", default_settings)
    keymap(n, "K", "<nop>", default_settings)
    keymap("c", "<BS>", function()
        return vim.fn.getcmdline() == "" and "" or "<BS>"
    end, default_expr)
    keymap("c", "<C-h>", function()
        return vim.fn.getcmdline() == "" and "" or "<C-h>"
    end, default_expr)
    keymap(n, "gm", "<Cmd>vertical Man<CR>", default_settings)
    keymap(n, "<leader>r", function()
        require("alex.native.statuscolumn").toggle_relative()
        require("statusline").refresh()
    end, default_settings)

    -- Buffers
    keymap(n, "Q", function()
        delete_buffer()
    end, default_settings)

    keymap(n, "Y", [[<Cmd>let @+ = expand("%") . ":" . line(".")<CR>]])
    keymap(v, "Y", [[:<C-u>let @+ = expand("%") . ":" . line("'<") . "-" . line("'>")<CR>]])

    -- Quickfix.
    keymap(n, "}", "<Cmd>cnext<CR>zz_", default_settings)
    keymap(n, "{", "<Cmd>cprevious<CR>zz_", default_settings)

    -- HACK: Don't copy selected region back into registers.
    vim.keymap.set(v, "p", '"_dP', default_settings)
    vim.keymap.set(v, "P", '"_dP', default_settings)
end

function M.oil()
    keymap(n, "<leader>e", function()
        toggle_oil()
    end)
    require("oil").setup({
        keymaps = {
            ["<CR>"] = "actions.select",
            ["-"] = "actions.parent",
        },
        use_default_keymaps = false,
    })
end

function M.editing()
    keymap(i, "<Esc>", "<Esc>`^", default_settings)
    keymap(ex_t, "<C-s>", function()
        save_file()
    end, default_settings)
    keymap(v, "i", "I", default_settings)
end

function M.telescope()
    keymap(n, "fh", function()
        require("telescope.builtin").help_tags({})
    end)
    keymap(n, "z=", function()
        require("telescope.builtin").spell_suggest({})
    end)
    keymap(n, "fk", function()
        require("telescope.builtin").keymaps({})
    end)
    keymap(n, "fj", function()
        require("telescope.builtin").jumplist({ cwd = vim.loop.cwd() })
    end)
    keymap(n, "fm", function()
        require("telescope.builtin").man_pages({ sections = { "ALL" } })
    end)
    keymap(n, "fo", function()
        require("telescope.builtin").oldfiles({ cwd = vim.loop.cwd() })
    end, default_settings)
    keymap(n, "ff", function()
        require("telescope.builtin").find_files()
    end)
    keymap(n, "fw", function()
        require("telescope.builtin").current_buffer_fuzzy_find({})
    end, default_settings)
    keymap(n, "fW", function()
        require("telescope.builtin").live_grep()
    end, default_settings)
    keymap(n, "<C-n>", "<Cmd>Telescope buffers previewer=false<CR>", default_settings)
    keymap(n, "fd", "<Cmd>Telescope diagnostics line_width=full bufnr=0<CR>", default_settings)
    keymap(n, "fD", "<Cmd>Telescope diagnostics line_width=full<CR>", default_settings)
    keymap(n_v, "fr", function()
        require("telescope.builtin").registers()
    end, default_settings)

    -- For LSP.
    keymap(n, "gi", "<Cmd>Telescope lsp_implementations<CR>", default_settings)
    keymap(n, "fs", "<Cmd>Telescope lsp_document_symbols<CR>", default_settings)
    keymap(n, "fS", "<Cmd>Telescope lsp_dynamic_workspace_symbols<CR>", default_settings)
    -- TODO: I don't want this to jump if there is only one entry.
    keymap(n, "gr", "<Cmd>Telescope lsp_references<CR>", default_settings)
    keymap(n, "gd", "<Cmd>Telescope lsp_definitions<CR>", default_settings)
end

function M.review()
    keymap(n, "fg", function()
        require("review").files()
    end, default_settings)
    keymap(n, "<leader>j", function()
        require("review").panel()
    end, default_settings)
    keymap(n, "<leader>v", function()
        require("review").toggle_view()
        vim.cmd.redrawstatus()
    end, default_settings)
    keymap(n, "<leader>t", function()
        require("review").toggle_threads()
        vim.cmd.redrawstatus()
    end, default_settings)
    keymap(n, "<leader>c", function()
        require("review").comment()
    end, default_settings)
    keymap(n, "]t", function()
        require("review").next_thread()
    end, default_settings)
    keymap(n, "[t", function()
        require("review").prev_thread()
    end, default_settings)
    keymap(n, "]T", function()
        require("review").next_thread_end()
    end, default_settings)
    keymap(n, "[T", function()
        require("review").prev_thread_end()
    end, default_settings)
    keymap(n, "ft", function()
        require("review").pick_threads()
    end, default_settings)
end

function M.todo()
    keymap(n, "fn", function()
        local buf = U.current_buffer_file_relative()
        if buf ~= "" then
            vim.cmd("TodoTelescope previewer=false wrap_results=false search_dirs=" .. buf)
        end
    end, default_settings)
    keymap(n, "fN", "<Cmd>TodoTelescope previewer=false wrap_results=false<CR>", default_settings)
end

function M.treesitter_textobjects()
    local move = require("nvim-treesitter-textobjects.move")
    keymap(n, "]f", function()
        move.goto_next_start("@function.outer", "textobjects")
    end, default_settings)
    keymap(n, "[f", function()
        move.goto_previous_start("@function.outer", "textobjects")
    end, default_settings)
    keymap(n, "]F", function()
        move.goto_next_end("@function.outer", "textobjects")
    end, default_settings)
    keymap(n, "[F", function()
        move.goto_previous_end("@function.outer", "textobjects")
    end, default_settings)
    keymap(n, "]c", function()
        move.goto_next_start("@class.outer", "textobjects")
    end, default_settings)
    keymap(n, "[c", function()
        move.goto_previous_start("@class.outer", "textobjects")
    end, default_settings)
    keymap(n, "]C", function()
        move.goto_next_end("@class.outer", "textobjects")
    end, default_settings)
    keymap(n, "[C", function()
        move.goto_previous_end("@class.outer", "textobjects")
    end, default_settings)
end

function M.leap()
    keymap({ "n", "x", "o" }, "s", "<Plug>(leap-forward)")
    keymap({ "n", "x", "o" }, "S", "<Plug>(leap-backward)")
end

M.init()

return M
