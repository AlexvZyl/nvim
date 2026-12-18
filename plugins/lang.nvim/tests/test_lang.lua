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

-- With its float, the next error past warnings, and back from the end.
function T.diagnostics_are_jumped_to_with_their_float()
    diagnosed()
    -- Typed, like a keymap, as moving the cursor otherwise closes the float once it opened.
    vim.keymap.set("n", "]d", lang.next_diagnostic, { buffer = true })
    vim.keymap.set("n", "]D", lang.next_error, { buffer = true })
    vim.keymap.set("n", "[d", lang.prev_diagnostic, { buffer = true })
    press("]d")
    local next, opened = vim.api.nvim_win_get_cursor(0)[1], #floats()
    close_floats()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    press("]D")
    local error = vim.api.nvim_win_get_cursor(0)[1]
    close_floats()
    vim.api.nvim_win_set_cursor(0, { 10, 0 })
    press("[d")
    local prev = vim.api.nvim_win_get_cursor(0)[1]
    close_floats()
    assert(
        next == 3 and opened == 1 and error == 7 and prev == 7,
        vim.inspect({ next, opened, error, prev })
    )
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

-- Nothing about formatting, that is: a text file still has no parser.
function T.format_on_save_without_a_language_server_says_nothing()
    local notified = {}
    lang.toggle_format_on_save()
    local ok, err = pcall(with, vim, "notify", function(message)
        if not message:find("^No parser") then
            table.insert(notified, message)
        end
    end, write_with_trailing_whitespace)
    lang.toggle_format_on_save()
    assert(ok, err)
    assert(#notified == 0, vim.inspect(notified))
end

-- Writing is allowed in one, where trimming is not.
function T.format_on_save_writes_a_nomodifiable_buffer_as_it_is()
    vim.cmd.edit(vim.fn.tempname() .. ".txt")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "text  " })
    vim.bo.modifiable = false
    lang.toggle_format_on_save()
    local ok, err = pcall(vim.cmd, "silent write")
    lang.toggle_format_on_save()
    local written = vim.fn.readfile(vim.api.nvim_buf_get_name(0))
    assert(ok, err)
    assert(vim.deep_equal(written, { "text  " }), vim.inspect(written))
end

-- The client set for the filetype, else every client.
function T.formatting_uses_the_client_set_for_the_filetype()
    local used = {}
    -- With a client that formats, as without one it is not asked.
    with(vim.lsp, "get_clients", function()
        return { {} }
    end, function()
        with(vim.lsp.buf, "format", function(opts)
            used[vim.bo.filetype] = opts
        end, function()
            for _, filetype in ipairs({ "kotlin", "lua" }) do
                vim.bo.filetype = filetype
                lang.format_buffer()
            end
        end)
    end)
    local kotlin, lua = used.kotlin, used.lua
    assert(
        kotlin.async == true
            and kotlin.filter({ name = "efm" })
            and not kotlin.filter({ name = "kotlin_lsp" }),
        vim.inspect(kotlin)
    )
    assert(lua.async == false and lua.filter({ name = "lua_ls" }), vim.inspect(lua))
end

-- Formatting asynchronously, the answer comes after the write, so it is written again.
function T.async_format_on_save_writes_the_formatted_buffer()
    vim.cmd.edit(vim.fn.tempname() .. ".kt")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unformatted" })
    local id = assert(vim.lsp.start({
        name = "efm",
        cmd = function()
            return {
                request = function(method, _, callback)
                    if method == "initialize" then
                        callback(nil, { capabilities = { documentFormattingProvider = true } })
                    elseif method == "textDocument/formatting" then
                        local edit = {
                            range = {
                                start = { line = 0, character = 0 },
                                ["end"] = { line = 0, character = 11 },
                            },
                            newText = "formatted",
                        }
                        vim.defer_fn(function()
                            callback(nil, { edit })
                        end, 100)
                    end
                    return true, 1
                end,
                notify = function()
                    return true
                end,
                is_closing = function()
                    return false
                end,
                terminate = function() end,
            }
        end,
    }))
    vim.wait(500, function()
        return vim.lsp.get_client_by_id(id).initialized
    end)
    local path = vim.api.nvim_buf_get_name(0)
    lang.toggle_format_on_save()
    local ok, err = pcall(vim.cmd, "silent write")
    vim.wait(1000, function()
        return vim.fn.readfile(path)[1] == "formatted"
    end)
    lang.toggle_format_on_save()
    local written, modified = vim.fn.readfile(path), vim.bo.modified
    vim.lsp.get_client_by_id(id):stop(true)
    assert(ok, err)
    assert(
        vim.deep_equal(written, { "formatted" }) and not modified,
        vim.inspect({ written, modified })
    )
