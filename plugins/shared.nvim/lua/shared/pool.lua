-- Runs processes a few at a time, each pinned to a core of its own when given cores, as timings vary across them.
local M = {}

-- Each job is { cmd, cwd, env, done = function(result) }. Waits until all ran, slots at a time, by default one per
-- core or per given core.
function M.run(jobs, slots, cores)
    slots = slots or (cores and #cores or #vim.uv.cpu_info())
    local queue, free_cores, done = vim.list_slice(jobs), vim.list_slice(cores or {}), 0
    -- The first error of a job's callback, raised once all ran, as it would otherwise only print.
    local failure
    local function start_next()
        local job = table.remove(queue, 1)
        if not job then
            return
        end
        local core = table.remove(free_cores)
        local cmd = core and vim.list_extend({ "taskset", "-c", core }, job.cmd) or job.cmd
        -- Like a test file that does not load, which leaves Neovim open.
        vim.system(
            cmd,
            { cwd = job.cwd, env = job.env, text = true, timeout = 10 * 60 * 1000 },
            function(result)
                vim.schedule(function()
                    table.insert(free_cores, core)
                    local ok, err = pcall(job.done, result)
                    failure = failure or not ok and err or nil
                    done = done + 1
                    start_next()
                end)
            end
        )
    end
    for _ = 1, math.min(slots, #jobs) do
        start_next()
    end
    vim.wait(60 * 60 * 1000, function()
        return done == #jobs
    end, 20)
    assert(not failure, failure)
end

-- The cores to pin to: the performance ones on CPUs that also have efficiency cores, where runs take longer, when
-- taskset can pin. Nil otherwise.
function M.performance_cores()
    local file = io.open("/sys/devices/cpu_core/cpus")
    if not file or vim.fn.executable("taskset") == 0 then
        return nil
    end
    local cores = {}
    for range in vim.trim(file:read("a")):gmatch("[^,]+") do
        local first, last = range:match("^(%d+)-?(%d*)$")
        for core = tonumber(first), tonumber(last ~= "" and last or first) do
            table.insert(cores, tostring(core))
        end
    end
    file:close()
    return cores
end

return M
