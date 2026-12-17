-- Jumps to the start or end of the next or previous function or class, by treesitter node types.
local M = {}

-- Positions as one number, row then column, so they compare directly.
local ROW = 2 ^ 20

-- A set of the words in the string, each mapped to the value.
local function words_to(value, words)
    local set = {}
    for word in words:gmatch("%S+") do
        set[word] = value
    end
    return set
end

-- A type is a kind word, before any suffixes, like function_definition, method_declaration_statement or
-- struct_item. From the textobjects plugin's queries: it finds 85 of their 89 types and few others.
local kind_by_word = vim.tbl_extend(
    "error",
    words_to(
        "function",
        "function func fn method lambda closure proc procedure subroutine constructor macro iterator converter task predicate"
    ),
    words_to(
        "class",
        "class struct struc enum interface trait impl implement union record mixin extension module mod object contract role"
    )
)
local suffixes = words_to(
    true,
    "declaration definition item expression specifier statement literal def decl form"
)

-- Kind words that are one alone, unlike json's object or a bare enum keyword.
local alone = words_to(true, "function class struct trait lambda closure method module contract")
-- Like python's decorated_definition, which starts at the decorator, as the kind of what it wraps.
local wrappers = words_to(true, "decorated_definition export_statement template_declaration")

local kind_cache = {}

local function kind_of(node_type)
    local kind = kind_cache[node_type]
    if kind == nil then
        local words = vim.split(node_type:gsub("(%l)(%u)", "%1_%2"):lower(), "_", { plain = true })
        local last = #words
        while last > 1 and suffixes[words[last]] do
            last = last - 1
        end
        kind = kind_by_word[words[last]] or false
        -- Not lua's table_constructor, a lone word like json's object, or a literal like rust's struct_expression.
        if
            words[1] == "table"
            or #words == 1 and not alone[words[1]]
            or kind == "class" and words[#words] == "expression"
        then
            kind = false
        end
        kind_cache[node_type] = kind
    end
    return kind
end

local function node_kind(node)
    local node_type = node:type()
    if not wrappers[node_type] then
        return kind_of(node_type)
    end
    for i = 0, node:named_child_count() - 1 do
        local kind = kind_of(node:named_child(i):type())
        if kind then
            return kind
        end
    end
    return false
end

-- The node's last character, which is on the line before when its end is at column 0.
local function last_position(end_row, end_col)
    if end_col > 0 then
        return end_row * ROW + end_col - 1
    end
    local line = vim.api.nvim_buf_get_lines(0, end_row - 1, end_row, false)[1] or ""
    return (end_row - 1) * ROW + math.max(#line - 1, 0)
end

-- The nearest position past the cursor, skipping subtrees that hold none.
local function find(parser, kind, forward, to_end, cursor)
    local best
    -- A node directly in one of its kind is part of it, like vim script's signature in its function.
    local function visit(node, parent_kind)
        local start_row, start_col, end_row, end_col = node:range()
        local start, last = start_row * ROW + start_col, end_row * ROW + end_col - 1
        -- Its targets lie from its start to its last character: none past the cursor, or nearer than the best.
        if
            forward and (last <= cursor or best and start >= best)
            or not forward and (start >= cursor or best and last <= best)
        then
            return
        end
        local own_kind = node_kind(node)
        if own_kind == kind and parent_kind ~= kind then
            local target = to_end and last_position(end_row, end_col) or start
            if forward and target > cursor and (not best or target < best) then
                best = target
            elseif not forward and target < cursor and (not best or target > best) then
                best = target
            end
        end
        -- Nearest first, so the best prunes the rest.
        local count = node:named_child_count()
        for i = forward and 0 or count - 1, forward and count - 1 or 0, forward and 1 or -1 do
            visit(node:named_child(i), own_kind)
        end
    end
    parser:for_each_tree(function(tree)
        visit(tree:root())
    end)
    return best
end

function M.jump(kind, forward, to_end)
    local parser = vim.treesitter.get_parser(0, nil, { error = false })
    if not parser then
        return
    end
    parser:parse(true)
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local cursor, moved = (row - 1) * ROW + col, false
    for _ = 1, vim.v.count1 do
        local target = find(parser, kind, forward, to_end, cursor)
        if not target then
            break
        end
        cursor, moved = target, true
    end
    if moved then
        vim.cmd("normal! m'")
        vim.api.nvim_win_set_cursor(0, { math.floor(cursor / ROW) + 1, cursor % ROW })
    end
end

return M
