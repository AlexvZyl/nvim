-- A frame that turns at a rate, calling back each turn to redraw.
local Spinner = {}
Spinner.__index = Spinner

-- Frames, milliseconds per frame, by default shared's, and the call each turn: returning false stops it.
function Spinner.new(opts)
    return setmetatable({
        frames = opts.frames or require("shared").options.spinner.frames,
        rate = opts.rate or require("shared").options.spinner.rate,
        on_tick = opts.on_tick,
        index = 1,
    }, Spinner)
end

function Spinner:frame()
    return self.frames[self.index] or ""
end

function Spinner:is_spinning()
    return self.timer ~= nil
end

-- From the first frame, unless already spinning.
function Spinner:start()
    if self.timer then
        return
    end
    self.index = 1
    self.timer = vim.uv.new_timer()
    self.timer:start(
        self.rate,
        self.rate,
        vim.schedule_wrap(function()
            if not self.timer then
                return
            end
            self.index = self.index % math.max(#self.frames, 1) + 1
            if self.on_tick() == false then
                self:stop()
            end
        end)
    )
end

function Spinner:stop()
    if self.timer then
        self.timer:close()
        self.timer = nil
    end
end

return Spinner
