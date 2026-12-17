-- Formats a buffer: trailing whitespace, then the language servers.
local config = require("lang.config")

local M = {}

local function remove_trailing_whitespace()
    local cursor = vim.api.nvim_win_get_cursor(0)
    vim.cmd([[keeppatterns %s/\s\+$//e]])
    vim.api.nvim_win_set_cursor(0, cursor)
end

local function format_with_lsp()
    -- Quietly without one, as vim.lsp.buf.format warns.
    if not next(vim.lsp.get_clients({ bufnr = 0, method = "textDocument/formatting" })) then
        return
    end
    local chosen = config.options.format_clients[vim.bo.filetype]
    local ok = pcall(vim.lsp.buf.format, {
        async = chosen ~= nil and chosen.async == true,
        timeout_ms = 10000,
        filter = function(client)
            return chosen == nil or client.name == chosen.client
        end,
    })
    if not ok then
        vim.notify("Format failed")
    end
end

function M.buffer()
    -- One can still be written, as it is.
    if not vim.bo.modifiable then
        return
    end
    remove_trailing_whitespace()
    format_with_lsp()
end

return M
