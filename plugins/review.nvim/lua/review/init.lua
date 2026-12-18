local config = require("review.config")

-- Requires on first use, so setup loads nothing.
local function lazy(name)
    return setmetatable({}, {
        __index = function(_, key)
            return require(name)[key]
        end,
    })
end

local session = lazy("review.session")
local git = lazy("review.git")

local M = {}

local augroup = vim.api.nvim_create_augroup("review", { clear = true })
local key_namespace = vim.api.nvim_create_namespace("review_keys")

local function when_active(fn)
    return function(...)
        if not session.active() then
            return vim.notify("No review running", vim.log.levels.WARN)
        end
        fn(...)
    end
end

-- For a statuscolumn, the review's sign on every row of a line, wrapped ones too, instead of in the sign column.
-- Empty without a review, to take no room.
function M.statuscolumn()
    local Buffer = package.loaded["review.ui.buffer"]
    -- Not through the lazy session, which requires it on every row.
    return Buffer and package.loaded["review.session"].active() and Buffer.statuscolumn() or ""
end

function M.active()
    return session.active()
end

M.panel = when_active(function()
    require("review.ui.panel").toggle()
end)

local other_view = { all = "since_review", since_review = "all" }

-- Sets the view option, or returns it.
function M.view(view)
    if not view then
        return config.options.view
    end
    if not other_view[view] then
        return vim.notify("Unknown view: " .. view, vim.log.levels.ERROR)
    end
    config.options.view = view
    if session.active() then
        require("review.ui.render").attach_all()
        require("review.ui.panel").refresh()
    end
end

function M.toggle_view()
    M.view(other_view[M.view()])
end

M.files = when_active(function(opts)
    -- Loading the extension runs its setup with telescope's config.
    require("telescope").load_extension("review").pick(opts)
end)

-- Threads need the flag, and are only loaded with it.
local function when_threads(fn)
    return when_active(function(...)
        if not config.options.forge.enabled then
            return vim.notify("Threads off", vim.log.levels.WARN)
        end
        fn(require("review.forge"), ...)
    end)
end

-- Calls the forge function with the arguments.
local function forge_call(name, ...)
    local args = { ... }
    return when_threads(function(forge)
        forge[name](unpack(args))
    end)
end

M.thread = forge_call("show")
M.threads = forge_call("list")
M.reply = forge_call("reply")
M.comment = forge_call("comment")
M.next_thread = forge_call("jump", true)
M.prev_thread = forge_call("jump", false)
M.next_thread_end = forge_call("jump", true, true)
M.prev_thread_end = forge_call("jump", false, true)

-- Submits the pending review as comment, approve or request_changes, with the body.
M.submit = when_threads(function(forge, event, body)
    forge.submit(event, body)
end)

M.approve = when_threads(function(forge, body)
    forge.approve(body)
end)

M.pick_threads = when_threads(function(_, opts)
    require("telescope").load_extension("review").pick_threads(opts)
end)

-- Shows or hides threads, a setting kept without a review too.
function M.toggle_threads()
    if not config.options.forge.enabled then
        return vim.notify("Threads off", vim.log.levels.WARN)
    end
    if package.loaded["review.forge"] and require("review.forge").active() then
        return require("review.forge").toggle()
    end
    local state = require("review.forge.state")
    state.shown = not state.shown
end

-- Whether threads show, without loading them.
function M.threads_shown()
    local state = package.loaded["review.forge.state"]
    return config.options.forge.enabled and (not state or state.shown)
end

M.reset = when_active(function()
    if session.reload() then
        local repo_paths = vim.tbl_keys(session.by_repo_path)
        session.reset_progress()
        require("review.ui.render").review_changed(repo_paths)
        require("review.ui.panel").refresh()
    end
end)

-- Stops the review on the first error, instead of erroring on every event.
local function stop_after(message)
    pcall(M.stop)
    vim.schedule(function()
        vim.notify(
            "review.nvim stopped, :Review resumes:\n" .. tostring(message),
            vim.log.levels.ERROR
        )
    end)
end

local function safely(fn)
    return function(...)
        local ok, message = pcall(fn, ...)
        if not ok then
            stop_after(message)
        end
    end
end

