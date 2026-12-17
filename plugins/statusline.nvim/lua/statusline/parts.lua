local config = require("statusline.config")

local M = {}

-- vim.lsp and vim.diagnostic take a while to load, and until something else does there are no clients or
-- diagnostics to show, so they are left for it to load.
local function loaded(module)
    return package.loaded[module] ~= nil
end

local function highlight(group, text)
    return "%#" .. group .. "#" .. text .. "%*"
end

-- Padded, in the colour of the mode.
function M.segment(content, mode)
    return highlight(mode.hl, " " .. content .. " ")
end

-- The linters of efm instead of efm itself.
local function client_names(client, buf)
    if client.name ~= "efm" then
        return { client.name }
    end
    local sources = {}
    for _, tool in
        ipairs(vim.tbl_get(client.config, "settings", "languages", vim.bo[buf].filetype) or {})
    do
        if tool.lintSource then
            table.insert(sources, tool.lintSource)
        end
    end
    return #sources > 0 and sources or { client.name }
end

-- By severity, 1 the worst.
local severity_groups = {
    "StatuslineDiagnosticError",
    "StatuslineDiagnosticWarn",
    "StatuslineDiagnosticInfo",
    "StatuslineDiagnosticHint",
}

-- The worst severity of the buffer's diagnostics by client name, and by source for efm's linters. A client's
-- namespaces are named nvim.lsp.<name>.<id>, with a suffix when pulled.
local function worst_severities(clients, buf)
    local worst = {}
    if not loaded("vim.diagnostic") or not vim.diagnostic.is_enabled({ bufnr = buf }) then
        return worst
    end
    local function note(name, severity)
        worst[name] = math.min(worst[name] or severity, severity)
    end
    for namespace, meta in pairs(vim.diagnostic.get_namespaces()) do
        for _, client in ipairs(clients) do
            local prefix = ("nvim.lsp.%s.%d"):format(client.name, client.id)
            if meta.name == prefix or vim.startswith(meta.name, prefix .. ".") then
                for severity in pairs(vim.diagnostic.count(buf, { namespace = namespace })) do
                    note(client.name, severity)
                end
                if client.name == "efm" then
                    for _, diagnostic in ipairs(vim.diagnostic.get(buf, { namespace = namespace })) do
                        note(diagnostic.source or client.name, diagnostic.severity)
                    end
                end
            end
        end
    end
    return worst
end

-- Of the main buffer, so floats and prompts, like a review thread or a picker, keep the code's.
function M.lsp_clients()
    local buf = require("shared.plugin").main_buf()
    local clients = loaded("vim.lsp") and vim.lsp.get_clients({ bufnr = buf }) or {}
    local worst = config.options.diagnostics == "clients" and worst_severities(clients, buf) or {}
    local names = {}
    for _, client in ipairs(clients) do
        for _, name in ipairs(client_names(client, buf)) do
            local group = severity_groups[worst[name]]
            names[#names + 1] = group and ("%#" .. group .. "#" .. name .. "%#StatuslineOff#")
                or name
        end
    end
    return "  " .. highlight("StatuslineOff", "\u{ee1b} [" .. table.concat(names, "•") .. "]")
end

-- Of the main buffer, as the clients.
function M.diagnostics()
    local buf = require("shared.plugin").main_buf()
    -- Disabling them does not change them, so it is checked on each redraw.
    if
        config.options.diagnostics == "clients"
        or not loaded("vim.diagnostic")
        or not vim.diagnostic.is_enabled({ bufnr = buf })
    then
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
        or highlight("StatuslineRecording", "[ \u{ebb4} " .. register .. " ]")
end

-- Running progress messages by id, in the order they started, the latest shown.
local running = {}
local spinner = require("shared.spinner").new({
    on_tick = function()
        if #running == 0 then
            return false
        end
        vim.cmd.redrawstatus()
    end,
})

function M.track_progress(args)
    local data = args.data
    for i, item in ipairs(running) do
        if item.id == data.id then
            table.remove(running, i)
            break
        end
    end
    if data.status == "running" then
        local text = type(data.data) == "table" and data.data.text
            or table.concat(type(data.text) == "table" and data.text or { data.text })
        table.insert(running, { id = data.id, text = text })
        -- Made before the config sets shared's frames, so read when it starts.
        local shared = require("shared").options.spinner
        spinner.frames, spinner.rate = shared.frames, shared.rate
        spinner:start()
    elseif #running == 0 then
        spinner:stop()
    end
    vim.cmd.redrawstatus()
end

function M.progress()
    local latest = running[#running]
    return latest
            and "  " .. highlight(
                "StatuslineProgress",
                spinner:frame() .. " " .. latest.text:gsub("%%", "%%%%")
            )
        or ""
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
