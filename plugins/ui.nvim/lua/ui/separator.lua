local Cell = require("shared.cell")

local M = {}

local GROUP = "ui.separator"
local HIGHLIGHT = "WinBarSeparator"

-- One cell per separator next to a winbar, of the tabpages they are in.
local pools = {}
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
                table.insert(found, { relative = "editor", row = pos[1] - 1, col = col })
            end
        end
    end
    return found
end

function M.update()
    pending = false
    if not enabled then
        return
    end
    local tab = vim.api.nvim_get_current_tabpage()
    local pool = vim.tbl_filter(function(cell)
        return cell:is_valid()
    end, pools[tab] or {})
    local wanted = cells()
    highlight()
    local char = glyph()
    for i, position in ipairs(wanted) do
        pool[i] = pool[i] or Cell.new({ group = HIGHLIGHT })
        pool[i]:show(char, position)
    end
    while #pool > #wanted do
        table.remove(pool):close()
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
        for _, cell in ipairs(pool) do
            cell:close()
        end
    end
    pools = {}
end

return M