-- What changed since the branch, merge base and HEAD commit given.
local function apply_refresh(branch, merge_base, head_commit)
    if session.branch ~= branch then
        session.load_progress()
        vim.notify("Reviewing " .. session.branch .. " against " .. session.base_ref)
        -- Another branch's threads, which would stay until the new ones are loaded.
        if config.options.forge.enabled then
            require("review.forge").reset()
        end
    end
    -- Moving HEAD changes which changes are uncommitted.
    local moved = session.merge_base ~= merge_base or session.head_commit ~= head_commit
    if moved then
        require("review.ui.render").attach_all()
    end
    require("review.ui.deleted").refresh(moved)
    require("review.ui.panel").refresh()
    if config.options.forge.enabled then
        require("review.forge").load()
    end
end

-- The refresh waiting on git, closed by the next one, which would read newer state.
local refreshing

-- Reloads from git after HEAD moved, a save or focus returning, without blocking while git
-- runs. Returns the task.
function M.refresh()
    if refreshing then
        refreshing:close()
    end
    local task = vim.async.run(function()
        local branch, merge_base, head_commit =
            session.branch, session.merge_base, session.head_commit
        if git.await(session.read)() then
            apply_refresh(branch, merge_base, head_commit)
        end
    end)
    refreshing = task
    task:on_complete(function(err)
        if refreshing == task then
            refreshing = nil
        end
        if err and err ~= "closed" then
            stop_after(err)
        end
    end)
    return task
end

-- Paths are from the cwd, so they are listed again from the new one. Another repo has its own progress and HEAD to
-- watch, so its review starts over. Not for one buffer's cwd, like Neovim's directory listing sets.
local function dir_changed()
    if vim.v.event.scope == "buffer" then
        return
    end
    local git_dir = select(4, git.repo_info()())
    if git_dir == session.git_dir then
        -- At once, as until then the panel's paths are from the old cwd.
        return M.refresh():wait()
    end
    local base_ref = session.base_ref
    M.stop()
    M.start(base_ref)
end

local function autocmd(event, callback)
    vim.api.nvim_create_autocmd(event, { group = augroup, callback = safely(callback) })
end

local function with_buf(fn)
    return function(args)
        fn(args.buf)
    end
end

-- Gitsigns' toggles turned off during the review, with what they were, to give back.
local GITSIGNS_TOGGLES =
    { "toggle_signs", "toggle_numhl", "toggle_linehl", "toggle_word_diff", "toggle_deleted" }
local gitsigns_before

local function hide_gitsigns()
    local gitsigns = config.options.disable_gitsigns
        and not gitsigns_before
        and package.loaded.gitsigns
    if not gitsigns then
        return
    end
    gitsigns_before = {}
    for _, toggle in ipairs(GITSIGNS_TOGGLES) do
        if gitsigns[toggle] then
            -- They return the new value only, so flipping gives the old one.
            gitsigns_before[toggle] = not gitsigns[toggle]()
            gitsigns[toggle](false)
        end
    end
end

local function restore_gitsigns()
    local gitsigns = gitsigns_before and package.loaded.gitsigns
    if gitsigns then
        for toggle, value in pairs(gitsigns_before) do
            gitsigns[toggle](value)
        end
    end
    gitsigns_before = nil
end

local function create_autocmds()
    local panel = require("review.ui.panel")
    local render = require("review.ui.render")
    autocmd("ColorScheme", function()
        config.set_highlights()
        require("review.ui.diagnostics").recolor()
    end)
    autocmd("BufEnter", with_buf(panel.follow))
    -- Lazy loaded gitsigns can load after the review started.
    autocmd("BufEnter", hide_gitsigns)
    -- BufEnter too, as unloaded files get focus back after BufWinEnter.
    autocmd({ "BufEnter", "BufWinEnter" }, panel.guard)
    autocmd("BufWinEnter", with_buf(render.reveal))
    autocmd("WinScrolled", render.scrolled)
    autocmd("SafeState", render.settled)
    autocmd("WinResized", panel.resized)
    autocmd("VimResized", panel.fit)
    autocmd("OptionSet", panel.option_set)
    autocmd("OptionSet", render.option_set)
    -- BufNewFile for deleted files.
    autocmd({ "BufReadPost", "BufNewFile", "BufWritePost" }, with_buf(render.attach))
    -- Saves, shell commands and outside tools change the diff without moving HEAD.
    autocmd({ "BufWritePost", "ShellCmdPost", "FocusGained" }, git.schedule_change)
    autocmd("DirChanged", dir_changed)
    -- Unloaded buffers have no lines to draw on.
    autocmd("BufUnload", with_buf(render.detach))
    -- TextChangedP while the completion menu is open.
    autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, with_buf(render.update))
    vim.on_key(safely(require("review.ui.scroll").key), key_namespace)
