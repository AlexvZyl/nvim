require("review").setup({
    percent = false,
    forge = {
        enabled = true,
        integration = "glab",
        times = true,
        comment_mode = "review",
        rail_col = 1,
        author_name = function(author)
            local names = {}
            for name in author:gmatch("[^.]+") do
                table.insert(names, (name:gsub("%d+$", "")))
            end
            return table.concat(names, " ")
        end,
    },
})
require("alex.keymaps").review()
