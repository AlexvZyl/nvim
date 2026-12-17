local defaults = {
    -- Makes :Pack update and :Pack apply refuse, to not update by accident, or a function giving whether it does. Checking
    -- still works.
    disable_updates = false,
    -- Directories of plugins that are not downloaded: the ones of them on the runtimepath are listed as local.
    local_dirs = {},
    -- Of the window, or nil for 'winborder'.
    border = nil,
    -- A share of the editor width, columns when 1 or more, or nil to fit the content.
    width = 65,
    -- A share of the editor height, lines when 1 or more, or nil to fit the content.
    height = nil,
    -- Shown before each plugin by its type, coloured by its state, before each section title, and for updates and errors.
    icons = {
        downloaded = "\u{f1b2}",
        dependencies = "\u{f1b3}",
        locals = "\u{f07b}",
        startup = "\u{f0e7}",
        eager = "\u{f135}",
        deferred = "\u{f017}",
        update = "\u{f03d4}",
        updated = "\u{f00c}",
        error = "\u{f00d}",
    },
}

return require("shared.plugin").config(defaults)
