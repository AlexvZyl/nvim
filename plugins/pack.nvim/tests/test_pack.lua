local startup = require("pack.startup")
local updates = require("pack.updates")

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

local function git(path, ...)
    local command = { "git", "-C", path, "-c", "user.name=t", "-c", "user.email=t@t", ... }
    local result = vim.system(command, { text = true }):wait()
    assert(result.code == 0, table.concat(command, " ") .. "\n" .. (result.stderr or ""))
    return vim.trim(result.stdout)
end

local function commit(path, message)
    vim.fn.writefile({ message }, path .. "/file")
    git(path, "add", "file")
    git(path, "commit", "-q", "-m", message)
end

local function upstream()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    git(dir, "init", "-q", "-b", "main")
    commit(dir, "first")
    return dir
end

-- Installed by vim.pack under the name, following the version, replacing what a test before installed under it.
local function install(name, source, version)
    if pcall(vim.pack.get, { name }, { info = false }) then
        vim.pack.del({ name }, { force = true })
    end
    local spec = { src = "file://" .. source, name = name, version = version }
    vim.pack.add({ spec }, { load = false, confirm = false })
    -- Its scheduled messages shown now, not in what the test captures.
    vim.wait(1)
    local clone = vim.pack.get({ name }, { info = false })[1].path
    return { upstream = source, clone = clone, name = name, version = version }
end

local function repo(name, version)
    return install(name or "x", upstream(), version)
end

local function check(r)
    local plugin = { spec = { name = r.name, version = r.version }, path = r.clone }
    return vim.async.run(updates.check, plugin):wait(10000)
end

local function plugin(name, path, active, data)
    return {
        spec = { name = name, data = data },
        path = path,
        rev = "abcdef0123456789",
        active = active,
    }
end

-- The plugins listed, while info about them comes from the installed ones of the same names.
local function fake_plugins(list)
    local get = vim.pack.get
    vim.pack.get = function(names, opts)
        if (opts or {}).info ~= false then
            return get(names, opts)
        elseif not names then
            return list
        end
        return vim.tbl_filter(function(p)
            return vim.tbl_contains(names, p.spec.name)
        end, list)
    end
    return function()
        vim.pack.get = get
    end
end

-- The skill for an agent to update the plugins, copied with a UI, else printed for a headless agent.
function T.pack_skill_copies_the_update_skill_or_prints_it_headless()
    local skill_path = vim.api.nvim_get_runtime_file("skills/pack-review/SKILL.md", false)[1]
    local skill = io.open(skill_path):read("a")
    local setreg, list_uis, copied = vim.fn.setreg, vim.api.nvim_list_uis, {}
    vim.fn.setreg = function(register, text)
        copied[register] = text
    end
    vim.api.nvim_list_uis = function()
        return { {} }
    end
    local ok, err = pcall(vim.cmd, "Pack skill")
    vim.fn.setreg, vim.api.nvim_list_uis = setreg, list_uis
    assert(ok, err)
    assert(copied["+"] == skill, vim.inspect(copied))
    local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(skill_path)))
    local setup = ("set rtp^=%s,%s/../shared.nvim | lua require('pack').setup({})"):format(
        root,
        root
    )
    local printed = vim.system(
        { "nvim", "--clean", "--headless", "-c", setup, "-c", "Pack skill", "-c", "qa" },
        { text = true }
    ):wait()
    assert(printed.stdout == skill, vim.inspect(printed))
end

-- Runs the function with vim.pack.update recording its arguments, optionally calling hook on each call.
local function recording_update(fn, hook)
    local update, calls = vim.pack.update, {}
    vim.pack.update = function(...)
        table.insert(calls, { n = select("#", ...), ... })
        if hook then
            hook(...)
        end
    end
    local ok, err = pcall(fn)
    vim.pack.update = update
    assert(ok, err)
    return calls
end

-- Whether the text has a spinner frame, as it does while fetching or updating.
local function spinning(text)
    for _, frame in ipairs(require("shared").options.spinner.frames) do
        if text:find(frame, 1, true) then
            return true
        end
    end
    return false
end

local function wait_done()
    assert(
        vim.wait(10000, function()
            local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
            return not spinning(text) and not text:find("updating")
        end, 5),
        "still busy"
    )
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end

