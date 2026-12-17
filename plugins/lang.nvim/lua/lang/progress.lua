-- A spinning message while slow LSP requests, like a rename, wait on the server.
local config = require("lang.config")
local Progress = require("shared.progress")

---@class lang.Requests
---@field pending table<string, string[]> Messages by client and request id, of the methods shown
---@field progress shared.Progress? Once the first has waited the delay
---@field latest string[]? Of the last to start, which the message says
local Requests = {}
Requests.__index = Requests

function Requests.new()
    return setmetatable({ pending = {} }, Requests)
end

function Requests:start(key, messages, client)
    self.pending[key] = messages
    self.latest = { ("%s (%s)"):format(messages[1], client), messages[2] }
    if self.progress then
        return self.progress:say(self.latest[1])
    end
    vim.defer_fn(function()
        if self.pending[key] and not self.progress then
            self.progress = Progress.new("lang.progress", self.latest[1])
        end
    end, config.options.progress.delay)
end

-- Ends the message with the last request's result once none wait, or clears it when cancelled.
function Requests:finish(key, cancelled)
    local messages = self.pending[key]
    if not messages then
        return
    end
    self.pending[key] = nil
    if next(self.pending) or not self.progress then
        return
    end
    self.progress:done(not cancelled and messages[2] or nil)
    self.progress = nil
end

-- Ends the client's requests, as cancelled.
function Requests:drop(client_id)
    for key in pairs(self.pending) do
        if vim.startswith(key, client_id .. ":") then
            self:finish(key, true)
        end
    end
end

local M = {}

function M.setup()
    local group = vim.api.nvim_create_augroup("lang_progress", { clear = true })
    if not config.options.progress.enabled then
        return
    end
    local requests = Requests.new()
    vim.api.nvim_create_autocmd("LspRequest", {
        group = group,
        callback = function(args)
            local request, client_id = args.data.request, args.data.client_id
            local key = client_id .. ":" .. args.data.request_id
            if request.type ~= "pending" then
                return requests:finish(key, request.type == "cancel")
            end
            local messages = config.options.progress.methods[request.method]
            if messages then
                local client = vim.lsp.get_client_by_id(client_id)
                requests:start(key, messages, client and client.name or "LSP")
            end
        end,
    })
    -- Neovim ends none of a server's requests when it exits, as one crashing.
    vim.api.nvim_create_autocmd("LspDetach", {
        group = group,
        callback = function(args)
            local client_id = args.data.client_id
            vim.schedule(function()
                local client = vim.lsp.get_client_by_id(client_id)
                if not client or client:is_stopped() then
                    requests:drop(client_id)
                end
            end)
        end,
    })
end

return M
