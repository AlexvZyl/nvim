local config = require("pack.config")

local M = {}

local groups = {
    PackTitle = "Title",
    PackDim = "Comment",
    PackUpToDate = "DiagnosticOk",
    PackUpdate = "DiagnosticWarn",
}

function M.add_local(specs)
    return require("pack.add").add_local(specs)
end

function M.defer_local(specs)
    return require("pack.add").defer_local(specs)
end

function M.add_remote(specs, opts)
    return require("pack.add").add_remote(specs, opts)
end

function M.defer_remote(specs, opts)
    return require("pack.add").defer_remote(specs, opts)
end

function M.defer(fn)
    return require("pack.add").defer(fn)
end

function M.open()
    require("pack.view").open()
end

-- Updates the plugins with those names, or all, in the confirmation buffer of vim.pack.
function M.update(names)
    require("pack.view").close()
    vim.pack.update(names and #names > 0 and names or nil)
end

function M.clean(names)
    require("pack.view").close()
    local targets = names and #names > 0 and names or nil
    if not targets then
        targets = {}
        for _, plugin in ipairs(vim.pack.get(nil, { info = false })) do
            if not plugin.active then
                table.insert(targets, plugin.spec.name)
            end
        end
        table.sort(targets)
    end
    if #targets == 0 then
        return vim.notify("Pack: nothing to clean", vim.log.levels.INFO)
    end
    vim.pack.del(targets)
end

local subcommands = {
    clean = M.clean,
    dashboard = function()
        M.open()
    end,
    update = M.update,
}

local function run(args)
    local name = args.fargs[1] or "dashboard"
    if not subcommands[name] then
        return vim.notify("Pack: unknown command " .. name, vim.log.levels.ERROR)
    end
    subcommands[name](vim.list_slice(args.fargs, 2))
end

local function complete(lead, line)
    local words = vim.split(vim.trim(line), "%s+")
    local first = #words == 1 or (#words == 2 and not line:match("%s$"))
    local candidates = vim.tbl_keys(subcommands)
    if not first then
        local plugins = vim.pack.get(nil, { info = false })
        if words[2] == "update" then
            candidates = vim.tbl_map(function(plugin)
                return plugin.spec.name
            end, plugins)
        elseif words[2] == "clean" then
            candidates = {}
            for _, plugin in ipairs(plugins) do
                if not plugin.active then
                    table.insert(candidates, plugin.spec.name)
                end
            end
        else
            return {}
        end
    end
    candidates = vim.tbl_filter(function(candidate)
        return vim.startswith(candidate, lead)
    end, candidates)
    table.sort(candidates)
    return candidates
end

function M.setup(opts)
    config.set(opts)
    require("shared.plugin").link(groups)
    require("pack.startup").start()
    vim.api.nvim_create_user_command("Pack", run, {
        nargs = "*",
        complete = complete,
        desc = "Pack dashboard, update, or clean",
    })
end

return M
