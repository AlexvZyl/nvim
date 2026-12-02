-- GitHub pull request threads through gh. To be implemented.
local Gh = require("review.forge.integrations").extend()

function Gh.new(options)
    return setmetatable({}, Gh)
end

function Gh:threads(branch, callback) end

function Gh:reply(thread, body, callback) end

function Gh:start(branch, thread, body, callback) end

function Gh:edit(thread, index, body, callback) end

function Gh:delete(thread, index, callback) end

return Gh
