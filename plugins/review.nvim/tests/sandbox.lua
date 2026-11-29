-- nvim -u tests/sandbox.lua: a throwaway repo with a pull request in the mock forge, reviewed with threads on.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(root .. "/../shared.nvim")
package.path = root .. "/?.lua;" .. package.path
-- Its own, as a config can have other plugins' tests.helpers first.
local h = dofile(root .. "/tests/helpers.lua")
local Mock = require("review.forge.integrations.mock")

local app = {
    "local M = {}",
    "",
    "function M.greet(name)",
    '    return "Hello, " .. name',
    "end",
    "",
    "function M.add(a, b)",
    "    return a + b",
    "end",
    "",
    "function M.divide(a, b)",
    "    return a / b",
    "end",
    "",
    "return M",
}
local changed_app = h.edit(app, {
    [4] = '    return "Hello, " .. (name or "world")',
    [8] = { '    assert(type(a) == "number" and type(b) == "number")', "    return a + b" },
    [12] = { "    if b == 0 then", "        return nil", "    end", "    return a / b" },
})

-- The base on dev, the pull request's branch from it, then an uncommitted line at the top.
local dir = h.repo(
    { "# Sandbox", "", "A repo to try threads in." },
    { "# Sandbox", "", "A repo to try review threads in." }
)
-- Replies are by git's user, so the comments by "you" are yours to edit.
h.git("config", "user.name", "you")
h.write("lua/app.lua", app)
h.git("checkout", "-q", "dev")
h.git("add", ".")
h.git("commit", "-qm", "app")
local dev = vim.trim(h.git("rev-parse", "HEAD"))
h.git("checkout", "-q", "branch")
h.git("merge", "-q", "--no-edit", "dev")
h.commit({ ["lua/app.lua"] = changed_app })
local head = vim.trim(h.git("rev-parse", "HEAD"))
h.write(
    "lua/app.lua",
    vim.list_extend({ "-- Uncommitted, so threads below move down." }, vim.deepcopy(changed_app))
)

local function thread(id, path, line, commit, resolved, comments)
    local authored = {}
    for i, comment in ipairs(comments) do
        authored[i] = { author = i % 2 == 1 and "reviewer" or "you", body = comment }
    end
    return {
        id = id,
        path = path,
        line = line,
        commit = commit,
        resolved = resolved,
        comments = authored,
    }
end

Mock.write(dir .. "/.git/review/mock-forge.json", {
    requests = {
        {
            id = 1,
            url = "mock://1",
            branch = "branch",
            threads = {
                thread(
                    1,
                    "lua/app.lua",
                    4,
                    head,
                    false,
                    { "Should an empty string greet the world too?", "Good point, later." }
                ),
                thread(
                    2,
                    "lua/app.lua",
                    9,
                    head,
                    false,
                    { "An assert here crashes the caller.\nReturn an error instead?" }
                ),
                thread(
                    3,
                    "lua/app.lua",
                    13,
                    head,
                    true,
                    { "Return nil, or an error?", "nil, like the rest.", "Fine." }
                ),
                thread(4, "lua/app.lua", 4, dev, false, { "This breaks without a name." }),
                thread(5, "file.txt", 3, head, false, { "Mention the threads?" }),
            },
        },
    },
})

require("review").setup({ base = "dev", forge = { enabled = true } })
vim.keymap.set("n", "<leader>t", require("review").toggle_threads)
vim.cmd.edit("lua/app.lua")
require("review").start()
print(
    "Sandbox in "
        .. dir
        .. ". :ReviewThread on a marked line, :ReviewThreads for all, <leader>t toggles. j steps into a thread, i replies or edits your comment."
)
