local config = require("pack.config")

local M = {}

local groups = {
    PackTitle = "Title",
    PackDim = "Comment",
    PackSeparator = "FloatBorder",
    PackValue = "Comment",
    PackSpinner = "Comment",
    PackStartupValue = "NormalFloat",
    PackUpToDate = "DiagnosticOk",
    PackUpdate = "DiagnosticWarn",
    PackError = "DiagnosticError",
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

function M.flush()
    return require("pack.add").flush()
end

function M.open()
    require("pack.view").open()
end

local function headless()
    return #vim.api.nvim_list_uis() == 0
end

local function updates_enabled()
    local disabled = config.options.disable_updates
    if type(disabled) == "function" then
        disabled = disabled()
    end
    if not disabled then
        return true
    end
    if headless() then
        error("Pack: updates are disabled", 0)
    end
    vim.notify("Pack: updates are disabled", vim.log.levels.WARN)
    return false
end

function M.update(names)
    if not updates_enabled() then
        return
    end
    require("pack.view").update(names and #names > 0 and names or nil)
end

function M.check(names)
    return require("pack.review").check(names and #names > 0 and names or nil)
end

function M.apply(targets)
    if not updates_enabled() then
        return
    end
    return require("pack.review").apply(targets)
end

-- The named plugins, or all inactive ones.
function M.clean(names)
    require("pack.view").close()
    if not (names and #names > 0) then
        local inactive = vim.tbl_filter(function(plugin)
            return not plugin.active
        end, vim.pack.get(nil, { info = false }))
        if #inactive == 0 then
            return vim.notify("Pack: nothing to clean", vim.log.levels.INFO)
        end
    end
    vim.cmd({ cmd = "packdel", args = names and #names > 0 and names or { "++all" } })
end

local function parse_targets(args)
    if not args or #args == 0 then
        error("Pack: apply requires <name>=<sha> arguments", 0)
    end
    local targets = {}
    for _, arg in ipairs(args) do
        local name, sha = arg:match("^([^=]+)=([^=]+)$")
        if not name or not sha then
            error("Pack: expected <name>=<sha>, got: " .. arg, 0)
        end
        targets[name] = sha
    end
    return targets
end

local subcommands = {
    apply = function(args)
        local result = M.apply(parse_targets(args))
        if not result then
            return
        end
        if headless() then
            io.stdout:write(vim.json.encode(result) .. "\n")
            io.stdout:flush()
        else
            vim.notify(
                ("Pack: applied %d update%s"):format(
                    #result.applied,
                    #result.applied == 1 and "" or "s"
                ),
                vim.log.levels.INFO
            )
        end
    end,
    check = function(args)
        local result = M.check(args)
        if headless() then
            io.stdout:write(vim.json.encode(result) .. "\n")
            io.stdout:flush()
        else
            require("pack.review").open_summary(result)
        end
    end,
    clean = M.clean,
    -- The skill for an agent to update the plugins: copied, or printed for a headless agent.
    skill = function()
        local skill =
            io.open(vim.api.nvim_get_runtime_file("skills/pack-review/SKILL.md", false)[1])
                :read("a")
        if headless() then
            io.stdout:write(skill)
            io.stdout:flush()
        else
            vim.fn.setreg("+", skill)
            vim.notify("Pack: copied the update skill", vim.log.levels.INFO)
        end
    end,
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
    -- Only the message, which still sets v:errmsg and fails the command, for whoever runs it to read.
    local ok, err = pcall(subcommands[name], vim.list_slice(args.fargs, 2))
    if not ok then
        vim.api.nvim_echo({ { tostring(err) } }, true, { err = true })
    end
end

local function complete(lead, line)
    local words = vim.split(vim.trim(line), "%s+")
    local first = #words == 1 or (#words == 2 and not line:match("%s$"))
    local candidates = vim.tbl_keys(subcommands)
    if not first then
        local plugins = vim.pack.get(nil, { info = false })
        if words[2] == "update" or words[2] == "check" then
            candidates = vim.tbl_map(function(plugin)
                return plugin.spec.name
            end, plugins)
        elseif words[2] == "apply" then
            candidates = vim.tbl_map(function(plugin)
                return plugin.spec.name .. "="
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
    if not require("shared.plugin").supports("pack.nvim", "0.13") then
        return
    end
    config.set(opts)
    require("shared.plugin").link(groups)
    require("pack.startup").start()
    vim.api.nvim_create_user_command("Pack", run, {
        nargs = "*",
        complete = complete,
        desc = "Pack dashboard, check, apply, update, clean, or skill",
    })
end

return M
