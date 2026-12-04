vim.wo.statuscolumn = (" "):rep(require("messages.config").options.cmdline.padding.left)
vim.wo.conceallevel = 2
vim.wo.concealcursor = "nvic"
vim.opt_local.winhighlight:append("LineNr:MsgArea,CursorLineNr:MsgArea")
