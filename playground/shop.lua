-- A tiny shop to try review threads on: a cart, prices and discounts.
local Cart = {}
Cart.__index = Cart

local TAX_RATE = 0.15

-- Codes by name, as a fraction off or a fixed amount.
local DISCOUNTS = {
    WELCOME10 = { kind = "percent", value = 0.1 },
    SUMMER = { kind = "percent", value = 0.25 },
    FIVER = { kind = "fixed", value = 5 },
}

function Cart.new(owner)
    return setmetatable({ owner = owner, items = {}, code = nil }, Cart)
end

function Cart:add(name, price, quantity)
    quantity = quantity or 1
    local item = self.items[name]
    if item then
        item.quantity = item.quantity + quantity
    else
        self.items[name] = { price = price, quantity = quantity }
    end
end

function Cart:remove(name)
    self.items[name] = nil
end

function Cart:apply(code)
    if not DISCOUNTS[code] then
        error("unknown code " .. code)
    end
    self.code = code
end

function Cart:subtotal()
    local total = 0
    for _, item in pairs(self.items) do
        total = total + item.price * item.quantity
    end
    return total
end

function Cart:total()
    local subtotal = self:subtotal()
    local discount = DISCOUNTS[self.code]
    if discount and discount.kind == "percent" then
        subtotal = subtotal * (1 - discount.value)
    elseif discount then
        subtotal = math.max(subtotal - discount.value, 0)
    end
    return math.floor(subtotal * (1 + TAX_RATE) * 100) / 100
end

-- One line per item, sorted by name, then the total.
function Cart:receipt()
    local names = vim.tbl_keys(self.items)
    table.sort(names)
    local lines = {}
    for _, name in ipairs(names) do
        local item = self.items[name]
        table.insert(
            lines,
            ("%-12s x%d  %8.2f"):format(name, item.quantity, item.price * item.quantity)
        )
    end
    table.insert(lines, ("%-12s     %8.2f"):format("TOTAL", self:total()))
    return lines
end

return Cart
