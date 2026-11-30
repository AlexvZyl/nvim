-- Diagnostics as signs and underlines, or virtual lines, and jumps that open their float.
local M = {}

-- The same sign for every severity, which are 1 to 4.
local signs = { text = { "●", "●", "●", "●" } }

local float_options = { border = "rounded", prefix = "  ", header = "", severity_sort = true }

-- Sets attributes on top of what the colorscheme gave the groups.
local function merge_highlights(groups)
    for group, attributes in pairs(groups) do
        vim.api.nvim_set_hl(
            0,
            group,
            vim.tbl_extend("force", vim.api.nvim_get_hl(0, { name = group }), attributes)
        )
    end
end

-- Whether virtual lines show.
local virtual_lines = false

-- Underlines errors and warnings only without virtual lines, which already point at them.
local function set_underlines()
    local underline = { underline = not virtual_lines, undercurl = false }
    local none = { underline = false, undercurl = false }
    merge_highlights({
        DiagnosticUnderlineError = underline,
        DiagnosticUnderlineWarn = underline,
        DiagnosticUnderlineHint = none,
        DiagnosticUnderlineOk = none,
        DiagnosticUnderlineInfo = none,
    })
end

function M.show_virtual_lines(enabled)
    virtual_lines = enabled
    vim.diagnostic.config({
        signs = signs,
        virtual_lines = enabled,
        virtual_text = false,
        update_in_insert = true,
        severity_sort = true,
    })
    set_underlines()
end

function M.setup()
    M.show_virtual_lines(false)
    -- Again after a colorscheme, which sets them underlined.
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = vim.api.nvim_create_augroup("lang_diagnostics", { clear = true }),
        callback = set_underlines,
    })
    -- Still needed by telescope.
    for _, name in ipairs({ "Error", "Warn", "Info", "Hint" }) do
        vim.fn.sign_define(
            "DiagnosticSign" .. name,
            { text = "", numhl = "DiagnosticSign" .. name }
        )
    end
end

function M.open_float()
    vim.diagnostic.open_float(float_options)
end

local function jump(count, severity)
    vim.diagnostic.jump({
        count = count,
        severity = severity,
        on_jump = function()
            vim.schedule(M.open_float)
        end,
    })
end

function M.next()
    jump(1)
end

function M.prev()
    jump(-1)
end

function M.next_error()
    jump(1, vim.diagnostic.severity.ERROR)
end

function M.prev_error()
    jump(-1, vim.diagnostic.severity.ERROR)
end

return M
