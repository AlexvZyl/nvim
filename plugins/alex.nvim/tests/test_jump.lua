local jump = require("alex.native.jump").jump

local T = {}

-- Lua, as Neovim ships its parser: two top-level functions, the first holding a call and an inner function.
local function buffer()
    vim.cmd("enew!")
    vim.bo.filetype = "lua"
    vim.api.nvim_buf_set_lines(0, 0, -1, false, {
        "local x = {}", --       1
        "local function a()", -- 2
        "    print(x)", --       3
        "    local b = function()", -- 4
        "    end", --            5
        "end", --                6
        "", --                   7
        "function c()", --       8
        "end", --                9
    })
end

local function jumps(from, ...)
    vim.api.nvim_win_set_cursor(0, from)
    jump(...)
    return vim.api.nvim_win_get_cursor(0)
end

-- Skipping the call and the table, which lua's grammar calls a table_constructor.
function T.next_start_goes_to_the_next_function_skipping_calls_and_tables()
    buffer()
    local first, inner =
        jumps({ 1, 0 }, "function", true, false), jumps({ 2, 0 }, "function", true, false)
    assert(vim.deep_equal({ first, inner }, { { 2, 0 }, { 4, 14 } }), vim.inspect({ first, inner }))
end

function T.previous_start_goes_to_the_enclosing_or_previous_function()
    buffer()
    local enclosing, previous =
        jumps({ 3, 4 }, "function", false, false), jumps({ 9, 0 }, "function", false, false)
    assert(
        vim.deep_equal({ enclosing, previous }, { { 2, 0 }, { 8, 0 } }),
        vim.inspect({ enclosing, previous })
    )
end

function T.ends_go_to_the_last_character_of_a_function()
    buffer()
    local next_end, previous_end =
        jumps({ 3, 0 }, "function", true, true), jumps({ 8, 0 }, "function", false, true)
    assert(
        vim.deep_equal({ next_end, previous_end }, { { 5, 6 }, { 6, 2 } }),
        vim.inspect({ next_end, previous_end })
    )
end

function T.a_count_jumps_that_many_and_the_jumplist_keeps_the_start()
    buffer()
    -- v:count1 is only set through a mapping.
    vim.keymap.set("n", "<Plug>(jump)", function()
        jump("function", true, false)
    end, { buffer = true })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.cmd.execute([["normal 3\<Plug>(jump)"]])
    local landed = vim.api.nvim_win_get_cursor(0)
    vim.cmd("normal! ``")
    local back = vim.api.nvim_win_get_cursor(0)
    assert(vim.deep_equal({ landed, back }, { { 8, 0 }, { 1, 0 } }), vim.inspect({ landed, back }))
end

-- Vim script's function_definition holds a function_declaration, its signature, as python's decorators hold one.
function T.a_function_directly_inside_one_is_the_same_one()
    vim.cmd("enew!")
    vim.bo.filetype = "vim"
    vim.api.nvim_buf_set_lines(
        0,
        0,
        -1,
        false,
        { "function! A()", "endfunction", "function! B()", "endfunction" }
    )
    local landed = jumps({ 1, 0 }, "function", true, false)
    assert(vim.deep_equal(landed, { 3, 0 }), vim.inspect(landed))
end

function T.nothing_past_the_last_one_or_without_a_parser_stays_put()
    buffer()
    local last = jumps({ 9, 0 }, "function", true, false)
    vim.bo.filetype = "text"
    local plain = jumps({ 1, 0 }, "function", true, false)
    assert(vim.deep_equal({ last, plain }, { { 9, 0 }, { 1, 0 } }), vim.inspect({ last, plain }))
end

return T
