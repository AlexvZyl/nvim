-- nvim --clean --headless -c "luafile tests/config.lua": starts Neovim on this config, like it is in ~/.config/nvim.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

-- Runs in the started Neovim once it is set up, writing what the tests check.
local output = vim.fn.tempname()
local script = vim.fn.tempname() .. ".lua"
vim.fn.writefile(vim.split(([[
local rtp = vim.opt.runtimepath:get()
local config = vim.fn.stdpath("config")
vim.cmd.edit(vim.fn.tempname() .. ".md")
vim.fn.writefile({ vim.json.encode({
    alex_on_rtp = vim.tbl_contains(rtp, config .. "/plugins/alex.nvim"),
    alex_after_on_rtp = vim.tbl_contains(rtp, config .. "/plugins/alex.nvim/after"),
    spellfile = vim.o.spellfile,
    markdown_spell = vim.wo.spell,
    review_loads = pcall(require, "review"),
    lang_set_up = vim.fn.exists(":LspLog") == 2,
    errors = vim.v.errmsg,
}) }, %q)
vim.cmd("qa!")
]]):format(output), "\n"), script)
local result = vim.system({ "nvim", "--headless", "-c", "luafile " .. script }, {
    text = true,
    env = { XDG_CONFIG_HOME = vim.fn.fnamemodify(root, ":h"), NVIM_APPNAME = vim.fn.fnamemodify(root, ":t") },
}):wait(120000)
local ok, config = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(output), "\n"))
end)

local T = {}

function T.the_config_starts_without_errors()
    assert(ok, "did not start: " .. (result.stderr or "") .. (result.stdout or ""))
    assert(config.errors == "", config.errors)
end

-- Lazy resets the runtimepath when it sets up, which the config's own plugin must survive.
function T.the_config_stays_on_the_runtimepath_with_its_after()
    assert(ok and config.alex_on_rtp and config.alex_after_on_rtp, vim.inspect(config))
end

function T.ftplugins_from_the_config_run()
    assert(ok and config.markdown_spell, vim.inspect(config))
end

function T.added_words_go_to_the_config_spell_file()
    assert(ok and config.spellfile == root .. "/plugins/alex.nvim/spell/en.utf-8.add", vim.inspect(config))
end

function T.own_plugins_load()
    assert(ok and config.review_loads and config.lang_set_up, vim.inspect(config))
end

local failed = 0
for name, test in vim.spairs(T) do
    local passed, err = pcall(test)
    print((passed and "ok    " or "FAIL  ") .. name .. (passed and "" or "\n      " .. tostring(err)))
    failed = failed + (passed and 0 or 1)
end
print(("\n%d passed, %d failed\n"):format(vim.tbl_count(T) - failed, failed))
vim.cmd(failed == 0 and "qa!" or "cq!")
