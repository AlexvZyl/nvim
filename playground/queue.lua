-- Orders waiting to ship, first in first out, with a priority lane.
local Queue = {}
Queue.__index = Queue

function Queue.new()
    return setmetatable({ first = 1, last = 0, orders = {}, urgent = {} }, Queue)
end

function Queue:push(order)
    if order.urgent then
        table.insert(self.urgent, order)
        return
    end
    self.last = self.last + 1
    self.orders[self.last] = order
end

-- The next order, urgent ones first, or nil when none wait.
function Queue:pop()
    if #self.urgent > 0 then
        return table.remove(self.urgent, 1)
    end
    if self.first > self.last then
        return nil
    end
    local order = self.orders[self.first]
    self.orders[self.first] = nil
    self.first = self.first + 1
    return order
end

function Queue:size()
    return #self.urgent + self.last - self.first + 1
end

function Queue:is_empty()
    return self:size() == 0
end

-- Every waiting order, without taking them, for the dashboard.
function Queue:peek_all()
    local all = vim.list_extend({}, self.urgent)
    for i = self.first, self.last do
        table.insert(all, self.orders[i])
    end
    return all
end

return Queue
