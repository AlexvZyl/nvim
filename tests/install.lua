-- nvim --clean --headless -c "luafile tests/install.lua": runs the README's install snippet like lazy would.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local readme = table.concat(vim.fn.readfile(root .. "/README.md"), "\n")
local snippet = assert(readme:match('```lua\n(%{\n    "AlexvZyl/nvim".-\n%},?)\n```'), "no install snippet")
local spec = assert(loadstring("return " .. snippet:gsub(",$", "")))()
local ok, err = pcall(spec.init, { dir = root })
if ok then
    print("ok    install snippet\n")
else
    print("FAIL  install snippet\n      " .. err)
end
vim.cmd(ok and "qa!" or "cq!")
