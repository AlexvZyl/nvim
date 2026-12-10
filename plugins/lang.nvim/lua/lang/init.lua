-- Diagnostics, formatting, completion, treesitter and request progress, on Neovim's own LSP client.
local config = require("lang.config")
local diagnostics = require("lang.diagnostics")
local format = require("lang.format")

local M = {}

M.virtual_diagnostics_enabled = false
M.format_on_save_enabled = false

function M.toggle_virtual_diagnostics()
    M.virtual_diagnostics_enabled = not M.virtual_diagnostics_enabled
    diagnostics.show_virtual_lines(M.virtual_diagnostics_enabled)
    vim.cmd.redrawstatus()
end

function M.toggle_format_on_save()
    M.format_on_save_enabled = not M.format_on_save_enabled
    vim.cmd.redrawstatus()
end

M.open_diagnostics_float = diagnostics.open_float
M.next_diagnostic = diagnostics.next
M.prev_diagnostic = diagnostics.prev
M.next_error = diagnostics.next_error
M.prev_error = diagnostics.prev_error
M.format_buffer = format.buffer

function M.setup(opts)
    config.set(opts)
    diagnostics.setup()
    require("lang.completion").setup()
    require("lang.treesitter").setup()
    require("lang.progress").setup()
    -- Below treesitter, whose highlights are better.
    vim.hl.priorities.semantic_tokens = 99
    require("vim.lsp.log").set_level("error")
    vim.api.nvim_create_user_command("LspLog", function()
        vim.cmd.edit(require("vim.lsp.log").get_filename())
    end, {})
    -- Before writing, so the formatted buffer is what gets written.
    vim.api.nvim_create_autocmd("BufWritePre", {
        group = vim.api.nvim_create_augroup("lang_format", { clear = true }),
        callback = function()
            if M.format_on_save_enabled then
                format.buffer()
            end
        end,
    })
end

return M