end

-- Completion

function T.completion_items_are_padded_with_their_kind_icon_and_highlight()
    local completion = require("lang.completion")
    local item = completion.format_item({ label = "name(arg)", detail = "string", kind = 6 })
    assert(item.abbr:match("^name +$") and #item.abbr == 50, vim.inspect(item))
    assert(item.menu == "string" and item.kind == completion.kind_icons.Variable, vim.inspect(item))
    assert(item.kind_hlgroup == "@variable", vim.inspect(item))
end

-- Without "match 1 of 2" messages while moving through the menu.
function T.completion_shows_no_match_messages()
    require("lang.completion").setup()
    assert(vim.o.shortmess:find("c", 1, true), vim.o.shortmess)
end

-- By the width they take, so they are not cut inside a character and line up, wide ones of two cells too.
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
    local wide = completion.format_item({ label = ("字"):rep(30), detail = ("字"):rep(60) })
    abbr, menu = vim.fn.strdisplaywidth(wide.abbr), vim.fn.strdisplaywidth(wide.menu)
    assert(abbr == 50 and wide.abbr:find("字…", 1, true), wide.abbr)
    assert(menu <= 50 and wide.menu:find("字…", 1, true), wide.menu)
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

-- But not for ignored ones.
function T.treesitter_starts_for_a_filetype_with_a_parser()
    local started = {}
    for _, filetype in ipairs({ "lua", "qf" }) do
        vim.cmd.enew()
        vim.bo.filetype = filetype
        started[filetype] = vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil
    end
    assert(started.lua and not started.qf, vim.inspect(started))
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

-- Progress

-- Fires LspRequest as the client would for a request of the method.
local function request(id, type, method)
    vim.api.nvim_exec_autocmds("LspRequest", {
        modeline = false,
        data = {
            client_id = 99,
            request_id = id,
            request = { type = type, bufnr = 0, method = method },
        },
    })
end

-- The progress messages echoed while running fn.
local function echoed(fn)
    local texts = {}
    with(vim.api, "nvim_echo", function(chunks, _, opts)
        if opts.id == "lang.progress" then
            table.insert(texts, chunks[1][1])
        end
    end, fn)
    return texts
end

function T.a_slow_request_spins_until_done()
    local texts = echoed(function()
        request(1, "pending", "textDocument/rename")
        vim.wait(500)
        request(1, "complete")
    end)
    assert(#texts > 2 and texts[1]:find(" Renaming %(LSP%)$"), vim.inspect(texts))
    assert(texts[#texts] == "\u{f0e1e} Renamed", vim.inspect(texts))
end

-- Quick ones would only flash, and other methods, like completion, are too frequent to show.
function T.quick_and_unlisted_requests_show_nothing()
    local texts = echoed(function()
        request(2, "pending", "textDocument/rename")
        request(2, "complete")
        request(3, "pending", "textDocument/completion")
        vim.wait(400)
        request(3, "complete")
    end)
    assert(#texts == 0, vim.inspect(texts))
end

-- Ends once the last is back, a cancelled one cleared without a result.
function T.overlapping_requests_share_one_message()
    local texts = echoed(function()
        request(4, "pending", "textDocument/rename")
        request(5, "pending", "textDocument/references")
        vim.wait(400)
        request(4, "complete")
        request(5, "cancel")
    end)
    assert(texts[#texts - 1]:find("References %(LSP%)$"), vim.inspect(texts))
    assert(texts[#texts] == "", vim.inspect(texts))
end

-- Neovim ends none of its requests when a server exits, as one crashing in a rename.
function T.a_server_exiting_clears_its_requests()
    local closing = false
    local id = assert(vim.lsp.start({
        name = "exits",
        cmd = function(dispatchers)
            return {
                request = function(method, _, callback)
                    if method == "initialize" then
                        callback(nil, { capabilities = {} })
                    end
                    return true, 10
                end,
                notify = function()
                    return true
                end,
                is_closing = function()
                    return closing
                end,
                terminate = function()
                    closing = true
                    dispatchers.on_exit(1, 9)
                end,
            }
        end,
    }))
    local client = assert(vim.lsp.get_client_by_id(id))
    local texts = echoed(function()
        client:request("textDocument/rename", {}, function() end, 0)
        vim.wait(400)
        client:stop(true)
        vim.wait(400, function()
            return client:is_stopped()
        end)
        vim.wait(50)
    end)
    assert(texts[1] and texts[#texts] == "", vim.inspect(texts))
end

return T
