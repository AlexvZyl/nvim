-- Formats a buffer: trailing whitespace, then the language servers.
local config = require("lang.config")

local M = {}

local function remove_trailing_whitespace()
    local cursor = vim.api.nvim_win_get_cursor(0)
    vim.cmd([[keeppatterns %s/\s\+$//e]])
    vim.api.nvim_win_set_cursor(0, cursor)
end

-- While writing the formatted buffer again, which needs no formatting.
local writing_formatted = false

-- As its answer comes after the write, the formatted buffer is written again, unless edited since.
local function format_async_and_write(client, bufnr)
    local params = vim.lsp.util.make_formatting_params()
    client:request("textDocument/formatting", params, function(err, edits)
        if err then
            return vim.notify("Format failed: " .. err.message)
        end
        if not edits or not vim.api.nvim_buf_is_loaded(bufnr) or vim.bo[bufnr].modified then
            return
        end
        vim.lsp.util.apply_text_edits(edits, bufnr, client.offset_encoding)
        writing_formatted = true
        local written, write_err = pcall(vim.api.nvim_buf_call, bufnr, function()
            vim.cmd("silent update")
        end)
        writing_formatted = false
        if not written then
            vim.notify("Writing the formatted buffer failed: " .. write_err)
        end
    end, bufnr)
end

local function format_with_lsp(saving)
    -- Quietly without one, as vim.lsp.buf.format warns.
    if not next(vim.lsp.get_clients({ bufnr = 0, method = "textDocument/formatting" })) then
        return
    end
    local chosen = config.options.format_clients[vim.bo.filetype]
    local async = chosen ~= nil and chosen.async == true
    if async and saving then
        local client = vim.lsp.get_clients({ bufnr = 0, name = chosen.client })[1]
        return client and format_async_and_write(client, vim.api.nvim_get_current_buf())
    end
    local ok = pcall(vim.lsp.buf.format, {
        async = async,
        timeout_ms = 10000,
        filter = function(client)
            return chosen == nil or client.name == chosen.client
        end,
    })
    if not ok then
        vim.notify("Format failed")
    end
end

-- When saving, an asynchronous client's formatting is written once it is done.
function M.buffer(saving)
    -- One can still be written, as it is.
    if not vim.bo.modifiable or writing_formatted then
        return
    end
    remove_trailing_whitespace()
    format_with_lsp(saving)
end

return M
