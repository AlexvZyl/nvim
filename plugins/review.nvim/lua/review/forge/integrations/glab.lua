-- GitLab merge request threads through glab. To be implemented.
local Glab = require("review.forge.integrations").extend()

function Glab.new(options)
    return setmetatable({}, Glab)
end

function Glab:threads(branch, callback) end

function Glab:reply(thread, body, callback) end

function Glab:start(branch, thread, body, callback) end

function Glab:edit(thread, index, body, callback) end

function Glab:delete(thread, index, callback) end

return Glab
