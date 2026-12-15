-- Runs processes a few at a time, each pinned to a core of its own when given cores, as timings vary across them.
local M = {}

-- Each job is { cmd, cwd, env, done = function(result) }. Waits until all ran, slots at a time, by default one per
-- core or per given core.
function M.run(jobs, slots, cores)
    local async = vim.async
    local free_cores = vim.list_slice(cores or {})
    local limit = async.semaphore(slots or (cores and #cores or #vim.uv.cpu_info()))
    -- The first error of a job's callback, raised once all ran, as it would stop the others.
    local failure
    async
        .run(function()
            for _, job in ipairs(jobs) do
                async.run(function()
                    limit:with(function()
                        local core = table.remove(free_cores)
                        local cmd = core and vim.list_extend({ "taskset", "-c", core }, job.cmd)
                            or job.cmd
                        -- Like a test file that does not load, which leaves Neovim open.
                        local result = async.await(3, vim.system, cmd, {
                            cwd = job.cwd,
                            env = job.env,
                            text = true,
                            timeout = 10 * 60 * 1000,
                        })
                        async.await(vim.schedule)
                        table.insert(free_cores, core)
                        local ok, err = pcall(job.done, result)
                        failure = failure or not ok and err or nil
                    end)
                end)
            end
        end)
        :wait(60 * 60 * 1000)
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
