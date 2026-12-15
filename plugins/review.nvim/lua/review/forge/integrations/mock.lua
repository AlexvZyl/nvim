-- A forge integration that keeps pull requests in a JSON file. For tests and trying it out.
---@class review.Mock: review.Integration
---@field file string
---@field delay integer Milliseconds
---@field request_id any? The pull request last loaded
local Mock = require("review.forge.integrations").extend()

-- The state: { requests = { { id, url, branch, threads } } }. A thread is { id, path, line, commit, resolved,
-- comments = { { author, body } } }, at a line of the file, by its repo path, at the commit.
-- Without the file, none. Unreadable, also with why.
function Mock.read(file)
    if not vim.uv.fs_stat(file) then
        return { requests = {} }
    end
    local ok, state = pcall(function()
        return vim.json.decode(table.concat(vim.fn.readfile(file), "\n"))
    end)
    if ok and type(state) == "table" and type(state.requests) == "table" then
        return state
    end
    return { requests = {} },
        ("Could not read the mock forge's %s: %s"):format(file, ok and "no requests" or state)
end

function Mock.write(file, state)
    vim.fs.mkdir(vim.fs.dirname(file), { parents = true })
    vim.fn.writefile({ vim.json.encode(state) }, file)
end

-- Takes the forge options. Replies are by git's user, and changes take the delay, like a forge's process.
function Mock.new(options)
    local user = require("review.git").run("config", "user.name")
    return setmetatable({
        file = options.mock_file,
        author = user and vim.trim(user) or "you",
        delay = options.mock_delay or 0,
    }, Mock)
end

-- Calls back later, like a forge's process would.
local function later(callback, ...)
    local results = { n = select("#", ...), ... }
    vim.schedule(function()
        callback(unpack(results, 1, results.n))
    end)
end

-- Changes the state after the delay, then calls back with what the change returns.
function Mock:change(callback, change)
    vim.defer_fn(function()
        local state, unreadable = Mock.read(self.file)
        -- Kept to fix rather than written over.
        if unreadable then
            return callback(nil, unreadable)
        end
        local result, reason = change(state)
        Mock.write(self.file, state)
        callback(result, reason)
    end, self.delay)
end

-- Calls back with the threads of the pull request from the branch into the base, or nil and why there are none.
-- Requests without a base are into any.
function Mock:threads(branch, base, callback, on_found)
    local state, unreadable = Mock.read(self.file)
    if unreadable then
        vim.notify(unreadable, vim.log.levels.WARN)
    end
    for _, request in ipairs(state.requests) do
        if request.branch == branch and (request.base == nil or request.base == base) then
            self.request_id = request.id
            self.approved = request.approved == true
            if on_found then
                on_found("pull request " .. request.id)
            end
            return later(callback, request.threads)
        end
    end
    self.approved = false
    later(callback, nil, "No pull request from " .. branch .. " into " .. base)
end

-- Adds the reply to the thread, calling back with the comment, or nil and why it was not added.
function Mock:reply(thread, body, callback)
    self:change(callback, function(state)
        for _, request in ipairs(state.requests) do
            for _, stored in ipairs(request.threads) do
                if stored.id == thread.id then
                    local comment = { author = self.author, body = body, time = os.time() }
                    table.insert(stored.comments, comment)
                    return comment
                end
            end
        end
        return nil, "No thread " .. thread.id
    end)
end

-- Starts a thread on the branch's pull request at the thread's line, calling back with it, or nil and why.
-- The one loaded, as the branch can have one into another base too.
function Mock:start(branch, thread, body, callback)
    self:change(callback, function(state)
        for _, request in ipairs(state.requests) do
            if request.id == self.request_id then
                local id = 0
                for _, other in ipairs(request.threads) do
                    id = math.max(id, tonumber(other.id) or 0)
                end
                local started = {
                    id = id + 1,
                    path = thread.path,
                    line = thread.line,
                    commit = thread.commit,
                    resolved = false,
                    comments = { { author = self.author, body = body, time = os.time() } },
                }
                table.insert(request.threads, started)
                return started
            end
        end
        return nil, "No pull request loaded"
    end)
end

-- The stored comment of the index, its thread and the thread's request, or nil and why when it is not ours.
local function own_comment(self, state, thread, index)
    for _, request in ipairs(state.requests) do
        for _, stored in ipairs(request.threads) do
            local comment = stored.id == thread.id and stored.comments[index]
            if comment and comment.author == self.author then
                return { comment = comment, thread = stored, request = request }
            elseif comment then
                return nil, "Not your comment"
            end
        end
    end
    return nil, "No comment " .. index .. " in thread " .. thread.id
end

-- Sets the body of the thread's comment of the index, when it is ours, calling back with the comment, or nil and why
-- it was not set.
function Mock:edit(thread, index, body, callback)
    self:change(callback, function(state)
        local own, reason = own_comment(self, state, thread, index)
        if not own then
            return nil, reason
        end
        own.comment.body = body
        return own.comment
    end)
end

-- Deletes the thread's comment of the index, when it is ours, and the thread with its last comment, calling back
-- with true, or nil and why it was not deleted.
function Mock:delete(thread, index, callback)
    self:change(callback, function(state)
        local own, reason = own_comment(self, state, thread, index)
        if not own then
            return nil, reason
        end
        table.remove(own.thread.comments, index)
        for position, other in ipairs(#own.thread.comments == 0 and own.request.threads or {}) do
            if other == own.thread then
                table.remove(own.request.threads, position)
                break
            end
        end
        return true
    end)
end

function Mock:resolve(thread, resolved, callback)
    self:change(callback, function(state)
        for _, request in ipairs(state.requests) do
            for _, stored in ipairs(request.threads) do
                if stored.id == thread.id then
                    stored.resolved = resolved
                    return true
                end
            end
        end
        return nil, "No thread " .. tostring(thread.id)
    end)
end

function Mock:approve(body, callback)
    self:change(callback, function(state)
        for _, request in ipairs(state.requests) do
            if request.id == self.request_id then
                request.approved = true
                if body ~= "" then
                    request.approval_body = body
                end
                return true
            end
        end
        return nil, "No pull request loaded"
    end)
end

return Mock
