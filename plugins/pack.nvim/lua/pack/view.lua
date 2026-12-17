local config = require("pack.config")
local startup = require("pack.startup")
local updates = require("pack.updates")

local M = {}

local namespace = vim.api.nvim_create_namespace("pack")
local state = { checks = 0, updating = {} }

local window_options = {
    number = false,
    relativenumber = false,
    signcolumn = "no",
    statuscolumn = "",
}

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

local function is_dep(plugin)
    return type(plugin.spec.data) == "table" and plugin.spec.data.dep == true
end

local function short_rev(rev)
    return rev and rev:sub(1, 7) or "-"
end

-- Marks a row drawn as a line across the window, between sections.
local rule = "─"

-- The plugin's load time, right-justified to that width.
local function load_time(name, width)
    local load = require("pack.add").loads[name]
    return ("%" .. width .. "s"):format(load and milliseconds(load.time) or "")
end

-- The startup times as one row of cells, each a label and its value.
local function startup_row()
    local cells = { spans = {} }
    for _, name in ipairs({ "Eager", "UIEnter", "Deferred" }) do
        local value = milliseconds(startup.times[name])
        table.insert(cells, name .. "  " .. value)
        table.insert(cells.spans, { value, "PackStartupValue" })
    end
    return cells
end

local function heading(icon, text)
    return icon and icon ~= "" and (icon .. " " .. text) or text
end

