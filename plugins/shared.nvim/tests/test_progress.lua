local Progress = require("shared.progress")

local T = {}

-- Echoed and notified messages while it runs, with vim.notify as Neovim's own or replaced.
local function captured(builtin, fn)
    local echoed, notified = {}, {}
    local echo, notify = vim.api.nvim_echo, vim.notify
    vim.api.nvim_echo = function(chunks, history, opts)
        assert(opts.id == "test.progress", vim.inspect(opts))
        -- Without the empty one ending the progress message before the result.
        if chunks[1][1] ~= "" or opts.status == "cancel" then
            table.insert(echoed, { text = chunks[1][1], group = chunks[1][2], history = history })
        end
    end
    vim.notify = builtin and notify
        or function(message, level)
            table.insert(notified, { message, level })
        end
    local ok, err = pcall(fn)
    vim.api.nvim_echo, vim.notify = echo, notify
    assert(ok, err)
    return echoed, notified
end

function T.it_spins_on_one_message_then_ends_with_a_check()
    local echoed = captured(true, function()
        local progress = Progress.new("test.progress", "Working")
        vim.wait(200)
        progress:say("Still working")
        vim.wait(100)
        progress:done("Worked")
        vim.wait(100)
    end)
    local frames, said = {}, false
    for i = 1, #echoed - 1 do
        local frame, text = echoed[i].text:match("^(%S+) (.+)$")
        assert(not echoed[i].history, vim.inspect(echoed[i]))
        frames[frame], said = true, said or text == "Still working"
    end
    assert(vim.tbl_count(frames) > 1 and said, vim.inspect(echoed))
    assert(
        vim.deep_equal(echoed[#echoed], { text = "\u{f0e1e} Worked", history = true }),
        vim.inspect(echoed[#echoed])
    )
end

-- Without progress messages in the cmdline, the result still shows, as a plain message.
function T.the_result_shows_without_progress_messages()
    local messagesopt = vim.o.messagesopt
    vim.o.messagesopt = "hit-enter,history:500"
    vim.cmd.messages("clear")
    Progress.new("test.progress", "Working"):done("Worked")
    Progress.new("test.progress", "Working"):done()
    local messages = vim.fn.execute("messages")
    vim.o.messagesopt = messagesopt
    assert(vim.trim(messages) == "\u{f0e1e} Worked", vim.inspect(messages))
end

-- In their colours, without the check, or cleared without a result.
function T.warnings_and_errors_end_it_in_their_colour()
    local echoed = captured(true, function()
        Progress.new("test.progress", "Working"):done("Failed", vim.log.levels.WARN)
        Progress.new("test.progress", "Working"):done("Broke", vim.log.levels.ERROR)
        Progress.new("test.progress", "Working", { done_icon = "ok" }):done("Done")
        Progress.new("test.progress", "Working"):done()
    end)
    local ends = vim.tbl_filter(function(echo)
        return not echo.text:find("Working", 1, true)
    end, echoed)
    assert(
        vim.deep_equal(ends, {
            { text = "Failed", group = "WarningMsg", history = true },
            { text = "Broke", group = "ErrorMsg", history = true },
            { text = "ok Done", history = true },
            { text = "", history = false },
        }),
        vim.inspect(ends)
    )
end

-- Like nvim-notify, which draws its own and would not update an echoed message.
-- As Neovim's progress messages, so the Progress event follows it, with the message without the spinner.
function T.it_reports_neovims_progress_status()
    local statuses, texts = {}, {}
    local autocmd = vim.api.nvim_create_autocmd("Progress", {
        callback = function(args)
            table.insert(statuses, args.data.status)
            table.insert(texts, args.data.data.text)
        end,
    })
    Progress.new("test.progress", "Working"):done("Done")
    Progress.new("test.progress", "Working"):done("Broke", vim.log.levels.ERROR)
    Progress.new("test.progress", "Working"):done()
    vim.api.nvim_del_autocmd(autocmd)
    assert(
        vim.deep_equal(statuses, { "running", "success", "running", "failed", "running", "cancel" }),
        vim.inspect(statuses)
    )
    assert(texts[1] == "Working", vim.inspect(texts))
end

function T.a_replaced_notify_gets_each_message_once()
    local echoed, notified = captured(false, function()
        local progress = Progress.new("test.progress", "Working")
        progress:say("Still working")
        vim.wait(200)
        progress:done("Failed", vim.log.levels.WARN)
        Progress.new("test.progress", "Quiet"):done()
    end)
    local info, warn = vim.log.levels.INFO, vim.log.levels.WARN
    assert(#echoed == 0, vim.inspect(echoed))
    assert(
        vim.deep_equal(notified, {
            { "Working", info },
            { "Still working", info },
            { "Failed", warn },
            { "Quiet", info },
        }),
        vim.inspect(notified)
    )
end

return T
