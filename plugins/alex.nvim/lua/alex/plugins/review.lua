require("review").setup({
    percent = false,
    forge = {
        enabled = true,
        integration = "glab",
        times = true,
        comment_mode = "review",
        rail_col = 1,
        author_name = function(author)
            local first = author:match("^[^.]+") or author
            return first:sub(1, 1):upper() .. first:sub(2)
        end,
    },
})
require("alex.keymaps").review()
