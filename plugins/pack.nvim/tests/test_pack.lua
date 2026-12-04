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
    assert(vim.wait(10000, function()
        return done
    end, 5), "no result")
    return result, err
end

local function plugin(name, path, active, data)
    return { spec = { name = name, data = data }, path = path, rev = "abcdef0123456789", active = active }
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

local function wait_done()
    assert(vim.wait(10000, function()
        local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
        return not text:find("checking") and not text:find("updating")
    end, 5), "still busy")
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
    assert(calls[1][2] and calls[1][2].force == true and calls[1][2].offline == true, vim.inspect(calls[1][2]))
    assert(seen_updating, "did not show updating state")
    assert(text:find("Downloaded (2)  1 updated", 1, true), text)
    assert(text:find("\u{f111} behind%s+" .. new_rev:sub(1, 7) .. "%s+updated abcdef0 %-> " .. new_rev:sub(1, 7)), text)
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
    assert(after_win == win and after_count == before, vim.inspect({ win, after_win, before, after_count }))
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
        vim.api.nvim_echo({ { "Updating (1/1)" } }, true, { kind = "progress", source = "vim.pack" })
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
    assert(message and message[1]:find("nope") and message[2] == vim.log.levels.ERROR, vim.inspect(message))
end

function T.commands_and_plugin_names_complete()
    local restore = fake_plugins({
        plugin("oil.nvim", "x", true),
        plugin("leap.nvim", "x", false),
    })
    local commands = vim.fn.getcompletion("Pack ", "cmdline")
    local prefixed = vim.fn.getcompletion("Pack up", "cmdline")
    local names = vim.fn.getcompletion("Pack update o", "cmdline")
    local clean_names = vim.fn.getcompletion("Pack clean ", "cmdline")
    local none = vim.fn.getcompletion("Pack dashboard ", "cmdline")
    restore()
    assert(vim.deep_equal(commands, { "clean", "dashboard", "update" }), vim.inspect(commands))
    assert(vim.deep_equal(prefixed, { "update" }), vim.inspect(prefixed))
    assert(vim.deep_equal(names, { "oil.nvim" }), vim.inspect(names))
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
    assert(#calls == 1 and vim.deep_equal(calls[1][1], { "unused-a.nvim", "unused-b.nvim" }), vim.inspect(calls))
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
    assert(message and message[1]:find("nothing to clean", 1, true) and message[2] == vim.log.levels.INFO, vim.inspect(message))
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
    assert(vim.wait(10000, function()
        return not table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("checking")
    end, 5), "still checking")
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
    assert(text:find("VimEnter  12.3 ms", 1, true), text)
    assert(text:find("Downloaded (2)  1 update", 1, true), text)
    assert(text:find("behind%s+abcdef0%s+%+1 %-> "), text)
    assert(not text:find("Updates", 1, true), text)
end

function T.the_window_is_forty_percent_wide_and_sixty_percent_high_by_default()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win = shown()
    local width, height = vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_height(win)
    vim.api.nvim_win_close(win, true)
    restore()
    assert(width == 40 and height == 18, vim.inspect({ width, height }))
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
    options.width, options.height = 0.4, 0.6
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

function T.local_plugins_are_listed_apart_from_the_downloaded_ones()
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
    assert(text:find("Downloaded (1)", 1, true) and text:find("Local (2)", 1, true), text)
    assert(text:find("Local (2)\n    \u{f10c} a.nvim\n    \u{f10c} b.nvim\n", 1, true), text)
    assert(not text:find("after", 1, true) and not text:find("c.nvim", 1, true), text)
end

function T.without_local_dirs_there_are_no_local_plugins()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(text:find("Local (0)", 1, true), text)
end

-- The group of the line that has the text, over the whole line.
local function group_of(buf, text)
    local namespace = vim.api.nvim_create_namespace("pack")
    for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
        if line:find(text, 1, true) then
            local marks = vim.api.nvim_buf_get_extmarks(buf, namespace, { i - 1, 0 }, { i - 1, 0 }, { details = true })
            return marks[1] and marks[1][4].line_hl_group
        end
    end
end

function T.plugins_are_green_when_up_to_date_and_yellow_when_behind()
    local behind, current = repo(), repo()
    commit(behind.upstream, "second")
    local restore = fake_plugins({
        plugin("current", current.clone, true),
        plugin("behind", behind.clone, true),
    })
    local win, text = shown()
    local buf = vim.api.nvim_win_get_buf(win)
    local groups = {
        current = group_of(buf, "current  "),
        behind = group_of(buf, "behind  "),
    }
    vim.api.nvim_win_close(win, true)
    restore()
    assert(groups.current == "PackUpToDate" and groups.behind == "PackUpdate", vim.inspect(groups))
    assert(text:find("\u{f111} current", 1, true), text)
    assert(text:find("\u{f192} behind", 1, true), text)
end

function T.the_groups_are_linked_by_the_plugin_and_the_theme_overrides_them()
    local up_to_date = vim.api.nvim_get_hl(0, { name = "PackUpToDate", link = true })
    local update = vim.api.nvim_get_hl(0, { name = "PackUpdate", link = true })
    assert(up_to_date.link == "DiagnosticOk" and update.link == "DiagnosticWarn", vim.inspect({ up_to_date, update }))
end

function T.nothing_behind_shows_no_update_count()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(text:find("Downloaded (1)\n", 1, true) and not text:find("update", 1, true), text)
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
        { src = "https://example.com/a", deps = { "https://example.com/shared", "https://example.com/dep" } },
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
    assert(received_opts and received_opts.load == true, vim.inspect(received_opts))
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
    assert(received_opts.load == true and received_opts.confirm == false, vim.inspect(received_opts))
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
    assert(vim.tbl_contains(vim.opt.runtimepath:get(), dir) and not configured, vim.inspect(configured))
    vim.api.nvim_exec_autocmds("VimEnter", {})
    assert(vim.wait(1000, function()
        return configured
    end, 5), "config did not run after VimEnter")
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
    vim.api.nvim_win_close(win, true)
    options.local_dirs = {}
    require("pack.add").locals["my-local.nvim"] = nil
    restore()
    assert(text:find("Local (1)\n    \u{f10c} my-local.nvim", 1, true), text)
end

function T.pack_add_handles_nested_and_cyclic_deps()
    local a = { src = "https://example.com/a" }
    local b = { src = "https://example.com/b", deps = { a } }
    a.deps = { b }
    local flat = require("pack.add").flatten({ a })
    assert(#flat == 2 and flat[1].src == "https://example.com/b" and flat[2].src == "https://example.com/a", vim.inspect(flat))
end

function T.dependencies_are_listed_apart_from_direct_plugins()
    local direct_repo, dep_repo = repo(), repo()
    commit(dep_repo.upstream, "second")
    local restore = fake_plugins({
        plugin("direct", direct_repo.clone, true),
        plugin("plenary", dep_repo.clone, true, { dep = true }),
    })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(text:find("\u{f1b2} Downloaded (1)\n", 1, true), text)
    assert(text:find("\u{f1b3} Dependencies (1)  1 update", 1, true), text)
    assert(text:find("\u{f07b} Local (0)", 1, true), text)
    assert(text:find("\u{f192} plenary%s+abcdef0%s+%+1 %-> "), text)
end

function T.without_dependencies_the_section_is_hidden()
    local restore = fake_plugins({ plugin("current", repo().clone, true) })
    local win, text = shown()
    vim.api.nvim_win_close(win, true)
    restore()
    assert(not text:find("Dependencies", 1, true), text)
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

return T