-- The rows as { left, right, group, spans }: the right part aligned to the edge, the group over the whole
-- line, and the spans, left to right, as { text, group } highlighting just that text.
local function content(list, results, checking, locals, updating)
    local rows = {}
    local function add(left, group, right, spans)
        table.insert(rows, { left, right or "", group, spans })
    end
    local function separate()
        add("")
        add(rule, "PackSeparator")
        add("")
    end
    local icons = config.options.icons
    add(heading(icons.startup, "Startup"), "PackTitle")
    local cells = startup_row()
    add(cells, nil, nil, cells.spans)
    separate()
    -- Local plugins as entries like the downloaded ones, without a revision.
    local entries = vim.list_extend({}, list)
    for _, name in ipairs(locals) do
        table.insert(entries, { spec = { name = name }, active = true, is_local = true })
    end
    -- Grouped by type, downloaded then dependencies then local, by name within.
    local function type_order(plugin)
        return plugin.is_local and 3 or (is_dep(plugin) and 2 or 1)
    end
    table.sort(entries, function(a, b)
        if type_order(a) ~= type_order(b) then
            return type_order(a) < type_order(b)
        end
        return a.spec.name < b.spec.name
    end)
    local loads = require("pack.add").loads
    local eager, deferred = {}, {}
    local time_width = 0
    -- Each section's total load time, nil without any, as wide as the plugins' column needs.
    local totals = {}
    for _, plugin in ipairs(entries) do
        time_width = math.max(time_width, #vim.trim(load_time(plugin.spec.name, 0)))
        local load = loads[plugin.spec.name]
        local items = load and load.deferred and deferred or eager
        table.insert(items, plugin)
        if load then
            totals[items] = (totals[items] or 0) + load.time
            time_width = math.max(time_width, #milliseconds(totals[items]))
        end
    end
    -- While the plugin's state is fetched or updated.
    local function fetching(plugin)
        return updating[plugin.spec.name]
            or (checking and results[plugin.spec.name] == nil and not plugin.is_local)
    end
    local function add_section(section_icon, title, items)
        local updates_count, updated_count, total = 0, 0, totals[items]
        local spinner = vim.iter(items):any(fetching) and state.spinner:frame() or ""
        for _, plugin in ipairs(items) do
            local result = results[plugin.spec.name]
            if updating[plugin.spec.name] or type(result) == "table" and result.behind > 0 then
                updates_count = updates_count + 1
            elseif type(result) == "table" and result.updated_from then
                updated_count = updated_count + 1
            end
        end
        -- The count after the title, so it takes no column of its own.
        local count_icon, count, count_group = icons.update, updates_count, "PackUpdate"
        if updates_count == 0 then
            count_icon, count, count_group = icons.updated, updated_count, "PackUpToDate"
        end
        local counter = count > 0 and ("%s %d"):format(count_icon, count) or ""
        local left = heading(section_icon, ("%s [%d]"):format(title, #items))
            .. (spinner ~= "" and " " .. spinner or "")
        -- Over the plugins' times, blank where their counts and revisions are.
        local right = total
                and { ("%" .. time_width .. "s  "):format(milliseconds(total)), "", (" "):rep(7) }
            or ""
        add(count > 0 and left .. " · " .. counter or left, "PackTitle", right, {
            { spinner, "PackSpinner" },
            { counter, count_group },
            { total and milliseconds(total) or "", "PackValue" },
        })
        for _, plugin in ipairs(items) do
            local name = plugin.spec.name
            -- Hatched for local plugins, which have none.
            local rev = plugin.is_local and ("\u{2571}"):rep(7) or short_rev(plugin.rev)
            local result = results[name]
            -- The type icon, coloured by the state: up to date, behind, or failed.
            local icon = plugin.is_local and icons.locals
                or (is_dep(plugin) and icons.dependencies or icons.downloaded)
            local icon_group = plugin.is_local and "PackUpToDate" or nil
            local group = not plugin.active and "PackDim" or nil
            -- The revision it goes to when behind, or went to when updated, coloured by that.
            local status, status_group, rev_group = "", nil, plugin.is_local and "PackDim" or nil
            if updating[name] then
                icon_group = "PackUpdate"
            elseif type(result) == "table" then
                icon_group = result.behind > 0 and "PackUpdate" or "PackUpToDate"
                if result.behind > 0 then
                    rev, rev_group = short_rev(result.rev), "PackUpdate"
                    status, status_group = "↑" .. result.behind, "PackUpdate"
                elseif result.updated_from then
                    rev, rev_group = short_rev(result.updated_to), "PackUpToDate"
                end
            elseif type(result) == "string" then
                group, icon_group = "PackDim", "PackError"
                status, status_group = icons.error, "PackError"
            end
            local time = time_width > 0 and load_time(name, time_width) .. "  " or ""
            add(("  %s  %s"):format(icon, name), group, { time, status, rev }, {
                { icon, icon_group },
                { vim.trim(time), "PackValue" },
                { status, status_group },
                { rev, rev_group },
            })
        end
    end
    add_section(icons.eager, "Eager", eager)
    if #deferred > 0 then
        add("")
        add_section(icons.deferred, "Deferred", deferred)
    end
    return rows
end

-- Joins the plugin columns, the status right-justified between the time and the revision. It is
-- kept even when empty, so updates don't move the columns.
local function right_parts(rows)
    local status_width = 3
    for _, row in ipairs(rows) do
        if type(row[2]) == "table" then
            status_width = math.max(status_width, vim.fn.strdisplaywidth(row[2][2]))
        end
    end
    for _, row in ipairs(rows) do
        if type(row[2]) == "table" then
            local columns, padding = row[2], status_width - vim.fn.strdisplaywidth(row[2][2])
            row[2] = columns[1] .. (" "):rep(padding) .. columns[2] .. "  " .. columns[3]
        end
    end
    return rows
end

-- The width the rows need with two spaces between the parts.
local function natural_width(rows)
    local width = 0
    for _, row in ipairs(rows) do
        local right = row[2] == "" and 0 or 2 + vim.fn.strdisplaywidth(row[2])
        local left = type(row[1]) == "table" and #table.concat(row[1], "   ") + 2
            or vim.fn.strdisplaywidth(row[1])
        width = math.max(width, left + right)
    end
    return width
end

-- Cells spread over that width: the first at the left edge, the last at the right, the gaps even.
local function spread(cells, width)
    local free = width - #table.concat(cells)
    local line = cells[1]
    for i = 2, #cells do
        local gap = math.floor(free / (#cells - i + 1))
        line, free = line .. (" "):rep(gap) .. cells[i], free - gap
    end
    return line
end

-- The buffer lines in a window that wide, with two columns of padding around them.
local function lines_of(rows, width)
    local lines = { "" }
    for _, row in ipairs(rows) do
        local left, right = row[1], row[2]
        left = type(left) == "table" and "  " .. spread(left, width - 6) or left
        local gap = right == "" and 0
            or math.max(width - 4 - vim.fn.strdisplaywidth(left) - vim.fn.strdisplaywidth(right), 2)
        table.insert(
            lines,
            "  " .. (left == rule and rule:rep(width - 4) or left .. (" "):rep(gap) .. right)
        )
    end
    table.insert(lines, "")
    return lines
end

local function size(wanted, total, fallback)
    local raw = wanted and (wanted > 1 and wanted or total * wanted) or fallback
    return math.max(math.min(math.floor(raw), total - 4), 1)
end

local function layout(rows)
    -- At least as wide as the content, so the right parts don't overflow.
    local content_width = natural_width(rows) + 4
    local width = math.max(
        size(config.options.width, vim.o.columns, content_width),
        size(content_width, vim.o.columns)
    )
    local height = size(config.options.height, vim.o.lines, #rows + 2)
    return {
        relative = "editor",
        width = width,
        height = height,
        row = math.max(math.floor((vim.o.lines - height) / 2) - 1, 0),
        col = math.max(math.floor((vim.o.columns - width) / 2), 0),
    }
end

local render

local function open_window(rows)
    state.buf = vim.api.nvim_create_buf(false, true)
    vim.bo[state.buf].bufhidden = "wipe"
    vim.keymap.set("n", "q", M.close, { buffer = state.buf, nowait = true })
    vim.keymap.set("n", "<Esc>", M.close, { buffer = state.buf, nowait = true })
    local win_config = vim.tbl_extend("force", layout(rows), {
        style = "minimal",
        border = config.options.border,
        title = " Pack ",
        title_pos = "center",
    })
    state.win = vim.api.nvim_open_win(state.buf, true, win_config)
    require("shared.plugin").no_splits(state.win)
    local win = state.win
    local group = vim.api.nvim_create_augroup("pack.view", { clear = true })
    vim.api.nvim_create_autocmd("OptionSet", {
        group = group,
        pattern = vim.tbl_keys(window_options),
        callback = function(args)
            if vim.api.nvim_win_is_valid(win) then
                vim.wo[win][0][args.match] = window_options[args.match]
            end
        end,
    })
    vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = "PackDeferred",
        callback = function()
            if not state.render_scheduled then
                state.render_scheduled = true
                vim.schedule(function()
                    state.render_scheduled = false
                    render()
                end)
            end
        end,
    })
    -- Sized by the editor, so laid out again.
    vim.api.nvim_create_autocmd("VimResized", { group = group, callback = render })
    vim.api.nvim_create_autocmd("WinClosed", {
        group = group,
        pattern = tostring(win),
        once = true,
        callback = function()
            state.win = nil
            vim.api.nvim_del_augroup_by_id(group)
        end,
    })
end

-- Deferred plugins load after the list was taken, so whether each is active is read again.
local function refresh_active()
    local active = {}
    for _, plugin in ipairs(vim.pack.get(nil, { info = false })) do
        active[plugin.spec.name] = plugin.active
    end
    for _, plugin in ipairs(state.list) do
        if active[plugin.spec.name] ~= nil then
            plugin.active = active[plugin.spec.name]
        end
    end
end

function render()
    if not (state.buf and vim.api.nvim_buf_is_valid(state.buf)) then
        return
    end
    refresh_active()
    local rows = right_parts(
        content(state.list, state.results, state.checking, state.locals, state.updating)
    )
    local win_layout = layout(rows)
    local lines = lines_of(rows, win_layout.width)
    vim.bo[state.buf].modifiable = true
    vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
    vim.bo[state.buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(state.buf, namespace, 0, -1)
    for i, row in ipairs(rows) do
        if row[3] then
            vim.api.nvim_buf_set_extmark(state.buf, namespace, i, 0, { line_hl_group = row[3] })
        end
        -- Each span is found after the one before it, as they are in order.
        local from = 1
        for _, span in ipairs(row[4] or {}) do
            local first, last = lines[i + 1]:find(span[1], from, true)
            if span[1] ~= "" and span[2] and first then
                vim.api.nvim_buf_set_extmark(
                    state.buf,
                    namespace,
                    i,
                    first - 1,
                    { end_col = last, hl_group = span[2] }
                )
                from = last + 1
            end
        end
    end
    if state.win and vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_win_set_config(state.win, win_layout)
    end
end

-- Redraws while anything is fetched or updated, and the window is open.
state.spinner = require("shared.spinner").new({
    on_tick = function()
        if
            not (state.checking or next(state.updating))
            or not (state.buf and vim.api.nvim_buf_is_valid(state.buf))
        then
            return false
        end
        render()
    end,
})

local function find_plugin(list, name)
    for _, plugin in ipairs(list) do
        if plugin.spec.name == name then
            return plugin
        end
    end
end

local function plugin_rev(name)
    local ok, list = pcall(vim.pack.get, { name }, { info = false })
    if ok and list and list[1] and list[1].rev then
        return list[1].rev
    end
end

local function without_pack_messages(fn)
    local echo, notify = vim.api.nvim_echo, vim.notify
    vim.api.nvim_echo = function(chunks, history, opts)
        if opts and opts.source == "vim.pack" then
            return 0
        end
        return echo(chunks, history, opts)
    end
    vim.notify = function(msg, level, opts)
        if
            type(msg) == "string"
            and vim.startswith(msg, "vim.pack:")
            and level ~= vim.log.levels.ERROR
        then
            return
        end
        return notify(msg, level, opts)
    end
    local ok, err = pcall(fn)
    vim.schedule(function()
        vim.api.nvim_echo = echo
        vim.notify = notify
    end)
    return ok, err
end

local function apply_updates(names, check)
    if check ~= state.checks then
        return
    end
    local targets = names
    if not targets then
        targets = {}
        for _, plugin in ipairs(state.list) do
            local result = state.results[plugin.spec.name]
            if type(result) == "table" and result.behind > 0 then
                table.insert(targets, plugin.spec.name)
            end
        end
    end
    if #targets == 0 then
        render()
        return
    end

    local old_revs, offline = {}, true
    for _, name in ipairs(targets) do
        local p = find_plugin(state.list, name)
        old_revs[name] = p and short_rev(p.rev) or "-"
        state.updating[name] = true
        if state.results[name] == nil then
            offline = false
        end
    end
    render()
    state.spinner:start()
    vim.cmd.redraw()

    local group = vim.api.nvim_create_augroup("pack.view.update", { clear = true })
    vim.api.nvim_create_autocmd("PackChangedPre", {
        group = group,
        callback = function(event)
            local data = event.data
            if data and data.kind == "update" and state.updating[data.spec.name] then
                render()
                vim.cmd.redraw()
            end
        end,
    })
    vim.api.nvim_create_autocmd("PackChanged", {
        group = group,
        callback = function(event)
            local data = event.data
            if not (data and data.kind == "update" and old_revs[data.spec.name]) then
                return
            end
            local name = data.spec.name
            local rev = plugin_rev(name)
            local p = find_plugin(state.list, name)
            if p and rev then
                p.rev = rev
            end
            local prev = state.results[name]
            local new_short = rev and short_rev(rev)
                or (type(prev) == "table" and prev.rev)
                or old_revs[name]
            state.updating[name] = nil
            state.results[name] = {
                behind = 0,
                rev = new_short,
                updated_from = old_revs[name],
                updated_to = new_short,
            }
            render()
            vim.cmd.redraw()
        end,
    })

    local ok = without_pack_messages(function()
        vim.pack.update(targets, { force = true, offline = offline })
    end)
    vim.api.nvim_del_augroup_by_id(group)

    if check ~= state.checks then
        return
    end
    state.list = plugins()
    for _, name in ipairs(targets) do
        if state.updating[name] then
            state.updating[name] = nil
            if ok then
                local p = find_plugin(state.list, name)
                local prev = state.results[name]
                local new_short = p and short_rev(p.rev) or old_revs[name]
                if new_short ~= old_revs[name] then
                    state.results[name] = {
                        behind = 0,
                        rev = new_short,
                        updated_from = old_revs[name],
                        updated_to = new_short,
                    }
                elseif type(prev) == "table" and prev.behind > 0 then
                    state.results[name] = {
                        behind = 0,
                        rev = prev.rev,
                        updated_from = old_revs[name],
                        updated_to = prev.rev,
                    }
                end
            else
                state.results[name] = "update failed"
            end
        end
    end
    render()
end

function M.close()
    if state.win and vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_win_close(state.win, true)
    end
    state.win = nil
end

local function start_check(on_done)
    state.list, state.results, state.updating, state.checking = plugins(), {}, {}, true
    state.locals = local_plugins()
    state.pending_update = nil
    state.checks = state.checks + 1
    local check = state.checks
    if state.win and vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_set_current_win(state.win)
    else
        open_window(
            right_parts(
                content(state.list, state.results, state.checking, state.locals, state.updating)
            )
        )
    end
    render()
    state.spinner:start()
    local task = updates.check_all(state.list, function(plugin, result, err)
        if check == state.checks then
            state.results[plugin.spec.name] = result or err
            render()
        end
    end)
    task:raise_on_error()
    task:on_complete(function()
        if check == state.checks then
            state.checking = false
            render()
            if on_done then
                on_done(check)
            elseif state.pending_update ~= nil then
                local names = state.pending_update ~= true and state.pending_update or nil
                state.pending_update = nil
                apply_updates(names, check)
            end
        end
    end)
end

-- Opens the window with what is known, then fills in the updates as the plugins are fetched.
function M.open()
    M.close()
    start_check()
end

function M.update(names)
    if state.win and vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_set_current_win(state.win)
        if state.checking then
            state.pending_update = names or true
        else
            apply_updates(names, state.checks)
        end
        return
    end
    start_check(function(check)
        apply_updates(names, check)
    end)
end

return M
