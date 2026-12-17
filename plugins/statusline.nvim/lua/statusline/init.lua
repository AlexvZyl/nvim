local config = require("statusline.config")
local modes = require("statusline.mode")
local parts = require("statusline.parts")

local M = {}

-- Default links, so colorschemes can override them.
local groups = {
    StatuslineModeNormal = "PmenuSel",
    StatuslineModeInsert = "DiffAdd",
    StatuslineModeVisual = "Visual",
    StatuslineModeCommand = "IncSearch",
    StatuslineModePrompt = "WildMenu",
    StatuslineModeReplace = "DiffDelete",
    StatuslineModeTerminal = "Search",
    StatuslineModeUnknown = "ErrorMsg",
    StatuslineOn = "DiagnosticOk",
    StatuslineOff = "Comment",
    StatuslineSeparator = "Comment",
    StatuslineRecording = "DiagnosticError",
    StatuslineProgress = "Comment",
    StatuslineDiagnosticError = "DiagnosticError",
    StatuslineDiagnosticWarn = "DiagnosticWarn",
    StatuslineDiagnosticInfo = "DiagnosticInfo",
    StatuslineDiagnosticHint = "DiagnosticHint",
}

local function mode_segment(mode)
    return parts.segment(" " .. mode.label, mode)
end

-- Columns the mode takes on the left, for what is drawn over the rest of the statusline.
function M.mode_width()
    return vim.api.nvim_eval_statusline(mode_segment(modes.current())).width
end

function M.render()
    local mode = modes.current()
    return table.concat({
        mode_segment(mode),
        parts.lsp_clients(),
        parts.diagnostics(),
        parts.progress(),
        "%=",
        parts.recording(),
        " ",
        parts.toggles(),
        " ",
        parts.segment(" %4l:%-2c  %3p%%", mode),
    })
end

function M.refresh()
    vim.cmd.redrawstatus()
end

function M.setup(opts)
    if not require("shared.plugin").supports("statusline.nvim", "0.12") then
        return
    end
    config.set(opts)
    require("shared.plugin").link(groups)
    vim.o.laststatus = 3
    vim.o.statusline = "%{%v:lua.require'statusline'.render()%}"
    -- After the event, as the register is still being recorded into while it runs.
    local group = vim.api.nvim_create_augroup("statusline", { clear = true })
    vim.api.nvim_create_autocmd({ "RecordingEnter", "RecordingLeave" }, {
        group = group,
        callback = function()
            vim.schedule(M.refresh)
        end,
    })
    if config.options.progress then
        pcall(vim.api.nvim_del_augroup_by_name, "nvim.progress")
        vim.api.nvim_create_autocmd("Progress", { group = group, callback = parts.track_progress })
    end
    if not config.options.progress_messages then
        vim.opt.messagesopt:remove("progress:c")
    end
end

return M
