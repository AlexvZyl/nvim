local M = {}

local GROUP = "winbar.separator"
local HIGHLIGHT = "WinBarSeparator"

-- One blank float per separator cell next to a winbar, of the tabpages they are in.
local pools = {}
local buf
local pending = false
local enabled = false

local function glyph()
    return vim.o.fillchars:match("vert:([^,]+)") or "│"
end

-- The winbar, with the color of the separator.
local function highlight()
    local function get(name)
        return vim.api.nvim_get_hl(0, { name = name, link = false })
    end
    local wanted = get("WinBar")
    wanted.fg = get("WinSeparator").fg
    if not vim.deep_equal(get(HIGHLIGHT), wanted) then
        vim.api.nvim_set_hl(0, HIGHLIGHT, wanted)
    end
end

local function blank()
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        buf = vim.api.nvim_create_buf(false, true)
        vim.bo[buf].bufhidden = "hide"
    end
    local char = glyph()
    if vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] ~= char then
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { char })
    end
    return buf
end

-- The screen cells right of the windows with a winbar, where the separator is, in the row of the winbar.
local function cells()
    local found = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local shown = vim.api.nvim_win_get_config(win).relative == ""
            and vim.api.nvim_get_option_value("winbar", { win = win }) ~= ""
        if shown then
            local pos = vim.fn.win_screenpos(win)
            local col = pos[2] - 1 + vim.api.nvim_win_get_width(win)
            if col < vim.o.columns then
                table.insert(found, { row = pos[1] - 1, col = col })
            end
        end
    end
    return found
end

local function float(cell)
    local opts = {
        relative = "editor",
        row = cell.row,
        col = cell.col,
        width = 1,
        height = 1,
        focusable = false,
        style = "minimal",
        border = "none",
        zindex = 1,
    }
    -- Lets mouse clicks and drags through to the separator.
    if vim.fn.has("nvim-0.11") == 1 then
        opts.mouse = false
    end
    return opts
end

function M.update()
    pending = false
    if not enabled then
        return
    end
    local tab = vim.api.nvim_get_current_tabpage()
    local pool = vim.tbl_filter(vim.api.nvim_win_is_valid, pools[tab] or {})
    local wanted = cells()
    highlight()
    local text = blank()
    for i, cell in ipairs(wanted) do
        if pool[i] then
            vim.api.nvim_win_set_config(pool[i], float(cell))
        else
            local opts = float(cell)
            opts.noautocmd = true
            pool[i] = vim.api.nvim_open_win(text, false, opts)
            vim.wo[pool[i]].winhighlight = ("Normal:%s,NormalNC:%s,NormalFloat:%s"):format(
                HIGHLIGHT,
                HIGHLIGHT,
                HIGHLIGHT
            )
        end
    end
    while #pool > #wanted do
        vim.api.nvim_win_close(table.remove(pool), true)
    end
    pools[tab] = pool
end

-- Layout events come in bursts, so they are handled once the burst is over.
local function schedule()
    if pending then
        return
    end
    pending = true
    vim.schedule(M.update)
end

function M.enable()
    enabled = true
    local group = vim.api.nvim_create_augroup(GROUP, { clear = true })
    vim.api.nvim_create_autocmd({
        "WinNew",
        "WinClosed",
        "WinResized",
        "WinEnter",
        "VimResized",
        "BufWinEnter",
        "TabEnter",
        "OptionSet",
        "ColorScheme",
    }, {
        group = group,
        callback = function(args)
            local option = args.match
            if args.event ~= "OptionSet" or option == "winbar" or option == "fillchars" then
                schedule()
            end
        end,
    })
    schedule()
end

function M.disable()
    enabled = false
    pcall(vim.api.nvim_del_augroup_by_name, GROUP)
    for _, pool in pairs(pools) do
        for _, win in ipairs(pool) do
            if vim.api.nvim_win_is_valid(win) then
                vim.api.nvim_win_close(win, true)
            end
        end
    end
    pools = {}
end

return M
