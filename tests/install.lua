-- nvim --clean --headless -c "luafile tests/install.lua": runs the README's install snippet like lazy would, and the
-- loader it uses.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local initial_rtp = vim.o.runtimepath

local function on_rtp(path)
    return vim.tbl_contains(vim.opt.runtimepath:get(), root .. "/" .. path)
end

-- Like lazy installing the repo as a plugin.
local function install()
    vim.opt.runtimepath:prepend(root)
    package.loaded.alexvzyl = nil
    return require("alexvzyl")
end

local T = {}

function T.the_readme_snippet_sets_up_every_plugin_it_names()
    local readme = table.concat(vim.fn.readfile(root .. "/README.md"), "\n")
    local snippet = assert(readme:match('```lua\n(%{\n    "AlexvZyl/nvim".-\n%},?)\n```'), "no install snippet")
    local spec = assert(loadstring("return " .. snippet:gsub(",$", "")))()
    install()
    spec.config({ dir = root })
end

-- Lazy puts the root on the runtimepath, where nothing of the config is.
function T.the_root_has_only_the_loader_for_neovim_to_load()
    for _, dir in ipairs({ "plugin", "after", "ftplugin", "ftdetect", "spell", "colors", "syntax", "indent", "queries" }) do
        assert(not vim.uv.fs_stat(root .. "/" .. dir), dir .. "/ in the root")
    end
    local modules = vim.fn.readdir(root .. "/lua")
    assert(vim.deep_equal(modules, { "alexvzyl.lua" }), vim.inspect(modules))
end

function T.loading_a_plugin_adds_shared_and_nothing_else()
    install().load({ "review" })
    assert(on_rtp("plugins/review.nvim") and on_rtp("plugins/shared.nvim"), vim.o.runtimepath)
    assert(not on_rtp("plugins/winbar.nvim") and not on_rtp("plugins/alex.nvim"), vim.o.runtimepath)
end

function T.loading_a_plugin_adds_its_after_at_the_end()
    install().load({ "alex" })
    local rtp = vim.opt.runtimepath:get()
    assert(rtp[#rtp] == root .. "/plugins/alex.nvim/after", vim.o.runtimepath)
end

function T.loading_twice_adds_each_once()
    local alexvzyl = install()
    alexvzyl.load({ "review" })
    alexvzyl.load({ "review", "winbar" })
    local count = #vim.tbl_filter(function(path)
        return path == root .. "/plugins/shared.nvim"
    end, vim.opt.runtimepath:get())
    assert(count == 1, vim.o.runtimepath)
end

function T.an_unknown_plugin_says_which()
    local ok, err = pcall(install().load, { "reveiw" })
    assert(not ok and err:match("reveiw"), err)
end

local failed = 0
for name, test in vim.spairs(T) do
    vim.o.runtimepath = initial_rtp
    local ok, err = pcall(test)
    print((ok and "ok    " or "FAIL  ") .. name .. (ok and "" or "\n      " .. tostring(err)))
    failed = failed + (ok and 0 or 1)
end
print(("\n%d passed, %d failed\n"):format(vim.tbl_count(T) - failed, failed))
vim.cmd(failed == 0 and "qa!" or "cq!")
