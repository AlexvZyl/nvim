local buffer = require("winbar.buffer")

-- Built-in bars by filetype or buftype.
return {
    qf = { icon = "", name = "QuickFix" },
    netrw = { icon = "", name = "Netrw" },
    checkhealth = { icon = "󰋠", name = "Healthcheck" },
    terminal = { icon = "", name = "Terminal" },
    directory = {
        icon = " ",
        name = function()
            return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":~")
        end,
    },
    man = {
        icon = "󰌽",
        name = function()
            return "man/" .. buffer.filename():gsub("man//", "")
        end,
    },
    dashboard = {
        icon = " ",
        name = function()
            return vim.fn.fnamemodify(vim.fn.getcwd(), ":~")
        end,
    },
}
