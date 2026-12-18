-- GitHub pull request threads through gh: read and edited with GraphQL, posted through the REST API or in a review.
---@class review.Gh: review.Integration
---@field pull { id: string, number: integer, head: string }? The branch's open pull request, as last loaded
---@field comment_mode "direct"|"review"
local Gh = require("review.forge.integrations").extend()

function Gh.new(options)
    return setmetatable({ comment_mode = options.comment_mode or "direct" }, Gh)
end

local COMMENT_NODES = [[
nodes {
  id
  databaseId
  author { login }
  body
  createdAt
  state
  originalCommit { oid }
}
pageInfo { hasNextPage endCursor }
]]

-- The branch's open pull request, a page of its review threads with their comments, and who we are.
local THREADS = ([[
query($owner: String!, $name: String!, $branch: String!, $base: String!, $after: String) {
  viewer { login }
  repository(owner: $owner, name: $name) {
    pullRequests(headRefName: $branch, baseRefName: $base, states: OPEN, first: 1) {
      nodes {
        id
        number
        headRefOid
        latestReviews(first: 100) {
          nodes {
            author { login }
            state
          }
        }
        reviewThreads(first: 100, after: $after) {
          nodes {
            id
            isResolved
            path
            line
            originalLine
            diffSide
            comments(first: 100) { %s }
          }
          pageInfo { hasNextPage endCursor }
        }
      }
    }
  }
}
]]):format(COMMENT_NODES)

-- A thread's comments past the cursor.
local MORE_COMMENTS = ([[
query($thread: ID!, $after: String) {
  node(id: $thread) { ... on PullRequestReviewThread { comments(first: 100, after: $after) { %s } } }
}
]]):format(COMMENT_NODES)

local function api(...)
    return { "gh", "api", ... }
end

-- From GraphQL, or the REST API, which calls the database id id.
local function comment_of(node)
    local rest = node.databaseId == nil
    return {
        id = rest and node.id or node.databaseId,
        -- For edits and deletes, through GraphQL as the REST API has no pending comments.
        node_id = rest and node.node_id or node.id,
        author = node.author and node.author.login or node.user and node.user.login or "ghost",
        body = node.body or "",
        time = Gh.epoch(node.createdAt or node.created_at),
        draft = node.state == "PENDING" or nil,
    }
end

-- A thread by its first comment's id, which a started thread has too. Nil on removed lines or a whole file, as they
-- have no line in the new code, or when outdated on a commit that is gone.
local function thread_of(node, head)
    local first = node.comments.nodes[1]
    local line = node.line or node.originalLine
    local commit = node.line and head or first and first.originalCommit and first.originalCommit.oid
    if not first or not line or not commit or node.diffSide == "LEFT" then
        return nil
    end
    return {
        id = first.databaseId,
        -- For replies in a review.
        node_id = node.id,
        path = node.path,
        -- At the head while current, else where it was written.
        line = line,
        commit = commit,
        resolved = node.isResolved,
        comments = vim.tbl_map(comment_of, node.comments.nodes),
    }
end

-- The cursor past a page, nil after the last.
local function next_cursor(connection)
    local page = connection.pageInfo
    return page and page.hasNextPage and page.endCursor or nil
end

-- Adds the comments past each thread's first page to it, calling back with true, or nil and why.
function Gh:with_every_comment(nodes, callback, index)
    index = index or 1
    local node = nodes[index]
    if not node then
        return callback(true)
    end
    local after = next_cursor(node.comments)
    if not after then
        return self:with_every_comment(nodes, callback, index + 1)
    end
    self:run(
        api(
            "graphql",
            "-f",
            "query=" .. MORE_COMMENTS,
            "-f",
            "thread=" .. node.id,
            "-f",
            "after=" .. after
        ),
        function(result, reason)
            local comments = result and ((result.data or {}).node or {}).comments
            if not comments then
                return callback(nil, reason or "gh gave no comments")
            end
            vim.list_extend(node.comments.nodes, comments.nodes or {})
            node.comments.pageInfo = comments.pageInfo
            self:with_every_comment(nodes, callback, index)
        end
    )
end

