local Button = require("shared.button")

local T = {}

function T.row_renders_buttons_with_selection_and_ranges()
    local row = Button.row({
        { id = "reply", text = "Reply" },
        { id = "resolve", text = "Resolve" },
    }, {
        selected = "resolve",
        group = "Btn",
        selected_group = "BtnSel",
        gap_group = "Normal",
    })
    assert(
        vim.deep_equal(row.chunks, {
            { " Reply ", "Btn" },
            { " ", "Normal" },
            { " Resolve ", "BtnSel" },
        }),
        vim.inspect(row.chunks)
    )
    assert(row.width == 17, row.width)
    assert(Button.at(row, 0) == "reply" and Button.at(row, 6) == "reply")
    assert(Button.at(row, 7) == nil)
    assert(Button.at(row, 8) == "resolve" and Button.at(row, 16) == "resolve")
end

function T.step_moves_between_buttons_clamped()
    local buttons = { { id = "a", text = "A" }, { id = "b", text = "B" } }
    assert(Button.step(buttons, "a", 1) == "b")
    assert(Button.step(buttons, "b", 1) == "b")
    assert(Button.step(buttons, "b", -1) == "a")
    assert(Button.step(buttons, "a", -1) == "a")
    assert(Button.step({}, "a", 1) == nil)
end

function T.write_puts_text_and_highlights_in_buffer()
    local buf = vim.api.nvim_create_buf(false, true)
    local ns = vim.api.nvim_create_namespace("test_button")
    local row = Button.row(
        { { id = "a", text = "Reply" }, { id = "b", text = "Resolve" } },
        { selected = "a", group = "Btn", selected_group = "BtnSel", gap_group = "Gap" }
    )
    Button.write(buf, ns, row)
    local line = vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1]
    local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
    vim.api.nvim_buf_delete(buf, { force = true })
    assert(line == " Reply   Resolve ", line)
    assert(#marks == 3 and marks[1][4].hl_group == "BtnSel" and marks[3][4].hl_group == "Btn")
end

function T.row_uses_configured_edges()
    local bracketed = Button.row(
        { { id = "a", text = "Reply" } },
        { edges = { "[", "]" }, group = "Btn" }
    )
    local paired = Button.row(
        { { id = "a", text = "Reply" } },
        { edges = { left = "<", right = ">" }, group = "Btn" }
    )
    assert(bracketed.chunks[1][1] == "[Reply]", vim.inspect(bracketed.chunks))
    assert(paired.chunks[1][1] == "<Reply>", vim.inspect(paired.chunks))
end

return T
