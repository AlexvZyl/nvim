-- Drafts is what is written in threads and not sent yet: replies, edits of our comments, their undo, and sends.
---@class review.Drafts
---@field replies table<any, string> By thread id
---@field edits table<any, table<integer, string>> By comment index, by thread id
---@field sending table<string, integer> Replies, edits and deletes sent and not done, by key
---@field buffers table<string, integer> The buffers texts are written in, kept hidden for their undo, by key
local Drafts = {}
Drafts.__index = Drafts

function Drafts.new()
    return setmetatable({ replies = {}, edits = {}, sending = {}, buffers = {} }, Drafts)
end

-- The key of the thread's comment of the index, or of its reply.
function Drafts.key(thread, comment)
    return thread.id .. ":" .. (comment or "reply")
end

-- The draft of the thread's comment of the index, or of its reply.
function Drafts:get(thread, comment)
    if comment then
        return (self.edits[thread.id] or {})[comment]
    end
    return self.replies[thread.id]
end

-- Keeps the text as the draft. An edit's is not kept unchanged past spaces, and emptied it deletes the comment.
function Drafts:keep(thread, comment, text)
    if not comment then
        self.replies[thread.id] = text ~= "" and text or nil
        return
    end
    local edits = self.edits[thread.id] or {}
    local trimmed = vim.trim(text)
    edits[comment] = trimmed ~= vim.trim(thread.comments[comment].body)
            and (trimmed == "" and "" or text)
        or nil
    self.edits[thread.id] = edits
end

function Drafts:drop(thread, comment)
    if comment then
        (self.edits[thread.id] or {})[comment] = nil
    else
        self.replies[thread.id] = nil
    end
end

-- After the comment was deleted, the comments after it moved up, their drafts with them.
function Drafts:deleted(thread, comment)
    self:drop_buffers(thread)
    local moved = {}
    for index, draft in pairs(self.edits[thread.id] or {}) do
        if index ~= comment then
            moved[index > comment and index - 1 or index] = draft
        end
    end
    self.edits[thread.id] = moved
end

-- Whether the thread has a draft, or something sending.
function Drafts:any(thread)
    return (self.replies[thread.id] or "") ~= ""
        or next(self.edits[thread.id] or {}) ~= nil
        or self:sending_in(thread)
end

-- Sending

function Drafts:send_started(key)
    self.sending[key] = (self.sending[key] or 0) + 1
end

function Drafts:send_done(key)
    self.sending[key] = self.sending[key] - 1
end

function Drafts:is_sending(key)
    return (self.sending[key] or 0) > 0
end

function Drafts:sending_in(thread)
    for key, count in pairs(self.sending) do
        if count > 0 and vim.startswith(key, thread.id .. ":") then
            return true
        end
    end
    return false
end

-- Whether each of the thread's comments is being deleted, which deletes the thread.
function Drafts:deleting_all(thread)
    for comment in ipairs(thread.comments) do
        if self:get(thread, comment) ~= "" or not self:is_sending(Drafts.key(thread, comment)) then
            return false
        end
    end
    return #thread.comments > 0
end

-- Buffers

-- The buffer to write the thread's comment of the index in, or its reply, with the text. Its first text is not a
-- change to undo, and later texts are.
function Drafts:buffer(thread, comment, text)
    local key, lines = Drafts.key(thread, comment), vim.split(text, "\n")
    local buf = self.buffers[key]
    if buf and vim.api.nvim_buf_is_valid(buf) then
        if not vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), lines) then
            vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        end
        return buf
    end
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].filetype = "markdown"
    local undolevels = vim.bo[buf].undolevels
    vim.bo[buf].undolevels = -1
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].undolevels = undolevels
    self.buffers[key] = buf
    return buf
end

-- The buffer written in already, nil when none.
function Drafts:existing_buffer(thread, comment)
    local buf = self.buffers[Drafts.key(thread, comment)]
    return buf and vim.api.nvim_buf_is_valid(buf) and buf or nil
end

-- Drops the buffers of the thread's texts, or of the one by its key, with their undo.
function Drafts:drop_buffers(thread, key)
    for found, buf in pairs(self.buffers) do
        if (key and found == key) or (not key and vim.startswith(found, thread.id .. ":")) then
            self.buffers[found] = nil
            if vim.api.nvim_buf_is_valid(buf) then
                vim.api.nvim_buf_delete(buf, { force = true })
            end
        end
    end
end

-- Deletes the buffers, as the drafts are dropped.
function Drafts:wipe()
    for _, buf in pairs(self.buffers) do
        if vim.api.nvim_buf_is_valid(buf) then
            vim.api.nvim_buf_delete(buf, { force = true })
        end
    end
end

return Drafts
