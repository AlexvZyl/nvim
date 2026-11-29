-- A playground for review.nvim's threads: changed against main, with threads on it in the mock forge.
local M = {}

function M.greet(name)
    return "Hello, " .. (name or "world")
end

function M.add(a, b)
    assert(type(a) == "number" and type(b) == "number")
    return a + b
end

function M.divide(a, b)
    if b == 0 then
        return nil
    end
    return a / b
end

-- Every value of the list, doubled.
function M.double(list)
    local doubled = {}
    for i, value in ipairs(list) do
        doubled[i] = value * 2
    end
    return doubled
end

return M
