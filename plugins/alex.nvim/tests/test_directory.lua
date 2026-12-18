local T = {}

-- The listing keeps the cwd, without DirChanged, which would make others like review.nvim follow it.
function T.opening_a_directory_keeps_the_cwd()
    require("alex.native.directory")
    local root, cwd = vim.fn.resolve(vim.fn.tempname()), vim.uv.cwd()
    vim.fn.mkdir(root .. "/sub", "p")
    vim.fn.chdir(root)
    local changed = 0
    local id = vim.api.nvim_create_autocmd("DirChanged", {
        callback = function()
            changed = changed + 1
        end,
    })
    vim.cmd.edit(root .. "/sub")
    vim.wait(500, function()
        return vim.bo.filetype == "directory"
    end)
    local listed, now = vim.bo.filetype, vim.fn.getcwd()
    vim.api.nvim_del_autocmd(id)
    vim.cmd("enew!")
    vim.fn.chdir(cwd)
    assert(listed == "directory" and now == root and changed == 0, vim.inspect({ listed, now, changed }))
end

return T
