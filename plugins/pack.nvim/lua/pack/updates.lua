local M = {}

local function git(path, args, callback)
    local command = vim.list_extend({ "git", "-C", path }, args)
    vim.system(command, { text = true }, vim.schedule_wrap(callback))
end

-- What the plugin follows: a branch or tag, or the default branch. Version ranges are not checked.
local function candidates(version)
    if type(version) == "string" then
        return { "origin/" .. version, version }
    elseif version == nil then
        return { "origin/HEAD" }
    end
end

-- The first ref that exists, with its short hash.
local function resolve(path, refs, callback)
    local ref = table.remove(refs, 1)
    if not ref then
        return callback(nil)
    end
    git(path, { "rev-parse", "--verify", "--short", ref .. "^{commit}" }, function(result)
        if result.code == 0 then
            callback(ref, vim.trim(result.stdout))
        else
            resolve(path, refs, callback)
        end
    end)
end

-- Fetches the plugin and calls back with { behind = commits, rev = short hash of the latest }, "unchecked" for a version
-- range, or nil and the reason.
function M.check(plugin, callback)
    local refs = candidates(plugin.spec.version)
    if not refs then
        return callback("unchecked")
    end
    git(plugin.path, { "fetch", "--quiet", "origin" }, function(fetched)
        if fetched.code ~= 0 then
            return callback(nil, "fetch failed")
        end
        resolve(plugin.path, refs, function(ref, rev)
            if not ref then
                return callback(nil, "no " .. tostring(plugin.spec.version or "default branch"))
            end
            git(plugin.path, { "rev-list", "--count", "HEAD.." .. ref }, function(counted)
                if counted.code ~= 0 then
                    return callback(nil, "rev-list failed")
                end
                callback({ behind = tonumber(vim.trim(counted.stdout)), rev = rev })
            end)
        end)
    end)
end

-- Checks every plugin at once, calling each with its result as it arrives, then done.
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
