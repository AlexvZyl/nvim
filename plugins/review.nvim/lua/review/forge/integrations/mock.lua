-- A forge integration that keeps pull requests in a JSON file. For tests and trying it out.
local Mock = {}
Mock.__index = Mock

-- The state: { requests = { { id, url, branch, threads } } }. A thread is { id, path, line, commit, resolved,
-- comments = { { author, body } } }, at a line of the file, by its repo path, at the commit.
function Mock.read(file)
    local ok, state = pcall(function()
        return vim.json.decode(table.concat(vim.fn.readfile(file), "\n"))
    end)
    return ok and type(state) == "table" and state or { requests = {} }
end

function Mock.write(file, state)
    vim.fn.mkdir(vim.fn.fnamemodify(file, ":h"), "p")
    vim.fn.writefile({ vim.json.encode(state) }, file)
end

-- Takes the forge options. Replies are by git's user.
function Mock.new(options)
    local user = require("review.git").run("config", "user.name")
    return setmetatable({ file = options.mock_file, author = user and vim.trim(user) or "you" }, Mock)
end

-- Calls back later, like a forge's process would.
local function later(callback, ...)
    local results = { n = select("#", ...), ... }
    vim.schedule(function()
        callback(unpack(results, 1, results.n))
    end)
end

-- Calls back with the threads of the branch's pull request, or nil and why there are none.
function Mock:threads(branch, callback)
    for _, request in ipairs(Mock.read(self.file).requests) do
        if request.branch == branch then
            return later(callback, request.threads)
        end
    end
    later(callback, nil, "No pull request for " .. branch)
end

-- Adds the reply to the thread, calling back with the comment, or nil and why it was not added.
function Mock:reply(thread, body, callback)
    local state = Mock.read(self.file)
    for _, request in ipairs(state.requests) do
        for _, stored in ipairs(request.threads) do
            if stored.id == thread.id then
                local comment = { author = self.author, body = body }
                table.insert(stored.comments, comment)
                Mock.write(self.file, state)
                return later(callback, comment)
            end
        end
    end
    later(callback, nil, "No thread " .. thread.id)
end

return Mock
