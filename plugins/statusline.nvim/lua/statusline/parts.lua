local config = require("statusline.config")

local M = {}

-- vim.lsp and vim.diagnostic take a while to load, and until something else does there are no clients or
-- diagnostics to show, so they are left for it to load.
local function loaded(module)
    return package.loaded[module] ~= nil
end

-- Buffers that show the clients of the buffer before them, like prompts.
local keep_lsp_filetypes = { noice = true, TelescopePrompt = true, [""] = true }

local function highlight(group, text)
    return "%#" .. group .. "#" .. text .. "%*"
end

-- Padded, in the colour of the mode.
function M.segment(content, mode)
    return highlight(mode.hl, " " .. content .. " ")
end

-- The linters of efm instead of efm itself.
local function client_names(client)
    if client.name ~= "efm" then
        return { client.name }
    end
    local sources = {}
    for _, tool in
        ipairs(vim.tbl_get(client.config, "settings", "languages", vim.bo.filetype) or {})
    do
        if tool.lintSource then
            table.insert(sources, tool.lintSource)
        end
    end
    return #sources > 0 and sources or { client.name }
end

local previous_lsp = ""
function M.lsp_clients()
    if not keep_lsp_filetypes[vim.bo.filetype] then
        local names = {}
        for _, client in ipairs(loaded("vim.lsp") and vim.lsp.get_clients({ bufnr = 0 }) or {}) do
            vim.list_extend(names, client_names(client))
        end
        previous_lsp = table.concat(names, "•")
    end
    return "  " .. highlight("StatuslineOff", " [" .. previous_lsp .. "]")
end

function M.diagnostics()
    local buf = vim.api.nvim_get_current_buf()
    -- Disabling them does not change them, so it is checked on each redraw.
    if not loaded("vim.diagnostic") or not vim.diagnostic.is_enabled({ bufnr = buf }) then
        return ""
    end
    -- Neovim's, with a space between each sign and its count instead of a colon.
    local status = vim.diagnostic.status(buf):gsub(":(%d+%%#%))", " %1")
    return status == "" and "" or "  " .. status
end

-- The register being recorded into.
function M.recording()
    local register = vim.fn.reg_recording()
    return register == "" and ""
        or "  " .. highlight("StatuslineRecording", "\u{ebb4} " .. register)
end

function M.toggles()
    local parts = {}
    for i, toggle in ipairs(config.options.toggles) do
        parts[i] = toggle.separator and highlight("StatuslineSeparator", toggle.separator)
            or highlight(toggle.enabled() and "StatuslineOn" or "StatuslineOff", toggle.icon)
    end
    return table.concat(parts)
end

return M
