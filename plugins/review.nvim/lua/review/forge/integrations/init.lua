-- What the forge needs of an integration, which each in this directory extends.
---@class review.Thread
---@field id any
---@field node_id string? The forge's own id, where it needs one
---@field path string From the repo root
---@field line integer At the commit
---@field commit string
---@field resolved boolean
---@field draft boolean? Started in our pending review, so not replied to until submitted
---@field comments { id: any, author: string, body: string, time: integer?, node_id: string?, draft: boolean? }[] Time in seconds since the epoch

---@class review.Integration
---@field author string? Who our comments are by, so they can be edited
---@field approved boolean? Whether we approved the loaded pull or merge request
---@field submit fun(self: review.Integration, event: string, body: string, callback: fun(submitted: boolean?, reason: string?))? Submits our pending review, where the forge has them
---@field approve fun(self: review.Integration, body: string, callback: fun(approved: boolean?, reason: string?))? Approves the pull or merge request
local Integration = {}
Integration.__index = Integration

-- A class extending it, its methods falling back on these.
function Integration.extend()
    local class = setmetatable({}, Integration)
    class.__index = class
    return class
end

local function not_implemented(name)
    return function()
        error(name .. " is not implemented by this integration")
    end
end

-- Takes the forge options.
---@type fun(options: table): review.Integration
Integration.new = not_implemented("new")

-- Calls back with the threads of the open pull request from the branch into the base branch, or nil and why there
-- are none. Calls on_found with the request's name, like "merge request !12", once found and before its threads load.
---@type fun(self: review.Integration, branch: string, base: string, callback: fun(threads: review.Thread[]?, reason: string?), on_found: fun(name: string)?)
Integration.threads = not_implemented("threads")

-- Adds the reply to the thread, calling back with the comment, or nil and why.
---@type fun(self: review.Integration, thread: review.Thread, body: string, callback: fun(comment: table?, reason: string?))
Integration.reply = not_implemented("reply")

-- Starts a thread on the thread's line at its commit, with the body as its first comment, calling back with the
-- thread, or nil and why.
---@type fun(self: review.Integration, branch: string, thread: review.Thread, body: string, callback: fun(thread: review.Thread?, reason: string?))
Integration.start = not_implemented("start")

-- Sets the body of our comment of the index, calling back with the comment, or nil and why.
---@type fun(self: review.Integration, thread: review.Thread, index: integer, body: string, callback: fun(comment: table?, reason: string?))
Integration.edit = not_implemented("edit")

-- Deletes our comment of the index, and the thread with its last comment, calling back with true, or nil and why.
---@type fun(self: review.Integration, thread: review.Thread, index: integer, callback: fun(deleted: boolean?, reason: string?))
Integration.delete = not_implemented("delete")

-- Resolves or unresolves the thread, calling back with true, or nil and why.
---@type fun(self: review.Integration, thread: review.Thread, resolved: boolean, callback: fun(resolved: boolean?, reason: string?))
Integration.resolve = not_implemented("resolve")

-- Helpers for those through a forge's command

-- Why the command failed: what the forge said was wrong when its output has it, else what the command said.
function Integration.failure(command, result)
    local ok, body = pcall(vim.json.decode, result.stdout or "", { luanil = { object = true } })
    if ok and type(body) == "table" and body.message then
        local details = vim.tbl_map(function(error)
            return type(error) == "table" and error.message or tostring(error)
        end, body.errors or {})
        return ("%s failed: %s"):format(
            command[1],
            table.concat(vim.list_extend({ body.message }, details), ": ")
        )
    end
    local output = vim.trim(result.stderr ~= "" and result.stderr or result.stdout or "")
    return command[1] .. " failed: " .. output
end

-- Runs the command, calling back with its JSON output decoded, true when it has none, or nil and why it failed.
-- Tests replace it to answer without the forge.
function Integration:run(command, callback)
    self.jobs = self.jobs or {}
    local job
    local started, reason = pcall(vim.system, command, { text = true }, function(result)
        vim.schedule(function()
            -- Cancelled.
            if not self.jobs[job] then
                return
            end
            self.jobs[job] = nil
            if result.code ~= 0 then
                return callback(nil, Integration.failure(command, result))
            end
            local output = vim.trim(result.stdout)
            if output == "" then
                return callback(true)
            end
            local ok, decoded =
                pcall(vim.json.decode, output, { luanil = { object = true, array = true } })
            if not ok then
                return callback(nil, "Could not read what " .. command[1] .. " gave: " .. decoded)
            end
            callback(decoded)
        end)
    end)
    if started then
        job = reason
        self.jobs[job] = true
        return
    end
    -- Like the command not installed, said without where it was raised.
    do
        vim.schedule(function()
            callback(nil, command[1] .. " failed: " .. tostring(reason):gsub("^[^:]+:%d+: ", ""))
        end)
    end
end

-- Kills the commands running, never calling them back, like on switching branch.
function Integration:cancel()
    for job in pairs(self.jobs or {}) do
        job:kill("sigterm")
    end
    self.jobs = {}
end

-- Seconds since the epoch of an ISO 8601 time like forges give, in UTC or with an offset.
function Integration.epoch(iso)
    local year, month, day, hour, min, sec, zone = (iso or ""):match(
        "^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)[%.%d]*(.*)$"
    )
    if not year then
        return nil
    end
    local sign, zone_hours, zone_minutes = zone:match("^([+-])(%d%d):?(%d%d)$")
    local offset = sign and (sign == "+" and 1 or -1) * (zone_hours * 3600 + zone_minutes * 60) or 0
    -- os.time reads the fields as local time, so this many seconds off UTC.
    local fields = { year = year, month = month, day = day, hour = hour, min = min, sec = sec }
    local as_local = os.time(fields)
    local local_offset = os.time(os.date("*t", as_local) --[[@as osdateparam]])
        - os.time(os.date("!*t", as_local) --[[@as osdateparam]])
    return as_local + local_offset - offset
end

return Integration
