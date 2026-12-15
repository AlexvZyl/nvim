local M = {}

local async = vim.async

local function git(path, args)
    local command = vim.list_extend({ "git", "-C", path }, args)
    local result = async.await(3, vim.system, command, { text = true })
    async.await(vim.schedule)
    return result
end

-- Fetches like vim.pack, without blocking, then asks it for the revision an update would go to. Async: the result,
-- or nil and the error.
function M.check(plugin)
    local fetch = { "fetch", "--quiet", "--tags", "--force", "--recurse-submodules=yes", "origin" }
    if git(plugin.path, fetch).code ~= 0 then
        return nil, "fetch failed"
    end
    local info = vim.pack.get({ plugin.spec.name })[1]
    local from, to = info.rev, info.rev_to
    if not to then
        return nil, "no " .. tostring(plugin.spec.version or "default branch")
    end
    local counted = git(plugin.path, { "rev-list", "--count", from .. ".." .. to })
    if counted.code ~= 0 then
        return nil, "rev-list failed"
    end
    return { behind = tonumber(vim.trim(counted.stdout)), rev = to:sub(1, 7), from = from, to = to }
end

function M.details(path, from, to)
    local range = from .. ".." .. to
    local log_res = vim.system({ "git", "-C", path, "log", "--oneline", range }, { text = true })
        :wait()
    local stat_res = vim.system({ "git", "-C", path, "diff", "--stat", range }, { text = true })
        :wait()
    local log = {}
    if log_res.code == 0 and log_res.stdout and vim.trim(log_res.stdout) ~= "" then
        log = vim.split(vim.trim(log_res.stdout), "\n", { plain = true })
    end
    local stat = stat_res.code == 0 and vim.trim(stat_res.stdout or "") or ""
    return log, stat
end

-- Checks them all at once, calling each with every result. The task completes after the last.
function M.check_all(plugins, each)
    return async.run(function()
        for _, plugin in ipairs(plugins) do
            async.run(function()
                each(plugin, M.check(plugin))
            end)
        end
    end)
end

return M
