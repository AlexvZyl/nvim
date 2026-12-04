require("lang").setup({
    -- The efm config lints and formats Kotlin, slowly.
    format_clients = { kotlin = { client = "efm", async = true } },
})
require("alex.keymaps").lang()
