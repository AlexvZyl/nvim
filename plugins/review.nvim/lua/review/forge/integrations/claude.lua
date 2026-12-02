-- Threads with a Claude agent. To be implemented.
local Claude = require("review.forge.integrations").extend()

function Claude.new(options)
    return setmetatable({}, Claude)
end

function Claude:threads(branch, base, callback) end

function Claude:reply(thread, body, callback) end

function Claude:start(branch, thread, body, callback) end

function Claude:edit(thread, index, body, callback) end

function Claude:delete(thread, index, callback) end

return Claude
