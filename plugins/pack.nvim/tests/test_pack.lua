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

-- An upstream and its clone, as vim.pack has it: detached at the commit.
local function repo()
    local dir = vim.fn.tempname()
    local upstream, clone = dir .. "/upstream", dir .. "/clone"
    vim.fn.mkdir(upstream, "p")
    git(upstream, "init", "-q", "-b", "main")
    commit(upstream, "first")
    git(dir, "clone", "-q", upstream, clone)
    git(clone, "checkout", "-q", "--detach", "HEAD")
    return { upstream = upstream, clone = clone }
end

local function check(path, version)
    local plugin = { spec = { name = "x", version = version }, path = path }
    local result, err, done
    updates.check(plugin, function(...)
        result, err = ...
        done = true
    end)
    assert(
        vim.wait(10000, function()
            return done
        end, 5),
        "no result"
    )
    return result, err
end

local function plugin(name, path, active, data)
    return {
        spec = { name = name, data = data },
        path = path,
        rev = "abcdef0123456789",
        active = active,
    }
end

local function fake_plugins(list)
    local get = vim.pack.get
    vim.pack.get = function(names)
        if not names then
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

function T.setup_defines_the_command()
    assert(vim.fn.exists(":Pack") == 2)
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
    for _, frame in ipairs({ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }) do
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
    local behind, current = repo(), repo()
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
        seen_updating = text:find("updating...", 1, true) ~= nil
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
    assert(text:find("Eager %(2%)%s+1 updated"), text)
    assert(
        text:find(
            "\u{f1b2}  behind%s+"
                .. new_rev:sub(1, 7)
                .. "%s+updated abcdef0 %-> "
                .. new_rev:sub(1, 7)
        ),
        text
    )
end

function T.updates_are_allowed_by_default()
    assert(require("pack.config").options.disable_updates == false)
end

