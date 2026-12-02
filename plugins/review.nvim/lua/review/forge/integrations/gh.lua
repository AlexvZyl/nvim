-- GitHub pull request threads through gh: read with GraphQL, written through the REST API.
---@class review.Gh: review.Integration
---@field pull { number: integer, head: string }? The branch's open pull request, as last loaded
local Gh = require("review.forge.integrations").extend()

function Gh.new()
    return setmetatable({}, Gh)
end

-- The branch's open pull request, its review threads with their comments, and who we are.
local THREADS = [[
query($owner: String!, $name: String!, $branch: String!, $base: String!) {
  viewer { login }
  repository(owner: $owner, name: $name) {
    pullRequests(headRefName: $branch, baseRefName: $base, states: OPEN, first: 1) {
      nodes {
        number
        headRefOid
        reviewThreads(first: 100) {
          nodes {
            isResolved
            path
            line
            originalLine
            diffSide
            comments(first: 100) {
              nodes {
                databaseId
                author { login }
                body
                createdAt
                originalCommit { oid }
              }
            }
          }
        }
      }
    }
  }
}
]]

local function api(...)
    return { "gh", "api", ... }
end

local function comment_of(node)
    return {
        id = node.databaseId or node.id,
        author = node.author and node.author.login or node.user and node.user.login or "ghost",
        body = node.body or "",
        time = Gh.epoch(node.createdAt or node.created_at),
    }
end

-- A thread by its first comment's id, which a started thread has too. Nil on removed lines or a whole file, as they
-- have no line in the new code.
local function thread_of(node, head)
    local first = node.comments.nodes[1]
    local line = node.line or node.originalLine
    if not first or not line or node.diffSide == "LEFT" then
        return nil
    end
    return {
        id = first.databaseId,
        path = node.path,
        -- At the head while current, else where it was written.
        line = line,
        commit = node.line and head or first.originalCommit.oid,
        resolved = node.isResolved,
        comments = vim.tbl_map(comment_of, node.comments.nodes),
    }
end

function Gh:threads(branch, base, callback)
    local command = api(
        "graphql",
        "-f",
        "query=" .. THREADS,
        "-F",
        "owner={owner}",
        "-F",
        "name={repo}",
        "-f",
        "branch=" .. branch,
        "-f",
        "base=" .. base
    )
    self:run(command, function(result, reason)
        if not result then
            return callback(nil, reason)
        end
        local data = result.data or {}
        self.author = data.viewer and data.viewer.login
        local pull = (((data.repository or {}).pullRequests or {}).nodes or {})[1]
        if not pull then
            self.pull = nil
            return callback(nil, "No pull request from " .. branch .. " into " .. base)
        end
        self.pull = { number = pull.number, head = pull.headRefOid }
        local threads = {}
        for _, node in ipairs(pull.reviewThreads.nodes) do
            local thread = thread_of(node, pull.headRefOid)
            if thread then
                table.insert(threads, thread)
            end
        end
        callback(threads)
    end)
end

-- Calls back with nil and why when there is no pull request loaded, else runs the command.
function Gh:on_pull(callback, command_of)
    if not self.pull then
        return callback(nil, "No pull request loaded")
    end
    self:run(command_of(self.pull.number), callback)
end

-- Calls back with the comment the REST API gave, or nil and why.
local function as_comment(callback)
    return function(result, reason)
        callback(result and comment_of(result), reason)
    end
end

function Gh:reply(thread, body, callback)
    self:on_pull(as_comment(callback), function(number)
        local endpoint = ("repos/{owner}/{repo}/pulls/%d/comments/%s/replies"):format(
            number,
            thread.id
        )
        return api(endpoint, "-f", "body=" .. body)
    end)
end

-- On the line at the pull request's head, as GitHub takes only its commits. Ours can be ahead, which is the same when
-- the file is.
function Gh:start(_, thread, body, callback)
    local head = self.pull and self.pull.head
    if
        head
        and thread.commit ~= head
        and not require("review.git").run("diff", "--quiet", head, thread.commit, "--", thread.path)
    then
        return callback(
            nil,
            ("%s changed since the pull request's %s: push to comment on it"):format(
                thread.path,
                head:sub(1, 7)
            )
        )
    end
    self:on_pull(function(result, reason)
        if not result then
            return callback(nil, reason)
        end
        local comment = comment_of(result)
        callback({
            id = comment.id,
            path = thread.path,
            line = thread.line,
            commit = thread.commit,
            resolved = false,
            comments = { comment },
        })
    end, function(number)
        return api(
            ("repos/{owner}/{repo}/pulls/%d/comments"):format(number),
            "-f",
            "body=" .. body,
            "-f",
            "commit_id=" .. (head or thread.commit),
            "-f",
            "path=" .. thread.path,
            "-F",
            "line=" .. thread.line,
            "-f",
            "side=RIGHT"
        )
    end)
end

local function comment_endpoint(thread, index)
    return "repos/{owner}/{repo}/pulls/comments/" .. thread.comments[index].id
end

function Gh:edit(thread, index, body, callback)
    self:run(
        api("-X", "PATCH", comment_endpoint(thread, index), "-f", "body=" .. body),
        as_comment(callback)
    )
end

function Gh:delete(thread, index, callback)
    self:run(api("-X", "DELETE", comment_endpoint(thread, index)), function(result, reason)
        callback(result and true, reason)
    end)
end

return Gh
