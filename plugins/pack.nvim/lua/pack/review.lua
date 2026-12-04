local add = require("pack.add")
local config = require("pack.config")
local updates = require("pack.updates")

local M = {}

local function lockfile_path()
    return vim.fs.joinpath(vim.fn.stdpath("config"), "nvim-pack-lock.json")
end

local function read_file(path)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local data = f:read("*a")
    f:close()
    return data
end

local function write_file(path, data)
    local f, err = io.open(path, "wb")
    if not f then
        error("Pack: failed to write " .. path .. ": " .. tostring(err), 2)
    end
    f:write(data)
    f:close()
end

local function reset_pack_lock_cache()
    -- vim.pack caches plugin_lock once per process, so clear it to re-read our updated lockfile.
    local i = 1
    while true do
        local name = debug.getupvalue(vim.pack.update, i)
        if not name then
            return false
        end
        if name == "plugin_lock" then
            debug.setupvalue(vim.pack.update, i, nil)
            return true
        end
        i = i + 1
    end
end

local function git_rev(path, rev)
    local res = vim.system(
        { "git", "-C", path, "rev-parse", "--verify", "--quiet", rev .. "^{commit}" },
        { text = true }
    ):wait()
    if res.code ~= 0 then
        return nil
    end
    return vim.trim(res.stdout)
end

function M.check(names)
    add.flush()
    local list = vim.pack.get(names and #names > 0 and names or nil, { info = false })
    table.sort(list, function(a, b)
        return a.spec.name < b.spec.name
    end)

    local results, errs, done = {}, {}, false
    updates.check_all(list, function(plugin, result, err)
        results[plugin.spec.name] = result
        errs[plugin.spec.name] = err
    end, function()
        done = true
    end)

    if not vim.wait(60000, function()
        return done
    end, 10) then
        error("Pack: timed out checking updates", 2)
    end

    local pending, unchecked, errors = {}, {}, {}
    for _, plugin in ipairs(list) do
        local name = plugin.spec.name
        local result = results[name]
        if type(result) == "table" then
            if result.behind > 0 then
                local log, stat = updates.details(plugin.path, result.from, result.to)
                table.insert(pending, {
                    name = name,
                    path = plugin.path,
                    from = result.from,
                    to = result.to,
                    behind = result.behind,
                    log = log,
                    stat = stat,
                })
            end
        elseif result == "unchecked" then
            table.insert(unchecked, name)
        else
            table.insert(errors, { name = name, reason = errs[name] or tostring(result) })
        end
    end

    return { updates = pending, unchecked = unchecked, errors = errors }
end

function M.apply(targets)
    add.flush()
    if type(targets) ~= "table" or next(targets) == nil then
        error("Pack: no targets to apply", 2)
    end

    local installed = {}
    for _, plugin in ipairs(vim.pack.get(nil, { info = false })) do
        installed[plugin.spec.name] = plugin
    end

    local names = vim.tbl_keys(targets)
    table.sort(names)

    local resolved, before = {}, {}
    for _, name in ipairs(names) do
        local plugin = installed[name]
        if not plugin then
            error("Pack: unknown plugin " .. tostring(name), 2)
        end
        local sha = targets[name]
        if type(sha) ~= "string" or #sha < 7 or #sha > 40 or not sha:match("^[0-9a-fA-F]+$") then
            error("Pack: invalid commit hash for " .. name .. ": " .. tostring(sha), 2)
        end
        local full = git_rev(plugin.path, sha)
        if not full or not vim.startswith(full:lower(), sha:lower()) then
            error("Pack: commit not found locally for " .. name .. ": " .. sha, 2)
        end
        resolved[name] = full
        before[name] = git_rev(plugin.path, "HEAD") or plugin.rev
    end

    local path = lockfile_path()
    local raw = read_file(path)
    if not raw then
        error("Pack: lockfile not found: " .. path, 2)
    end

    local lock = vim.json.decode(raw)
    lock.plugins = lock.plugins or {}
    for _, name in ipairs(names) do
        lock.plugins[name] = lock.plugins[name] or { src = installed[name].spec.src }
        lock.plugins[name].rev = resolved[name]
    end
    write_file(path, vim.json.encode(lock) .. "\n")
    local reset = reset_pack_lock_cache()

    local ok, err =
        pcall(vim.pack.update, names, { offline = true, force = true, target = "lockfile" })
    if not ok then
        local changed, on_disk = false, {}
        for _, name in ipairs(names) do
            local current = git_rev(installed[name].path, "HEAD")
            if current and before[name] and current ~= before[name] then
                changed = true
            end
            on_disk[name] = current or before[name]
        end
        if not changed then
            write_file(path, raw)
        else
            local fallback = vim.json.decode(raw)
            fallback.plugins = fallback.plugins or {}
            for _, name in ipairs(names) do
                fallback.plugins[name] = fallback.plugins[name]
                    or { src = installed[name].spec.src }
                fallback.plugins[name].rev = on_disk[name]
            end
            write_file(path, vim.json.encode(fallback) .. "\n")
        end
        if reset then
            reset_pack_lock_cache()
        end
        error(err, 0)
    end

    if reset then
        for _, name in ipairs(names) do
            local actual = git_rev(installed[name].path, "HEAD")
            if actual ~= resolved[name] then
                error(
                    ("Pack: %s is at %s, expected %s"):format(
                        name,
                        tostring(actual),
                        resolved[name]
                    ),
                    2
                )
            end
        end
    end

    local applied = {}
    for _, name in ipairs(names) do
        table.insert(applied, { name = name, from = before[name], to = resolved[name] })
    end
    return { applied = applied }
end

function M.open_summary(result)
    if #result.updates == 0 and #result.errors == 0 then
        return vim.notify("Pack: all plugins up to date", vim.log.levels.INFO)
    end
    local lines = { "" }
    for _, item in ipairs(result.updates) do
        table.insert(
            lines,
            ("  %s  %s -> %s (+%d)"):format(
                item.name,
                item.from:sub(1, 7),
                item.to:sub(1, 7),
                item.behind
            )
        )
        for _, entry in ipairs(item.log) do
            table.insert(lines, "    " .. entry)
        end
        if item.stat ~= "" then
            for _, stat_line in ipairs(vim.split(item.stat, "\n", { plain = true })) do
                table.insert(lines, "    " .. stat_line)
            end
        end
        table.insert(lines, "")
    end
    for _, item in ipairs(result.errors) do
        table.insert(lines, ("  %s  error: %s"):format(item.name, item.reason))
    end
    if #result.errors > 0 then
        table.insert(lines, "")
    end

    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false

    local width = math.max(math.min(math.floor(vim.o.columns * 0.7), vim.o.columns - 4), 1)
    local height = math.max(math.min(#lines, math.floor(vim.o.lines * 0.7), vim.o.lines - 4), 1)
    local win = vim.api.nvim_open_win(buf, true, {
        relative = "editor",
        width = width,
        height = height,
        row = math.max(math.floor((vim.o.lines - height) / 2) - 1, 0),
        col = math.max(math.floor((vim.o.columns - width) / 2), 0),
        style = "minimal",
        border = config.options.border,
        title = " Pack Check ",
        title_pos = "center",
    })
    local function close()
        if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
        end
    end
    vim.keymap.set("n", "q", close, { buffer = buf, nowait = true })
    vim.keymap.set("n", "<Esc>", close, { buffer = buf, nowait = true })
end

return M
