local M = {}

local async = vim.async

local function git(path, args)
    local command = vim.list_extend({ "git", "-C", path }, args)
    local result = async.await(3, vim.system, command, { text = true })
    async.await(vim.schedule)
    return result
end

local function rev(path, ref)
    local result = ref and git(path, { "rev-list", "-1", ref })
    return result and result.code == 0 and vim.trim(result.stdout) or nil
end

local function lines(path, args)
    local result = git(path, args)
    return result.code == 0 and vim.split(vim.trim(result.stdout), "\n", { trimempty = true }) or {}
end

-- The ref an update goes to, resolved like vim.pack does, as its own vim.pack.get waits on git in the main loop.
local function target(path, version)
    if not version then
        local head = git(path, { "rev-parse", "--abbrev-ref", "origin/HEAD" })
        return head.code == 0 and vim.trim(head.stdout) or nil
    elseif type(version) == "string" then
        local branches =
            lines(path, { "branch", "--remote", "--list", "--format=%(refname:short)" })
        return vim.tbl_contains(branches, "origin/" .. version) and "origin/" .. version or version
    end
    local best, best_version
    for _, tag in ipairs(lines(path, { "tag", "--list" })) do
        local parsed = vim.version.parse(tag, { strict = true })
        if parsed and version:has(parsed) and (not best_version or parsed > best_version) then
            best, best_version = tag, parsed
        end
    end
    return best
end

-- Fetches like vim.pack, without blocking, then finds the revision an update would go to. Async: the result,
-- or nil and the error.
function M.check(plugin)
    local fetch = { "fetch", "--quiet", "--tags", "--force", "--recurse-submodules=yes", "origin" }
    if git(plugin.path, fetch).code ~= 0 then
        return nil, "fetch failed"
    end
    local from, to =
        rev(plugin.path, "HEAD"), rev(plugin.path, target(plugin.path, plugin.spec.version))
    if not (from and to) then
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