-- Each page of threads, then each thread's comments past its first page.
function Gh:threads(branch, base, callback, on_found)
    local nodes, head = {}, nil
    local function load(after)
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
        if after then
            vim.list_extend(command, { "-f", "after=" .. after })
        end
        self:run(command, function(result, reason)
            if not result then
                return callback(nil, reason)
            end
            local data = result.data or {}
            local pull = (((data.repository or {}).pullRequests or {}).nodes or {})[1]
            if not pull then
                self.pull, self.approved = nil, false
                return callback(nil, "No pull request from " .. branch .. " into " .. base)
            end
            -- Once, from the first page.
            if not after then
                self.author = data.viewer and data.viewer.login
                self.pull, head =
                    { id = pull.id, number = pull.number, head = pull.headRefOid }, pull.headRefOid
                self.approved = vim.iter((pull.latestReviews or {}).nodes or {})
                    :any(function(review)
                        return review.author
                            and review.author.login == self.author
                            and review.state == "APPROVED"
                    end)
                -- With its threads in the same query.
                if on_found then
                    on_found("pull request #" .. pull.number)
                end
            end
            vim.list_extend(nodes, pull.reviewThreads.nodes)
            local next_page = next_cursor(pull.reviewThreads)
            if next_page then
                return load(next_page)
            end
            self:with_every_comment(nodes, function(loaded, comments_reason)
                if not loaded then
                    return callback(nil, comments_reason)
                end
                local threads = {}
                for _, node in ipairs(nodes) do
                    local thread = thread_of(node, head)
                    if thread then
                        table.insert(threads, thread)
                    end
                end
                callback(threads)
            end)
        end)
    end
    load(nil)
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

-- Our pending review on the pull request, only ours shown to us, and the mutation starting one.
local PENDING = [[
query($pull: ID!) {
  node(id: $pull) { ... on PullRequest { reviews(states: PENDING, first: 1) { nodes { id } } } }
}
]]
local START_REVIEW = [[
mutation($pull: ID!) {
  addPullRequestReview(input: { pullRequestId: $pull }) { pullRequestReview { id } }
}
]]
local COMMENT_FIELDS = "id databaseId author { login } body createdAt"
local REVIEW_THREAD = ([[
mutation($review: ID!, $path: String!, $line: Int!, $body: String!) {
  addPullRequestReviewThread(input: {
    pullRequestReviewId: $review, path: $path, line: $line, side: RIGHT, body: $body
  }) { thread { id comments(first: 1) { nodes { %s } } } }
}
]]):format(COMMENT_FIELDS)
local REVIEW_REPLY = ([[
mutation($review: ID!, $thread: ID!, $body: String!) {
  addPullRequestReviewThreadReply(input: {
    pullRequestReviewId: $review, pullRequestReviewThreadId: $thread, body: $body
  }) { comment { %s } }
}
]]):format(COMMENT_FIELDS)

local SUBMIT = [[
mutation($review: ID!, $event: PullRequestReviewEvent!, $body: String!) {
  submitPullRequestReview(input: { pullRequestReviewId: $review, event: $event, body: $body }) {
    clientMutationId
  }
}
]]
local APPROVE = [[
mutation($pull: ID!, $body: String!) {
  addPullRequestReview(input: { pullRequestId: $pull, event: APPROVE, body: $body }) {
    clientMutationId
  }
}
]]

local function graphql(query, ...)
    return api("graphql", "-f", "query=" .. query, ...)
end

-- Calls back with the id of our pending review on the pull request, started when there is none unless only found,
-- or nil and why.
function Gh:pending_review(callback, only_found)
    self:on_pull(function(result, reason)
        local found = result and ((result.data.node or {}).reviews or {}).nodes[1]
        if not result or found or only_found then
            return callback(
                found and found.id,
                reason or (not found and "No pending review to submit")
            )
        end
        self:run(graphql(START_REVIEW, "-f", "pull=" .. self.pull.id), function(started, why)
            callback(started and started.data.addPullRequestReview.pullRequestReview.id, why)
        end)
    end, function()
        return graphql(PENDING, "-f", "pull=" .. self.pull.id)
    end)
end

