local M = {}

local started
-- Milliseconds from setup to each event, once it happened.
M.times = {}

function M.start()
    started = vim.uv.hrtime()
    M.times = {}
    vim.api.nvim_create_autocmd("UIEnter", {
        group = vim.api.nvim_create_augroup("pack.startup", { clear = true }),
        once = true,
        callback = function()
            M.mark("UIEnter")
        end,
    })
end

-- Records the time since setup under that name.
function M.mark(name)
    if started then
        M.times[name] = (vim.uv.hrtime() - started) / 1e6
    end
end

return M
