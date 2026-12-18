local parts = require("statusline.parts")
local statusline = require("statusline")

local T = {}

-- Types the keys in the main loop and waits until they ran.
local function press(keys)
    local co = coroutine.running()
    vim.api.nvim_input(keys)
    vim.defer_fn(function()
        coroutine.resume(co)
    end, 50)
    coroutine.yield()
end

-- Replaces a function of a table for the test, putting it back after fn.
local function with(object, key, value, fn)
    local original = object[key]
    object[key] = value
    local ok, err = pcall(fn)
    object[key] = original
    assert(ok, err)
end

function T.setup_sets_one_global_statusline()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "text" })
    assert(vim.o.laststatus == 3, vim.o.laststatus)
    local drawn = vim.api.nvim_eval_statusline(vim.o.statusline).str
    assert(drawn:find("NORMAL", 1, true) and drawn:find("1:1", 1, true), drawn)
end

function T.the_mode_shows_with_its_highlight()
    local normal = statusline.render()
    press("i<Cmd>lua _G.statusline_test = require('statusline').render()<CR><Esc>")
    local insert = _G.statusline_test
    _G.statusline_test = nil
    assert(
        normal:find("%#StatuslineModeNormal# ", 1, true) and normal:find("NORMAL", 1, true),
        normal
    )
    -- Its width as drawn.
    local segment = vim.api.nvim_eval_statusline(normal).str:match("^.-NORMAL ")
    assert(statusline.mode_width() == vim.fn.strdisplaywidth(segment), segment)
    assert(
        insert:find("%#StatuslineModeInsert# ", 1, true) and insert:find("INSERT", 1, true),
        insert
    )
end

-- Like operator pending, by the mode they are in.
function T.submodes_show_as_their_mode()
    with(vim.api, "nvim_get_mode", function()
        return { mode = "niI" }
    end, function()
        local drawn = statusline.render()
        assert(drawn:find("NORMAL", 1, true), drawn)
    end)
end

-- Separators like the other toggles, without a background of their own.
function T.toggles_are_highlighted_by_whether_enabled_with_separators()
    local options = require("statusline.config").options
    local toggles = options.toggles
    options.toggles = { toggles[1], { separator = "|" }, toggles[2] }
    local drawn = parts.toggles()
    options.toggles = toggles
    assert(drawn == "%#StatuslineOn#on%*%#StatuslineSeparator#|%*%#StatuslineOff#off%*", drawn)
    local separator = vim.api.nvim_get_hl(0, { name = "StatuslineSeparator", link = false })
    local off = vim.api.nvim_get_hl(0, { name = "StatuslineOff", link = false })
    assert(separator.bg == off.bg, vim.inspect({ separator, off }))
end

-- Neovim's, with a space between each sign and its count.
function T.diagnostics_are_counted_by_severity()
    local ns = vim.api.nvim_create_namespace("statusline_test")
    local severity = vim.diagnostic.severity
    local function diagnostic(level)
        return { lnum = 0, col = 0, message = "x", severity = level }
    end
    local empty = parts.diagnostics()
    vim.diagnostic.set(
        ns,
        0,
        { diagnostic(severity.ERROR), diagnostic(severity.ERROR), diagnostic(severity.HINT) }
    )
    local letters = parts.diagnostics()
    vim.diagnostic.config({ signs = { text = { "!", "?", "?", "?" } } })
    local signs = parts.diagnostics()
    vim.diagnostic.config({ signs = true })
    vim.diagnostic.enable(false)
    local disabled = parts.diagnostics()
    vim.diagnostic.enable()
    vim.diagnostic.reset(ns)
    assert(empty == "", empty)
    assert(letters == "  %#(%$DiagnosticSignError$E 2%#) %#(%$DiagnosticSignHint$H 1%#)", letters)
    assert(signs == "  %#(%$DiagnosticSignError$! 2%#) %#(%$DiagnosticSignHint$? 1%#)", signs)
    assert(disabled == "", disabled)
end

function T.diagnostics_are_off_by_default()
    local options = require("statusline.config").options
    local ns = vim.api.nvim_create_namespace("nvim.lsp.lua_ls.1")
    vim.diagnostic.set(ns, 0, { { lnum = 0, col = 0, message = "x", severity = 1 } })
    local shown
    require("statusline").setup({ toggles = options.toggles })
    with(vim.lsp, "get_clients", function(_)
        return { { id = 1, name = "lua_ls" } }
    end, function()
        shown = parts.lsp_clients() .. parts.diagnostics()
    end)
    require("statusline").setup({ toggles = options.toggles, diagnostics = "counts" })
    vim.diagnostic.reset(ns)
    assert(not shown:find("Diagnostic"), shown)
end