function T.disabled_updates_refuse_update_and_apply_without_touching_anything()
    local options = require("pack.config").options
    options.disable_updates = true
    local update_ok, update_err, apply_ok, apply_err
    local calls = recording_update(function()
        update_ok, update_err = pcall(vim.cmd, "Pack update")
        apply_ok, apply_err = pcall(require("pack").apply, { ["oil.nvim"] = "abcdef0" })
    end)
    options.disable_updates = false
    assert(not update_ok and tostring(update_err):find("updates are disabled", 1, true), update_err)
    assert(not apply_ok and tostring(apply_err):find("updates are disabled", 1, true), apply_err)
    assert(#calls == 0, vim.inspect(calls))
    assert(#vim.api.nvim_list_wins() == 1, "opened a window")
end

function T.disable_updates_can_be_a_function_asked_each_time()
    local options = require("pack.config").options
    local disabled = true
    options.disable_updates = function()
        return disabled
    end
    local first = pcall(require("pack").apply, { ["oil.nvim"] = "abcdef0" })
    disabled = false
    local second, err = pcall(require("pack").apply, { ["oil.nvim"] = "abcdef0" })
    options.disable_updates = false
    assert(not first, "applied while disabled")
    assert(not tostring(err):find("updates are disabled", 1, true), err)
    assert(not second, "unknown commit should still fail on its own")
end

function T.pack_update_with_names_updates_those()
    local current = repo()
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
    local behind = repo()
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
    local behind = repo()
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
        vim.api.nvim_echo({ { "other" } }, false, {})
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
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local calls = recording_update(function()
        vim.cmd("Pack update")
        wait_done()
    end)
    require("pack.view").close()
    restore()
    assert(#calls == 0, vim.inspect(calls))
end

function T.pack_opens_the_dashboard_with_or_without_the_name()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local before = #vim.api.nvim_list_wins()
    local counts = {}
    for _, command in ipairs({ "Pack", "Pack dashboard" }) do
        vim.cmd(command)
        table.insert(counts, #vim.api.nvim_list_wins() - before)
        require("pack.view").close()
    end
    restore()
    assert(vim.deep_equal(counts, { 1, 1 }), vim.inspect(counts))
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

function T.pack_clean_removes_inactive_plugins_and_closes_dashboard()
    local restore = fake_plugins({
        plugin("active.nvim", repo().clone, true),
        plugin("unused-b.nvim", "x", false),
        plugin("unused-a.nvim", "x", false),
    })
    local before = #vim.api.nvim_list_wins()
    vim.cmd("Pack")
    local calls = recording_del(function()
        vim.cmd("Pack clean")
    end)
    local open = #vim.api.nvim_list_wins() - before
    restore()
    assert(open == 0, open)
    assert(
        #calls == 1 and vim.deep_equal(calls[1][1], { "unused-a.nvim", "unused-b.nvim" }),
        vim.inspect(calls)
    )
end

function T.pack_clean_notifies_when_nothing_is_inactive()
    local restore = fake_plugins({ plugin("active.nvim", "x", true) })
    local notify, message = vim.notify, nil
    vim.notify = function(text, level)
        message = { text, level }
    end
    local calls = recording_del(function()
        vim.cmd("Pack clean")
    end)
    vim.notify = notify
    restore()
    assert(#calls == 0, vim.inspect(calls))
    assert(
        message
            and message[1]:find("nothing to clean", 1, true)
            and message[2] == vim.log.levels.INFO,
        vim.inspect(message)
    )
end

function T.pack_clean_with_names_removes_those()
    local calls = recording_del(function()
        vim.cmd("Pack clean unused.nvim")
    end)
    assert(#calls == 1 and vim.deep_equal(calls[1][1], { "unused.nvim" }), vim.inspect(calls))
end

function T.the_startup_time_is_recorded_at_each_event()
    startup.start()
    vim.api.nvim_exec_autocmds("VimEnter", {})
    vim.api.nvim_exec_autocmds("UIEnter", {})
    local vim_enter, ui_enter = startup.times.VimEnter, startup.times.UIEnter
    assert(vim_enter and ui_enter and ui_enter >= vim_enter, vim.inspect(startup.times))
end

function T.a_plugin_behind_its_upstream_says_how_far()
    local r = repo()
    commit(r.upstream, "second")
    commit(r.upstream, "third")
    local result = check(r.clone)
    assert(result.behind == 2, vim.inspect(result))
    assert(result.rev == git(r.upstream, "rev-parse", "--short", "HEAD"), vim.inspect(result))
end

function T.a_plugin_at_its_upstream_is_not_behind()
    local result = check(repo().clone)
    assert(result.behind == 0, vim.inspect(result))
end

function T.a_branch_version_follows_that_branch()
    local r = repo()
    git(r.upstream, "checkout", "-q", "-b", "other")
    commit(r.upstream, "second")
    git(r.upstream, "checkout", "-q", "main")
    local main = check(r.clone, "main")
    local other = check(r.clone, "other")
    assert(main.behind == 0 and other.behind == 1, vim.inspect({ main, other }))
end

function T.a_tag_version_follows_that_tag()
    local r = repo()
    commit(r.upstream, "second")
    git(r.upstream, "tag", "v1")
    commit(r.upstream, "third")
    local result = check(r.clone, "v1")
    assert(result.behind == 1, vim.inspect(result))
end

function T.a_version_range_is_not_checked()
    local result, err = check(repo().clone, vim.version.range("1.0"))
    assert(result == "unchecked" and err == nil, vim.inspect({ result, err }))
end

function T.a_failing_fetch_says_so()
    local r = repo()
    vim.fn.delete(r.upstream, "rf")
    local result, err = check(r.clone)
    assert(result == nil and err == "fetch failed", vim.inspect({ result, err }))
end

function T.an_unknown_branch_says_so()
    local result, err = check(repo().clone, "nope")
    assert(result == nil and err == "no nope", vim.inspect({ result, err }))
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

function T.the_window_shows_startup_the_plugins_and_the_updates()
    local behind, current = repo(), repo()
    commit(behind.upstream, "second")
    local restore = fake_plugins({
        plugin("current", current.clone, true),
        plugin("behind", behind.clone, true),
    })
    startup.times = { VimEnter = 12.34 }
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(text:find("VimEnter%s+12%.3 ms"), text)
    assert(text:find("Eager %(2%)%s+1 update"), text)
    assert(text:find("behind%s+abcdef0%s+%+1 %-> "), text)
    assert(not text:find("Updates", 1, true), text)
end

function T.times_counts_and_revisions_are_right_aligned()
    local behind, current = repo(), repo()
    commit(behind.upstream, "second")
    local restore = fake_plugins({
        plugin("current", current.clone, true),
        plugin("behind", behind.clone, true),
    })
    startup.times = { VimEnter = 12.34 }
    local win = shown()
    local width = vim.api.nvim_win_get_width(win)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.api.nvim_win_close(win, true)
    restore()
    for _, text in ipairs({ "VimEnter", "Eager", "current", "behind" }) do
        for _, line in ipairs(lines) do
            if line:find(text, 1, true) then
                assert(vim.fn.strdisplaywidth(line) == width - 2, vim.inspect({ width, line }))
            end
        end
    end
end

function T.the_window_is_thirty_percent_wide_and_as_high_as_the_content_by_default()
    local restore, columns = fake_plugins({ plugin("current", repo().clone, true) }), vim.o.columns
    vim.o.columns = 200
    local win = shown()
    local width, height = vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_height(win)
    local line_count = vim.api.nvim_buf_line_count(0)
    vim.api.nvim_win_close(win, true)
    vim.o.columns = columns
    restore()
    assert(width == 60 and height == line_count, vim.inspect({ width, height, line_count }))
end

function T.the_size_is_columns_and_lines_above_one_and_fits_the_editor()
    local options = require("pack.config").options
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    options.width, options.height = 60, 10
    local fixed = shown()
    local fixed_size = { vim.api.nvim_win_get_width(fixed), vim.api.nvim_win_get_height(fixed) }
    vim.api.nvim_win_close(fixed, true)
    options.width, options.height = 500, 500
    local large = shown()
    local large_size = { vim.api.nvim_win_get_width(large), vim.api.nvim_win_get_height(large) }
    vim.api.nvim_win_close(large, true)
    options.width, options.height = 0.3, nil
    restore()
    assert(vim.deep_equal(fixed_size, { 60, 10 }), vim.inspect(fixed_size))
    assert(large_size[1] < vim.o.columns and large_size[2] < vim.o.lines, vim.inspect(large_size))
end

function T.everything_inside_the_window_has_padding()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win = shown()
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.api.nvim_win_close(win, true)
    restore()
    assert(lines[1] == "" and lines[#lines] == "", vim.inspect(lines))
    for i = 2, #lines - 1 do
        assert(lines[i]:sub(1, 2) == "  ", vim.inspect(lines[i]))
    end
    assert(lines[2] == "  \u{f0e7} Startup", vim.inspect(lines[2]))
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
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    options.local_dirs = {}
    restore()
    assert(text:find("Eager (3)", 1, true), text)
    assert(text:find("current[^\n]*\n    \u{f07b}  a%.nvim%s*\n    \u{f07b}  b%.nvim%s*\n"), text)
    assert(not text:find("after", 1, true) and not text:find("c.nvim", 1, true), text)
end

function T.without_local_dirs_there_are_no_local_plugins()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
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
    local behind, current = repo(), repo()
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
    assert(text:find("    \u{f1b2}  current", 1, true), text)
    assert(text:find("    \u{f1b2}  behind", 1, true), text)
end

function T.the_groups_are_linked_by_the_plugin_and_the_theme_overrides_them()
    local up_to_date = vim.api.nvim_get_hl(0, { name = "PackUpToDate", link = true })
    local update = vim.api.nvim_get_hl(0, { name = "PackUpdate", link = true })
    assert(
        up_to_date.link == "DiagnosticOk" and update.link == "DiagnosticWarn",
        vim.inspect({ up_to_date, update })
    )
end

function T.load_times_totals_and_startup_values_have_their_groups()
    local loads = require("pack.add").loads
    loads.current = { time = 1.5, deferred = false }
    startup.times = { VimEnter = 12.34 }
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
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
    local value_link = vim.api.nvim_get_hl(0, { name = "PackValue", link = true }).link
    local startup_link = vim.api.nvim_get_hl(0, { name = "PackStartupValue", link = true }).link
    assert(
        value_link == "Comment" and startup_link == "NormalFloat",
        vim.inspect({ value_link, startup_link })
    )
    assert(
        highlighted["PackStartupValue 12.3 ms"] == 1 and highlighted["PackValue 1.5 ms"] == 2,
        vim.inspect(highlighted)
    )
end

function T.nothing_behind_shows_no_update_count()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(text:find("Eager (1)\n", 1, true) and not text:find("update", 1, true), text)
end

function T.opening_twice_keeps_one_window()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local before = #vim.api.nvim_list_wins()
    require("pack.view").open()
    require("pack.view").open()
    local count = #vim.api.nvim_list_wins() - before
    require("pack.view").close()
    restore()
    assert(count == 1, count)
end

function T.pack_add_remote_flattens_deps_before_parents_and_tags_them()
    local add, received, received_opts = vim.pack.add, nil, nil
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
end

function T.pack_add_remote_expands_github_shorthand_and_defaults_opts()
    local add, received, received_opts = vim.pack.add, nil, nil
    vim.pack.add = function(specs, opts)
        received, received_opts = specs, opts
    end
    local ok, err = pcall(require("pack").add_remote, {
        "owner/plain",
        { "owner/tagged", dep = true, version = "main" },
        "https://codeberg.org/andyg/leap.nvim",
    })
    vim.pack.add = add
    assert(ok, err)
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
    vim.api.nvim_exec_autocmds("VimEnter", {})
    local done = vim.wait(1000, function()
        return #ran == 3
    end, 5)
    vim.pack.add = add
    assert(done, vim.inspect(ran))
    assert(vim.deep_equal(ran, { "dep", "parent", "later" }), vim.inspect(ran))
    assert(#added == 3 and added[3] == "https://github.com/owner/later", vim.inspect(added))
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
    assert(type(startup.times.Loaded) == "number", vim.inspect(startup.times))
end

function T.startup_shows_times_and_plugin_counts_in_three_columns()
    local loads = require("pack.add").loads
    local saved = vim.deepcopy(loads)
    for name in pairs(saved) do
        loads[name] = nil
    end
    loads.current, loads.later = { time = 1.5, deferred = false }, { time = 2, deferred = true }
    startup.times = { VimEnter = 12.34, UIEnter = 20, Loaded = 30 }
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    loads.current, loads.later = nil, nil
    for name, load in pairs(saved) do
        loads[name] = load
    end
    assert(text:find("VimEnter%s+12%.3 ms%s+Loaded%s+30%.0 ms%s+Eager%s+1\n"), text)
    assert(text:find("UIEnter%s+20%.0 ms%s+Plugins%s+2%s+Deferred%s+1\n"), text)
    assert(text:find("current%s+1%.5 ms%s+abcdef0"), text)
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
    vim.api.nvim_exec_autocmds("VimEnter", {})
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
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win, text = shown()
    local groups = groups_of(vim.api.nvim_win_get_buf(win), "my-local.nvim")
    vim.api.nvim_win_close(win, true)
    options.local_dirs = {}
    require("pack.add").locals["my-local.nvim"] = nil
    restore()
    assert(text:find("    \u{f07b}  my-local.nvim", 1, true), text)
    assert(groups["\u{f07b}"] == "PackUpToDate", vim.inspect(groups))
end

function T.pack_add_handles_nested_and_cyclic_deps()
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

function T.dependencies_have_their_own_icon()
    local direct_repo, dep_repo = repo(), repo()
    commit(dep_repo.upstream, "second")
    local restore = fake_plugins({
        plugin("direct", direct_repo.clone, true),
        plugin("plenary", dep_repo.clone, true, { dep = true }),
    })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(text:find("Eager %(2%)%s+1 update"), text)
    assert(text:find("\u{f1b2}  direct", 1, true), text)
    assert(text:find("    \u{f1b3}  plenary%s+abcdef0%s+%+1 %-> "), text)
end

function T.a_rule_across_the_window_separates_startup_from_the_plugins()
    local restore = fake_plugins({
        plugin("direct", repo().clone, true),
        plugin("plenary", repo().clone, true, { dep = true }),
    })
    local win = shown()
    local width = vim.api.nvim_win_get_width(win)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.api.nvim_win_close(win, true)
    restore()
    local rule, titles = "  " .. ("─"):rep(width - 4), {}
    for i, line in ipairs(lines) do
        if line == rule then
            assert(lines[i - 1] == "  " and lines[i + 1] == "  ", vim.inspect(lines))
            table.insert(titles, (lines[i + 2]:match("%a+")))
        end
    end
    assert(vim.deep_equal(titles, { "Eager" }), vim.inspect(lines))
end

function T.a_spinner_shows_left_of_the_icon_while_the_state_is_fetched()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    require("pack.view").open()
    local fetching = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    local done = wait_done()
    vim.api.nvim_win_close(0, true)
    restore()
    local frame = fetching:match("\n  (%S+) \u{f1b2}  current")
    assert(frame and spinning(frame) and not fetching:find("checking", 1, true), fetching)
    assert(done:find("\n    \u{f1b2}  current", 1, true), done)
end

function T.without_deferred_plugins_the_section_is_hidden()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(not text:find("Deferred (", 1, true), text)
end

function T.plugins_are_split_into_eager_and_deferred_with_their_total_load_time()
    local loads = require("pack.add").loads
    loads.current, loads.later = { time = 1.5, deferred = false }, { time = 2, deferred = true }
    local restore = fake_plugins({
        plugin("current", repo().clone, true),
        plugin("later", repo().clone, true),
    })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    loads.current, loads.later = nil, nil
    assert(text:find("Eager %(1%)%s+1%.5 ms\n[^\n]+current"), text)
    assert(text:find("Deferred %(1%)%s+2%.0 ms\n[^\n]+later"), text)
end

function T.q_closes_the_window()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local before = #vim.api.nvim_list_wins()
    require("pack.view").open()
    press("q")
    local count = #vim.api.nvim_list_wins() - before
    restore()
    assert(count == 0, count)
end

local function with_temp_lockfile(lock, fn)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    local path = dir .. "/nvim-pack-lock.json"
    local f = assert(io.open(path, "wb"))
    f:write(vim.json.encode(lock) .. "\n")
    f:close()
    local stdpath = vim.fn.stdpath
    vim.fn.stdpath = function(what)
        if what == "config" then
            return dir
        end
        return stdpath(what)
    end
    local ok, err = pcall(fn, path)
    vim.fn.stdpath = stdpath
    assert(ok, err)
end

local function read_all(path)
    local f = assert(io.open(path, "rb"))
    local data = f:read("*a")
    f:close()
    return data
end

function T.pack_flush_runs_deferred_callbacks_synchronously()
    local ran = false
    local old = vim.v.vim_did_enter
    if old == 1 then
        require("pack").defer(function()
            ran = true
        end)
        require("pack").flush()
        assert(
            vim.wait(1000, function()
                return ran
            end, 5),
            "deferred callback did not run"
        )
    else
        require("pack").defer(function()
            ran = true
        end)
        assert(not ran)
        require("pack").flush()
        assert(ran, "flush did not run deferred callback")
    end
end

function T.updates_check_returns_full_from_and_to_shas()
    local r = repo()
    local from = git(r.clone, "rev-parse", "HEAD")
    commit(r.upstream, "second")
    local to = git(r.upstream, "rev-parse", "HEAD")
    local result = check(r.clone)
    assert(result.from == from and result.to == to and result.behind == 1, vim.inspect(result))
end

function T.pack_check_returns_pending_updates_unchecked_and_errors()
    local behind, current, broken = repo(), repo(), repo()
    local from = git(behind.clone, "rev-parse", "HEAD")
    commit(behind.upstream, "second")
    local to = git(behind.upstream, "rev-parse", "HEAD")
    git(broken.clone, "remote", "set-url", "origin", "/nonexistent/pack-test-repo")
    local ranged = {
        spec = { name = "ranged", version = vim.version.range("1.0") },
        path = current.clone,
        rev = from,
        active = true,
    }
    local restore = fake_plugins({
        plugin("behind", behind.clone, true),
        plugin("current", current.clone, true),
        plugin("broken", broken.clone, true),
        ranged,
    })
    local report = require("pack").check()
    restore()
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
    assert(vim.deep_equal(report.unchecked, { "ranged" }), vim.inspect(report.unchecked))
    assert(#report.errors == 1 and report.errors[1].name == "broken", vim.inspect(report.errors))
end

function T.pack_check_filters_by_names()
    local a, b = repo(), repo()
    commit(a.upstream, "second")
    commit(b.upstream, "second")
    local restore = fake_plugins({
        plugin("alpha", a.clone, true),
        plugin("beta", b.clone, true),
    })
    local report = require("pack").check({ "beta" })
    restore()
    assert(#report.updates == 1 and report.updates[1].name == "beta", vim.inspect(report))
end

function T.pack_apply_pins_reviewed_sha_offline_via_lockfile()
    local r = repo()
    local first = git(r.clone, "rev-parse", "HEAD")
    commit(r.upstream, "reviewed")
    local reviewed = git(r.upstream, "rev-parse", "HEAD")
    git(r.clone, "fetch", "--quiet", "origin")
    -- Simulate an unreviewed commit pushed and even fetched after review.
    commit(r.upstream, "unreviewed")
    git(r.clone, "fetch", "--quiet", "origin")

    local restore = fake_plugins({ plugin("oil.nvim", r.clone, true) })
    with_temp_lockfile(
        { plugins = { ["oil.nvim"] = { rev = first, src = r.upstream } } },
        function(lock_path)
            local seen_lock_rev
            local calls = recording_update(function()
                local res = require("pack").apply({ ["oil.nvim"] = reviewed:sub(1, 10) })
                assert(
                    #res.applied == 1
                        and res.applied[1].from == first
                        and res.applied[1].to == reviewed,
                    vim.inspect(res)
                )
            end, function()
                seen_lock_rev = vim.json.decode(read_all(lock_path)).plugins["oil.nvim"].rev
            end)
            assert(seen_lock_rev == reviewed, vim.inspect(seen_lock_rev))
            assert(
                #calls == 1
                    and vim.deep_equal(calls[1][1], { "oil.nvim" })
                    and vim.deep_equal(
                        calls[1][2],
                        { offline = true, force = true, target = "lockfile" }
                    ),
                vim.inspect(calls)
            )
        end
    )
    restore()
end

function T.pack_apply_rejects_non_hex_refs_unknown_plugins_and_unfetched_commits()
    local r = repo()
    commit(r.upstream, "unfetched")
    local unfetched = git(r.upstream, "rev-parse", "HEAD")
    local restore = fake_plugins({ plugin("oil.nvim", r.clone, true) })
    local pack = require("pack")

    local ok_empty = pcall(pack.apply, {})
    local ok_unknown = pcall(pack.apply, { nope = unfetched })
    local ok_branch = pcall(pack.apply, { ["oil.nvim"] = "origin/main" })
    local ok_flag = pcall(pack.apply, { ["oil.nvim"] = "--all" })
    local ok_short = pcall(pack.apply, { ["oil.nvim"] = "abcdef" })
    local ok_unfetched = pcall(pack.apply, { ["oil.nvim"] = unfetched })
    restore()

    assert(
        not ok_empty
            and not ok_unknown
            and not ok_branch
            and not ok_flag
            and not ok_short
            and not ok_unfetched
    )
end

function T.pack_apply_restores_lockfile_on_update_failure()
    local r = repo()
    local first = git(r.clone, "rev-parse", "HEAD")
    commit(r.upstream, "second")
    local second = git(r.upstream, "rev-parse", "HEAD")
    git(r.clone, "fetch", "--quiet", "origin")

    local restore = fake_plugins({ plugin("oil.nvim", r.clone, true) })
    with_temp_lockfile(
        { plugins = { ["oil.nvim"] = { rev = first, src = r.upstream } } },
        function(lock_path)
            local before_raw = read_all(lock_path)
            local update = vim.pack.update
            vim.pack.update = function()
                error("simulated failure")
            end
            local ok, err = pcall(require("pack").apply, { ["oil.nvim"] = second })
            vim.pack.update = update
            assert(not ok and tostring(err):find("simulated failure", 1, true), tostring(err))
            assert(read_all(lock_path) == before_raw, read_all(lock_path))
        end
    )
    restore()
end

function T.pack_apply_syncs_lockfile_on_partial_failure()
    local a, b = repo(), repo()
    local a_first, b_first = git(a.clone, "rev-parse", "HEAD"), git(b.clone, "rev-parse", "HEAD")
    commit(a.upstream, "second")
    commit(b.upstream, "second")
    local a_second, b_second =
        git(a.upstream, "rev-parse", "HEAD"), git(b.upstream, "rev-parse", "HEAD")
    git(a.clone, "fetch", "--quiet", "origin")
    git(b.clone, "fetch", "--quiet", "origin")

    local restore = fake_plugins({
        plugin("alpha", a.clone, true),
        plugin("beta", b.clone, true),
    })
    with_temp_lockfile({
        plugins = {
            alpha = { rev = a_first, src = a.upstream },
            beta = { rev = b_first, src = b.upstream },
        },
    }, function(lock_path)
        local update = vim.pack.update
        vim.pack.update = function()
            git(a.clone, "checkout", "--quiet", a_second)
            error("beta failed")
        end
        local ok = pcall(require("pack").apply, { alpha = a_second, beta = b_second })
        vim.pack.update = update
        assert(not ok)
        local after = vim.json.decode(read_all(lock_path)).plugins
        assert(after.alpha.rev == a_second and after.beta.rev == b_first, vim.inspect(after))
    end)
    restore()
end

function T.pack_apply_command_parses_pairs_and_rejects_bad_args()
    local r = repo()
    local first = git(r.clone, "rev-parse", "HEAD")
    commit(r.upstream, "second")
    local second = git(r.upstream, "rev-parse", "HEAD")
    git(r.clone, "fetch", "--quiet", "origin")

    local restore = fake_plugins({ plugin("oil.nvim", r.clone, true) })
    local ok_missing = pcall(vim.cmd, "Pack apply")
    local ok_bad = pcall(vim.cmd, "Pack apply oil.nvim")
    with_temp_lockfile(
        { plugins = { ["oil.nvim"] = { rev = first, src = r.upstream } } },
        function()
            local calls = recording_update(function()
                vim.cmd("Pack apply oil.nvim=" .. second)
            end)
            assert(#calls == 1 and vim.deep_equal(calls[1][1], { "oil.nvim" }), vim.inspect(calls))
        end
    )
    restore()
    assert(not ok_missing and not ok_bad)
end

function T.pack_check_and_apply_work_end_to_end_headless_and_pin_exact_sha()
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

    -- Push and fetch an unreviewed commit before applying the reviewed one.
    commit(upstream, "unreviewed")
    git(clone, "fetch", "--quiet", "origin")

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
