-- Read-only buffers of files not on disk: as at the merge base, else at a revision given, like a thread's commit.
local git = require("review.git")
local Buffer = require("review.ui.buffer")
local session = require("review.session")

local M = {}

local PREFIX = "review://"

-- By repo path, so they outlast a change of cwd. Nil for other buffers.
local function deleted_repo_path(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)
    return vim.startswith(name, PREFIX) and name:sub(#PREFIX + 1) or nil
end

-- By repo path.
local function deleted_buffers()
    local by_repo_path = {}
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        local repo_path = deleted_repo_path(bufnr)
        if repo_path then
            by_repo_path[repo_path] = bufnr
        end
    end
    return by_repo_path
end

-- Nil when outside the cwd.
local function cwd_path(repo_path)
    return vim.startswith(repo_path, session.cwd_prefix) and repo_path:sub(#session.cwd_prefix + 1)
        or nil
end

local function load_lines(bufnr, repo_path)
    -- By repo path, as the file can be outside the cwd.
    local function at(revision)
        return revision and function()
            return revision .. ":" .. repo_path
        end
    end
    local head_content, base_content, fallback_content = git.show(
        repo_path,
        at("HEAD"),
        at(session.merge_base),
        at(vim.b[bufnr].review_fallback_revision)
    )
    vim.bo[bufnr].modifiable = true
    -- As a string, which drops a trailing newline like a file and skips splitting it in Lua.
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, base_content or fallback_content or "")
    vim.bo[bufnr].modifiable = false
    vim.api.nvim_buf_clear_namespace(bufnr, Buffer.namespace, 0, -1)
    -- In HEAD when only deleted locally.
    Buffer.sign(bufnr, 1, vim.api.nvim_buf_line_count(bufnr), head_content ~= nil, "Delete")
end

-- At the fallback revision when the merge base has no such file.
function M.open(repo_path, fallback_revision)
    local bufnr = deleted_buffers()[repo_path]
    if bufnr then
        return bufnr
    end
    -- Not bufadd, whose options reset when first shown.
    bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(bufnr, PREFIX .. repo_path)
    vim.b[bufnr].review_fallback_revision = fallback_revision
    load_lines(bufnr, repo_path)
    vim.bo[bufnr].filetype = vim.filetype.match({ filename = repo_path, buf = bufnr }) or ""
    if require("review.config").options.forge.enabled then
        require("review.ui.threads.marks").mark(bufnr)
    end
    return bufnr
end

-- After a reload: replaces files no longer deleted, and reloads the rest when HEAD moved.
function M.refresh(moved)
    for repo_path, bufnr in pairs(deleted_buffers()) do
        local file, path = session.by_repo_path[repo_path], cwd_path(repo_path)
        -- Files outside the cwd are not listed, and files gone from the branch are not on disk, so they stay.
        if path and not (file and file.is_deleted) and vim.uv.fs_stat(path) then
            for _, winid in ipairs(vim.fn.win_findbuf(bufnr)) do
                vim.api.nvim_win_call(winid, function()
                    vim.cmd.edit(vim.fn.fnameescape(path))
                end)
            end
            vim.api.nvim_buf_delete(bufnr, { force = true })
        elseif moved then
            load_lines(bufnr, repo_path)
        end
    end
end

function M.wipe()
    for _, bufnr in pairs(deleted_buffers()) do
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end
end

M.shown_repo_path = deleted_repo_path

-- A buffer's path from the repo root, also for deleted files.
function M.repo_path(bufnr)
    return deleted_repo_path(bufnr)
        or session.cwd_prefix .. vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":.")
end

return M