end

-- Switching keeps the panel, to show the new review's files in it.
local function teardown(keep_panel)
    if refreshing then
        refreshing:close()
        refreshing = nil
    end
    git.unwatch()
    require("review.ui.buffer").stop_statuscolumn()
    if not keep_panel then
        require("review.ui.panel").close()
    end
    vim.api.nvim_clear_autocmds({ group = augroup })
    vim.on_key(nil, key_namespace)
    require("review.ui.render").detach_all()
    require("review.ui.deleted").wipe()
    require("review.ui.diagnostics").stop()
    if package.loaded["review.forge"] then
        require("review.forge").stop()
    end
end

-- Starts or switches the review, and opens the panel.
function M.start(base_ref)
    local panel = require("review.ui.panel")
    base_ref = base_ref or config.options.base
    local started = base_ref ~= session.base_ref
    if started then
        local switching = session.active()
        -- Keeps the current review on an invalid ref.
        if not session.start(base_ref) then
            return
        end
        teardown(switching and panel.is_here())
        config.set_highlights()
        create_autocmds()
        require("review.ui.diagnostics").start()
        git.watch(session.git_dir, M.refresh)
        -- Before attaching, as the since_review view diffs against reviewed versions.
        session.load_progress()
        require("review.ui.render").attach_all()
        if config.options.forge.enabled then
            require("review.forge").start()
        end
        if not switching then
            hide_gitsigns()
            vim.api.nvim_exec_autocmds("User", { pattern = "ReviewStart" })
        end
    end
    if not panel.is_here() then
        panel.toggle(started)
    elseif started then
        panel.switched()
    end
end

function M.stop()
    if not session.active() then
        return
    end
    teardown()
    session.stop()
    restore_gitsigns()
    vim.api.nvim_exec_autocmds("User", { pattern = "ReviewStop" })
end

function M.setup(opts)
    if not require("shared.plugin").supports("review.nvim", "0.13") then
        return
    end
    config.set(opts)
    vim.api.nvim_create_user_command("Review", function(args)
        M.start(args.args ~= "" and args.args or nil)
    end, {
        nargs = "?",
        complete = function(lead)
            -- Also past the first slash, as a remote branch is listed after its remote.
            return vim.tbl_filter(function(ref)
                return vim.startswith(ref, lead) or vim.startswith(ref:gsub("^[^/]*/", ""), lead)
            end, git.refs())
        end,
    })
    vim.api.nvim_create_user_command("ReviewStop", M.stop)
    vim.api.nvim_create_user_command("ReviewReset", M.reset)
    if config.options.forge.enabled then
        vim.api.nvim_create_user_command("ReviewThread", M.thread)
        vim.api.nvim_create_user_command("ReviewThreads", M.threads)
        vim.api.nvim_create_user_command("ReviewReply", M.reply)
        vim.api.nvim_create_user_command("ReviewComment", M.comment)
        vim.api.nvim_create_user_command("ReviewApprove", function(args)
            M.approve(args.args)
        end, { nargs = "*" })
        vim.api.nvim_create_user_command("ReviewSubmit", function(args)
            local event, body = args.args:match("^(%S*)%s*(.-)$")
            M.submit(event ~= "" and event or nil, body)
        end, {
            nargs = "*",
            complete = function(lead, line)
                -- Only the event, the first argument.
                if line:match("^%S+%s+%S*$") then
                    return vim.tbl_filter(function(event)
                        return vim.startswith(event, lead)
                    end, { "approve", "comment", "request_changes" })
                end
            end,
        })
    end
end

return M
