local defaults = {
    -- Makes :Pack update and :Pack apply refuse, to not update by accident, or a function giving whether it does. Checking
    -- still works.
    disable_updates = false,
    -- Directories of plugins that are not downloaded: the ones of them on the runtimepath are listed as local.
    local_dirs = {},
    -- Of the window, or nil for 'winborder'.
    border = nil,
    -- A share of the editor width, columns when above 1, or nil to fit the content.
    width = 0.3,
    -- A share of the editor height, lines when above 1, or nil to fit the content.
    height = nil,
    -- Shown before each plugin (up to date, has updates, local / unchecked), its type and each section title.
    icons = {
        clean = "\u{f111}",
        dirty = "\u{f192}",
        empty = "\u{f10c}",
        downloaded = "\u{f1b2}",
        dependencies = "\u{f1b3}",
        locals = "\u{f07b}",
        startup = "\u{f0e7}",
        eager = "\u{f135}",
        deferred = "\u{f017}",
    },
}

return require("shared.plugin").config(defaults)
