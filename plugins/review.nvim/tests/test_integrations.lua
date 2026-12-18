local Integration = require("review.forge.integrations")

local T = {}

-- An integration of the name, made with the options, whose commands answer in turn with the responses, each a result
-- or { nil, reason }. Also returns the commands it ran.
local function faked(name, responses, options)
    local integration, commands =
        require("review.forge.integrations." .. name).new(options or {}), {}
    integration.run = function(_, command, callback)
        table.insert(commands, command)
        local response = responses[#commands]
        if type(response) == "table" and response[1] == nil and response[2] then
            return callback(nil, response[2])
        end
        callback(response)
    end
    return integration, commands
end

-- What the callback was called with.
local function called(fn)
    local got
    fn(function(...)
        got = { ... }
    end)
    return got
end

-- Whether an argument of the command has the text, like a GraphQL mutation's name.
local function mentions(command, text)
    return vim.iter(command):any(function(argument)
        return argument:find(text, 1, true) ~= nil
    end)
end

-- Whether the command has the argument.
local function has(command, argument)
    return vim.tbl_contains(command, argument)
end

function T.forge_times_read_as_seconds_since_the_epoch()
    local utc = Integration.epoch("2026-03-04T05:06:07Z")
    assert(os.date("!%Y-%m-%d %H:%M:%S", utc) == "2026-03-04 05:06:07", tostring(utc))
    assert(Integration.epoch("2026-03-04T07:06:07.5+02:00") == utc)
    assert(Integration.epoch("not a time") == nil)
end

-- GitHub

local function gh_comment(id, author, body, commit)
    return {
        databaseId = id,
        author = { login = author },
        body = body,
        createdAt = "2026-03-04T05:06:07Z",
        originalCommit = { oid = commit or "old" },
    }
end

local function gh_response(threads)
    return {
        data = {
            viewer = { login = "me" },
            repository = {
                pullRequests = {
                    nodes = {
                        {
                            id = "PR_7",
                            number = 7,
                            headRefOid = "head",
                            reviewThreads = { nodes = threads },
                        },
                    },
                },
            },
        },
    }
end

-- Current threads at the head, outdated ones where they were written, none on removed lines or a whole file.
-- Comments in our pending review are drafts.
function T.gh_threads_are_the_pull_requests_on_new_lines()
    local gh, commands = faked("gh", {
        gh_response({
            {
                isResolved = false,
                path = "a.lua",
                line = 3,
                originalLine = 2,
                diffSide = "RIGHT",
                comments = {
                    nodes = {
                        gh_comment(1, "them", "Why?"),
                        vim.tbl_extend("force", gh_comment(2, "me", "Because"), {
                            state = "PENDING",
                        }),
                    },
                },
            },
            {
                isResolved = true,
                path = "b.lua",
                originalLine = 9,
                diffSide = "RIGHT",
                comments = { nodes = { gh_comment(3, "them", "Old", "written") } },
            },
            {
                path = "c.lua",
                line = 4,
                diffSide = "LEFT",
                comments = { nodes = { gh_comment(4, "them", "Removed") } },
            },
            {
                path = "d.lua",
                diffSide = "RIGHT",
                comments = { nodes = { gh_comment(5, "them", "File") } },
            },
        }),
    })
    local threads, reason = unpack(called(function(callback)
        gh:threads("feature", "main", callback)
    end))
    assert(reason == nil, reason)
    assert(
        has(commands[1], "graphql")
            and has(commands[1], "branch=feature")
            and has(commands[1], "base=main"),
        vim.inspect(commands)
    )
    assert(gh.author == "me" and gh.pull.number == 7, vim.inspect(gh))
    assert(#threads == 2, vim.inspect(threads))
    local current, outdated = threads[1], threads[2]
    assert(
        current.id == 1
            and current.path == "a.lua"
            and current.line == 3
            and current.commit == "head"
            and current.resolved == false,
        vim.inspect(current)
    )
    assert(
        vim.deep_equal(current.comments[2], {
            id = 2,
            author = "me",
            body = "Because",
            time = Integration.epoch("2026-03-04T05:06:07Z"),
            draft = true,
        }),
        vim.inspect(current.comments)
    )
    assert(
        outdated.line == 9 and outdated.commit == "written" and outdated.resolved == true,
        vim.inspect(outdated)
    )
end

-- Outdated, on a commit force-pushed away, so with nowhere to show.
function T.gh_skips_outdated_threads_without_their_commit()
    local comment = gh_comment(1, "them", "Gone")
    comment.originalCommit = nil
    local gh = faked("gh", {
        gh_response({
            {
                path = "a.lua",
                originalLine = 2,
                diffSide = "RIGHT",
                comments = { nodes = { comment } },
            },
        }),
    })
    local ok, got = pcall(called, function(callback)
        gh:threads("feature", "main", callback)
    end)
    assert(ok and #got[1] == 0, vim.inspect(got))
end

-- Past the first page of threads, and of a thread's comments, which GraphQL gives 100 at a time.
function T.gh_threads_and_comments_past_the_first_page_load()
    local function thread_node(id, comments, more)
        return {
            id = "T" .. id,
            path = "a.lua",
            line = id,
            diffSide = "RIGHT",
            comments = {
                nodes = comments,
                pageInfo = { hasNextPage = more, endCursor = more and "c" .. id or nil },
            },
        }
    end
    local first_page = gh_response({ thread_node(1, { gh_comment(1, "them", "One") }, true) })
    first_page.data.repository.pullRequests.nodes[1].reviewThreads.pageInfo =
        { hasNextPage = true, endCursor = "t1" }
    local gh, commands = faked("gh", {
        first_page,
        gh_response({ thread_node(2, { gh_comment(2, "them", "Two") }) }),
        {
            data = {
                node = {
                    comments = {
                        nodes = { gh_comment(3, "me", "More") },
                        pageInfo = { hasNextPage = false },
                    },
                },
            },
        },
    })
    local threads, reason = unpack(called(function(callback)
        gh:threads("feature", "main", callback)
    end))
    assert(reason == nil, reason)
    assert(has(commands[2], "after=t1"), vim.inspect(commands[2]))
    assert(has(commands[3], "thread=T1") and has(commands[3], "after=c1"), vim.inspect(commands[3]))
    assert(
        #threads == 2 and #threads[1].comments == 2 and threads[1].comments[2].body == "More",
        vim.inspect(threads)
    )
end

function T.gh_says_when_the_branch_has_no_pull_request()
    local gh = faked(
        "gh",
        { { data = { viewer = { login = "me" }, repository = { pullRequests = { nodes = {} } } } } }
    )
    local threads, reason = unpack(called(function(callback)
        gh:threads("feature", "main", callback)
    end))
    assert(
        threads == nil and reason == "No pull request from feature into main",
        vim.inspect({ threads, reason })
    )
end

function T.gh_failures_say_why()
    local gh = faked("gh", { { nil, "gh failed: not logged in" } })
    local _, reason = unpack(called(function(callback)
        gh:threads("feature", "main", callback)
    end))
    assert(reason == "gh failed: not logged in", reason)
end

-- Replies to the thread's first comment and starts one as a comment on the line through the REST API. Edits and
-- deletes by the comment's node through GraphQL, which has pending ones too.
function T.gh_writes_comments()
    local created = {
        id = 11,
        node_id = "C_11",
        user = { login = "me" },
        body = "New",
        created_at = "2026-03-04T05:06:07Z",
    }
    local gh, commands = faked("gh", {
        gh_response({}),
        created,
        created,
        {
            data = {
                updatePullRequestReviewComment = {
                    pullRequestReviewComment = gh_comment(2, "me", "Changed"),
                },
            },
        },
        { data = { deletePullRequestReviewComment = {} } },
    })
    called(function(callback)
        gh:threads("feature", "main", callback)
    end)
    local thread = {
        id = 1,
        path = "a.lua",
        line = 3,
        commit = "head",
        comments = { { id = 2, node_id = "C_2" } },
    }
    local reply = called(function(callback)
        gh:reply(thread, "Thanks", callback)
    end)[1]
    local started = called(function(callback)
        gh:start("feature", thread, "New", callback)
    end)[1]
    local edited = called(function(callback)
        gh:edit(thread, 1, "Changed", callback)
    end)[1]
    local deleted = called(function(callback)
        gh:delete(thread, 1, callback)
    end)[1]
    assert(
        has(commands[2], "repos/{owner}/{repo}/pulls/7/comments/1/replies")
            and has(commands[2], "body=Thanks"),
        vim.inspect(commands[2])
    )
    for _, field in ipairs({ "commit_id=head", "path=a.lua", "line=3", "side=RIGHT", "body=New" }) do
        assert(has(commands[3], field), vim.inspect(commands[3]))
    end
    assert(has(commands[3], "repos/{owner}/{repo}/pulls/7/comments"), vim.inspect(commands[3]))
    assert(
        mentions(commands[4], "updatePullRequestReviewComment")
            and has(commands[4], "comment=C_2")
            and has(commands[4], "body=Changed"),
        vim.inspect(commands[4])
    )
    assert(
        mentions(commands[5], "deletePullRequestReviewComment") and has(commands[5], "comment=C_2"),
        vim.inspect(commands[5])
    )
    assert(reply.id == 11 and reply.node_id == "C_11" and reply.author == "me", vim.inspect(reply))
    -- By its first comment's id, as when loaded again.
    assert(started.id == 11 and started.comments[1].body == "New", vim.inspect(started))
    assert(edited.body == "Changed" and deleted == true, vim.inspect({ edited, deleted }))
end

-- In review mode, threads and replies go into our pending review, started when there is none.
function T.gh_comments_into_the_pending_review()
    local gh, commands = faked("gh", {
        gh_response({}),
        { data = { node = { reviews = { nodes = {} } } } },
        { data = { addPullRequestReview = { pullRequestReview = { id = "R_1" } } } },
        {
            data = {
                addPullRequestReviewThread = {
                    thread = { id = "T_2", comments = { nodes = { gh_comment(11, "me", "New") } } },
                },
            },
        },
        { data = { node = { reviews = { nodes = { { id = "R_1" } } } } } },
        {
            data = {
                addPullRequestReviewThreadReply = { comment = gh_comment(12, "me", "Thanks") },
            },
        },
    }, { comment_mode = "review" })
    called(function(callback)
        gh:threads("feature", "main", callback)
    end)
    local started = called(function(callback)
        gh:start("feature", { path = "a.lua", line = 3, commit = "head" }, "New", callback)
    end)[1]
    local thread = { id = 1, node_id = "T_1", path = "a.lua", line = 3, commit = "head" }
    local reply = called(function(callback)
        gh:reply(thread, "Thanks", callback)
    end)[1]
    assert(#commands == 6, vim.inspect(commands))
    assert(
        has(commands[2], "pull=PR_7") and mentions(commands[2], "PENDING"),
        vim.inspect(commands[2])
    )
    assert(has(commands[3], "pull=PR_7") and mentions(commands[3], "addPullRequestReview("))
    for _, field in ipairs({ "review=R_1", "path=a.lua", "line=3", "body=New" }) do
        assert(has(commands[4], field), vim.inspect(commands[4]))
    end
    assert(mentions(commands[5], "PENDING") and not mentions(commands[5], "addPullRequestReview("))
    for _, field in ipairs({ "review=R_1", "thread=T_1", "body=Thanks" }) do
        assert(has(commands[6], field), vim.inspect(commands[6]))
    end
    assert(
        started.id == 11 and started.node_id == "T_2" and started.comments[1].body == "New",
        vim.inspect(started)
    )
    assert(reply.id == 12 and reply.author == "me", vim.inspect(reply))
end

-- Submits our pending review as the event with the body, and says when there is none rather than starting one.
function T.gh_submits_the_pending_review()
    local gh, commands = faked("gh", {
        gh_response({}),
        { data = { node = { reviews = { nodes = { { id = "R_1" } } } } } },
        { data = { submitPullRequestReview = {} } },
        { data = { node = { reviews = { nodes = {} } } } },
    }, { comment_mode = "review" })
    called(function(callback)
        gh:threads("feature", "main", callback)
    end)
    local submitted = called(function(callback)
        gh:submit("APPROVE", "LGTM", callback)
    end)
    local none = called(function(callback)
        gh:submit("COMMENT", "", callback)
    end)
    assert(#commands == 4, vim.inspect(commands))
    assert(mentions(commands[3], "submitPullRequestReview"), vim.inspect(commands[3]))
    for _, field in ipairs({ "review=R_1", "event=APPROVE", "body=LGTM" }) do
        assert(has(commands[3], field), vim.inspect(commands[3]))
    end
    assert(submitted[1] == true, vim.inspect(submitted))
    assert(none[1] == nil and none[2] == "No pending review to submit", vim.inspect(none))
end

-- At the pull request's head when the file is the same there, as GitHub takes only its commits. Else says to push.
function T.gh_starts_threads_at_the_pull_requests_head()
    local git, run = require("review.git"), require("review.git").run
    local same_file = true
    git.run = function(...)
        local args = { ... }
        assert(args[1] == "diff" and vim.tbl_contains(args, "a.lua"), vim.inspect(args))
        return same_file and "" or nil
    end
    local created = { id = 11, user = { login = "me" }, body = "New" }
    local gh, commands = faked("gh", { gh_response({}), created })
    called(function(callback)
        gh:threads("feature", "main", callback)
    end)
    local thread = { path = "a.lua", line = 3, commit = "local" }
    local started = called(function(callback)
        gh:start("feature", thread, "New", callback)
    end)
    same_file = false
    local refused = called(function(callback)
        gh:start("feature", thread, "New", callback)
    end)
    git.run = run
    assert(started[1] and has(commands[2], "commit_id=head"), vim.inspect({ started, commands[2] }))
    assert(#commands == 2, vim.inspect(commands))
    assert(refused[1] == nil and refused[2]:find("push", 1, true), vim.inspect(refused))
end

-- Like on switching branch, killed without calling back.
function T.cancelling_kills_the_running_commands()
    local integration, got = setmetatable({}, Integration), false
    integration:run({ "sleep", "5" }, function()
        got = true
    end)
    local job = next(integration.jobs)
    integration:cancel()
    vim.wait(300)
    assert(job and job:is_closing() and not got and next(integration.jobs) == nil)
end

-- With what the forge said was wrong, not only its status.
-- Like gh not installed, which vim.system raises.
function T.a_missing_command_says_so()
    local got
    Integration.run({}, { "review-no-such-command" }, function(...)
        got = { ... }
    end)
    vim.wait(1000, function()
        return got ~= nil
    end)
    assert(
        got and got[1] == nil and got[2]:find("^review%-no%-such%-command failed: "),
        vim.inspect(got)
    )
end

function T.failures_say_what_the_forge_said()
    local reason = Integration.failure({ "gh" }, {
        code = 1,
        stderr = "gh: Validation Failed (HTTP 422)\n",
        stdout = vim.json.encode({
            message = "Validation Failed",
            errors = { { message = "pull_request_review_thread.line must be part of the diff" } },
        }),
    })
    assert(
        reason
            == "gh failed: Validation Failed: pull_request_review_thread.line must be part of the diff",
        reason
    )
end

-- GitLab

local function glab_note(id, author, body, position)
    return {
        id = id,
        author = { username = author },
        body = body,
        created_at = "2026-03-04T07:06:07.000+02:00",
        position = position,
        resolved = false,
    }
end

local function glab_position(path, new_line, head)
    return { new_path = path, new_line = new_line, head_sha = head or "head" }
end

-- Who we are, the branch's merge request, then its discussions with a line on the new code.
function T.glab_threads_are_the_merge_requests_on_new_lines()
    local merge =
        { iid = 5, diff_refs = { base_sha = "base", start_sha = "start", head_sha = "head" } }
    local glab, commands = faked("glab", {
        { username = "me" },
        { merge },
        {
            {
                id = "d1",
                notes = {
                    glab_note(1, "them", "Why?", glab_position("a.lua", 3)),
                    { id = 9, system = true, body = "changed this line" },
                    glab_note(2, "me", "Because", glab_position("a.lua", 3)),
                },
            },
            { id = "d2", notes = { glab_note(3, "them", "Removed", { new_path = "b.lua" }) } },
            { id = "d3", notes = { glab_note(4, "them", "General") } },
        },
        { approved = false, approved_by = {} },
    })
    local threads, reason = unpack(called(function(callback)
        glab:threads("feature", "main", callback)
    end))
    assert(reason == nil, reason)
    assert(
        has(
            commands[2],
            "projects/:id/merge_requests?state=opened&source_branch=feature&target_branch=main"
        ),
        vim.inspect(commands[2])
    )
    assert(
        has(commands[3], "projects/:id/merge_requests/5/discussions?per_page=100"),
        vim.inspect(commands[3])
    )
    assert(glab.author == "me" and glab.merge.iid == 5, vim.inspect(glab))
    assert(#threads == 1, vim.inspect(threads))
    local thread = threads[1]
    assert(
        thread.id == "d1"
            and thread.path == "a.lua"
            and thread.line == 3
            and thread.commit == "head",
        vim.inspect(thread)
    )
    assert(
        #thread.comments == 2
            and thread.comments[2].author == "me"
            and thread.comments[2].time == Integration.epoch("2026-03-04T05:06:07Z"),
        vim.inspect(thread.comments)
    )
end

-- Past the first page of discussions and of draft notes, which GitLab gives 100 at a time.
function T.glab_discussions_and_draft_notes_past_the_first_page_load()
    local discussions = {}
    for i = 1, 100 do
        discussions[i] =
            { id = "d" .. i, notes = { glab_note(i, "them", "Hi", glab_position("a.lua", i)) } }
    end
    local drafts = {}
    for i = 1, 100 do
        drafts[i] = { id = 1000 + i, note = "Draft", position = glab_position("b.lua", i) }
    end
    local glab, commands = faked("glab", {
        { username = "me" },
        { { iid = 5 } },
        discussions,
        {
            {
                id = "d101",
                notes = { glab_note(101, "them", "Last", glab_position("a.lua", 101)) },
            },
        },
        { approved = false, approved_by = {} },
        drafts,
        { { id = 2000, note = "Last draft", position = glab_position("b.lua", 101) } },
    }, { comment_mode = "review" })
    local threads, reason = unpack(called(function(callback)
        glab:threads("feature", "main", callback)
    end))
    assert(reason == nil, reason)
    assert(
        has(commands[4], "projects/:id/merge_requests/5/discussions?per_page=100&page=2"),
        vim.inspect(commands[4])
    )
    assert(
        has(commands[7], "projects/:id/merge_requests/5/draft_notes?per_page=100&page=2"),
        vim.inspect(commands[7])
    )
    assert(threads and #threads == 202, vim.inspect({ threads and #threads, reason }))
end

function T.glab_says_when_the_branch_has_no_merge_request()
    local glab = faked("glab", { { username = "me" }, {} })
    local threads, reason = unpack(called(function(callback)
        glab:threads("feature", "main", callback)
    end))
    assert(
        threads == nil and reason == "No merge request from feature into main",
        vim.inspect({ threads, reason })
    )
end

-- Notes on the discussion, and a new discussion at the merge request's latest version, which only it gives, not
-- the list of merge requests.
function T.glab_writes_notes_and_discussions()
    local merge =
        { iid = 5, diff_refs = { base_sha = "base", start_sha = "start", head_sha = "head" } }
    local note = glab_note(11, "me", "New", glab_position("a.lua", 3))
    local glab, commands = faked("glab", {
        { username = "me" },
        { { iid = 5 } },
        {},
        { approved = false, approved_by = {} },
        note,
        merge,
        { id = "d9", notes = { note } },
        note,
        true,
    })
    called(function(callback)
        glab:threads("feature", "main", callback)
    end)
    local thread =
        { id = "d1", path = "a.lua", line = 3, commit = "head", comments = { { id = 2 } } }
    local reply = called(function(callback)
        glab:reply(thread, "Thanks", callback)
    end)[1]
    local started = called(function(callback)
        glab:start("feature", thread, "New", callback)
    end)[1]
    called(function(callback)
        glab:edit(thread, 1, "Changed", callback)
    end)
    local deleted = called(function(callback)
        glab:delete(thread, 1, callback)
    end)[1]
    local discussions = "projects/:id/merge_requests/5/discussions"
    assert(
        has(commands[5], discussions .. "/d1/notes") and has(commands[5], "body=Thanks"),
        vim.inspect(commands[5])
    )
    assert(has(commands[6], "projects/:id/merge_requests/5"), vim.inspect(commands[6]))
    local position = vim.iter(commands[7]):find(function(arg)
        return arg:match("^position=")
    end)
    assert(position, vim.inspect(commands[7]))
    assert(
        vim.deep_equal(vim.json.decode(position:sub(#"position=" + 1)), {
            position_type = "text",
            base_sha = "base",
            start_sha = "start",
            head_sha = "head",
            old_path = "a.lua",
            new_path = "a.lua",
            new_line = 3,
        }),
        position
    )
    assert(
        has(commands[8], "PUT") and has(commands[8], discussions .. "/d1/notes/2"),
        vim.inspect(commands[8])
    )
    assert(has(commands[9], "DELETE"), vim.inspect(commands[9]))
    assert(
        reply.id == 11 and started.id == "d9" and deleted == true,
        vim.inspect({ reply, started, deleted })
    )
end

-- In review mode, our draft notes show in their discussions or as threads of their own, as GitLab leaves them out.
function T.glab_threads_have_our_draft_notes_in_review_mode()
    local glab, commands = faked("glab", {
        { username = "me" },
        { { iid = 5 } },
        { { id = "d1", notes = { glab_note(1, "them", "Why?", glab_position("a.lua", 3)) } } },
        { approved = false, approved_by = {} },
        {
            { id = 21, discussion_id = "d1", note = "Pending reply" },
            { id = 22, note = "Pending thread", position = glab_position("a.lua", 4) },
            { id = 23, note = "General" },
        },
    }, { comment_mode = "review" })
    local threads = called(function(callback)
        glab:threads("feature", "main", callback)
    end)[1]
    assert(
        has(commands[5], "projects/:id/merge_requests/5/draft_notes?per_page=100"),
        vim.inspect(commands[5])
    )
    assert(#threads == 2, vim.inspect(threads))
    local reply = threads[1].comments[2]
    assert(
        reply.id == 21 and reply.author == "me" and reply.body == "Pending reply" and reply.draft
    )
    local started = threads[2]
    assert(
        started.id == "draft:22"
            and started.line == 4
            and started.draft
            and started.comments[1].body == "Pending thread",
        vim.inspect(started)
    )
end

-- From the merge request it found, though a load for another branch, like after switching, found none since.
function T.glab_draft_notes_are_of_the_merge_request_found_while_another_load_runs()
    local glab, commands = faked("glab", {
        { username = "me" },
        { { iid = 5 } },
        {},
        { approved = false, approved_by = {} },
        {},
    }, { comment_mode = "review" })
    local run = glab.run
    glab.run = function(self, command, callback)
        if #commands == 2 then
            self.merge = nil
        end
        run(self, command, callback)
    end
    local threads, reason = unpack(called(function(callback)
        glab:threads("feature", "main", callback)
    end))
    assert(
        has(commands[5], "projects/:id/merge_requests/5/draft_notes?per_page=100"),
        vim.inspect(commands[5])
    )
    assert(threads and #threads == 0, vim.inspect({ threads, reason }))
end

-- In review mode, replies and threads are draft notes, edited and deleted as such, and submitting publishes them.
function T.glab_writes_draft_notes_and_publishes_them_in_review_mode()
    local merge =
        { iid = 5, diff_refs = { base_sha = "base", start_sha = "start", head_sha = "head" } }
    local glab, commands = faked("glab", {
        { username = "me" },
        { { iid = 5 } },
        {},
        { approved = false, approved_by = {} },
        {},
        { id = 21, discussion_id = "d1", note = "Thanks" },
        merge,
        { id = 22, note = "New", position = glab_position("a.lua", 3) },
        { id = 22, note = "Changed", position = glab_position("a.lua", 3) },
        true,
        true,
        {},
        true,
        true,
    }, { comment_mode = "review" })
    called(function(callback)
        glab:threads("feature", "main", callback)
    end)
    local thread =
        { id = "d1", path = "a.lua", line = 3, commit = "head", comments = { { id = 2 } } }
    local reply = called(function(callback)
        glab:reply(thread, "Thanks", callback)
    end)[1]
    local started = called(function(callback)
        glab:start("feature", thread, "New", callback)
    end)[1]
    local edited = called(function(callback)
        glab:edit(started, 1, "Changed", callback)
    end)[1]
    local deleted = called(function(callback)
        glab:delete(started, 1, callback)
    end)[1]
    local approved = called(function(callback)
        glab:submit("APPROVE", "LGTM", callback)
    end)[1]
    local refused = called(function(callback)
        glab:submit("REQUEST_CHANGES", "Split it", callback)
    end)[1]
    called(function(callback)
        glab:submit("COMMENT", "", callback)
    end)
    local drafts = "projects/:id/merge_requests/5/draft_notes"
    assert(
        has(commands[6], drafts)
            and has(commands[6], "note=Thanks")
            and has(commands[6], "in_reply_to_discussion_id=d1"),
        vim.inspect(commands[6])
    )
    assert(
        has(commands[8], drafts)
            and has(commands[8], "note=New")
            and vim.iter(commands[8]):any(function(arg)
                return arg:match("^position=")
            end),
        vim.inspect(commands[8])
    )
    assert(
        has(commands[9], "PUT")
            and has(commands[9], drafts .. "/22")
            and has(commands[9], "note=Changed"),
        vim.inspect(commands[9])
    )
    assert(
        has(commands[10], "DELETE") and has(commands[10], drafts .. "/22"),
        vim.inspect(commands[10])
    )
    assert(
        has(commands[11], drafts .. "/bulk_publish") and has(commands[11], "note=LGTM"),
        vim.inspect(commands[11])
    )
    assert(has(commands[12], "projects/:id/merge_requests/5/approve"), vim.inspect(commands[12]))
    assert(
        has(commands[13], drafts .. "/bulk_publish")
            and has(commands[13], "note=Split it")
            and has(commands[13], "reviewer_state=requested_changes"),
        vim.inspect(commands[13])
    )
    assert(
        has(commands[14], drafts .. "/bulk_publish")
            and not vim.iter(commands[14]):any(function(arg)
                return arg:match("^note=")
            end),
        vim.inspect(commands[14])
    )
    assert(reply.id == 21 and reply.draft and reply.author == "me", vim.inspect(reply))
    assert(started.id == "draft:22" and started.draft, vim.inspect(started))
    assert(edited.body == "Changed" and deleted and approved and refused, vim.inspect(edited))
end

-- An unchanged line also has its line in the merge base, as GitLab needs both for it, but an added line does not.
function T.glab_starts_threads_on_unchanged_lines_with_their_old_line()
    local git, run = require("review.git"), require("review.git").run
    git.run = function(_, key)
        return ({ ["base:a.lua"] = "one\ntwo\n", ["head:a.lua"] = "one\nadded\ntwo\n" })[key]
    end
    require("review.forge.locate").clear()
    local merge =
        { iid = 5, diff_refs = { base_sha = "base", start_sha = "start", head_sha = "head" } }
    local note = glab_note(11, "me", "New", glab_position("a.lua", 3))
    local discussion = { id = "d9", notes = { note } }
    local glab, commands = faked(
        "glab",
        { { username = "me" }, { merge }, {}, {}, merge, discussion, merge, discussion }
    )
    called(function(callback)
        glab:threads("feature", "main", callback)
    end)
    local positions = {}
    for _, line in ipairs({ 3, 2 }) do
        called(function(callback)
            local thread = { path = "a.lua", line = line, commit = "head" }
            glab:start("feature", thread, "New", callback)
        end)
        local position = vim.iter(commands[#commands]):find(function(arg)
            return arg:match("^position=")
        end)
        table.insert(positions, vim.json.decode(position:sub(#"position=" + 1)))
    end
    git.run = run
    require("review.forge.locate").clear()
    assert(positions[1].old_line == 2 and positions[1].new_line == 3, vim.inspect(positions[1]))
    assert(positions[2].old_line == nil and positions[2].new_line == 2, vim.inspect(positions[2]))
end

-- A refused thread says where it was sent, as GitLab only says the position is wrong.
function T.glab_says_where_a_refused_thread_was()
    local refs = { base_sha = "base1234567", start_sha = "s", head_sha = "head1234567" }
    local merge = { iid = 5, diff_refs = refs }
    local glab = faked(
        "glab",
        { { username = "me" }, { merge }, {}, {}, merge, { nil, "glab failed: 400" } }
    )
    called(function(callback)
        glab:threads("feature", "main", callback)
    end)
    local thread = { path = "a.lua", line = 3, commit = "head1234567" }
    local reason = called(function(callback)
        glab:start("feature", thread, "New", callback)
    end)[2]
    assert(
        reason == "glab failed: 400, at a.lua new line 3, no old line, base base123, head head123",
        reason
    )
end

return T