function T.pack_update_opens_dashboard_and_updates_behind_plugins_inline()
    local behind, current = repo("behind"), repo("current")
    commit(behind.upstream, "second")
    local new_rev = git(behind.upstream, "rev-parse", "HEAD")
    local behind_plugin = plugin("behind", behind.clone, true)
    local restore = fake_plugins({
        plugin("current", current.clone, true),
        behind_plugin,
    })
    local seen_updating = false
    local calls = recording_update(function()
        vim.cmd("Pack update")
        wait_done()
    end, function(targets)
        local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
        seen_updating = spinning(text)
        behind_plugin.rev = new_rev
        vim.api.nvim_exec_autocmds("PackChanged", {
            data = { kind = "update", spec = { name = targets[1] } },
        })
    end)
    local win = vim.api.nvim_get_current_win()
    local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    vim.api.nvim_win_close(win, true)
    restore()
    assert(#calls == 1 and vim.deep_equal(calls[1][1], { "behind" }), vim.inspect(calls))
    assert(
        calls[1][2] and calls[1][2].force == true and calls[1][2].offline == true,
        vim.inspect(calls[1][2])
    )
    assert(seen_updating, "did not show updating state")
    assert(text:find("Eager [2] · \u{f00c} 1\n", 1, true), text)
    assert(text:find("\u{f1b2}  behind%s+" .. new_rev:sub(1, 7) .. "\n"), text)
end

-- Disabled, or by a function asked each time, update and apply touch nothing.
function T.disabled_updates_refuse_update_and_apply_without_touching_anything()
    local options = require("pack.config").options
    local disabled = true
    options.disable_updates = function()
        return disabled
    end
    local update_ok, update_err, apply_ok, apply_err
    local calls = recording_update(function()
        update_ok, update_err = pcall(vim.cmd, "Pack update")
        apply_ok, apply_err = pcall(require("pack").apply, { ["oil.nvim"] = "abcdef0" })
    end)
    disabled = false
    local _, enabled_err = pcall(require("pack").apply, { ["oil.nvim"] = "abcdef0" })
    options.disable_updates = false
    assert(not update_ok and tostring(update_err):find("updates are disabled", 1, true), update_err)
    assert(not apply_ok and tostring(apply_err):find("updates are disabled", 1, true), apply_err)
    assert(#calls == 0, vim.inspect(calls))
    assert(#vim.api.nvim_list_wins() == 1, "opened a window")
    assert(not tostring(enabled_err):find("updates are disabled", 1, true), enabled_err)
end

function T.pack_update_with_names_updates_those()
    local current = repo("oil.nvim")
    local restore = fake_plugins({ plugin("oil.nvim", current.clone, true) })
    local calls = recording_update(function()
        vim.cmd("Pack update oil.nvim")
        wait_done()
    end)
    require("pack.view").close()
    restore()
    assert(#calls == 1 and vim.deep_equal(calls[1][1], { "oil.nvim" }), vim.inspect(calls))
    assert(calls[1][2] and calls[1][2].force == true, vim.inspect(calls[1][2]))
end

function T.pack_update_reuses_an_already_open_dashboard()
    local behind = repo("behind")
    commit(behind.upstream, "second")
    local restore = fake_plugins({ plugin("behind", behind.clone, true) })
    vim.cmd("Pack")
    local win = vim.api.nvim_get_current_win()
    wait_done()
    local before = #vim.api.nvim_list_wins()
    local calls = recording_update(function()
        vim.cmd("Pack update")
    end)
    local after_win = vim.api.nvim_get_current_win()
    local after_count = #vim.api.nvim_list_wins()
    require("pack.view").close()
    restore()
    assert(
        after_win == win and after_count == before,
        vim.inspect({ win, after_win, before, after_count })
    )
    assert(#calls == 1 and vim.deep_equal(calls[1][1], { "behind" }), vim.inspect(calls))
end

function T.pack_update_suppresses_vim_pack_progress_messages()
    local behind = repo("behind")
    commit(behind.upstream, "second")
    local restore = fake_plugins({ plugin("behind", behind.clone, true) })
    local seen_echo, seen_notify = {}, {}
    local echo, notify = vim.api.nvim_echo, vim.notify
    vim.api.nvim_echo = function(chunks, _, opts)
        table.insert(seen_echo, { chunks, opts })
        return 0
    end
    vim.notify = function(msg, level)
        table.insert(seen_notify, { msg, level })
    end
    recording_update(function()
        vim.cmd("Pack update")
        wait_done()
    end, function()
        vim.api.nvim_echo(
            { { "Updating (1/1)" } },
            true,
            { kind = "progress", source = "vim.pack" }
        )
        vim.api.nvim_echo({ { "other" } }, false)
        vim.notify("vim.pack: done", vim.log.levels.INFO)
        vim.notify("other", vim.log.levels.INFO)
    end)
    vim.wait(50)
    vim.api.nvim_echo, vim.notify = echo, notify
    require("pack.view").close()
    restore()
    assert(#seen_echo == 1 and seen_echo[1][1][1][1] == "other", vim.inspect(seen_echo))
    assert(#seen_notify == 1 and seen_notify[1][1] == "other", vim.inspect(seen_notify))
end

function T.pack_update_skips_vim_pack_update_when_all_up_to_date()
    local restore = fake_plugins({ plugin("current", repo("current").clone, true) })
    local calls = recording_update(function()
        vim.cmd("Pack update")
        wait_done()
    end)
    require("pack.view").close()
    restore()
    assert(#calls == 0, vim.inspect(calls))
end

-- One window, however often opened, which q closes.
function T.pack_opens_the_dashboard_with_or_without_the_name()
    local restore = fake_plugins({ plugin("current", repo("current").clone, true) })
    local before = #vim.api.nvim_list_wins()
    local counts = {}
    for _, command in ipairs({ "Pack", "Pack dashboard" }) do
        vim.cmd(command)
        vim.cmd(command)
        table.insert(counts, #vim.api.nvim_list_wins() - before)
        press("q")
        table.insert(counts, #vim.api.nvim_list_wins() - before)
    end
    restore()
    assert(vim.deep_equal(counts, { 1, 0, 1, 0 }), vim.inspect(counts))
end

function T.an_unknown_command_is_an_error()
    local notify, message = vim.notify, nil
    vim.notify = function(text, level)
        message = { text, level }
    end
    vim.cmd("Pack nope")
    vim.notify = notify
    assert(
        message and message[1]:find("nope") and message[2] == vim.log.levels.ERROR,
        vim.inspect(message)
    )
end

function T.commands_and_plugin_names_complete()
    local restore = fake_plugins({
        plugin("oil.nvim", "x", true),
        plugin("leap.nvim", "x", false),
    })
    local commands = vim.fn.getcompletion("Pack ", "cmdline")
    local prefixed = vim.fn.getcompletion("Pack up", "cmdline")
    local names = vim.fn.getcompletion("Pack update o", "cmdline")
    local check_names = vim.fn.getcompletion("Pack check o", "cmdline")
    local apply_names = vim.fn.getcompletion("Pack apply o", "cmdline")
    local clean_names = vim.fn.getcompletion("Pack clean ", "cmdline")
    local none = vim.fn.getcompletion("Pack dashboard ", "cmdline")
    restore()
    assert(
        vim.deep_equal(commands, { "apply", "check", "clean", "dashboard", "skill", "update" }),
        vim.inspect(commands)
    )
    assert(vim.deep_equal(prefixed, { "update" }), vim.inspect(prefixed))
    assert(vim.deep_equal(names, { "oil.nvim" }), vim.inspect(names))
    assert(vim.deep_equal(check_names, { "oil.nvim" }), vim.inspect(check_names))
    assert(vim.deep_equal(apply_names, { "oil.nvim=" }), vim.inspect(apply_names))
    assert(vim.deep_equal(clean_names, { "leap.nvim" }), vim.inspect(clean_names))
    assert(#none == 0, vim.inspect(none))
end

local function recording_del(fn)
    local del, calls = vim.pack.del, {}
    vim.pack.del = function(...)
        table.insert(calls, { ... })
    end
    local ok, err = pcall(fn)
    vim.pack.del = del
    assert(ok, err)
    return calls
end

-- The inactive plugins, or those named, through :packdel, closing the dashboard, which says when there are none.
function T.pack_clean_removes_inactive_plugins_and_closes_dashboard()
    local restore = fake_plugins({
        plugin("active.nvim", repo("active.nvim").clone, true),
        plugin("unused-b.nvim", "x", false),
        plugin("unused-a.nvim", "x", false),
    })
    local before = #vim.api.nvim_list_wins()
    vim.cmd("Pack")
    local calls = recording_del(function()
        vim.cmd("Pack clean")
        vim.cmd("Pack clean unused-a.nvim")
    end)
    local open = #vim.api.nvim_list_wins() - before
    restore()
    restore = fake_plugins({ plugin("active.nvim", "x", true) })
    vim.v.errmsg = ""
    local notify, none = vim.notify, nil
    vim.notify = function(msg, level)
        none = { msg, level }
    end
    vim.cmd("Pack clean")
    vim.notify = notify
    restore()
    assert(open == 0, open)
    assert(
        #calls == 2
            and vim.deep_equal(calls[1][1], { "unused-a.nvim", "unused-b.nvim" })
            and vim.deep_equal(calls[2][1], { "unused-a.nvim" }),
        vim.inspect(calls)
    )
    assert(
        vim.v.errmsg == ""
            and vim.deep_equal(none, { "Pack: nothing to clean", vim.log.levels.INFO }),
        vim.inspect({ vim.v.errmsg, none })
    )
end

-- At UIEnter, not VimEnter, as with a terminal UI that is the same time.
function T.the_startup_time_is_recorded_at_ui_enter()
    startup.start()
    vim.api.nvim_exec_autocmds("VimEnter")
    vim.api.nvim_exec_autocmds("UIEnter")
    assert(startup.times.UIEnter and not startup.times.VimEnter, vim.inspect(startup.times))
end

-- How far, with the full revisions it goes from and to.
function T.a_plugin_behind_its_upstream_says_how_far()
    local r = repo()
    local level = check(r)
    local from = git(r.clone, "rev-parse", "HEAD")
    commit(r.upstream, "second")
    commit(r.upstream, "third")
    local result = check(r)
    local to = git(r.upstream, "rev-parse", "HEAD")
    assert(level.behind == 0, vim.inspect(level))
    assert(result.behind == 2 and result.rev == to:sub(1, 7), vim.inspect(result))
    assert(result.from == from and result.to == to, vim.inspect(result))
end

function T.a_branch_version_follows_that_branch()
    local source = upstream()
    git(source, "checkout", "-q", "-b", "other")
    git(source, "checkout", "-q", "main")
    local main, other = install("main", source, "main"), install("other", source, "other")
    git(source, "checkout", "-q", "other")
    commit(source, "second")
    git(source, "checkout", "-q", "main")
    local main_result, other_result = check(main), check(other)
    assert(
        main_result.behind == 0 and other_result.behind == 1,
        vim.inspect({ main_result, other_result })
    )
end

function T.a_tag_version_follows_that_tag()
    local source = upstream()
    git(source, "tag", "v1")
    local r = install("tagged", source, "v1")
    commit(source, "second")
    git(source, "tag", "-f", "v1")
    commit(source, "third")
    local result = check(r)
    assert(result.behind == 1, vim.inspect(result))
end

-- The highest tag in the range, as vim.pack would update to.
function T.a_version_range_follows_its_highest_tag()
    local source = upstream()
    git(source, "tag", "v1.0.0")
    local r = install("ranged", source, vim.version.range("1"))
    commit(source, "second")
    git(source, "tag", "v1.1.0")
    commit(source, "third")
    git(source, "tag", "v2.0.0")
    local result = check(r)
    local to = git(source, "rev-parse", "v1.1.0^{commit}")
    assert(result.behind == 1 and result.to == to, vim.inspect(result))
end

-- vim.pack.get with info waits on git in the main loop, freezing the dashboard.
function T.checking_never_blocks_on_vim_pack_info()
    local r = repo()
    commit(r.upstream, "second")
    local get = vim.pack.get
    vim.pack.get = function(names, opts)
        assert((opts or {}).info == false, "blocking vim.pack.get")
        return get(names, opts)
    end
    local ok, result = pcall(check, r)
    vim.pack.get = get
    assert(ok and result.behind == 1, vim.inspect(result))
end

function T.a_failing_fetch_or_a_gone_branch_says_so()
    local source = upstream()
    git(source, "branch", "gone")
    local gone = install("gone", source, "gone")
    git(source, "branch", "-D", "gone")
    git(gone.clone, "branch", "-rd", "origin/gone")
    local unknown, unknown_err = check(gone)
    local r = repo()
    vim.fn.delete(r.upstream, "rf")
    local failed, failed_err = check(r)
    assert(unknown == nil and unknown_err == "no gone", vim.inspect({ unknown, unknown_err }))
    assert(failed == nil and failed_err == "fetch failed", vim.inspect({ failed, failed_err }))
end

local function shown()
    local view = require("pack.view")
    view.open()
    local win = vim.api.nvim_get_current_win()
    assert(
        vim.wait(10000, function()
            return not spinning(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"))
        end, 5),
        "still checking"
    )
    return win, table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end

function T.times_and_revisions_are_right_aligned()
    local behind, current = repo("behind"), repo("current")
    commit(behind.upstream, "second")
    local restore = fake_plugins({
        plugin("current", current.clone, true),
        plugin("behind", behind.clone, true),
    })
    startup.times = { UIEnter = 12.34 }
    local win = shown()
    local width = vim.api.nvim_win_get_width(win)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.api.nvim_win_close(win, true)
    restore()
    for _, text in ipairs({ "UIEnter", "current", "behind" }) do
        for _, line in ipairs(lines) do
            if line:find(text, 1, true) then
                assert(vim.fn.strdisplaywidth(line) == width - 2, vim.inspect({ width, line }))
            end
        end
    end
end

function T.the_window_is_65_wide_and_as_high_as_the_content_by_default()
    local restore, columns =
        fake_plugins({ plugin("current", repo("current").clone, true) }), vim.o.columns
    vim.o.columns = 200
    local win = shown()
    local width, height = vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_height(win)
    local line_count = vim.api.nvim_buf_line_count(0)
    vim.api.nvim_win_close(win, true)
    vim.o.columns = columns
    restore()
    assert(width == 65 and height == line_count, vim.inspect({ width, height, line_count }))
end

function T.the_size_is_columns_and_lines_from_one_and_fits_the_editor()
    local options = require("pack.config").options
    local restore = fake_plugins({ plugin("current", repo("current").clone, true) })
    options.width, options.height = 60, 10
    local fixed = shown()
    local fixed_size = { vim.api.nvim_win_get_width(fixed), vim.api.nvim_win_get_height(fixed) }
    vim.api.nvim_win_close(fixed, true)
    options.width, options.height = 500, 500
    local large = shown()
    local large_size = { vim.api.nvim_win_get_width(large), vim.api.nvim_win_get_height(large) }
    vim.api.nvim_win_close(large, true)
    options.height = 1
    local one = shown()
    local one_height = vim.api.nvim_win_get_height(one)
    vim.api.nvim_win_close(one, true)
    options.width, options.height = 65, nil
    restore()
    assert(vim.deep_equal(fixed_size, { 60, 10 }), vim.inspect(fixed_size))
    assert(one_height == 1, one_height)
    assert(large_size[1] < vim.o.columns and large_size[2] < vim.o.lines, vim.inspect(large_size))
end

-- Laid out again for the new editor size.
function T.the_window_is_recentred_and_refit_on_resize()
    local restore, columns =
        fake_plugins({ plugin("current", repo("current").clone, true) }), vim.o.columns
    local options = require("pack.config").options
    options.width = 0.5
    vim.o.columns = 200
    local win = shown()
    vim.o.columns = 100
    vim.api.nvim_exec_autocmds("VimResized", {})
    local width, col = vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_position(win)[2]
    vim.api.nvim_win_close(win, true)
    options.width, vim.o.columns = 65, columns
    restore()
    assert(width == 50 and col == 25, vim.inspect({ width, col }))
end

-- And a rule across the window, between blank lines, separates startup from the plugins.
function T.everything_inside_the_window_has_padding()
    local restore = fake_plugins({
        plugin("direct", repo("direct").clone, true),
        plugin("plenary", repo("plenary").clone, true, { dep = true }),
    })
    local win = shown()
    local width = vim.api.nvim_win_get_width(win)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.api.nvim_win_close(win, true)
    restore()
    assert(lines[1] == "" and lines[#lines] == "", vim.inspect(lines))
    for i = 2, #lines - 1 do
        assert(lines[i]:sub(1, 2) == "  ", vim.inspect(lines[i]))
    end
    assert(lines[2] == "  \u{f0e7} Startup", vim.inspect(lines[2]))
    local rule, titles = "  " .. ("─"):rep(width - 4), {}
    for i, line in ipairs(lines) do
        if line == rule then
            assert(lines[i - 1] == "  " and lines[i + 1] == "  ", vim.inspect(lines))
            table.insert(titles, (lines[i + 2]:match("%a+")))
        end
    end
    assert(vim.deep_equal(titles, { "Eager" }), vim.inspect(lines))
end

function T.local_plugins_are_listed_after_the_downloaded_ones()
    local options = require("pack.config").options
    local dir = vim.fn.tempname()
    for _, name in ipairs({ "b.nvim", "a.nvim" }) do
        vim.fn.mkdir(dir .. "/" .. name, "p")
        vim.opt.runtimepath:append(dir .. "/" .. name)
    end
    vim.fn.mkdir(dir .. "/c.nvim/after", "p")
    vim.opt.runtimepath:append(dir .. "/c.nvim/after")
    options.local_dirs = { dir }
    local restore = fake_plugins({ plugin("current", repo("current").clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    options.local_dirs = {}
    restore()
    assert(text:find("Eager [3]", 1, true), text)
    local hatch = ("\u{2571}"):rep(7)
    assert(
        text:find("current[^\n]*\n   \u{f07b}  a%.nvim%s+" .. hatch .. "%s*\n   \u{f07b}  b%.nvim"),
        text
    )
    assert(not text:find("after", 1, true) and not text:find("c.nvim", 1, true), text)
end

-- Not the branch or tag a plugin follows.
function T.the_version_is_not_shown()
    local followed = plugin("current", repo("current").clone, true)
    followed.spec.version = "stable"
    local restore = fake_plugins({ followed })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(text:find("current", 1, true) and not text:find("stable%s+abcdef0"), text)
end

-- Updates show in a column kept for them, so the window and the columns stay put.
function T.updates_do_not_move_the_columns()
    local behind = repo("behind")
    commit(behind.upstream, "second")
    local function current_line(list)
        local restore = fake_plugins(list)
        local win, text = shown()
        local width = vim.api.nvim_win_get_width(win)
        vim.api.nvim_win_close(win, true)
        restore()
        return width, text:match("[^\n]*current[^\n]*")
    end
    local current = plugin("current", repo("current").clone, true)
    local plain_width, plain = current_line({ current })
    local updates_width, updates = current_line({ current, plugin("behind", behind.clone, true) })
    assert(plain_width == updates_width and plain == updates, vim.inspect({ plain, updates }))
end

-- Git lengthens a short hash that is ambiguous, which would push its row out of line.
function T.target_hashes_are_cut_to_seven_characters()
    local check_all = updates.check_all
    updates.check_all = function(list, each)
        each(list[1], { behind = 12, rev = "06aa01dd" })
        each(list[2], { behind = 0, rev = "abcdef0" })
        return vim.async.run(function() end)
    end
    local restore = fake_plugins({ plugin("behind", "", true), plugin("current", "", true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    updates.check_all = check_all
    restore()
    local behind, current = text:match("([^\n]*behind[^\n]*)"), text:match("([^\n]*current[^\n]*)")
    assert(
        behind:find("↑12  06aa01d$")
            and vim.fn.strdisplaywidth(behind) == vim.fn.strdisplaywidth(current),
        vim.inspect({ behind, current })
    )
end

-- No update count, deferred section or local plugins without any.
function T.what_there_is_none_of_is_left_out()
    local restore = fake_plugins({ plugin("current", repo("current").clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(text:find("Eager [1]\n", 1, true) and not text:find("update", 1, true), text)
    assert(not text:find("Deferred [", 1, true), text)
    assert(not text:find("\u{f07b}", 1, true), text)
end

-- The groups on the line that has the text: over the whole line, and by the text they cover.
local function groups_of(buf, text)
    local namespace = vim.api.nvim_create_namespace("pack")
    for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
        if line:find(text, 1, true) then
            local groups = {}
            for _, mark in
                ipairs(
                    vim.api.nvim_buf_get_extmarks(
                        buf,
                        namespace,
                        { i - 1, 0 },
                        { i - 1, -1 },
                        { details = true }
                    )
                )
            do
                groups.line = groups.line or mark[4].line_hl_group
                if mark[4].hl_group then
                    groups[line:sub(mark[3] + 1, mark[4].end_col)] = mark[4].hl_group
                end
            end
            return groups
        end
    end
end

function T.only_the_type_icons_are_green_when_up_to_date_and_yellow_when_behind()
    local behind, current = repo("behind"), repo("current")
    commit(behind.upstream, "second")
    local restore = fake_plugins({
        plugin("current", current.clone, true),
        plugin("behind", behind.clone, true),
    })
    local win, text = shown()
    local buf = vim.api.nvim_win_get_buf(win)
    local current_groups, behind_groups = groups_of(buf, "current  "), groups_of(buf, "behind  ")
    vim.api.nvim_win_close(win, true)
    restore()
    assert(
        current_groups.line == nil and current_groups["\u{f1b2}"] == "PackUpToDate",
        vim.inspect(current_groups)
    )
    assert(
        behind_groups.line == nil and behind_groups["\u{f1b2}"] == "PackUpdate",
        vim.inspect(behind_groups)
    )
    assert(text:find("\n   \u{f1b2}  current", 1, true), text)
    assert(text:find("\n   \u{f1b2}  behind", 1, true), text)
end

function T.load_times_totals_and_startup_values_have_their_groups()
    local loads = require("pack.add").loads
    loads.current = { time = 1.5, deferred = false }
    startup.times = { UIEnter = 12.34 }
    local restore = fake_plugins({ plugin("current", repo("current").clone, true) })
    local win = shown()
    local buf = vim.api.nvim_win_get_buf(win)
    local namespace = vim.api.nvim_create_namespace("pack")
    local highlighted = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, namespace, 0, -1, { details = true })) do
        if mark[4].hl_group then
            local text = mark[4].hl_group
                .. " "
                .. vim.api.nvim_buf_get_text(
                    buf,
                    mark[2],
                    mark[3],
                    mark[4].end_row,
                    mark[4].end_col,
                    {}
                )[1]
            highlighted[text] = (highlighted[text] or 0) + 1
        end
    end
    vim.api.nvim_win_close(win, true)
    restore()
    loads.current = nil
    local links = {}
    for _, name in ipairs({ "PackValue", "PackStartupValue", "PackUpToDate", "PackUpdate" }) do
        table.insert(links, vim.api.nvim_get_hl(0, { name = name, link = true }).link)
    end
    assert(
        vim.deep_equal(links, { "Comment", "NormalFloat", "DiagnosticOk", "DiagnosticWarn" }),
        vim.inspect(links)
    )
    assert(
        highlighted["PackStartupValue 12.3 ms"] == 1 and highlighted["PackValue 1.5 ms"] == 2,
        vim.inspect(highlighted)
    )
end

function T.pack_add_remote_flattens_deps_before_parents_and_tags_them()
    local add = vim.pack.add
    local received, received_opts ---@type table, table
    vim.pack.add = function(specs, opts)
        received, received_opts = specs, opts
    end
    local ok, err = pcall(require("pack").add_remote, {
        {
            src = "https://example.com/a",
            deps = { "https://example.com/shared", "https://example.com/dep" },
        },
        { src = "https://example.com/b", deps = { "https://example.com/shared" } },
        { src = "https://example.com/shared", version = "v2" },
    }, { load = true })
    vim.pack.add = add
    assert(ok, err)
    local srcs = vim.tbl_map(function(s)
        return s.src
    end, received)
    assert(
        vim.deep_equal(srcs, {
            "https://example.com/shared",
            "https://example.com/dep",
            "https://example.com/a",
            "https://example.com/b",
        }),
        vim.inspect(received)
    )
    assert(received[1].version == "v2" and received[1].data == nil, vim.inspect(received[1]))
    assert(received[2].data and received[2].data.dep == true, vim.inspect(received[2]))
    assert(received[3].deps == nil and received[3].data == nil, vim.inspect(received[3]))
    assert(received_opts and vim.is_callable(received_opts.load), vim.inspect(received_opts))
    -- Nested and cyclic ones once each.
    local a = { src = "https://example.com/a" }
    local b = { src = "https://example.com/b", deps = { a } }
    a.deps = { b }
    local flat = require("pack.add").flatten({ a })
    assert(
        #flat == 2
            and flat[1].src == "https://example.com/b"
            and flat[2].src == "https://example.com/a",
        vim.inspect(flat)
    )
end

-- Only owner/repo, not SSH sources.
function T.pack_add_remote_expands_github_shorthand_and_defaults_opts()
    local add = vim.pack.add
    local received, received_opts ---@type table, table
    vim.pack.add = function(specs, opts)
        received, received_opts = specs, opts
    end
    local ok, err = pcall(require("pack").add_remote, {
        "owner/plain",
        { "owner/tagged", dep = true, version = "main" },
        "https://codeberg.org/andyg/leap.nvim",
        "git@github.com:owner/ssh.git",
    })
    vim.pack.add = add
    assert(ok, err)
    assert(received[4].src == "git@github.com:owner/ssh.git", vim.inspect(received[4]))
    assert(received[1].src == "https://github.com/owner/plain", vim.inspect(received[1]))
    assert(
        received[2].src == "https://github.com/owner/tagged"
            and received[2].version == "main"
            and received[2].data
            and received[2].data.dep == true,
        vim.inspect(received[2])
    )
    assert(received[3].src == "https://codeberg.org/andyg/leap.nvim", vim.inspect(received[3]))
    assert(
        vim.is_callable(received_opts.load) and received_opts.confirm == false,
        vim.inspect(received_opts)
    )
end

function T.pack_add_remote_runs_configs_and_defer_remote_waits_for_vim_enter()
    local add, added, ran = vim.pack.add, {}, {}
    vim.pack.add = function(specs)
        for _, spec in ipairs(specs) do
            table.insert(added, spec.src)
        end
    end
    local ok, err = pcall(function()
        require("pack").add_remote({
            {
                "owner/parent",
                config = function()
                    table.insert(ran, "parent")
                end,
                deps = {
                    {
                        "owner/dep",
                        config = function()
                            table.insert(ran, "dep")
                        end,
                    },
                },
            },
        })
        require("pack").defer_remote({
            {
                "owner/later",
                config = function()
                    table.insert(ran, "later")
                end,
            },
        })
    end)
    assert(ok, err)
    assert(vim.deep_equal(ran, { "dep", "parent" }), vim.inspect(ran))
    assert(#added == 2, vim.inspect(added))
    vim.api.nvim_exec_autocmds("VimEnter")
    local done = vim.wait(1000, function()
        return #ran == 3
    end, 5)
    vim.pack.add = add
    assert(done, vim.inspect(ran))
    assert(vim.deep_equal(ran, { "dep", "parent", "later" }), vim.inspect(ran))
    assert(#added == 3 and added[3] == "https://github.com/owner/later", vim.inspect(added))
end

-- One failing still lets the rest configure, then fails with its error.
function T.pack_add_remote_runs_the_other_configs_after_one_fails()
    local add, ran = vim.pack.add, false
    vim.pack.add = function() end
    local ok, err = pcall(require("pack").add_remote, {
        {
            "owner/broken",
            config = function()
                error("broken", 0)
            end,
        },
        {
            "owner/fine",
            config = function()
                ran = true
            end,
        },
    })
    vim.pack.add = add
    assert(not ok and err == "broken" and ran, vim.inspect({ ok, err, ran }))
end

function T.loads_are_timed_and_split_into_eager_and_deferred()
    local add, loads = vim.pack.add, require("pack.add").loads
    vim.pack.add = function() end
    require("pack").add_remote({ { "owner/eager.nvim", config = function() end } })
    require("pack").defer_remote({ { "owner/later.nvim", config = function() end } })
    local done = vim.wait(1000, function()
        return loads["later.nvim"] ~= nil
    end, 5)
    vim.pack.add = add
    assert(done, vim.inspect(loads))
    assert(
        type(loads["eager.nvim"].time) == "number" and not loads["eager.nvim"].deferred,
        vim.inspect(loads)
    )
    assert(loads["later.nvim"].deferred, vim.inspect(loads))
    local dir = vim.fn.tempname() .. "/bare.nvim"
    vim.fn.mkdir(dir, "p")
    require("pack").add_local({ dir })
    require("pack.add").locals["bare.nvim"] = nil
    assert(loads["bare.nvim"] and not loads["bare.nvim"].deferred, vim.inspect(loads))
    local times = startup.times
    assert(times.Eager and times.Deferred and times.Eager < times.Deferred, vim.inspect(times))
end

-- And the plugins split into eager and deferred, with their total load time, counted only there.
function T.startup_shows_its_times_on_one_row()
    local loads = require("pack.add").loads
    local saved = vim.deepcopy(loads)
    for name in pairs(saved) do
        loads[name] = nil
    end
    loads.current, loads.later = { time = 1.5, deferred = false }, { time = 2, deferred = true }
    startup.times = { Eager = 12.34, UIEnter = 20, Deferred = 30 }
    local restore = fake_plugins({
        plugin("current", repo("current").clone, true),
        plugin("later", repo("later").clone, true),
    })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    loads.current, loads.later = nil, nil
    for name, load in pairs(saved) do
        loads[name] = load
    end
    assert(text:find("\n   Eager  12%.3 ms%s+UIEnter  20%.0 ms%s+Deferred  30%.0 ms\n"), text)
    assert(not text:find("Plugins", 1, true), text)
    assert(text:find("Eager %[1%]%s+1%.5 ms%s*\n[^\n]+current%s+1%.5 ms%s+abcdef0"), text)
    assert(text:find("Deferred %[1%]%s+2%.0 ms%s*\n[^\n]+later"), text)
end

-- A section's total load time ends where its plugins' times do, not over their revisions.
function T.section_load_time_lines_up_with_the_plugins()
    local loads = require("pack.add").loads
    local saved = loads.current
    loads.current = { time = 1.5, deferred = false }
    local restore = fake_plugins({ plugin("current", repo("current").clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    loads.current = saved
    local total = text:match("([^\n]*Eager[^\n]*1%.5 ms)")
    local row = text:match("([^\n]*current%s+1%.5 ms)")
    assert(total and row and #total:gsub("[\128-\191]", "") == #row:gsub("[\128-\191]", ""), text)
end

function T.pack_defer_local_loads_rtp_immediately_and_defers_config()
    local options = require("pack.config").options
    local root = vim.fn.tempname()
    local dir = root .. "/lazy-local.nvim"
    vim.fn.mkdir(dir, "p")
    options.local_dirs = { root }
    local configured = false
    require("pack").defer_local({
        {
            "lazy-local",
            config = function()
                configured = true
            end,
        },
    })
    assert(
        vim.tbl_contains(vim.opt.runtimepath:get(), dir) and not configured,
        vim.inspect(configured)
    )
    vim.api.nvim_exec_autocmds("VimEnter")
    assert(
        vim.wait(1000, function()
            return configured
        end, 5),
        "config did not run after VimEnter"
    )
    options.local_dirs = {}
    require("pack.add").locals["lazy-local.nvim"] = nil
end

function T.pack_add_remote_runs_build_hooks_on_install_and_update()
    local add, built = vim.pack.add, {}
    vim.pack.add = function() end
    local ok, err = pcall(require("pack").add_remote, {
        {
            "owner/built",
            build = function(data)
                table.insert(built, data.kind)
            end,
        },
    })
    vim.pack.add = add
    assert(ok, err)
    local src = "https://github.com/owner/built"
    for _, kind in ipairs({ "install", "update", "delete" }) do
        vim.api.nvim_exec_autocmds("PackChanged", {
            data = { kind = kind, path = "/tmp", spec = { src = src, name = "built" } },
        })
    end
    assert(vim.deep_equal(built, { "install", "update" }), vim.inspect(built))
end

-- vim.pack installs all of the lockfile on the first add, so a later add's build runs for what it installed then.
function T.pack_builds_what_an_earlier_add_installed()
    local add, built = vim.pack.add, {}
    local src = "https://github.com/owner/later-built"
    -- Installed by the first add only, like from the lockfile.
    vim.pack.add = function()
        vim.pack.add = function() end
        vim.api.nvim_exec_autocmds("PackChanged", {
            data = { kind = "install", path = "/tmp", spec = { src = src, name = "later-built" } },
        })
    end
    local ok, err = pcall(function()
        require("pack").add_remote({ "owner/first" })
        require("pack").add_remote({
            {
                "owner/later-built",
                build = function(data)
                    table.insert(built, data.kind)
                end,
                config = function()
                    table.insert(built, "config")
                end,
            },
        })
    end)
    vim.pack.add = add
    assert(ok, err)
    assert(vim.deep_equal(built, { "install", "config" }), vim.inspect(built))
end

function T.pack_add_local_resolves_names_loads_after_and_lists_them()
    local options = require("pack.config").options
    local root = vim.fn.tempname()
    local dir = root .. "/my-local.nvim"
    vim.fn.mkdir(dir .. "/after", "p")
    options.local_dirs = { root }
    local configured = false
    require("pack").add_local({
        {
            "my-local",
            config = function()
                configured = true
            end,
        },
    })
    local rtp = vim.opt.runtimepath:get()
    assert(configured, "config did not run")
    assert(vim.tbl_contains(rtp, dir) and vim.tbl_contains(rtp, dir .. "/after"), vim.inspect(rtp))
    local restore = fake_plugins({ plugin("current", repo("current").clone, true) })
    local win, text = shown()
    local groups = groups_of(vim.api.nvim_win_get_buf(win), "my-local.nvim")
    vim.api.nvim_win_close(win, true)
    options.local_dirs = {}
    require("pack.add").locals["my-local.nvim"] = nil
    restore()
    local hatch = ("\u{2571}"):rep(7)
    assert(text:find("\n   \u{f07b}  my%-local%.nvim[^\n]+" .. hatch .. "%s*\n"), text)
    assert(groups["\u{f07b}"] == "PackUpToDate" and groups[hatch] == "PackDim", vim.inspect(groups))
end

function T.dependencies_have_their_own_icon()
    local direct_repo, dep_repo = repo("direct"), repo("plenary")
    commit(dep_repo.upstream, "second")
    local restore = fake_plugins({
        plugin("direct", direct_repo.clone, true),
        plugin("plenary", dep_repo.clone, true, { dep = true }),
    })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(text:find("Eager [2] · \u{f03d4} 1\n", 1, true), text)
    assert(text:find("\u{f1b2}  direct", 1, true), text)
    assert(text:find("\n   \u{f1b3}  plenary%s+↑1  " .. ("%x"):rep(7) .. "\n"), text)
end

-- One spinner per section heading while its plugins are fetched, none on the plugins' rows.
function T.a_spinner_shows_on_the_section_heading_while_the_state_is_fetched()
    local restore = fake_plugins({
        plugin("current", repo("current").clone, true),
        plugin("other", repo("other").clone, true),
    })
    require("pack.view").open()
    local fetching = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    local done = wait_done()
    vim.api.nvim_win_close(0, true)
    restore()
    local frame = fetching:match("Eager %[2%] (%S+)\n")
    local _, spinners = fetching:gsub(vim.pesc(frame or "\0"), "")
    assert(frame and spinning(frame) and spinners == 1, fetching)
    assert(fetching:find("\n   \u{f1b2}  current", 1, true), fetching)
    assert(done:find("\n   \u{f1b2}  current", 1, true) and not spinning(done), done)
end

local function read_all(path)
    local f = assert(io.open(path, "rb"))
    local data = f:read("*a")
    f:close()
    return data
end

-- Before VimEnter, like a -c command, which the tests here run after.
function T.pack_flush_runs_deferred_callbacks_synchronously()
    local root = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
    local script = ("set rtp^=%s,%s/../shared.nvim | lua "):format(root, root)
        .. "local ran = {} require('pack').defer(function() ran[1] = true end) "
        .. "io.stdout:write(tostring(ran[1] or false)) require('pack').flush() "
        .. "io.stdout:write(' ' .. tostring(ran[1] or false))"
    local result = vim.system(
        { "nvim", "--clean", "--headless", "-c", script, "-c", "qa!" },
        { text = true }
    )
        :wait()
    assert(result.stdout == "false true", vim.inspect(result))
end

-- One failing still lets the rest load, then fails with its error.
function T.pack_flush_runs_the_rest_after_one_fails()
    local root = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
    local script = ("set rtp^=%s,%s/../shared.nvim | lua "):format(root, root)
        .. "local ran = false require('pack').defer(function() error('broken', 0) end) "
        .. "require('pack').defer(function() ran = true end) "
        .. "local ok, err = pcall(require('pack').flush) "
        .. "io.stdout:write(tostring(ok) .. ' ' .. tostring(err) .. ' ' .. tostring(ran))"
    local result = vim.system(
        { "nvim", "--clean", "--headless", "-c", script, "-c", "qa!" },
        { text = true }
    )
        :wait()
    assert(result.stdout == "false broken true", vim.inspect(result))
end

function T.pack_check_returns_pending_updates_and_errors()
    local behind, current, broken = repo("behind"), repo("current"), repo("broken")
    local from = git(behind.clone, "rev-parse", "HEAD")
    commit(behind.upstream, "second")
    local to = git(behind.upstream, "rev-parse", "HEAD")
    git(broken.clone, "remote", "set-url", "origin", "/nonexistent/pack-test-repo")
    local restore = fake_plugins({
        plugin("behind", behind.clone, true),
        plugin("current", current.clone, true),
        plugin("broken", broken.clone, true),
    })
    local report = require("pack").check()
    local filtered = require("pack").check({ "current", "broken" })
    restore()
    assert(#filtered.updates == 0 and #filtered.errors == 1, vim.inspect(filtered))
    assert(#report.updates == 1, vim.inspect(report))
    local item = report.updates[1]
    assert(
        item.name == "behind"
            and item.path == behind.clone
            and item.from == from
            and item.to == to
            and item.behind == 1
            and #item.log == 1
            and item.log[1]:find("second", 1, true)
            and item.stat:find("file", 1, true),
        vim.inspect(item)
    )
    assert(#report.errors == 1 and report.errors[1].name == "broken", vim.inspect(report.errors))
end

-- What the check fetched, offline, with vim.pack writing it to the lockfile.
function T.pack_apply_updates_to_the_reviewed_commit_offline()
    local r = repo("oil.nvim")
    local first = git(r.clone, "rev-parse", "HEAD")
    commit(r.upstream, "reviewed")
    local reviewed = git(r.upstream, "rev-parse", "HEAD")
    check(r)
    local res = assert(require("pack").apply({ ["oil.nvim"] = reviewed:sub(1, 10) }))
    local lock = vim.json.decode(read_all(vim.go.packlockfile))
    assert(
        #res.applied == 1 and res.applied[1].from == first and res.applied[1].to == reviewed,
        vim.inspect(res)
    )
    assert(git(r.clone, "rev-parse", "HEAD") == reviewed, "not at the reviewed commit")
    assert(lock.plugins["oil.nvim"].rev == reviewed, vim.inspect(lock.plugins["oil.nvim"]))
end

-- A commit fetched after the review would be what vim.pack updates to, so it refuses and says what to do.
function T.pack_apply_refuses_when_more_was_fetched_since_the_review()
    local r = repo("oil.nvim")
    local first = git(r.clone, "rev-parse", "HEAD")
    commit(r.upstream, "reviewed")
    local reviewed = git(r.upstream, "rev-parse", "HEAD")
    commit(r.upstream, "unreviewed")
    local unreviewed = git(r.upstream, "rev-parse", "HEAD")
    check(r)
    local ok, err = pcall(require("pack").apply, { ["oil.nvim"] = reviewed })
    -- Only the message, as an agent running the command headless reads it.
    vim.v.errmsg = ""
    vim.cmd("silent! Pack apply oil.nvim=" .. reviewed)
    local expected = ("Pack: oil.nvim moved to %s since review, run :Pack check oil.nvim"):format(
        unreviewed:sub(1, 7)
    )
    assert(not ok and err == expected, tostring(err))
    assert(vim.v.errmsg == expected, vim.v.errmsg)
    assert(git(r.clone, "rev-parse", "HEAD") == first, "updated anyway")
end

function T.pack_apply_rejects_non_hex_refs_unknown_plugins_and_unfetched_commits()
    local r = repo("oil.nvim")
    commit(r.upstream, "unfetched")
    local unfetched = git(r.upstream, "rev-parse", "HEAD")
    local pack = require("pack")

    local ok_empty = pcall(pack.apply, {})
    local ok_unknown = pcall(pack.apply, { nope = unfetched })
    local ok_branch = pcall(pack.apply, { ["oil.nvim"] = "origin/main" })
    local ok_flag = pcall(pack.apply, { ["oil.nvim"] = "--all" })
    local ok_short = pcall(pack.apply, { ["oil.nvim"] = "abcdef" })
    local ok_unfetched = pcall(pack.apply, { ["oil.nvim"] = unfetched })
    local ok_missing = pcall(vim.cmd, "Pack apply")
    local ok_unpaired = pcall(vim.cmd, "Pack apply oil.nvim")

    assert(
        not ok_empty
            and not ok_unknown
            and not ok_branch
            and not ok_flag
            and not ok_short
            and not ok_unfetched
            and not ok_missing
            and not ok_unpaired
    )
end

function T.pack_check_and_apply_work_end_to_end_headless()
    local root = vim.fn.tempname()
    local upstream = root .. "/upstream"
    local opt = root .. "/data/nvim/site/pack/core/opt"
    local clone = opt .. "/demo"
    local config_dir = root .. "/nvim"
    vim.fn.mkdir(upstream, "p")
    vim.fn.mkdir(opt, "p")
    vim.fn.mkdir(config_dir, "p")

    git(upstream, "init", "-q", "-b", "main")
    commit(upstream, "first")
    local first = git(upstream, "rev-parse", "HEAD")
    git(root, "clone", "-q", "file://" .. upstream, clone)
    git(clone, "checkout", "-q", "--detach", "HEAD")
    commit(upstream, "second")
    local second = git(upstream, "rev-parse", "HEAD")

    local lock_path = config_dir .. "/nvim-pack-lock.json"
    local f = assert(io.open(lock_path, "wb"))
    f:write(
        vim.json.encode({ plugins = { demo = { rev = first, src = "file://" .. upstream } } })
            .. "\n"
    )
    f:close()

    local repo_root =
        vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))))
    local built_marker = root .. "/built"
    local init_path = root .. "/init.lua"
    vim.fn.writefile({
        ("vim.opt.runtimepath:prepend(%q)"):format(repo_root .. "/shared.nvim"),
        ("vim.opt.runtimepath:prepend(%q)"):format(repo_root .. "/pack.nvim"),
        'require("pack").setup()',
        ("require('pack').defer_remote({ { src = %q, name = 'demo', build = %q } })"):format(
            "file://" .. upstream,
            "touch " .. built_marker
        ),
    }, init_path)

    local env = { XDG_CONFIG_HOME = root, XDG_DATA_HOME = root .. "/data" }
    local check_res = vim.system({
        "nvim",
        "-u",
        init_path,
        "--headless",
        "-c",
        "Pack check",
        "-c",
        'if v:errmsg != "" | cq | endif',
        "-c",
        "qa",
    }, { text = true, env = env }):wait()
    assert(check_res.code == 0, check_res.stderr)
    local report = vim.json.decode(check_res.stdout)
    assert(
        #report.updates == 1 and report.updates[1].from == first and report.updates[1].to == second,
        vim.inspect(report)
    )

    local apply_res = vim.system({
        "nvim",
        "-u",
        init_path,
        "--headless",
        "-c",
        "Pack apply demo=" .. second,
        "-c",
        'if v:errmsg != "" | cq | endif',
        "-c",
        "qa",
    }, { text = true, env = env }):wait()
    assert(apply_res.code == 0, apply_res.stderr)
    local applied = vim.json.decode(apply_res.stdout)
    assert(#applied.applied == 1 and applied.applied[1].to == second, vim.inspect(applied))
    assert(git(clone, "rev-parse", "HEAD") == second, git(clone, "rev-parse", "HEAD"))
    assert(vim.uv.fs_stat(built_marker) ~= nil, "deferred build hook did not run")
    local lock = vim.json.decode(read_all(lock_path))
    assert(lock.plugins.demo.rev == second, vim.inspect(lock))
end

return T