-- Runs the command of our pending review's id, calling back with what it gave, or nil and why.
function Gh:in_review(callback, command_of)
    self:pending_review(function(review, reason)
        if not review then
            return callback(nil, reason)
        end
        self:run(command_of(review), callback)
    end)
end

-- Submits our pending review as the event, like "APPROVE", with the body.
function Gh:submit(event, body, callback)
    self:pending_review(function(review, reason)
        if not review then
            return callback(nil, reason)
        end
        local command = graphql(
            SUBMIT,
            "-f",
            "review=" .. review,
            "-f",
            "event=" .. event,
            "-f",
            "body=" .. body
        )
        self:run(command, function(result, why)
            callback(result and true, why)
        end)
    end, true)
end

function Gh:approve(body, callback)
    self:pending_review(function(review, reason)
        if review then
            return self:run(
                graphql(
                    SUBMIT,
                    "-f",
                    "review=" .. review,
                    "-f",
                    "event=APPROVE",
                    "-f",
                    "body=" .. body
                ),
                function(result, why)
                    callback(result and true, why)
                end
            )
        end
        if reason ~= "No pending review to submit" then
            return callback(nil, reason)
        end
        self:run(
            graphql(APPROVE, "-f", "pull=" .. self.pull.id, "-f", "body=" .. body),
            function(result, why)
                callback(result and true, why)
            end
        )
    end, true)
end

function Gh:reply(thread, body, callback)
    if self.comment_mode == "review" then
        return self:in_review(function(result, reason)
            callback(
                result and comment_of(result.data.addPullRequestReviewThreadReply.comment),
                reason
            )
        end, function(review)
            return graphql(
                REVIEW_REPLY,
                "-f",
                "review=" .. review,
                "-f",
                "thread=" .. thread.node_id,
                "-f",
                "body=" .. body
            )
        end)
    end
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
    -- The started thread from the comment, and its node in a review.
    local function started(comment, node_id)
        return {
            id = comment.id,
            node_id = node_id,
            path = thread.path,
            line = thread.line,
            commit = thread.commit,
            resolved = false,
            comments = { comment },
        }
    end
    if self.comment_mode == "review" then
        return self:in_review(function(result, reason)
            local node = result and result.data.addPullRequestReviewThread.thread
            callback(node and started(comment_of(node.comments.nodes[1]), node.id), reason)
        end, function(review)
            return graphql(
                REVIEW_THREAD,
                "-f",
                "review=" .. review,
                "-f",
                "path=" .. thread.path,
                "-F",
                "line=" .. thread.line,
                "-f",
                "body=" .. body
            )
        end)
    end
    self:on_pull(function(result, reason)
        callback(result and started(comment_of(result)), reason)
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

local EDIT = ([[
mutation($comment: ID!, $body: String!) {
  updatePullRequestReviewComment(input: { pullRequestReviewCommentId: $comment, body: $body }) {
    pullRequestReviewComment { %s }
  }
}
]]):format(COMMENT_FIELDS)
local DELETE = [[
mutation($comment: ID!) { deletePullRequestReviewComment(input: { id: $comment }) { clientMutationId } }
]]
local RESOLVE = [[
mutation($thread: ID!) { resolveReviewThread(input: { threadId: $thread }) { thread { isResolved } } }
]]
local UNRESOLVE = [[
mutation($thread: ID!) { unresolveReviewThread(input: { threadId: $thread }) { thread { isResolved } } }
]]

function Gh:edit(thread, index, body, callback)
    local command =
        graphql(EDIT, "-f", "comment=" .. thread.comments[index].node_id, "-f", "body=" .. body)
    self:run(command, function(result, reason)
        callback(
            result
                and comment_of(result.data.updatePullRequestReviewComment.pullRequestReviewComment),
            reason
        )
    end)
end

function Gh:delete(thread, index, callback)
    self:run(
        graphql(DELETE, "-f", "comment=" .. thread.comments[index].node_id),
        function(result, reason)
            callback(result and true, reason)
        end
    )
end

function Gh:resolve(thread, resolved, callback)
    self:run(
        graphql(resolved and RESOLVE or UNRESOLVE, "-f", "thread=" .. thread.node_id),
        function(result, reason)
            callback(result and true, reason)
        end
    )
end

return Gh
