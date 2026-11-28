-- File is a file at a revision, as git has it.
local git = require("review.git")
local Text = require("review.data.text")

---@class File
---@field path string From the cwd
---@field revision string A ref, commit or blob hash
---@field text Text? Nil when git has no file there
local File = {}
File.__index = File

-- Data nil means git has no file there.
function File.new(path, revision, data)
    return setmetatable({ path = path, revision = revision, text = data and Text.new(data) }, File)
end

function File:is_binary()
    return self.text ~= nil and self.text.data:find("\0", 1, true) ~= nil
end

-- Files by path, then revision, read by one git process. A revision can be a function of the path from the cwd,
-- giving the object to read, or nil for none.
function File.read_each(paths, revisions)
    local contents = git.show_each(paths, revisions)
    local files = {}
    for i, path in ipairs(paths) do
        local cwd_path = vim.fn.fnamemodify(path, ":.")
        files[i] = {}
        for j, revision in ipairs(revisions) do
            local resolved = type(revision) == "function" and revision(cwd_path) or revision
            files[i][j] = resolved and File.new(cwd_path, resolved, contents[i][j])
        end
    end
    return files
end

return File
