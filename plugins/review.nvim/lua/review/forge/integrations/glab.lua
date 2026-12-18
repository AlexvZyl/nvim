-- GitLab merge request threads through glab's REST API, posted at once or as our draft notes in review mode.
local Diff = require("review.data.diff")

---@class review.Glab: review.Integration
---@field merge { iid: integer }? The branch's open merge request, as last loaded
---@field comment_mode "direct"|"review"
local Glab = require("review.forge.integrations").extend()

function Glab.new(options)
    return setmetatable({ comment_mode = options.comment_mode or "direct" }, Glab)
end

local function api(...)
    return { "glab", "api", ... }
end

local PER_PAGE = 100

-- Every page of the list at the endpoint, which has a query already, calling back with them joined, or nil and why.
function Glab:every_page(endpoint, callback, page, items)
    page, items = page or 1, items or {}
    self:run(
        api(page == 1 and endpoint or ("%s&page=%d"):format(endpoint, page)),
        function(result, reason)
            if not result then
                return callback(nil, reason)
            end
            local listed = type(result) == "table" and result or {}
            vim.list_extend(items, listed)
            if #listed < PER_PAGE then
                return callback(items)
            end
            self:every_page(endpoint, callback, page + 1, items)
        end
    )
end

local function comment_of(note)
    return {
        id = note.id,
        author = note.author and note.author.username or "ghost",
        body = note.body or "",
        time = Glab.epoch(note.created_at),
    }
end

-- A thread by its discussion's id. Nil without a position on the new code, like on removed lines or a whole file.
local function thread_of(discussion)
    local notes = vim.tbl_filter(function(note)
        return not note.system
    end, discussion.notes or {})
    local position = notes[1] and notes[1].position
    if not position or not position.new_line then
        return nil
    end
    return {
        id = discussion.id,
        path = position.new_path,
        line = position.new_line,
        commit = position.head_sha,
        resolved = notes[1].resolved == true,
        comments = vim.tbl_map(comment_of, notes),
    }
end

-- Our draft note as a comment, as GitLab gives only its author's id.
function Glab:draft_comment(draft)
    return { id = draft.id, author = self.author, body = draft.note or "", draft = true }
end

-- A thread our draft note starts, nil without a line, like a general one.
function Glab:draft_thread(draft)
    local position = draft.position
    if not position or not position.new_line then
        return nil
    end
    return {
        id = "draft:" .. draft.id,
        path = position.new_path,
        line = position.new_line,
        commit = position.head_sha,
        resolved = false,
        comments = { self:draft_comment(draft) },
        draft = true,
    }
end

-- The threads with our draft notes on the merge request, in their discussions or as threads of their own.
function Glab:with_drafts(iid, threads, callback)
    local endpoint = ("projects/:id/merge_requests/%d/draft_notes?per_page=%d"):format(
        iid,
        PER_PAGE
    )
    self:every_page(endpoint, function(drafts, reason)
        if not drafts then
            return callback(nil, reason)
        end
        local by_id = {}
        for _, thread in ipairs(threads) do
            by_id[thread.id] = thread
        end
        for _, draft in ipairs(drafts) do
            local discussion = draft.discussion_id and by_id[draft.discussion_id]
            if discussion then
                table.insert(discussion.comments, self:draft_comment(draft))
            else
                table.insert(threads, self:draft_thread(draft))
            end
        end
        callback(threads)
    end)
end