-- As the clients, like a diagnostic's own float.
function T.floats_keep_the_diagnostics_of_the_window_under_them()
    local ns = vim.api.nvim_create_namespace("statusline_test")
    local code = vim.api.nvim_get_current_win()
    vim.diagnostic.set(ns, 0, { { lnum = 0, col = 0, message = "x", severity = 1 } })
    local before = parts.diagnostics()
    local float = vim.api.nvim_open_win(
        vim.api.nvim_create_buf(false, true),
        true,
        { relative = "editor", row = 0, col = 0, width = 10, height = 1 }
    )
    local shown = parts.diagnostics()
    vim.api.nvim_win_close(float, true)
    vim.api.nvim_set_current_win(code)
    vim.diagnostic.reset(ns)
    assert(before ~= "" and shown == before, vim.inspect({ before, shown }))
end

-- Clients by name, efm by the linters it runs for the filetype, and prompts keep the clients of the buffer before.
function T.lsp_clients_show_by_name()
    local efm = {
        name = "efm",
        config = { settings = { languages = { lua = { { lintSource = "luacheck" }, {} } } } },
    }
    local shown, code = {}, vim.api.nvim_get_current_buf()
    with(vim.lsp, "get_clients", function(opts)
        return opts.bufnr == code and { { name = "lua_ls" }, efm } or {}
    end, function()
        vim.bo.filetype = "lua"
        shown.lua = parts.lsp_clients()
        vim.bo.filetype = "python"
        shown.python = parts.lsp_clients()
        local prompt = vim.api.nvim_create_buf(false, true)
        vim.bo[prompt].filetype = "TelescopePrompt"
        vim.api.nvim_set_current_buf(prompt)
        shown.prompt = parts.lsp_clients()
        vim.bo[prompt].filetype = "text"
        shown.none = parts.lsp_clients()
        vim.api.nvim_set_current_buf(code)
        vim.api.nvim_buf_delete(prompt, { force = true })
    end)
    vim.bo.filetype = ""
    assert(shown.lua:find("\u{ee1b} [lua_ls•luacheck]", 1, true), shown.lua)
    assert(shown.python:find("[lua_ls•efm]", 1, true), shown.python)
    assert(shown.prompt == shown.python, shown.prompt)
    assert(shown.none:find("[]", 1, true), shown.none)
end

-- Floating windows, like a review thread's, keep the clients of the window under them, whatever their filetype.
function T.floats_keep_the_clients_of_the_window_under_them()
    local code = vim.api.nvim_get_current_win()
    local shown
    with(vim.lsp, "get_clients", function(opts)
        return vim.bo[opts.bufnr == 0 and vim.api.nvim_get_current_buf() or opts.bufnr].filetype
                    == "lua"
                and { { name = "lua_ls" } }
            or {}
    end, function()
        vim.bo.filetype = "lua"
        parts.lsp_clients()
        local buf = vim.api.nvim_create_buf(false, true)
        vim.bo[buf].filetype = "markdown"
        local float = vim.api.nvim_open_win(
            buf,
            true,
            { relative = "editor", row = 0, col = 0, width = 10, height = 1 }
        )
        shown = parts.lsp_clients()
        vim.api.nvim_win_close(float, true)
        vim.api.nvim_set_current_win(code)
    end)
    vim.bo.filetype = ""
    assert(shown:find("[lua_ls]", 1, true), shown)
end

-- In clients mode, each client's name in the colour of its worst diagnostic, efm's linters by source, without counts.
function T.clients_show_their_worst_diagnostic()
    local options = require("statusline.config").options
    local severity = vim.diagnostic.severity
    local function set(name, diagnostics)
        local ns = vim.api.nvim_create_namespace(name)
        for i, diagnostic in ipairs(diagnostics) do
            diagnostics[i] =
                vim.tbl_extend("keep", diagnostic, { lnum = 0, col = 0, message = "x" })
        end
        vim.diagnostic.set(ns, 0, diagnostics)
        return ns
    end
    local namespaces = {
        set("nvim.lsp.lua_ls.1", { { severity = severity.WARN } }),
        set("nvim.lsp.lua_ls.1.nil", { { severity = severity.INFO } }),
        set("nvim.lsp.efm.2", { { severity = severity.ERROR, source = "luacheck" } }),
        -- Another client's, whose id starts with lua_ls's.
        set("nvim.lsp.other.10", { { severity = severity.ERROR } }),
    }
    local clients = {
        { id = 1, name = "lua_ls" },
        {
            id = 2,
            name = "efm",
            config = {
                settings = {
                    languages = { lua = { { lintSource = "luacheck" }, { lintSource = "selene" } } },
                },
            },
        },
    }
    local shown, counts
    vim.bo.filetype = "lua"
    options.diagnostics = "clients"
    with(vim.lsp, "get_clients", function(_)
        return clients
    end, function()
        shown, counts = parts.lsp_clients(), parts.diagnostics()
    end)
    options.diagnostics = "counts"
    vim.bo.filetype = ""
    for _, ns in ipairs(namespaces) do
        vim.diagnostic.reset(ns)
    end
    assert(shown:find("%#StatuslineDiagnosticWarn#lua_ls%#StatuslineOff#", 1, true), shown)
    assert(shown:find("%#StatuslineDiagnosticError#luacheck%#StatuslineOff#", 1, true), shown)
    assert(shown:find("•selene]", 1, true), shown)
    assert(counts == "", counts)
