local config = require("pack.config")
local startup = require("pack.startup")
local updates = require("pack.updates")

local M = {}

local namespace = vim.api.nvim_create_namespace("pack")
local state = { checks = 0 }

local function milliseconds(time)
    return time and ("%.1f ms"):format(time) or "-"
end

local function plugins()
    local list = vim.pack.get(nil, { info = false })
    table.sort(list, function(a, b)
        return a.spec.name < b.spec.name
    end)
    return list
end

-- The names of the local plugins: registered via pack.add(dir=...) or from local_dirs on the runtimepath.
local function local_plugins()
    local dirs = {}
    for _, dir in ipairs(config.options.local_dirs) do
        dirs[vim.fs.normalize(dir)] = true
    end
    local seen = {}
    for name in pairs(require("pack.add").locals) do
        seen[name] = true
    end
    for _, path in ipairs(vim.api.nvim_list_runtime_paths()) do
        path = vim.fs.normalize(path)
        if dirs[vim.fs.dirname(path)] then
            seen[vim.fs.basename(path)] = true
        end
    end
    local names = vim.tbl_keys(seen)
    table.sort(names)
    return names
end

local function version(plugin)
    local wanted = plugin.spec.version
    return wanted and (type(wanted) == "string" and wanted or "range") or ""
end

local function is_dep(plugin)
    return type(plugin.spec.data) == "table" and plugin.spec.data.dep == true
end

-- The lines, and where each highlight goes as { line, group }, over the whole line.
local function content(list, results, checking, locals)
    local lines, marks = {}, {}
    local function add(text, group)
        table.insert(lines, text)
        if group then
            table.insert(marks, { #lines - 1, group })
        end
    end
    add("Startup", "PackTitle")
    add(("  VimEnter  %s"):format(milliseconds(startup.times.VimEnter)))
    add(("  UIEnter   %s"):format(milliseconds(startup.times.UIEnter)))
    add("")
    local icons = config.options.icons
    local direct, deps = {}, {}
    local name_width, version_width = 0, 0
    for _, plugin in ipairs(list) do
        name_width = math.max(name_width, #plugin.spec.name)
        version_width = math.max(version_width, #version(plugin))
        table.insert(is_dep(plugin) and deps or direct, plugin)
    end
    local function add_section(title, items)
        local updates_count = 0
        for _, plugin in ipairs(items) do
            local result = results[plugin.spec.name]
            if type(result) == "table" and result.behind > 0 then
                updates_count = updates_count + 1
            end
        end
        local suffix = checking and "  checking..."
            or (updates_count > 0 and ("  %d update%s"):format(updates_count, updates_count == 1 and "" or "s") or "")
        add(("%s (%d)%s"):format(title, #items, suffix), "PackTitle")
        for _, plugin in ipairs(items) do
            local rev = plugin.rev and plugin.rev:sub(1, 7) or "-"
            local result = results[plugin.spec.name]
            local icon = icons.empty
            local group = not plugin.active and "PackDim" or nil
            local status = ""
            if type(result) == "table" then
                icon = result.behind > 0 and icons.dirty or icons.clean
                group = result.behind > 0 and "PackUpdate" or "PackUpToDate"
                if result.behind > 0 then
                    status = ("+%d -> %s"):format(result.behind, result.rev)
                end
            elseif type(result) == "string" and result ~= "unchecked" then
                group = "PackDim"
                status = result
            end
            local ver = version(plugin)
            local ver_part = version_width > 0 and ("  %-" .. version_width .. "s"):format(ver) or ""
            local text = ("  %s %-" .. name_width .. "s  %s%s  %s"):format(icon, plugin.spec.name, rev, ver_part, status)
            add((text:gsub("%s+$", "")), group)
        end
    end
    add_section("Downloaded", direct)
    if #deps > 0 then
        add("")
        add_section("Dependencies", deps)
    end
    add("")
    add(("Local (%d)"):format(#locals), "PackTitle")
    for _, name in ipairs(locals) do
        add(("  %s %s"):format(icons.empty, name))
    end
    return lines, marks
end

local function pad(lines)
    local padded = vim.tbl_map(function(line)
        return "  " .. line
    end, lines)
    table.insert(padded, 1, "")
    table.insert(padded, "")
    return padded
end

local function size(wanted, total, fallback)
    local raw = wanted and (wanted > 1 and wanted or total * wanted) or fallback
    return math.max(math.min(math.floor(raw), total - 4), 1)
end

local function layout(lines)
    local content_width = 0
    for _, line in ipairs(lines) do
        content_width = math.max(content_width, vim.fn.strdisplaywidth(line))
    end
    local width = size(config.options.width, vim.o.columns, content_width + 2)
    local height = size(config.options.height, vim.o.lines, #lines)
    return {
        relative = "editor",
        width = width,
        height = height,
        row = math.max(math.floor((vim.o.lines - height) / 2) - 1, 0),
        col = math.max(math.floor((vim.o.columns - width) / 2), 0),
    }
end

local function open_window(lines)
    state.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.buf].bufhidden = "wipe"
    vim.keymap.set("n", "q", M.close, { buffer = state.buf, nowait = true })
    vim.keymap.set("n", "<Esc>", M.close, { buffer = state.buf, nowait = true })
    local win_config = vim.tbl_extend("force", layout(lines), {
        style = "minimal",
        border = config.options.border,
        title = " Pack ",
        title_pos = "center",
    })
    state.win = vim.api.nvim_open_win(state.buf, true, win_config)
    vim.api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(state.win),
        once = true,
        callback = function()
            state.win = nil
        end,
    })
end

local function render()
    if not (state.buf and vim.api.nvim_buf_is_valid(state.buf)) then
        return
    end
    local raw, marks = content(state.list, state.results, state.checking, state.locals)
    local lines = pad(raw)
    vim.bo[state.buf].modifiable = true
    vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
    vim.bo[state.buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(state.buf, namespace, 0, -1)
    for _, mark in ipairs(marks) do
        vim.api.nvim_buf_set_extmark(state.buf, namespace, mark[1] + 1, 0, {
            line_hl_group = mark[2],
        })
    end
    if state.win and vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_win_set_config(state.win, layout(lines))
    end
end

function M.close()
    if state.win and vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_win_close(state.win, true)
    end
    state.win = nil
end

-- Opens the window with what is known, then fills in the updates as the plugins are fetched.
function M.open()
    M.close()
    state.list, state.results, state.checking = plugins(), {}, true
    state.locals = local_plugins()
    state.checks = state.checks + 1
    local check = state.checks
    local raw = content(state.list, state.results, state.checking, state.locals)
    open_window(pad(raw))
    render()
    updates.check_all(state.list, function(plugin, result, err)
        if check == state.checks then
            state.results[plugin.spec.name] = result or err
            render()
        end
    end, function()
        if check == state.checks then
            state.checking = false
            render()
        end
    end)
end

return M
