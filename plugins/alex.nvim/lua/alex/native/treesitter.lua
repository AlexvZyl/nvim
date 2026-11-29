-- Parsers installed by Nix.
for _, path in ipairs(vim.fn.glob("/nix/store/*-nvim-treesitter-grammars/parser", true, true)) do
    vim.opt.runtimepath:prepend(vim.fn.fnamemodify(path, ":h"))
end
