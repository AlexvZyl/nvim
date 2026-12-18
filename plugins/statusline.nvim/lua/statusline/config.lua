local defaults = {
    -- { enabled = function, icon = string }, shown on the right, highlighted by whether enabled. Or { separator = string }
    -- between them.
    toggles = {},
    -- false, none, "counts", each severity's sign and count after the clients, or "clients", each client's name in the
    -- colour of its worst diagnostic.
    diagnostics = false,
    -- Running progress messages with a spinner, instead of Neovim's progress bar in the terminal.
    progress = true,
    -- Running progress messages in the cmdline too. Off drops progress:c from 'messagesopt'; results still show.
    progress_messages = true,
}

return require("shared.plugin").config(defaults)
