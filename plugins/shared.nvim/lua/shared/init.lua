-- The defaults every plugin shares, set once.
local M = require("shared.plugin").config({
    -- For spinners that do not pick their own: frames, four dots round the cell, and milliseconds per frame.
    spinner = { frames = { "⠹", "⢸", "⣰", "⣤", "⣆", "⡇", "⠏", "⠛" }, rate = 110 },
})
function M.setup(opts)
    if not require("shared.plugin").supports("shared.nvim", "0.12") then
        return
    end
    M.set(opts)
end
return M
