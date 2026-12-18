-- Runs the tests of a plugin, with FILTER=text only the ones with it in their name and with SHARD=k/n every nth from
-- the kth, then exits with whether they passed. Each test runs in the main loop, which is where typed keys change the
-- mode and mark a buffer modified, and can wait for it. A test that does not finish in TEST_TIMEOUT milliseconds, by
-- default 10000, fails the run.
local M = {}

-- Every function of the tests/test_*.lua modules of the plugin, sorted by file and name.
local function collect(root)
    local filter = os.getenv("FILTER")
    local shard, shards = (os.getenv("SHARD") or "1/1"):match("^(%d+)/(%d+)$")
    local tests, matched = {}, 0
    for _, file in ipairs(vim.fn.glob(root .. "/tests/test_*.lua", false, true)) do
        local name = vim.fn.fnamemodify(file, ":t:r")
        local module = dofile(file)
        local names = vim.tbl_keys(module)
        table.sort(names)
        for _, test in ipairs(names) do
            local full = name .. ": " .. test
            if not filter or full:find(filter, 1, true) then
                matched = matched + 1
                if (matched - shard) % shards == 0 then
                    table.insert(tests, { name = full, fn = module[test] })
                end
            end
        end
    end
    return tests
end

local function fail(name, err)
    io.stdout:write(
        "FAIL  " .. name .. "\n" .. tostring(err):gsub("^", "      "):gsub("\n", "\n      ") .. "\n"
    )
end

local function finish(passed, failed)
    io.stdout:write(("\n%d passed, %d failed\n"):format(passed, failed))
    os.exit(failed == 0 and 0 or 1)
end

function M.run(root)
    -- Test files run at once from one cwd, where unnamed buffers' swap files would collide.
    vim.o.swapfile = false
    -- A file that does not load would leave Neovim open, as nothing else exits.
    local loaded, tests = pcall(collect, root)
    if not loaded then
        fail("loading the tests", tests)
        finish(0, 1)
    end
    local failed, passed = 0, 0
    local function run(i)
        local test = tests[i]
        if not test then
            finish(passed, failed)
        end
        vim.cmd("silent! %bwipeout!")
        local finished = false
        -- Like waiting on a key, which would hang the run.
        vim.defer_fn(function()
            if not finished then
                fail(test.name, "Did not finish, like waiting on a key")
                finish(passed, failed + 1)
            end
        end, tonumber(os.getenv("TEST_TIMEOUT")) or 10000)
        coroutine.wrap(function()
            local ok, err = pcall(test.fn)
            if ok then
                passed = passed + 1
                io.stdout:write("ok    " .. test.name .. "\n")
            else
                failed = failed + 1
                fail(test.name, err)
            end
            finished = true
            -- Ends keys a test left waiting, like q for its register, which would stop the run in the main loop.
            vim.api.nvim_input("<Esc>")
            vim.schedule(function()
                run(i + 1)
            end)
        end)()
    end
    vim.schedule(function()
        run(1)
    end)
end

return M
