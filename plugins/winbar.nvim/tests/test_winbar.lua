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

-- A file in a directory, with three lines.
local function edit(path)
    path = vim.fn.tempname() .. "/" .. (path or "dir/file.lua")
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({ "a", "b", "c" }, path)
    vim.cmd.edit(vim.fn.fnameescape(path))
end

function T.a_file_shows_its_icon_and_directory()
    edit()
    assert(vim.wo.winbar == "  <lua> dir/file.lua", vim.wo.winbar)
end

function T.a_changed_filetype_changes_the_icon()
    edit()
    press("<Cmd>set filetype=python<CR>")
    assert(vim.wo.winbar == "  <python> dir/file.lua", vim.wo.winbar)
end

function T.a_percent_in_the_name_shows_as_is()
    edit("dir/100%.lua")
    local shown = vim.api.nvim_eval_statusline(vim.wo.winbar, { use_winbar = true }).str
    assert(shown == "  <lua> dir/100%.lua", shown)
end

-- Opened with the options of the window it opened from, which for the winbar is cleared to see it is left alone.
function T.floating_windows_are_left_alone()
    edit()
    local float = vim.api.nvim_open_win(
        vim.api.nvim_create_buf(false, true),
        true,
        { relative = "editor", row = 1, col = 1, width = 20, height = 3 }
    )
    vim.wo[float].winbar = ""
    require("winbar").set_winbar()
    local winbar = vim.wo[float].winbar
    vim.api.nvim_win_close(float, true)
    assert(winbar == "", winbar)
end

-- Or written.
function T.an_edit_marks_the_file_modified_until_undone()
    edit()
    press("dd")
    local edited = vim.wo.winbar
    press("<Cmd>silent undo<CR>")
    local undone = vim.wo.winbar
    press("dd")
    vim.cmd("silent write")
    assert(edited == "  <lua> dir/file.lua ●", edited)
    assert(undone == "  <lua> dir/file.lua", undone)
    assert(vim.wo.winbar == "  <lua> dir/file.lua", vim.wo.winbar)
end

-- Changed by the API while another window is current, which fires no OptionSet.
function T.a_buffer_changed_from_another_window_shows_modified_in_its_own()
    edit()
    local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    vim.cmd.vsplit()
    edit("other/file.lua")
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, {})
    press("<Ignore>")
    local winbar = vim.wo[win].winbar
    vim.cmd("silent only")
    assert(winbar == "  <lua> dir/file.lua ●", winbar)
end

-- Each window keeps its own winbar, set when it was current.
function T.every_window_of_a_buffer_shows_it_modified_and_renamed()
    edit()
    local first = vim.api.nvim_get_current_win()
    vim.cmd.split()
    press("dd")
    local modified = vim.wo[first].winbar
    press("<Cmd>silent file renamed.lua<CR>")
    local renamed = vim.wo[first].winbar
    vim.cmd("silent only")
    assert(modified == "  <lua> dir/file.lua ●", modified)
    assert(renamed:find("renamed.lua ●$"), renamed)
end

function T.an_unnamed_buffer_has_no_name()
    vim.cmd.enew()
    vim.cmd.doautocmd("BufWinEnter")
    assert(vim.wo.winbar:match("%[No Name%]$"), vim.wo.winbar)
end

-- Until made writable again.
function T.a_readonly_buffer_shows_a_lock()
    edit()
    press("<Cmd>set readonly<CR>")
    local lock = vim.wo.winbar:match("dir/file.lua(.+)$")
    press("<Cmd>set noreadonly<CR>")
    assert(lock and not lock:find("●"), lock)
    assert(vim.wo.winbar == "  <lua> dir/file.lua", vim.wo.winbar)
end

function T.a_built_in_bar_shows_by_filetype()
    vim.cmd("copen")
    local bar = require("winbar.config").options.bars.qf
    local winbar = vim.wo.winbar
    vim.cmd("cclose")
    assert(winbar:find(bar.icon .. " QuickFix", 1, true), winbar)
end

function T.excluded_filetypes_keep_their_own_winbar()
    vim.cmd.enew()
    vim.wo.winbar = "own"
    vim.bo.filetype = "excluded"
    vim.cmd.doautocmd("BufWinEnter")
    press("ix<Esc>")
    assert(vim.wo.winbar == "own", vim.wo.winbar)
end

function T.diagnostics_show_on_the_right()
    edit()
    local namespace = vim.api.nvim_create_namespace("test")
    vim.diagnostic.set(namespace, 0, { { lnum = 0, col = 0, message = "x" } })
    local winbar, status = vim.wo.winbar, vim.diagnostic.status(0):gsub(":(%d)", " %1") .. " "
    vim.diagnostic.reset(namespace, 0)
    assert(winbar:sub(-#status - 2) == "%=" .. status, winbar)
    assert(vim.wo.winbar == "  <lua> dir/file.lua", vim.wo.winbar)
end

-- Restored to the defaults after.
local function with_setup(opts, fn)
    require("winbar").setup(opts)
    local ok, err = pcall(fn)
    require("winbar").setup({ exclude = { "excluded" } })
    assert(ok, err)
end

function T.parts_render_on_their_events()
    local count = 0
    with_setup({
        left_part = function()
            count = count + 1
            return "left " .. count
        end,
        right_part = function()
            return "%#Error#right"
        end,
        events = { "User Test" },
    }, function()
        edit()
        local opened = vim.wo.winbar
        vim.cmd.doautocmd("User Other")
        local other = vim.wo.winbar
        vim.cmd.doautocmd("User Test")
        assert(opened == "left 1%=%#Error#right", opened)
        assert(other == opened, other)
        assert(vim.wo.winbar == "left 2%=%#Error#right", vim.wo.winbar)
    end)
end

-- In the window being drawn.
function T.parts_without_events_render_on_each_redraw()
    with_setup({
        left_part = function()
            return "left " .. vim.api.nvim_get_current_win()
        end,
        right_part = function()
            return "right"
        end,
    }, function()
        edit()
        local win = vim.api.nvim_get_current_win()
        vim.cmd.split()
        local shown = vim.api.nvim_eval_statusline(vim.wo[win].winbar, { use_winbar = true, winid = win }).str
        vim.cmd("silent only")
        assert(shown:match("^left " .. win .. " +right$"), shown)
    end)
end

return T
