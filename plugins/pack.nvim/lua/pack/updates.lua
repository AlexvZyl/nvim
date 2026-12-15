local M = {}

local async = vim.async

local function git(path, args)
    local command = vim.list_extend({ "git", "-C", path }, args)
    local result = async.await(3, vim.system, command, { text = true })
    async.await(vim.schedule)
    return result
end

local function candidates(version)
    if type(version) == "string" then
        return { "origin/" .. version, version }
    elseif version == nil then
        return { "origin/HEAD" }
    end
end

local function resolve(path, refs)
    for _, ref in ipairs(refs) do
        local result = git(path, { "rev-parse", "--verify", ref .. "^{commit}" })
        if result.code == 0 then
            return ref, vim.trim(result.stdout)
        end
    end
end

-- Async: the result, or nil and the error.
function M.check(plugin)
    local refs = candidates(plugin.spec.version)
    if not refs then
        return "unchecked"
    end
    if git(plugin.path, { "fetch", "--quiet", "origin" }).code ~= 0 then
        return nil, "fetch failed"
    end
    local ref, to = resolve(plugin.path, refs)
    if not ref then
        return nil, "no " .. tostring(plugin.spec.version or "default branch")
    end
    local revs = git(plugin.path, { "rev-parse", "HEAD^{commit}", "--short", to })
    if revs.code ~= 0 then
        return nil, "rev-parse failed"
    end
    local lines = vim.split(vim.trim(revs.stdout), "\n", { plain = true })
    local from, short = lines[1], lines[2]
    local counted = git(plugin.path, { "rev-list", "--count", from .. ".." .. to })
    if counted.code ~= 0 then
        return nil, "rev-list failed"
    end
    return { behind = tonumber(vim.trim(counted.stdout)), rev = short, from = from, to = to }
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
