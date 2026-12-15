-- nvim -l plugins/shared.nvim/run.lua test|bench [plugin.nvim ...]
--
-- Runs tests/<test|bench>.lua of the plugins, all by default, at once, logging to logs/<test|bench>/<plugin>/ at the
-- repo root. Tests split into JOBS shards per plugin, by default as many as there are cores, run JOBS at a time, and
-- only the failures and a summary are printed. Benchmarks run one process per plugin, each on a performance core of
-- its own when there are some, and print their timings. FILTER=text runs only those with it in their name.
local shared = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
vim.opt.rtp:prepend(shared)
local pool = require("shared.pool")
local plugins_dir = vim.fs.dirname(shared)

local kind = table.remove(arg, 1)
assert(kind == "test" or kind == "bench", "usage: run.lua test|bench [plugin.nvim ...]")
local script = "tests/" .. (kind == "test" and "run" or "bench") .. ".lua"
local logs_dir = vim.fs.dirname(plugins_dir) .. "/logs/" .. kind
local cores = kind == "bench" and pool.performance_cores() or nil
local jobs = tonumber(os.getenv("JOBS")) or (cores and #cores) or #vim.uv.cpu_info()
local shards = kind == "test" and jobs or 1

-- Those with the script.
local plugins = vim.tbl_filter(
    function(plugin)
        return vim.uv.fs_stat(plugins_dir .. "/" .. plugin .. "/" .. script) ~= nil
    end,
    vim.tbl_map(function(path)
        return vim.fn.fnamemodify((path:gsub("/$", "")), ":t")
    end, #arg > 0 and arg or vim.fn.glob(plugins_dir .. "/*", false, true))
)

-- Each plugin's counts, failures and output by shard.
local results = {}
for _, plugin in ipairs(plugins) do
    results[plugin] = { passed = 0, failed = 0, failures = {}, outputs = {} }
    vim.fn.delete(logs_dir .. "/" .. plugin, "rf")
    vim.fs.mkdir(logs_dir .. "/" .. plugin, { parents = true })
end

-- Counts the shard's tests, keeping each failure with its message, and logs it unless it ran nothing.
local function finished(plugin, shard, result)
    local output = (result.stdout or "") .. (result.stderr or "")
    local plugin_results = results[plugin]
    plugin_results.outputs[shard] = output
    local passed, failed = output:match("\n(%d+) passed, (%d+) failed\n")
    passed, failed = tonumber(passed) or 0, tonumber(failed) or 0
    -- Exited before the summary, like on an error outside a test.
    if result.code ~= 0 and failed == 0 then
        failed = 1
        table.insert(plugin_results.failures, ("shard %d exited %d"):format(shard, result.code))
    end
    plugin_results.passed, plugin_results.failed =
        plugin_results.passed + passed, plugin_results.failed + failed
    for failure in output:gmatch("FAIL  [^\n]*\n[^\n]*") do
        table.insert(plugin_results.failures, failure)
    end
    if kind == "bench" or passed + failed > 0 then
        local file = assert(io.open(("%s/%s/%d.log"):format(logs_dir, plugin, shard), "w"))
        file:write(output)
        file:close()
    end
end

-- The first shard of each plugin first, so every plugin starts early.
local queue = {}
for shard = 1, shards do
    for _, plugin in ipairs(plugins) do
        table.insert(queue, {
            cmd = { vim.v.progpath, "--clean", "--headless", "-c", "luafile " .. script },
            cwd = plugins_dir .. "/" .. plugin,
            env = { SHARD = shard .. "/" .. shards },
            done = function(result)
                finished(plugin, shard, result)
            end,
        })
    end
end
local started = vim.uv.hrtime()
pool.run(queue, jobs, cores)

local failed = false
for _, plugin in ipairs(plugins) do
    if kind == "bench" then
        io.stdout:write("== " .. plugin .. "\n" .. results[plugin].outputs[1] .. "\n")
    end
    for _, failure in ipairs(results[plugin].failures) do
        io.stdout:write(plugin .. ": " .. failure .. "\n")
    end
end
io.stdout:write(
    ("\n== %d jobs, %.1fs, logs in %s\n"):format(jobs, (vim.uv.hrtime() - started) / 1e9, logs_dir)
)
for _, plugin in ipairs(plugins) do
    local counts = results[plugin]
    failed = failed or counts.failed > 0
    local summary = kind == "test" and ("%d passed, %d failed"):format(counts.passed, counts.failed)
        or counts.failed > 0 and "failed"
        or "ok"
    io.stdout:write(("%-18s %s\n"):format(plugin, summary))
end
os.exit(failed and 1 or 0)
