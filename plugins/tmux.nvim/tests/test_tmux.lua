local tmux = require("tmux")

local T = {}

-- The tmux commands run while running the function, inside tmux or not.
local function commands(inside, fn)
    local ran, system, getenv = {}, vim.system, os.getenv
    vim.system = function(cmd)
        table.insert(ran, table.concat(cmd, " "))
    end
    os.getenv = function(name)
        if name == "TMUX" then
            return inside and "/tmp/tmux" or nil
        end
        return name == "TMUX_PANE" and "%1" or getenv(name)
    end
    local ok, err = pcall(fn)
    vim.system, os.getenv = system, getenv
    assert(ok, err)
    return ran
end

local function only()
    vim.cmd("silent! only")
end

function T.navigating_goes_to_the_next_window_without_tmux()
    only()
    vim.cmd.vsplit()
    local left = vim.api.nvim_get_current_win()
    vim.cmd.wincmd("l")
    local ran = commands(true, function()
        tmux.navigate("h")
    end)
    assert(vim.api.nvim_get_current_win() == left and #ran == 0, vim.inspect(ran))
end

function T.navigating_past_the_last_window_selects_the_tmux_pane()
    only()
    local ran = commands(true, function()
        tmux.navigate("l")
        tmux.navigate("j")
    end)
    assert(
        vim.deep_equal(ran, { "tmux select-pane -t %1 -R", "tmux select-pane -t %1 -D" }),
        vim.inspect(ran)
    )
end

function T.navigating_outside_tmux_runs_nothing()
    only()
    local ran = commands(false, function()
        tmux.navigate("l")
    end)
    assert(#ran == 0, vim.inspect(ran))
end

function T.resizing_moves_the_edge_after_the_window()
    only()
    vim.cmd.vsplit()
    local width = vim.api.nvim_win_get_width(0)
    tmux.resize("l")
    local wider = vim.api.nvim_win_get_width(0)
    tmux.resize("h")
    assert(
        wider == width + 2 and vim.api.nvim_win_get_width(0) == width,
        vim.inspect({ width, wider })
    )
end

function T.resizing_the_last_window_moves_the_edge_before_it()
    only()
    vim.cmd.split()
    vim.cmd.wincmd("j")
    local height = vim.api.nvim_win_get_height(0)
    tmux.resize("k")
    assert(vim.api.nvim_win_get_height(0) == height + 2, vim.inspect(height))
end

function T.resizing_the_only_window_resizes_the_tmux_pane()
    only()
    local ran = commands(true, function()
        tmux.resize("h")
        tmux.resize("k")
    end)
    assert(
        vim.deep_equal(ran, { "tmux resize-pane -t %1 -L 2", "tmux resize-pane -t %1 -U 2" }),
        vim.inspect(ran)
    )
end

return T
