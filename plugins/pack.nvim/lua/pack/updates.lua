local M = {}

local function git(path, args, callback)
    local command = vim.list_extend({ "git", "-C", path }, args)
    vim.system(command, { text = true }, vim.schedule_wrap(callback))
end

local function candidates(version)
    if type(version) == "string" then
        return { "origin/" .. version, version }
    elseif version == nil then
        return { "origin/HEAD" }
    end
end

local function resolve(path, refs, callback)
    local ref = table.remove(refs, 1)
    if not ref then
        return callback(nil)
    end
    git(path, { "rev-parse", "--verify", ref .. "^{commit}" }, function(result)
        if result.code == 0 then
            callback(ref, vim.trim(result.stdout))
        else
            resolve(path, refs, callback)
        end
    end)
end

function M.check(plugin, callback)
    local refs = candidates(plugin.spec.version)
    if not refs then
        return callback("unchecked")
    end
    git(plugin.path, { "fetch", "--quiet", "origin" }, function(fetched)
        if fetched.code ~= 0 then
            return callback(nil, "fetch failed")
        end
        resolve(plugin.path, refs, function(ref, to)
            if not ref then
                return callback(nil, "no " .. tostring(plugin.spec.version or "default branch"))
            end
            git(plugin.path, { "rev-parse", "HEAD^{commit}", "--short", to }, function(revs)
                if revs.code ~= 0 then
                    return callback(nil, "rev-parse failed")
                end
                local lines = vim.split(vim.trim(revs.stdout), "\n", { plain = true })
                local from, short = lines[1], lines[2]
                git(plugin.path, { "rev-list", "--count", from .. ".." .. to }, function(counted)
                    if counted.code ~= 0 then
                        return callback(nil, "rev-list failed")
                    end
                    callback({
                        behind = tonumber(vim.trim(counted.stdout)),
                        rev = short,
                        from = from,
                        to = to,
                    })
                end)
            end)
        end)
    end)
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

function M.check_all(plugins, each, done)
    local pending = #plugins
    if pending == 0 then
        return done()
    end
    for _, plugin in ipairs(plugins) do
        M.check(plugin, function(result, err)
            each(plugin, result, err)
            pending = pending - 1
            if pending == 0 then
                done()
            end
        end)
    end
end

return M
