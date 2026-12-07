-- Drafts is what is written in threads and not sent yet, each in its own buffer, kept hidden for its undo. Comments of
-- others have one too, unchanging, as making one each time is slow.
---@class review.Draft
---@field buf integer
---@field original string The text it started from, or was last sent as

---@class review.Drafts
---@field entries table<string, review.Draft> By key
---@field sending table<string, integer> Replies, edits and deletes sent and not done, by key
local Drafts = {}
Drafts.__index = Drafts

function Drafts.new()
    return setmetatable({ entries = {}, sending = {} }, Drafts)
end

-- The key of the thread's comment of the index, or of its reply.
function Drafts.key(thread, comment)
    return thread.id .. ":" .. (comment or "reply")
end

local function lines_of(buf)
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

-- Sets the buffer's text, also when not modifiable.
local function set_text(buf, text)
    local modifiable = vim.bo[buf].modifiable
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, "\n"))
    vim.bo[buf].modifiable = modifiable
end

function Drafts:entry(thread, comment)
    local entry = self.entries[Drafts.key(thread, comment)]
    return entry and vim.api.nvim_buf_is_valid(entry.buf) and entry or nil
end

-- The buffer to write the thread's comment of the index in, or its reply, or to read it in. Unchanged, it follows
-- the comment. Its first text is no change to undo. Read-only while sending, as what is typed then would be lost.
function Drafts:buffer(thread, comment, read_only)
    read_only = read_only or self:is_sending(Drafts.key(thread, comment))
    local original = comment and thread.comments[comment].body or ""
    local entry = self:entry(thread, comment)
    if entry then
        if entry.original ~= original and not self:draft(thread, comment) then
            set_text(entry.buf, original)
            entry.original = original
        end
        vim.bo[entry.buf].modifiable = not read_only
        return entry.buf
    end
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].filetype = "markdown"
    local undolevels = vim.bo[buf].undolevels
    vim.bo[buf].undolevels = -1
    set_text(buf, original)
    vim.bo[buf].undolevels = undolevels
    vim.bo[buf].modifiable = not read_only
    self.entries[Drafts.key(thread, comment)] = { buf = buf, original = original }
    return buf
end

-- The text written, nil before anything was.
function Drafts:text(thread, comment)
    local entry = self:entry(thread, comment)
    return entry and lines_of(entry.buf)
end

-- The text while it changes what it started from, else nil.
function Drafts:draft(thread, comment)
    local entry, text = self:entry(thread, comment), self:text(thread, comment)
    return entry and text ~= entry.original and text or nil
end

-- The edits of the thread's comments by index.
function Drafts:edits(thread)
    local edits = {}
    for comment in ipairs(thread.comments) do
        edits[comment] = self:draft(thread, comment)
    end
    return edits
end

-- Whether it changes the original past spaces around it, which forges drop, so is worth sending.
function Drafts:has_sendable_change(thread, comment)
    local entry = self:entry(thread, comment)
    return entry ~= nil and vim.trim(lines_of(entry.buf)) ~= vim.trim(entry.original)
end

-- Back to the original, as a change to undo.
function Drafts:revert(thread, comment)
    local entry = self:entry(thread, comment)
    if entry and lines_of(entry.buf) ~= entry.original then
        set_text(entry.buf, entry.original)
    end
end

-- Sent as the text, so undo brings back what it was as a draft.
function Drafts:saved(thread, comment, text)
    local entry = self:entry(thread, comment)
    if entry then
        entry.original = text
    end
end

-- Deletes the buffer, or once no window shows it, as a section can be on it.
local function free(buf)
    if not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    if #vim.fn.win_findbuf(buf) > 0 then
        vim.bo[buf].bufhidden = "wipe"
    else
        vim.api.nvim_buf_delete(buf, { force = true })
    end
end

function Drafts:drop(thread, comment)
    local key = Drafts.key(thread, comment)
    if self.entries[key] then
        free(self.entries[key].buf)
        self.entries[key] = nil
    end
end

-- Moves the reply to another thread, like one started in place of a deleted one.
function Drafts:move(from, to)
    self.entries[Drafts.key(to)] = self.entries[Drafts.key(from)]
    self.entries[Drafts.key(from)] = nil
end

-- After the comment was deleted, the comments after it moved up, their drafts with them.
function Drafts:deleted(thread, comment)
    self:drop(thread, comment)
    for index = comment + 1, #thread.comments do
        self.entries[Drafts.key(thread, index - 1)] = self.entries[Drafts.key(thread, index)]
        self.entries[Drafts.key(thread, index)] = nil
    end
end

-- Whether the thread has a draft, or something sending.
function Drafts:any(thread)
    if self:draft(thread) or self:sending_in(thread) then
        return true
    end
    return next(self:edits(thread)) ~= nil
end

-- Sending

-- Its buffer, if any, writable unless sending.
function Drafts:lock(key)
    local entry = self.entries[key]
    if entry and vim.api.nvim_buf_is_valid(entry.buf) then
        vim.bo[entry.buf].modifiable = not self:is_sending(key)
    end
end

function Drafts:send_started(key)
    self.sending[key] = (self.sending[key] or 0) + 1
    self:lock(key)
end

function Drafts:send_done(key)
    self.sending[key] = self.sending[key] - 1
    self:lock(key)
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
        if
            vim.trim(self:text(thread, comment) or "x") ~= ""
            or not self:is_sending(Drafts.key(thread, comment))
        then
            return false
        end
    end
    return #thread.comments > 0
end

-- Deletes the buffers, as the drafts are dropped.
function Drafts:wipe()
    for _, entry in pairs(self.entries) do
        free(entry.buf)
    end
    self.entries = {}
end

return Drafts
