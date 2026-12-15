local config = require("pack.config")
local startup = require("pack.startup")

local M = {}

M.locals = {}
-- Milliseconds each plugin took to load and configure, and whether it was deferred.
M.loads = {}

-- Builds by source, and what was installed or updated before its build was known.
local builds, changed_without_build, build_armed = {}, {}, false
local deferred, defer_armed, deferring = {}, false, false

-- Adds the time since start to the plugin's load, marking when the eager ones finished, not ones added after the
-- deferred, and when the deferred ones did.
local function record(name, start)
    local load = M.loads[name] or { time = 0, deferred = deferring }
    load.time = load.time + (vim.uv.hrtime() - start) / 1e6
    M.loads[name] = load
    if load.deferred or not startup.times.Deferred then
        startup.mark(load.deferred and "Deferred" or "Eager")
    end
end

-- Runs each { name, config } timed, then fails with the first error, so one broken config doesn't stop the rest.
local function configure(items)
    local first_error
    for _, item in ipairs(items) do
        local start = vim.uv.hrtime()
        local ok, err = pcall(item.config or function() end)
        record(item.name, start)
        first_error = first_error or not ok and err or nil
    end
    if first_error then
        error(first_error, 0)
    end
end

-- The default load of vim.pack, timed: packadd, and after/plugin once past startup.
local function timed_load(bang)
    return function(plug)
        local start = vim.uv.hrtime()
        vim.cmd.packadd({
            vim.fn.escape(plug.spec.name, " "),
            bang = bang,
            magic = { file = false },
        })
        if vim.v.vim_did_enter == 1 and not bang then
            for _, path in
                ipairs(vim.fn.glob(plug.path .. "/after/plugin/**/*.{vim,lua}", false, true))
            do
                vim.cmd.source({ path, magic = { file = false } })
            end
        end
        record(plug.spec.name, start)
    end
end

-- The name vim.pack gives a plugin: its own, else the last part of the source.
local function name_of(entry)
    return entry.name or entry.src:gsub("%.git$", ""):match("[^/]+$")
end

-- GitHub's owner/repo shorthand, leaving URLs and SSH sources.
local function expand(src)
    if type(src) == "string" and src:match("^[%w_.-]+/[%w_.-]+$") then
        return "https://github.com/" .. src
    end
    return src
end

local function resolve_local(target)
    if target:find("/", 1, true) or vim.uv.fs_stat(target) then
        return vim.fs.normalize(target)
    end
    for _, dir in ipairs(config.options.local_dirs) do
        local base = vim.fs.normalize(dir)
        for _, candidate in ipairs({ base .. "/" .. target, base .. "/" .. target .. ".nvim" }) do
            if vim.uv.fs_stat(candidate) then
                return candidate
            end
        end
    end
    error("Pack: local plugin not found: " .. target, 2)
end

local function normalize_remote(spec)
    if type(spec) == "string" then
        return { src = expand(spec) }, {}
    end
    local entry, meta = {}, {}
    local src = spec.src or spec[1]
    if src then
        entry.src = expand(src)
    end
    entry.version = spec.version
    entry.name = spec.name
    if spec.data ~= nil then
        entry.data = vim.deepcopy(spec.data)
    end
    if spec.dep == true then
        entry.data = vim.tbl_extend(
            "force",
            type(entry.data) == "table" and entry.data or {},
            { dep = true }
        )
    end
    meta.deps = spec.deps
    meta.config = type(spec.config) == "function" and spec.config or nil
    meta.build = spec.build
    return entry, meta
end

local function normalize_local(spec)
    if type(spec) == "string" then
        local dir = resolve_local(spec)
        return { dir = dir, name = vim.fs.basename(dir) }
    end
    local dir = resolve_local(spec.dir or spec[1])
    return {
        dir = dir,
        name = spec.name or vim.fs.basename(dir),
        config = type(spec.config) == "function" and spec.config or nil,
    }
end

local function key_of(entry)
    return entry.src or entry.name
end

local function merge(target, source, override)
    if (override and source.version ~= nil) or target.version == nil then
        target.version = source.version
    end
    if (override and source.name ~= nil) or target.name == nil then
        target.name = source.name
    end
    if source.data ~= nil then
        if type(target.data) == "table" and type(source.data) == "table" then
            target.data = vim.tbl_extend(override and "force" or "keep", target.data, source.data)
        elseif override or target.data == nil then
            target.data = vim.deepcopy(source.data)
        end
    end
end

local function merge_meta(target, source, override)
    if (override and source.config ~= nil) or target.config == nil then
        target.config = source.config
    end
    if (override and source.build ~= nil) or target.build == nil then
        target.build = source.build
    end
end

local function add_to_runtimepath(path, at_end)
    if vim.tbl_contains(vim.opt.runtimepath:get(), path) then
        return
    end
    if at_end then
        vim.opt.runtimepath:append(path)
    else
        vim.opt.runtimepath:prepend(path)
    end
end

