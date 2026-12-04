local M = {}

local started
-- Milliseconds from setup to each event, once it happened.
M.times = {}

function M.start()
    started = vim.uv.hrtime()
    M.times = {}
    for _, event in ipairs({ "VimEnter", "UIEnter" }) do
        vim.api.nvim_create_autocmd(event, {
            group = vim.api.nvim_create_augroup("pack.startup." .. event, { clear = true }),
            once = true,
            callback = function()
                M.mark(event)
            end,
        })
    end
end

-- Records the time since setup under that name.
function M.mark(name)
    if started then
        M.times[name] = (vim.uv.hrtime() - started) / 1e6
    end
end

return M
