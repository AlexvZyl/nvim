require("review").setup({
    percent = false,
    forge = {
        enabled = true,
        integration = "glab",
        times = true,
        comment_mode = "review",
        rail_col = 1,
    },
})
require("alex.keymaps").review()