end

-- With the register on the right in brackets, and redrawn when recording starts and stops.
function T.recording_shows_its_register()
    local idle = statusline.render()
    press("qa<Cmd>lua _G.statusline_test = require('statusline').render()<CR>q")
    local recording = _G.statusline_test
    _G.statusline_test = nil
    local redraws = #vim.api.nvim_get_autocmds({ event = { "RecordingEnter", "RecordingLeave" } })
    local right = recording:find("%=", 1, true)
    local at = recording:find("%#StatuslineRecording#[ \u{ebb4} a ]%*", 1, true)
    assert(at and at > right, recording)
    assert(not idle:find("StatuslineRecording", 1, true), idle)
    assert(redraws == 2, redraws)
end

local function echo_progress(id, text, status, data)
    vim.api.nvim_echo(
        { { text } },
        false,
        { id = id, kind = "progress", source = "test", status = status, data = data }
    )
end

-- The latest running one with a spinner, by its data's text when given, gone once none run.
function T.progress_shows_with_a_spinner_while_running()
    local idle = parts.progress()
    echo_progress("a", "Fetching", "running")
    echo_progress("b", "⠋ Loading", "running", { text = "Loading" })
    local running = parts.progress()
    echo_progress("b", "Loaded", "success")
    local first_left = parts.progress()
    echo_progress("a", "Fetched", "success")
    local done = parts.progress()
    assert(idle == "", idle)
    assert(running:match("^  %%#StatuslineProgress#%S+ Loading%%%*$"), running)
    assert(first_left:find(" Fetching%*", 1, true), first_left)
    assert(done == "", done)
end

-- With shared's spinner, as set up when progress starts.
function T.progress_spins_with_the_shared_spinner()
    require("shared").setup({ spinner = { frames = { "x", "y" }, rate = 20 } })
    echo_progress("c", "Working", "running")
    local first = parts.progress()
    vim.wait(500, function()
        return parts.progress():find("#y", 1, true) ~= nil
    end, 5)
    local second = parts.progress()
    echo_progress("c", "Worked", "success")
    require("shared").setup({})
    assert(first:find("#x Working", 1, true), first)
    assert(second:find("#y Working", 1, true), second)
end

-- In its place, Neovim's progress bar in the terminal is off.
function T.progress_turns_off_the_terminal_progress_bar()
    local toggles = require("statusline.config").options.toggles
    vim.api.nvim_create_augroup("nvim.progress", { clear = true })
    require("statusline").setup({ toggles = toggles, diagnostics = "counts" })
    local ok = pcall(vim.api.nvim_get_autocmds, { group = "nvim.progress" })
    require("statusline").setup({ progress = false })
    local kept_group = vim.api.nvim_create_augroup("nvim.progress", { clear = false })
    require("statusline").setup({ progress = false })
    local kept = pcall(vim.api.nvim_get_autocmds, { group = kept_group })
    require("statusline").setup({ toggles = toggles, diagnostics = "counts" })
    assert(not ok, "nvim.progress kept")
    assert(kept, "nvim.progress removed with progress off")
end

-- With progress_messages off, running ones leave the cmdline, as the statusline shows them.
function T.progress_messages_can_leave_the_cmdline()
    local toggles, messagesopt = require("statusline.config").options.toggles, vim.o.messagesopt
    local kept = vim.o.messagesopt
    require("statusline").setup({ toggles = toggles, diagnostics = "counts", progress_messages = false })
    local hidden = vim.o.messagesopt
    vim.o.messagesopt = messagesopt
    require("statusline").setup({ toggles = toggles, diagnostics = "counts" })
    assert(kept:find("progress:c", 1, true), kept)
    assert(not hidden:find("progress:c", 1, true) and hidden:find("history:", 1, true), hidden)
end

function T.an_unknown_mode_shows_once_as_an_error()
    local messages = {}
    with(vim.api, "nvim_get_mode", function()
        return { mode = "?" }
    end, function()
        with(vim, "notify", function(message)
            table.insert(messages, message)
        end, function()
            local drawn = statusline.render()
            press("<Ignore>")
            assert(
                drawn:find("??????", 1, true) and drawn:find("StatuslineModeUnknown", 1, true),
                drawn
            )
        end)
    end)
    assert(#messages == 1 and messages[1]:find("?", 1, true), vim.inspect(messages))
end

-- Colorschemes clear the highlights, which Neovim links back to their defaults as they are set as defaults.
function T.highlights_come_back_after_a_colorscheme()
    vim.cmd("highlight clear")
    vim.cmd.doautocmd("ColorScheme")
    local hl = vim.api.nvim_get_hl(0, { name = "StatuslineModeNormal" })
    assert(hl.link == "PmenuSel", vim.inspect(hl))
end

return T
