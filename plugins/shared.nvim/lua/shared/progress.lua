-- A message spinning while work runs, ending as a check, a warning or an error.
local Spinner = require("shared.spinner")

---@class shared.Progress
---@field id string The message's, so it updates in place
---@field status string Of Neovim's progress message: running, success, failed or cancel
---@field message string
---@field done_icon string
---@field spinner table? Nil when vim.notify is replaced, as only nvim_echo updates a message
local Progress = {}
Progress.__index = Progress

-- Whether vim.notify is Neovim's own, which shows messages like nvim_echo, so one can spin in place.
local function builtin_notify()
    return debug.getinfo(vim.notify, "S").source == "vim/_core/editor"
end

-- Spins on the message with Neovim's own vim.notify, or notifies it once with another, which draws its own.
function Progress.new(id, message, opts)
    local self = setmetatable({
        id = id,
        status = "running",
        message = message,
        done_icon = (opts or {}).done_icon or "\u{f0e1e}",
    }, Progress)
    if not builtin_notify() then
        vim.notify(message, vim.log.levels.INFO)
        return self
    end
    self.spinner = Spinner.new({
        on_tick = function()
            self:draw()
        end,
    })
    self:draw()
    self.spinner:start()
    return self
end

-- As Neovim's progress message, so the Progress event follows it, with the message without the spinner.
function Progress:echo(chunks, history)
    local opts = {
        id = self.id,
        kind = "progress",
        source = self.id,
        status = self.status,
        data = { text = self.message },
    }
    vim.api.nvim_echo(chunks, history, opts)
end

function Progress:draw()
    local text = self.spinner:frame() .. " " .. self.message
    self:echo({ { text } }, false)
end

-- Changes the message, still spinning.
function Progress:say(message)
    self.message = message
    if self.spinner then
        self:draw()
    else
        vim.notify(message, vim.log.levels.INFO)
    end
end

-- Ends it with the result, at the level, or clears the message without one. Once, later calls do nothing.
function Progress:done(result, level)
    if self.finished then
        return
    end
    self.finished = true
    if not self.spinner then
        if result then
            vim.notify(result, level or vim.log.levels.INFO)
        end
        return
    end
    self.spinner:stop()
    local group = level == vim.log.levels.ERROR and "ErrorMsg"
        or level == vim.log.levels.WARN and "WarningMsg"
        or nil
    self.status = group == "ErrorMsg" and "failed" or result and "success" or "cancel"
    self:echo({ { "" } }, false)
    -- A plain message, which shows even when 'messagesopt' hides progress ones. In the spinner's place when it went
    -- well.
    if result then
        local text = group and result or self.done_icon .. " " .. result
        vim.api.nvim_echo({ { text, group } }, true, { id = self.id })
    end
end

return Progress
