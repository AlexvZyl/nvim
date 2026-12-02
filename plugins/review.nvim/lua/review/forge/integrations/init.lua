-- What the forge needs of an integration, which each in this directory extends.
---@class review.Thread
---@field id any
---@field path string From the repo root
---@field line integer At the commit
---@field commit string
---@field resolved boolean
---@field comments { author: string, body: string, time: integer? }[] Time in seconds since the epoch

---@class review.Integration
---@field author string? Who our comments are by, so they can be edited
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

-- Calls back with the threads of the branch's pull request, or nil and why there are none.
---@type fun(self: review.Integration, branch: string, callback: fun(threads: review.Thread[]?, reason: string?))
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

return Integration
