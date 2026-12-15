local M = {}

function M.merge(table1, table2)
    return vim.tbl_deep_extend("force", table1 or {}, table2 or {})
end

-- Whether the cwd is the directory or under it.
function M.in_dir(dir)
    return vim.fs.relpath(dir, vim.uv.cwd()) ~= nil
end

function M.in_home_dir(subdir)
    return M.in_dir(vim.fs.joinpath(vim.uv.os_homedir(), subdir or ""))
end

return M
