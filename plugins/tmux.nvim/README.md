# tmux.nvim

Moves between and resizes Neovim windows, and the tmux panes past them.

## Setup

```lua
require("tmux").setup({
    -- Cells an edge moves per resize, in Neovim and tmux.
    resize_step = 1,
})
```

tmux passes the navigation keys to Neovim, so it can move past its last window:

```tmux
is_vim="ps -o state= -o comm= -t '#{pane_tty}' | grep -iqE '^[^TXZ ]+ +(\\S+\\/)?g?(view|l?n?vim?x?)(diff)?$'"
bind -n C-h if-shell "$is_vim" "send-keys C-h" "select-pane -L"
bind -n C-j if-shell "$is_vim" "send-keys C-j" "select-pane -D"
bind -n C-k if-shell "$is_vim" "send-keys C-k" "select-pane -U"
bind -n C-l if-shell "$is_vim" "send-keys C-l" "select-pane -R"
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("tmux").navigate(direction)` | Goes to the window in the direction, `h`, `j`, `k` or `l`, else the tmux pane. |
| - | `require("tmux").resize(direction)` | Moves the window's edge in the direction, else the tmux pane's. |