local function run_build(build, data)
    if type(build) == "function" then
        build(data)
    elseif type(build) == "string" then
        local result = vim.system({ "sh", "-c", build }, { cwd = data.path, text = true }):wait()
        if result.code ~= 0 then
            vim.notify(
                ("Pack: build failed for %s: %s"):format(
                    data.spec.name,
                    vim.trim(result.stderr or "")
                ),
                vim.log.levels.ERROR
            )
        end
    end
end

-- From the first add, as vim.pack installs all of the lockfile then, before later adds declare their builds.
local function arm_build()
    if build_armed then
        return
    end
    build_armed = true
    vim.api.nvim_create_autocmd("PackChanged", {
        group = vim.api.nvim_create_augroup("pack.build", { clear = true }),
        callback = function(event)
            local data = event.data
            if data.kind ~= "install" and data.kind ~= "update" then
                return
            end
            local build = builds[data.spec.src] or builds[data.spec.name]
            if build then
                run_build(build, data)
            elseif data.spec.src then
                changed_without_build[data.spec.src] = data
            end
        end,
    })
end

-- Runs every one, then fails with the first error, so one broken config doesn't stop the rest loading.
function M.flush()
    local first_error
    while #deferred > 0 do
        local queue = deferred
        deferred = {}
        for _, fn in ipairs(queue) do
            local ok, err = pcall(fn)
            first_error = first_error or not ok and err or nil
        end
    end
    if first_error then
        error(first_error, 0)
    end
end

function M.defer(fn)
    local inner = fn
    fn = function()
        deferring = true
        local ok, err = pcall(inner)
        deferring = false
        vim.api.nvim_exec_autocmds("User", { pattern = "PackDeferred", modeline = false })
        if not ok then
            error(err, 0)
        end
    end
    if vim.v.vim_did_enter == 1 then
        vim.schedule(fn)
        return
    end
    table.insert(deferred, fn)
    if not defer_armed then
        defer_armed = true
        vim.api.nvim_create_autocmd("VimEnter", {
            group = vim.api.nvim_create_augroup("pack.defer", { clear = true }),
            once = true,
            callback = function()
                defer_armed = false
                vim.schedule(M.flush)
            end,
        })
    end
end

function M.flatten(specs)
    local direct = {}
    for _, spec in ipairs(specs) do
        local entry = normalize_remote(spec)
        if not (type(entry.data) == "table" and entry.data.dep == true) then
            direct[key_of(entry)] = true
        end
    end

    local remote, ordered = {}, {}
    local by_key, meta_by_key, visiting = {}, {}, {}

    local function visit(spec, as_dep)
        local entry, meta = normalize_remote(spec)
        local key = key_of(entry)
        if visiting[key] then
            return
        end
        visiting[key] = true
        if meta.deps then
            local deps = type(meta.deps) == "string" and { meta.deps } or meta.deps
            for _, dep in ipairs(deps) do
                visit(dep, true)
            end
        end
        if as_dep and not direct[key] then
            entry.data = vim.tbl_extend("keep", vim.deepcopy(entry.data or {}), { dep = true })
        end
        if by_key[key] then
            merge(by_key[key], entry, not as_dep)
            merge_meta(meta_by_key[key], meta, not as_dep)
        else
            by_key[key] = entry
            meta_by_key[key] = meta
            table.insert(remote, entry)
            table.insert(ordered, { entry = entry, meta = meta })
        end
        visiting[key] = nil
    end

    for _, spec in ipairs(specs) do
        visit(spec, false)
    end
    return remote, ordered
end

local function load_locals(specs)
    local items = vim.tbl_map(normalize_local, specs)
    for _, item in ipairs(items) do
        add_to_runtimepath(item.dir)
        if vim.uv.fs_stat(item.dir .. "/after") then
            add_to_runtimepath(item.dir .. "/after", true)
        end
        M.locals[item.name] = true
    end
    return items
end

function M.add_local(specs)
    configure(load_locals(specs))
end

function M.defer_local(specs)
    local items = load_locals(specs)
    M.defer(function()
        configure(items)
    end)
end

function M.add_remote(specs, opts)
    local remote, ordered = M.flatten(specs)
    arm_build()
    for _, item in ipairs(ordered) do
        local src = item.entry.src
        if item.meta.build and src then
            builds[src] = item.meta.build
            if changed_without_build[src] then
                run_build(item.meta.build, changed_without_build[src])
                changed_without_build[src] = nil
            end
        end
    end
    if #remote > 0 then
        opts = vim.tbl_extend("force", { load = true, confirm = false }, opts or {})
        if not vim.is_callable(opts.load) then
            opts.load = timed_load(not opts.load)
        end
        vim.pack.add(remote, opts)
    end
    configure(vim.iter(ordered)
        :filter(function(item)
            return item.meta.config ~= nil
        end)
        :map(function(item)
            return { name = name_of(item.entry), config = item.meta.config }
        end)
        :totable())
end

function M.defer_remote(specs, opts)
    M.defer(function()
        M.add_remote(specs, opts)
    end)
end

return M
