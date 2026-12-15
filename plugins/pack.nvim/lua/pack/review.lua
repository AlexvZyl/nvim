local add = require("pack.add")
local config = require("pack.config")
local updates = require("pack.updates")

local M = {}

function M.check(names)
    add.flush()
    local list = vim.pack.get(names and #names > 0 and names or nil, { info = false })
    table.sort(list, function(a, b)
        return a.spec.name < b.spec.name
    end)

    local results, errs = {}, {}
    local check = updates.check_all(list, function(plugin, result, err)
        results[plugin.spec.name] = result
        errs[plugin.spec.name] = err
    end)
    if not check:pwait(60000) then
        check:close()
        error("Pack: timed out checking updates", 0)
    end

    local pending, errors = {}, {}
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
        else
            table.insert(errors, { name = name, reason = errs[name] or tostring(result) })
        end
    end

    return { updates = pending, errors = errors }
end

-- Updates offline to the reviewed commits, which vim.pack goes to only while they are what the last check fetched.
function M.apply(targets)
    add.flush()
    if type(targets) ~= "table" or next(targets) == nil then
        error("Pack: no targets to apply", 0)
    end
    local installed = {}
    for _, plugin in ipairs(vim.pack.get(nil, { info = false })) do
        installed[plugin.spec.name] = true
    end
    local names = vim.tbl_keys(targets)
    table.sort(names)
    for _, name in ipairs(names) do
        local sha = targets[name]
        if not installed[name] then
            error("Pack: unknown plugin " .. tostring(name), 0)
        elseif
            type(sha) ~= "string"
            or not sha:match("^" .. ("%x"):rep(7) .. "%x*$")
            or #sha > 40
        then
            error("Pack: invalid commit hash for " .. name .. ": " .. tostring(sha), 0)
        end
    end

    local before = {}
    for _, plugin in ipairs(vim.pack.get(names)) do
        local name, to = plugin.spec.name, plugin.rev_to or ""
        if not vim.startswith(to, targets[name]:lower()) then
            error(
                ("Pack: %s would update to %s, not the reviewed %s, as the last check fetched more. "):format(
                    name,
                    to:sub(1, 7),
                    targets[name]
                ) .. ("Run :Pack check %s and review again."):format(name),
                0
            )
        end
        before[name] = { from = plugin.rev, to = to }
    end
    vim.pack.update(names, { offline = true, force = true })

    local applied = {}
    for _, plugin in ipairs(vim.pack.get(names, { info = false })) do
        local name = plugin.spec.name
        if plugin.rev ~= before[name].to then
            error(("Pack: %s is at %s, expected %s"):format(name, plugin.rev, before[name].to), 0)
        end
        table.insert(applied, { name = name, from = before[name].from, to = before[name].to })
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
