local buffer = require("winbar.buffer")

-- Built-in bars by filetype or buftype.
return {
    qf = { icon = "\u{e68f}", name = "QuickFix" },
    netrw = { icon = "\u{ef81}", name = "Netrw" },
    checkhealth = { icon = "󰋠", name = "Healthcheck" },
    terminal = { icon = "\u{e795}", name = "Terminal" },
    directory = {
        icon = "\u{ef81} ",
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
        icon = "\u{f07b} ",
        name = function()
            return vim.fn.fnamemodify(vim.fn.getcwd(), ":~")
        end,
    },
}
