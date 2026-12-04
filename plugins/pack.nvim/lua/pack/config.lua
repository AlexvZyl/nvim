local defaults = {
    -- Directories of plugins that are not downloaded: the ones of them on the runtimepath are listed as local.
    local_dirs = {},
    -- Of the window, or nil for 'winborder'.
    border = nil,
    -- A share of the editor width, columns when above 1, or nil to fit the content.
    width = 0.4,
    -- A share of the editor height, lines when above 1, or nil to fit the content.
    height = 0.6,
    -- Shown before each plugin: up to date, has updates, or local / unchecked.
    icons = {
        clean = "\u{f111}",
        dirty = "\u{f192}",
        empty = "\u{f10c}",
    },
}

return require("shared.plugin").config(defaults)
