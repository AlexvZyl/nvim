-- Threads with an opencode agent. To be implemented.
local Opencode = require("review.forge.integrations").extend()

function Opencode.new(options)
    return setmetatable({}, Opencode)
end

function Opencode:threads(branch, base, callback) end

function Opencode:reply(thread, body, callback) end

function Opencode:start(branch, thread, body, callback) end

function Opencode:edit(thread, index, body, callback) end

function Opencode:delete(thread, index, callback) end

return Opencode