-- Who we are, then the open merge request from the branch into the base, then its discussions.
function Glab:threads(branch, base, callback, on_found)
    self:run(api("user"), function(user, reason)
        if not user then
            return callback(nil, reason)
        end
        self.author = user.username
        local merges = "projects/:id/merge_requests?state=opened&source_branch="
            .. vim.uri_encode(branch)
            .. "&target_branch="
            .. vim.uri_encode(base)
        self:run(api(merges), function(found, merges_reason)
            if not found then
                return callback(nil, merges_reason)
            end
            local merge = found[1]
            if not merge then
                self.merge, self.approved = nil, false
                return callback(nil, "No merge request from " .. branch .. " into " .. base)
            end
            self.merge = { iid = merge.iid }
            if on_found then
                on_found("merge request !" .. merge.iid)
            end
            local discussions = ("projects/:id/merge_requests/%d/discussions?per_page=%d"):format(
                merge.iid,
                PER_PAGE
            )
            local approvals = ("projects/:id/merge_requests/%d/approvals"):format(merge.iid)
            local threads_result, threads_reason, threads_done, approvals_done
            local function finish()
                if not (threads_done and approvals_done) then
                    return
                end
                if not threads_result then
                    return callback(nil, threads_reason)
                end
                if self.comment_mode == "review" then
                    return self:with_drafts(merge.iid, threads_result, callback)
                end
                callback(threads_result)
            end
            self:every_page(discussions, function(result, discussions_reason)
                if result then
                    threads_result = {}
                    for _, discussion in ipairs(result) do
                        local thread = thread_of(discussion)
                        if thread then
                            table.insert(threads_result, thread)
                        end
                    end
                else
                    threads_reason = discussions_reason
                end
                threads_done = true
                finish()
            end)
            self:run(api(approvals), function(result)
                self.approved = result
                        and vim.iter(result.approved_by or {}):any(function(entry)
                            return entry.user and entry.user.username == self.author
                        end)
                    or false
                approvals_done = true
                finish()
            end)
        end)
    end)
end

-- The merge request's endpoint with the path, or calls back with nil and why when none is loaded.
function Glab:merge_endpoint(callback, path)
    if not self.merge then
        callback(nil, "No merge request loaded")
        return nil
    end
    return ("projects/:id/merge_requests/%d"):format(self.merge.iid) .. (path or "")
end

function Glab:discussions(callback)
    return self:merge_endpoint(callback, "/discussions")
end

-- Our draft notes' endpoint, with the note's id.
function Glab:drafts(callback, id)
    return self:merge_endpoint(callback, "/draft_notes" .. (id and "/" .. id or ""))
end

-- Calls back with the draft note the API gave as a comment, or nil and why.
function Glab:as_draft_comment(callback)
    return function(result, reason)
        callback(result and self:draft_comment(result), reason)
    end
end

-- Calls back with the comment the API gave, or nil and why.
local function as_comment(callback)
    return function(result, reason)
        callback(result and comment_of(result), reason)
    end
end

function Glab:reply(thread, body, callback)
    if self.comment_mode == "review" then
        if thread.draft then
            return callback(nil, "Submit the review first")
        end
        local endpoint = self:drafts(callback)
        return endpoint
            and self:run(
                api(
                    "-X",
                    "POST",
                    endpoint,
                    "-f",
                    "note=" .. body,
                    "-f",
                    "in_reply_to_discussion_id=" .. thread.id
                ),
                self:as_draft_comment(callback)
            )
    end
    local endpoint = self:discussions(callback)
    if endpoint then
        self:run(
            api("-X", "POST", endpoint .. "/" .. thread.id .. "/notes", "-f", "body=" .. body),
            as_comment(callback)
        )
    end
end

-- The thread's line in the merge base, nil when added. Nil without the base's file too, as all of it is added.
local function old_line(base, thread)
    local locate = require("review.forge.locate")
    local old, new = locate.text_at(base, thread.path), locate.text_at(thread.commit, thread.path)
    return old and new and require("review.forge.anchor").old_line(Diff.new(old, new), thread.line)
end

-- On the line of the merge request's latest version, which the thread's commit should be, and which only the merge
-- request gives, not the list of them. Unchanged lines need their old line too.
function Glab:start(_, thread, body, callback)
    local endpoint = self.comment_mode == "review" and self:drafts(callback)
        or self:discussions(callback)
    if not endpoint then
        return
    end
    self:run(api(self:merge_endpoint()), function(merge, reason)
        if not merge then
            return callback(nil, reason)
        end
        self:start_at(endpoint, merge.diff_refs or {}, thread, body, callback)
    end)
end

