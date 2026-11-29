local T = {}

local shared = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

-- Runs a plugin with a test of the body, or the source of a test file, in a new process, which the runner exits,
-- with the environment.
local function exit_code(body, env, source)
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/tests", "p")
    vim.fn.writefile(
        { source or ("return { test = function() " .. body .. " end }") },
        root .. "/tests/test_it.lua"
    )
    local run = ("lua vim.opt.rtp:prepend(%q) require('shared.test').run(%q)"):format(shared, root)
    return vim.system(
        { vim.v.progpath, "--clean", "--headless", "-c", run },
        { timeout = 10000, env = env }
    )
        :wait().code
end

-- CI goes by it.
function T.the_exit_code_is_whether_the_tests_passed()
    local passed, failed = exit_code(""), exit_code("error('x')")
    assert(passed == 0 and failed == 1, vim.inspect({ passed, failed }))
end

-- Like a syntax error, failing the run rather than leaving it open.
function T.a_test_file_that_does_not_load_fails_the_run()
    local code = exit_code(nil, nil, "return {")
    assert(code == 1, vim.inspect(code))
end

-- A test stuck waiting, like on a key, fails the run rather than hanging it.
function T.a_test_that_does_not_finish_times_out()
    local started = vim.uv.now()
    local code = exit_code("coroutine.yield()", { TEST_TIMEOUT = "200" })
    assert(
        code == 1 and vim.uv.now() - started < 5000,
        vim.inspect({ code, vim.uv.now() - started })
    )
end

-- Like q typed into a buffer, waiting for its register.
function T.keys_a_test_left_waiting_do_not_stop_the_run()
    local code = exit_code('vim.api.nvim_input("q")')
    assert(code == 0, vim.inspect(code))
end

return T
