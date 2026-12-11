require("review").setup({
    base = "HEAD",
    percent = false,
    depth = 3,
    keymaps = { next_file = "}", prev_file = "{" },
    viewed = { enabled = true },
    forge = {
        enabled = true,
        integration = "glab",
        times = true,
        comment_mode = "review",
        rail_col = 1,
        author_name = function(author)
            if author:lower():match("^group_%d+_bot_%x+$") then
                return "Review Bot"
            end
            local first = author:match("^[^.]+") or author
            return first:sub(1, 1):upper() .. first:sub(2)
        end,
    },
})
require("alex.keymaps").review()