function Glab:start_at(endpoint, refs, thread, body, callback)
    local position = {
        position_type = "text",
        base_sha = refs.base_sha or "",
        start_sha = refs.start_sha or "",
        head_sha = refs.head_sha or thread.commit,
        old_path = thread.path,
        new_path = thread.path,
        new_line = thread.line,
        old_line = refs.base_sha and old_line(refs.base_sha, thread) or nil,
    }
    -- As GitLab only says the position is wrong.
    local where = (", at %s new line %d, %s, base %s, head %s"):format(
        thread.path,
        thread.line,
        position.old_line and "old line " .. position.old_line or "no old line",
        position.base_sha:sub(1, 7),
        position.head_sha:sub(1, 7)
    )
    local review = self.comment_mode == "review"
    self:run(
        api(
            "-X",
            "POST",
            endpoint,
            "-f",
            (review and "note=" or "body=") .. body,
            "-F",
            "position=" .. vim.json.encode(position)
        ),
        function(result, reason)
            local started = result and (review and self:draft_thread(result) or thread_of(result))
            callback(
                started,
                not started and (reason and reason .. where or "GitLab gave no line for the thread")
                    or nil
            )
        end
    )
end

local function note_endpoint(endpoint, thread, index)
    return ("%s/%s/notes/%s"):format(endpoint, thread.id, thread.comments[index].id)
end

function Glab:edit(thread, index, body, callback)
    local comment = thread.comments[index]
    if comment.draft then
        local endpoint = self:drafts(callback, comment.id)
        return endpoint
            and self:run(
                api("-X", "PUT", endpoint, "-f", "note=" .. body),
                self:as_draft_comment(callback)
            )
    end
    local endpoint = self:discussions(callback)
    if endpoint then
        self:run(
            api("-X", "PUT", note_endpoint(endpoint, thread, index), "-f", "body=" .. body),
            as_comment(callback)
        )
    end
end

function Glab:delete(thread, index, callback)
    local comment = thread.comments[index]
    local endpoint = comment.draft and self:drafts(callback, comment.id)
        or self:discussions(callback)
    if endpoint then
        self:run(
            api(
                "-X",
                "DELETE",
                comment.draft and endpoint or note_endpoint(endpoint, thread, index)
            ),
            function(result, reason)
                callback(result and true, reason)
            end
        )
    end
end

function Glab:resolve(thread, resolved, callback)
    local endpoint = self:discussions(callback)
    if endpoint then
        self:run(
            api("-X", "PUT", endpoint .. "/" .. thread.id, "-F", "resolved=" .. tostring(resolved)),
            function(result, reason)
                callback(result and true, reason)
            end
        )
    end
end

-- Publishes our draft notes with the body as the summary, then sets the event: approved, or changes requested.
function Glab:submit(event, body, callback)
    local endpoint = self:drafts(callback)
    if not endpoint then
        return
    end
    local command = api("-X", "POST", endpoint .. "/bulk_publish")
    if body ~= "" then
        vim.list_extend(command, { "-f", "note=" .. body })
    end
    if event == "REQUEST_CHANGES" then
        vim.list_extend(command, { "-f", "reviewer_state=requested_changes" })
    end
    self:run(command, function(published, reason)
        if not published or event ~= "APPROVE" then
            return callback(published and true, reason)
        end
        self:run(
            api("-X", "POST", self:merge_endpoint(callback, "/approve")),
            function(approved, why)
                callback(approved and true, why)
            end
        )
    end)
end

function Glab:approve(body, callback)
    local endpoint = self:merge_endpoint(callback, "/approve")
    if not endpoint then
        return
    end
    local function approve()
        self:run(api("-X", "POST", endpoint), function(approved, why)
            callback(approved and true, why)
        end)
    end
    if body ~= "" then
        local notes = self:merge_endpoint(callback, "/notes")
        return notes
            and self:run(api("-X", "POST", notes, "-f", "body=" .. body), function(posted, reason)
                if not posted then
                    return callback(nil, reason)
                end
                approve()
            end)
    end
    approve()
end

return Glab
