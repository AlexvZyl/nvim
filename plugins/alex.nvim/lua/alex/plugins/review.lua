require("review").setup({
    forge = {
        enabled = true,
        integration = "gh",
        times = true,
        comment_mode = "review",
        rail = "│",
        rail_col = 1,
    },
})
