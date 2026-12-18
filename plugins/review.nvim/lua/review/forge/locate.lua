-- Where threads are now: their files' texts, at the threads' commits and now, and their lines in them.
local anchor = require("review.forge.anchor")
local Diff = require("review.data.diff")
local git = require("review.git")
local session = require("review.session")
local Text = require("review.data.text")

local M = {}

-- Each file at a commit, by "commit:path", false when git has none. Threads of a file share commits.
local texts_at = {}

function M.clear()
    texts_at = {}
end

-- Looked for again, like after a fetch brought the commit.
function M.forget_missing()
    for key, text in pairs(texts_at) do
        if not text then
            texts_at[key] = nil
        end
    end
end

function M.text_at(commit, repo_path)
    local key = commit .. ":" .. repo_path
    if texts_at[key] == nil then
        local data = git.run("show", key)
        texts_at[key] = data and Text.new(data) or false
    end
    return texts_at[key] or nil
end

-- Also of the views of deleted files.
function M.repo_path_of(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)
    if vim.bo[bufnr].buftype ~= "" or name == "" then
        return require("review.ui.deleted").shown_repo_path(bufnr)
    end
    return session.cwd_prefix .. vim.fn.fnamemodify(name, ":.")
end

-- Up from the cwd to the repo root first when outside it.
function M.cwd_path_of(repo_path)
    local prefix = session.cwd_prefix or ""
    if vim.startswith(repo_path, prefix) then
        return repo_path:sub(#prefix + 1)
    end
    return ("../"):rep(select(2, prefix:gsub("/", ""))) .. repo_path
end

function M.buffer_text(bufnr)
    return Text.new(Text.written(bufnr, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)))
end

-- The file now, by its repo path: its loaded buffer's text, else what is on disk. Nil when neither has it.
function M.current_text(repo_path)
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(bufnr) and M.repo_path_of(bufnr) == repo_path then
            return M.buffer_text(bufnr)
        end
    end
    local path = M.cwd_path_of(repo_path)
    local data = vim.uv.fs_stat(path) and table.concat(vim.fn.readfile(path, "b"), "\n")
    -- Without carriage returns, like git's texts and the buffer.
    return data and Text.new((data:gsub("\r\n", "\n"))) or nil
end

-- A file not on disk as its view shows it: at the merge base, else at the commit.
function M.gone_text(repo_path, commit)
    return M.text_at(session.merge_base, repo_path) or M.text_at(commit, repo_path)
end

-- The line the thread is at in the text, and whether it is outdated: its line changed since the thread's commit,
-- so it is at what replaced it. Without the file at the commit, like one not fetched, at its line and outdated.
-- Diffs are by commit, for threads to share.
function M.line_in(thread, text, diffs)
    if diffs[thread.commit] == nil then
        local at_commit = M.text_at(thread.commit, thread.path)
        diffs[thread.commit] = at_commit and Diff.new(at_commit, text) or false
    end
    local line, outdated = thread.line, true
    if diffs[thread.commit] then
        line, outdated = anchor.locate(diffs[thread.commit], thread.line)
    end
    -- Within the text, as forges can give lines outside it. A trailing newline ends the last line.
    local last_line = text:line_count() - (text.data:sub(-1) == "\n" and 1 or 0)
    return math.max(math.min(line, last_line), 1), outdated
end

return M
