-- GitLab merge request threads through glab's REST API.
local Diff = require("review.data.diff")

---@class review.Glab: review.Integration
---@field merge { iid: integer }? The branch's open merge request, as last loaded
local Glab = require("review.forge.integrations").extend()

function Glab.new()
    return setmetatable({}, Glab)
end

local function api(...)
    return { "glab", "api", ... }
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
                self.merge = nil
                return callback(nil, "No merge request from " .. branch .. " into " .. base)
            end
            self.merge = { iid = merge.iid }
            if on_found then
                on_found("merge request !" .. merge.iid)
            end
            local discussions = ("projects/:id/merge_requests/%d/discussions?per_page=100"):format(
                merge.iid
            )
            self:run(api(discussions), function(result, discussions_reason)
                if not result then
                    return callback(nil, discussions_reason)
                end
                local threads = {}
                for _, discussion in ipairs(result) do
                    local thread = thread_of(discussion)
                    if thread then
                        table.insert(threads, thread)
                    end
                end
                callback(threads)
            end)
        end)
    end)
end

-- The merge request's discussions endpoint, or calls back with nil and why when none is loaded.
function Glab:discussions(callback)
    if not self.merge then
        callback(nil, "No merge request loaded")
        return nil
    end
    return ("projects/:id/merge_requests/%d/discussions"):format(self.merge.iid)
end

-- Calls back with the comment the API gave, or nil and why.
local function as_comment(callback)
    return function(result, reason)
        callback(result and comment_of(result), reason)
    end
end

function Glab:reply(thread, body, callback)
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
    local endpoint = self:discussions(callback)
    if not endpoint then
        return
    end
    self:run(api(("projects/:id/merge_requests/%d"):format(self.merge.iid)), function(merge, reason)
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
    self:run(
        api(
            "-X",
            "POST",
            endpoint,
            "-f",
            "body=" .. body,
            "-F",
            "position=" .. vim.json.encode(position)
        ),
        function(result, reason)
            local started = result and thread_of(result)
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
    local endpoint = self:discussions(callback)
    if endpoint then
        self:run(
            api("-X", "PUT", note_endpoint(endpoint, thread, index), "-f", "body=" .. body),
            as_comment(callback)
        )
    end
end

function Glab:delete(thread, index, callback)
    local endpoint = self:discussions(callback)
    if endpoint then
        self:run(
            api("-X", "DELETE", note_endpoint(endpoint, thread, index)),
            function(result, reason)
                callback(result and true, reason)
            end
        )
    end
end

return Glab
