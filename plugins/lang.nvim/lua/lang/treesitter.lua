-- Starts treesitter for every filetype with a parser, except plugin windows.
local M = {}

local ignored_filetypes = {
    "cmd",
    "dialog",
    "msg",
    "pager",
    "nvim-pack",
    "lazy",
    "lazy_backdrop",
    "noice",
    "notify",
    "oil",
    "TelescopePrompt",
    "TelescopeResults",
    "no-neck-pain",
    "cmp_menu",
    "cmp_docs",
    "oil_preview",
    "qf",
    "review",
    "netrw",
    "DiffviewFiles",
}

function M.setup()
    vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("lang_treesitter", { clear = true }),
        callback = function(args)
            if args.match == "" or vim.tbl_contains(ignored_filetypes, args.match) then
                return
            end
            if not pcall(vim.treesitter.start, args.buf) then
                vim.notify("No treesitter parser for filetype: " .. args.match, vim.log.levels.WARN)
            end
        end,
    })
end

return M
