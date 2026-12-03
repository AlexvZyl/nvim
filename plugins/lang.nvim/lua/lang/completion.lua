-- Completion from the language servers, in a popup with the kind of each item.
local M = {}

-- Labels are cut to the first and padded to the second, so the popup keeps its width.
local LABEL_MAX_WIDTH = 25
local LABEL_COLUMN_WIDTH = 50
local MENU_MAX_WIDTH = 50

-- Loaded with the first item, as vim.lsp takes a while to load at startup.
local kind_names
M.kind_icons = {
    Text = " ",
    Method = " ",
    Function = "󰊕 ",
    Constructor = " ",
    Field = " ",
    Variable = " ",
    Class = "󰠱 ",
    Interface = " ",
    Module = "󰏓 ",
    Property = " ",
    Unit = " ",
    Value = " ",
    Enum = " ",
    EnumMember = " ",
    Keyword = "󰌋 ",
    Snippet = "󰲋 ",
    Color = " ",
    File = " ",
    Reference = " ",
    Folder = " ",
    Constant = "󰏿 ",
    Struct = "󰠱 ",
    Event = " ",
    Operator = " ",
    TypeParameter = "󰘦 ",
    TabNine = "󰚩 ",
    Copilot = " ",
    Unknown = " ",
    Recording = " ",
    None = "  ",
}
local unknown_icon = M.kind_icons.Unknown
local pad = string.rep(" ", LABEL_COLUMN_WIDTH)

local kind_hl = {
    Text = "@string",
    Method = "@function.method",
    Function = "@function",
    Constructor = "@constructor",
    Field = "@variable.member",
    Variable = "@variable",
    Class = "@type",
    Interface = "@type",
    Module = "@module",
    Property = "@property",
    Unit = "@number",
    Value = "@constant",
    Enum = "@type",
    Keyword = "@keyword",
    Snippet = "@string.special",
    Color = "@constant",
    File = "@string.special.path",
    Reference = "@variable",
    Folder = "@string.special.path",
    EnumMember = "@constant",
    Constant = "@constant",
    Struct = "@type",
    Event = "@function",
    Operator = "@operator",
    TypeParameter = "@type.definition",
}

-- The bytes when ASCII, as most are. Not strdisplaywidth, which counts a wide character crossing the current
-- window's edge as pushed to the next row.
local function width(text)
    return text:find("[\128-\255]") and vim.api.nvim_strwidth(text) or #text
end

-- By characters, so none is cut in half, with the width it takes.
local function cut(text, max)
    local text_width = width(text)
    if text_width <= max then
        return text, text_width
    end
    if text_width == #text then
        return text:sub(1, max - 1) .. "…", max
    end
    -- Wide characters take two cells, so fewer of them fit.
    local kept = vim.fn.strcharpart(text, 0, max - 1)
    while width(kept) > max - 1 do
        kept = vim.fn.strcharpart(kept, 0, vim.fn.strchars(kept) - 1)
    end
    return kept .. "…", width(kept) + 1
end

function M.format_item(item)
    local abbr = item.label:gsub("%b()", ""):gsub("%b{}", "")
    local abbr_width
    abbr, abbr_width = cut(abbr:match("[%w_.]+.*") or abbr, LABEL_MAX_WIDTH)
    abbr = abbr .. pad:sub(1, LABEL_COLUMN_WIDTH - abbr_width)
    -- Its first line, as a row shows a line break as ^@.
    local menu = cut((item.detail or ""):match("^[^\n]*"), MENU_MAX_WIDTH)

    kind_names = kind_names or require("vim.lsp.protocol").CompletionItemKind
    local kind_name = kind_names[item.kind] or "Unknown"
    local kind = M.kind_icons[kind_name] or unknown_icon

    return {
        abbr = abbr,
        menu = menu,
        kind = kind,
        kind_hlgroup = kind_hl[kind_name],
    }
end

function M.setup()
    vim.opt.autocomplete = false
    vim.opt.pumheight = 10
    vim.opt.completeopt = { "menuone", "fuzzy", "popup", "noselect" }
    vim.opt.pumborder = "rounded"
    vim.opt.complete = "o"

    if pcall(vim.api.nvim_get_option_info2, "previewpopup", {}) then
        vim.opt.previewpopup = { border = "rounded" }
    end

    local group = vim.api.nvim_create_augroup("lang_completion", { clear = true })
    vim.api.nvim_create_autocmd("LspAttach", {
        group = group,
        callback = function(ev)
            local client = vim.lsp.get_client_by_id(ev.data.client_id)
            if client == nil then
                vim.schedule(function()
                    vim.notify("LspAttach called without client", vim.log.levels.WARN)
                end)
                return
            end

            vim.keymap.set("i", "<C-Space>", vim.lsp.completion.get, { buffer = ev.buf })
            vim.keymap.set("i", "<CR>", function()
                return vim.fn.pumvisible() == 1 and "<C-y>" or "<CR>"
            end, { buffer = ev.buf, expr = true })

            if client:supports_method("textDocument/completion") then
                vim.lsp.completion.enable(true, client.id, ev.buf, {
                    autotrigger = false,
                    convert = M.format_item,
                })
            elseif client.name ~= "efm" then
                vim.schedule(function()
                    vim.notify("LSP does not support auto complete", vim.log.levels.WARN)
                end)
            end
        end,
    })

    -- Replace with `completepopup = "border:rounded"` once neovim/neovim#40943 is in.
    -- The completion docs popup is a native info window not covered by 'previewpopup'.
    -- Docs usually arrive async via completionItem/resolve, which creates the window
    -- through nvim__complete_set; border it there so even the first window gets one.
    local function border_info_win(winid)
        if winid and winid > 0 and vim.api.nvim_win_is_valid(winid) then
            pcall(vim.api.nvim_win_set_config, winid, { border = "rounded" })
        end
    end
    if vim.api.nvim__complete_set then
        local orig = vim.api.nvim__complete_set
        vim.api.nvim__complete_set = function(index, opts)
            local data = orig(index, opts)
            border_info_win(data and data.winid)
            return data
        end
    end
    vim.api.nvim_create_autocmd("CompleteChanged", {
        group = group,
        callback = function()
            vim.schedule(function()
                border_info_win(vim.fn.complete_info({ "selected" }).preview_winid)
            end)
        end,
    })
end

return M
