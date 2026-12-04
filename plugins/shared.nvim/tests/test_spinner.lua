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

function T.without_frames_the_frame_is_empty_and_the_defaults_are_braille()
    assert(Spinner.new({ frames = {} }):frame() == "")
    local spinner = Spinner.new({})
    assert(spinner:frame() == "⠋" and spinner.rate == 80, vim.inspect(spinner))
end

return T
