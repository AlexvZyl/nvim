local Spinner = require("shared.spinner")

local T = {}

function T.frames_turn_at_the_rate_from_the_first_until_the_tick_gives_false()
    local seen = {}
    local spinner
    spinner = Spinner.new({
        frames = { "a", "b", "c" },
        rate = 10,
        on_tick = function()
            table.insert(seen, spinner:frame())
            return #seen < 4
        end,
    })
    local first = spinner:frame()
    spinner:start()
    assert(vim.wait(1000, function()
        return not spinner:is_spinning()
    end, 1))
    assert(first == "a" and vim.deep_equal(seen, { "b", "c", "a", "b" }), vim.inspect(seen))
end

function T.starting_again_while_spinning_keeps_the_frame_and_after_a_stop_restarts_it()
    local spinner = Spinner.new({ frames = { "a", "b" }, rate = 10, on_tick = function() end })
    spinner:start()
    vim.wait(15)
    local turned = spinner:frame()
    spinner:start()
    local kept = spinner:frame()
    spinner:stop()
    spinner:start()
    local restarted = spinner:frame()
    spinner:stop()
    assert(
        turned == "b" and kept == "b" and restarted == "a",
        vim.inspect({ turned, kept, restarted })
    )
end

function T.without_frames_the_frame_is_empty()
    assert(Spinner.new({ frames = {} }):frame() == "")
end

-- Shared's, set once for every spinner that does not pick its own, read when each is made.
function T.spinners_default_to_shared_setup()
    local defaults = require("shared").options.spinner
    require("shared").setup({ spinner = { frames = { "x", "y" }, rate = 20 } })
    local default, own = Spinner.new({}), Spinner.new({ frames = { "a" }, rate = 5 })
    require("shared").setup({})
    local reset = Spinner.new({})
    assert(default:frame() == "x" and default.rate == 20, vim.inspect(default))
    assert(own:frame() == "a" and own.rate == 5, vim.inspect(own))
    assert(
        reset:frame() == defaults.frames[1] and reset.rate == defaults.rate,
        vim.inspect({ reset, defaults })
    )
end

return T
