local namespace = vim.api.nvim_create_namespace("alex.directory")

-- Inline marks are not drawn when ephemeral, so they are set after each listing instead.
vim.api.nvim_create_autocmd("User", {
    pattern = "DirReadPost",
    callback = function(args)
        local devicons = require("nvim-web-devicons")
        vim.api.nvim_buf_clear_namespace(args.buf, namespace, 0, -1)
        for row, name in ipairs(vim.api.nvim_buf_get_lines(args.buf, 0, -1, true)) do
            local icon, highlight = "\u{f07b}", "Directory"
            if name:sub(-1) ~= "/" then
                icon, highlight =
                    devicons.get_icon(name, vim.fn.fnamemodify(name, ":e"), { default = true })
            end
            vim.api.nvim_buf_set_extmark(args.buf, namespace, row - 1, 0, {
                virt_text = { { icon .. " ", highlight } },
                virt_text_pos = "inline",
            })
        end
    end,
})
