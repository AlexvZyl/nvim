local P = require("default.palette")
local U = require("default.utils")

local review_green_dim = 0.25
local review_red_dim = 0.65

return {
    -- Git
    Added = { fg = P.green },
    Removed = { fg = P.red },
    Changed = { fg = P.blue },

    -- Native UI.
    Normal = { bg = P.bg },
    Visual = { bg = P.bg_highlight },
    MCursor = { fg = P.bg_dark, bg = P.magenta },
    WinBar = {
        fg = P.fg_dim,
        bg = P.bg_float,
        underline = true,
        sp = P.bg_dark,
    },
    WinBarNC = { link = "WinBar" },
    Pmenu = { link = "Normal" },
    WinSeparator = { fg = P.bg_dark, bg = P.bg },
    NormalFloat = { fg = P.fg, bg = P.bg },
    FloatBorder = { fg = P.fg, bg = P.bg },
    LineNR = { fg = P.gray2, bg = P.bg },
    CursorLineNR = { fg = P.white0, bg = P.bg, bold = true },
    QuickFixFilename = { fg = P.fg },
    QuickFixLine = { fg = P.fg },
    LspInfoBorder = { link = "FloatBorder" },
    MsgArea = { bg = P.bg_dark },
    UiMsg = { bg = P.bg_float },
    UiCmdlineIcon = { fg = P.yellow, bg = P.bg_dark },
    StatusLine = { bg = P.bg_dark },
    StatusLineNC = { bg = P.bg_dark },
    ModeMsg = { fg = P.red, bold = true },
    PmenuMatch = { fg = P.yellow },

    -- Syntax tweaks.
    MatchParen = { bg = P.bg, underline = true },
    Statement = { fg = P.orange, bold = false },
    Comment = { fg = P.gray2, bold = false, italic = true },
    Title = { fg = P.yellow, bold = true },
    Constant = { bold = true },
    Number = { fg = P.magenta },
    Boolean = { link = "Constant" },
    Type = { fg = P.yellow },
    PreProc = { link = "Function" },

    ["@module"] = { italic = true, fg = P.fg },
    ["@keyword.directive"] = { fg = P.red },
    ["@keyword.import"] = { link = "@keyword.directive" },
    ["@boolean"] = { link = "Number" },
    ["@string.special.url.gdscript"] = { underline = false },

    ["@markup.heading.1"] = { fg = P.yellow, bold = true },
    ["@markup.heading.2"] = { fg = P.orange, bold = true },
    ["@markup.heading.3"] = { fg = P.yellow },
    ["@markup.heading.4"] = { fg = P.orange },
    ["@markup.heading.5"] = { fg = P.fg, bold = true },
    ["@markup.heading.6"] = { link = "@markup.heading.5" },
    ["@markup.raw.block.markdown"] = { link = "Normal" },

    -- Indent blankline.
    IndentBlanklineChar = { fg = U.blend(P.gray1, 0.7, P.bg) },
    IndentBlanklineContextChar = { link = "IndentBlanklineChar" },

    -- Diagnostics.
    DiagnosticError = { fg = P.red },
    DiagnosticWarn = { fg = P.yellow },
    DiagnosticHint = { fg = P.green },
    DiagnosticOk = { fg = P.green },
    DiagnosticInfo = { fg = P.blue },
    DiagnosticSignError = { fg = P.red, bold = true },
    DiagnosticSignWarn = { fg = P.yellow, bold = true },
    DiagnosticSignHint = { fg = P.green, bold = true },
    DiagnosticSignOk = { fg = P.green, bold = true },
    DiagnosticSignInfo = { fg = P.blue, bold = true },
    DiagnosticUnnecessary = { fg = P.white3, italic = false },
    DiagnosticUnderlineError = { sp = P.red, underline = true, undercurl = false },
    DiagnosticUnderlineWarn = { sp = P.yellow, underline = true, undercurl = false },
    DiagnosticUnderlineHint = { sp = P.green, underline = true, undercurl = false },
    DiagnosticUnderlineOk = { sp = P.green, underline = true, undercurl = false },
    DiagnosticUnderlineInfo = { sp = P.blue, underline = true, undercurl = false },
    DiagnosticVirtualTextError = { fg = P.red, bg = P.bg, underline = true },
    DiagnosticVirtualTextWarn = { fg = P.yellow, bg = P.bg, underline = true },
    DiagnosticVirtualTextHint = { fg = P.green, bg = P.bg, underline = true },
    DiagnosticVirtualTextOk = { fg = P.green, bg = P.bg, underline = true },
    DiagnosticVirtualTextInfo = { fg = P.blue, bg = P.bg, underline = true },
    DiagnosticVirtualLinesError = { fg = P.red, bg = P.bg_float },
    DiagnosticVirtualLinesWarn = { fg = P.yellow, bg = P.bg_float },
    DiagnosticVirtualLinesHint = { fg = P.green, bg = P.bg_float },
    DiagnosticVirtualLinesOk = { fg = P.green, bg = P.bg_float },
    DiagnosticVirtualLinesInfo = { fg = P.blue, bg = P.bg_float },

    -- Telescope.
    TelescopePromptPrefix = { fg = P.yellow, bg = P.bg },
    TelescopeTitle = { fg = P.bg_dark, bg = P.orange },
    TelescopeMultiIcon = { fg = P.fg },

    -- Pack
    PackTitle = { fg = P.orange, bold = true },
    PackUpToDate = { fg = P.green },
    PackUpdate = { fg = P.yellow },
    PackStartupValue = { fg = P.fg, italic = true },

    -- No neck pain, whose side windows take only a colour, read from this.
    NoNeckPain = { bg = P.bg_float },

    -- Todo comments
    TodoFgTODO = { fg = P.cyan, bold = true },

    -- Hacky stuff
    luaParenError = { link = "Normal" },
    markdownError = { link = "Normal" },

    -- Diffs (classic)
    DiffAdd = { bg = P.diff.add },
    DiffDelete = { bg = P.diff.delete },
    DiffChange = { bg = P.bg },
    DiffText = { bg = P.diff.change },
    DiffTextAdd = { bg = P.diff.change },

    -- Leap.
    LeapLabel = { bg = P.yellow, fg = P.bg_dark, bold = true },

    -- Review.
    ReviewAdd = { bg = U.blend(P.diff.add, review_green_dim, P.bg) },
    ReviewAddNr = { fg = P.gray2, bg = U.blend(P.diff.add, review_green_dim, P.bg) },
    ReviewDelete = { bg = U.blend(P.diff.delete, review_red_dim, P.bg) },
    ReviewDeleteNr = { fg = P.gray2, bg = U.blend(P.diff.delete, review_red_dim, P.bg) },
    ReviewPanelLine = { bold = true },
    ReviewPanelDir = { fg = P.gray2 },
    ReviewPanelNr = { fg = P.white0, bold = true },
    ReviewChanged = { fg = P.yellow },
    ReviewNew = { fg = P.green },
    ReviewSignAdd = { fg = P.green, bg = U.blend(P.diff.add, review_green_dim, P.bg), bold = true },
    ReviewSignDelete = {
        fg = P.red,
        bg = U.blend(P.diff.delete, review_red_dim, P.bg),
        bold = true,
    },
    ReviewThreadPlaceholder = { fg = P.gray2, bg = P.bg_float, italic = true },
    ReviewThreadButton = { fg = P.fg, bg = P.gray1 },
    ReviewThreadButtonSelected = { fg = P.bg_dark, bg = P.blue, bold = true },

    -- Statusline.
    StatuslineModeNormal = { fg = P.bg_dark, bg = P.blue, bold = true },
    StatuslineModeInsert = { fg = P.bg_dark, bg = P.green, bold = true },
    StatuslineModeVisual = { fg = P.bg_dark, bg = P.red, bold = true },
    StatuslineModeCommand = { fg = P.bg_dark, bg = P.orange, bold = true },
    StatuslineModePrompt = { fg = P.bg_dark, bg = P.magenta, bold = true },
    StatuslineModeReplace = { fg = P.bg_dark, bg = P.red, bold = true },
    StatuslineModeTerminal = { fg = P.bg_dark, bg = P.yellow, bold = true },
    StatuslineModeUnknown = { fg = P.bg_dark, bg = P.green, bold = true },
    StatuslineOn = { fg = P.green },
    StatuslineOff = { fg = P.gray2 },
    StatuslineSeparator = { fg = P.gray2 },

    -- Rust things.
    ["module.rust"] = { link = "@module" },
}
