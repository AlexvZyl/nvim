local lang = require("lang")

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

local function floats()
    return vim.tbl_filter(function(win)
        return vim.api.nvim_win_get_config(win).relative ~= ""
    end, vim.api.nvim_list_wins())
end

local function close_floats()
    for _, win in ipairs(floats()) do
        vim.api.nvim_win_close(win, true)
    end
end

-- A buffer of 10 lines with a warning on line 3 and an error on line 7.
local function diagnosed()
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(("x\n"):rep(10), "\n"))
    local ns = vim.api.nvim_create_namespace("lang_test")
    vim.diagnostic.set(ns, buf, {
        { lnum = 2, col = 0, message = "warning", severity = vim.diagnostic.severity.WARN },
        { lnum = 6, col = 0, message = "error", severity = vim.diagnostic.severity.ERROR },
    })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    return buf
end

-- Diagnostics

function T.diagnostics_show_as_signs_without_virtual_lines()
    local config = vim.diagnostic.config()
    assert(config.virtual_lines == false and config.virtual_text == false, vim.inspect(config))
    assert(config.signs.text[vim.diagnostic.severity.ERROR] == "●", vim.inspect(config.signs))
    assert(
        vim.api.nvim_get_hl(0, { name = "DiagnosticUnderlineError" }).underline,
        "not underlined"
    )
end

function T.toggling_virtual_diagnostics_swaps_underlines_for_virtual_lines()
    lang.toggle_virtual_diagnostics()
    local config, underline =
        vim.diagnostic.config(), vim.api.nvim_get_hl(0, { name = "DiagnosticUnderlineError" })
    lang.toggle_virtual_diagnostics()
    assert(config.virtual_lines == true and not underline.underline, vim.inspect(config))
    assert(
        lang.virtual_diagnostics_enabled == false and vim.diagnostic.config().virtual_lines == false
    )
end

-- A colorscheme sets them again, underlined.
function T.underlines_stay_off_after_a_colorscheme()
    lang.toggle_virtual_diagnostics()
    vim.cmd.colorscheme("default")
    local hint = vim.api.nvim_get_hl(0, { name = "DiagnosticUnderlineHint" })
    local error = vim.api.nvim_get_hl(0, { name = "DiagnosticUnderlineError" })
    lang.toggle_virtual_diagnostics()
    assert(not hint.underline and not error.underline, vim.inspect({ hint, error }))
end

function T.the_next_diagnostic_is_jumped_to_with_its_float()
    diagnosed()
    -- Typed, like a keymap, as moving the cursor otherwise closes the float once it opened.
    vim.keymap.set("n", "]d", lang.next_diagnostic, { buffer = true })
    press("]d")
    local cursor, opened = vim.api.nvim_win_get_cursor(0), #floats()
    close_floats()
    assert(cursor[1] == 3 and opened == 1, vim.inspect(cursor) .. " floats " .. opened)
end

function T.the_next_error_skips_warnings()
    diagnosed()
    vim.keymap.set("n", "]D", lang.next_error, { buffer = true })
    press("]D")
    local cursor = vim.api.nvim_win_get_cursor(0)
    close_floats()
    assert(cursor[1] == 7, vim.inspect(cursor))
end

function T.the_previous_diagnostic_is_jumped_to()
    diagnosed()
    vim.api.nvim_win_set_cursor(0, { 10, 0 })
    vim.keymap.set("n", "[d", lang.prev_diagnostic, { buffer = true })
    press("[d")
    local cursor = vim.api.nvim_win_get_cursor(0)
    close_floats()
    assert(cursor[1] == 7, vim.inspect(cursor))
end

-- Format

local function write_with_trailing_whitespace()
    local path = vim.fn.tempname() .. ".txt"
    vim.cmd.edit(path)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "text   ", "more\t" })
    vim.api.nvim_win_set_cursor(0, { 2, 2 })
    vim.cmd("silent write")
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

function T.saving_leaves_the_buffer_as_it_is_until_format_on_save_is_on()
    local lines = write_with_trailing_whitespace()
    assert(vim.deep_equal(lines, { "text   ", "more\t" }), vim.inspect(lines))
end

-- What is written, with the buffer left unmodified.
function T.format_on_save_trims_trailing_whitespace_keeping_the_cursor()
    lang.toggle_format_on_save()
    local ok, lines = pcall(write_with_trailing_whitespace)
    local cursor = vim.api.nvim_win_get_cursor(0)
    lang.toggle_format_on_save()
    local written = vim.fn.readfile(vim.api.nvim_buf_get_name(0))
    assert(ok, lines)
    assert(vim.deep_equal(written, { "text", "more" }), vim.inspect(written))
    assert(not vim.bo.modified, "modified after saving")
    assert(cursor[1] == 2 and cursor[2] == 2, vim.inspect(cursor))
end

function T.formatting_uses_the_client_set_for_the_filetype()
    local used
    with(vim.lsp.buf, "format", function(opts)
        used = opts
    end, function()
        vim.bo.filetype = "kotlin"
        lang.format_buffer()
    end)
    assert(
        used.async == true
            and used.filter({ name = "efm" })
            and not used.filter({ name = "kotlin_lsp" }),
        vim.inspect(used)
    )
end

function T.formatting_uses_every_client_for_other_filetypes()
    local used
    with(vim.lsp.buf, "format", function(opts)
        used = opts
    end, function()
        vim.bo.filetype = "lua"
        lang.format_buffer()
    end)
    assert(used.async == false and used.filter({ name = "lua_ls" }), vim.inspect(used))
end

-- Completion

function T.completion_items_are_padded_with_their_kind_icon_and_highlight()
    local completion = require("lang.completion")
    local item = completion.format_item({ label = "name(arg)", detail = "string", kind = 6 })
    assert(item.abbr:match("^name +$") and #item.abbr == 50, vim.inspect(item))
    assert(item.menu == "string" and item.kind == completion.kind_icons.Variable, vim.inspect(item))
    assert(item.kind_hlgroup == "@variable", vim.inspect(item))
end

-- By the width they take, so they are not cut inside a character and line up.
function T.long_completion_labels_are_cut_by_width()
    local completion = require("lang.completion")
    local item = completion.format_item({
        label = "a" .. ("é"):rep(30),
        detail = ("é"):rep(60),
        kind = 999,
    })
    local abbr, menu = vim.fn.strdisplaywidth(item.abbr), vim.fn.strdisplaywidth(item.menu)
    assert(abbr == 50 and item.abbr:find("é…", 1, true), item.abbr)
    assert(menu == 50 and item.menu:find("é…", 1, true), item.menu)
    assert(item.kind == completion.kind_icons.Unknown, vim.inspect(item))
end

-- Two cells each, so fewer of them fit.
function T.wide_completion_labels_are_cut_to_the_same_width()
    local item = require("lang.completion").format_item({
        label = ("字"):rep(30),
        detail = ("字"):rep(60),
    })
    local abbr, menu = vim.fn.strdisplaywidth(item.abbr), vim.fn.strdisplaywidth(item.menu)
    assert(abbr == 50 and item.abbr:find("字…", 1, true), item.abbr)
    assert(menu <= 50 and item.menu:find("字…", 1, true), item.menu)
end

-- Measured without the current window, which pushes a wide character at its edge to the next row.
function T.wide_completion_labels_line_up_in_a_narrow_window()
    vim.cmd("20vnew")
    local item = require("lang.completion").format_item({ label = "a" .. ("字"):rep(30) })
    vim.cmd.close()
    local abbr = vim.api.nvim_strwidth(item.abbr)
    assert(abbr == 50 and item.abbr:find("字…", 1, true), vim.inspect({ abbr, item.abbr }))
end

-- A popup row shows a line break as ^@.
function T.multiline_completion_details_show_their_first_line()
    local item =
        require("lang.completion").format_item({ label = "name", detail = "first\nsecond" })
    assert(item.menu == "first", item.menu)
end

-- Treesitter

function T.treesitter_starts_for_a_filetype_with_a_parser()
    vim.cmd.enew()
    vim.bo.filetype = "lua"
    assert(vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()], "not started")
end

function T.treesitter_does_not_start_for_ignored_filetypes()
    vim.cmd.enew()
    vim.bo.filetype = "qf"
    assert(not vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()], "started")
end

function T.an_empty_filetype_does_not_warn()
    vim.cmd.enew()
    local warned
    with(vim, "notify", function(message)
        warned = message
    end, function()
        vim.bo.filetype = ""
    end)
    assert(warned == nil, warned)
end

-- Commands

function T.lsp_log_opens_the_log()
    vim.cmd("LspLog")
    assert(vim.api.nvim_buf_get_name(0) == vim.lsp.log.get_filename(), vim.api.nvim_buf_get_name(0))
end

return T
