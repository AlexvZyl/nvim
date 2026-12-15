local M = {}

-- Processes started inside M.await's function, to wait for.
local awaited

-- Starts git and returns a function that waits for it, giving the parsed output, or nil and git's reason.
local function spawn(args, parse)
    local started = { callbacks = {} }
    local process = vim.system(
        { "git", "-C", vim.fn.getcwd(), unpack(args) },
        { text = true },
        function()
            started.exited = true
            for _, callback in ipairs(started.callbacks) do
                callback()
            end
        end
    )
    started.process = process
    if awaited then
        table.insert(awaited, started)
    end
    return function()
        local result = process:wait()
        if result.code == 0 then
            return parse(result.stdout)
        end
        local reason = (result.stderr or ""):match("^fatal: ([^\n]+)")
            or (result.stderr or ""):match("^[^\n]+")
        return nil, reason and (reason:gsub("^%l", string.upper))
    end
end

-- Async: calls fn, then waits for the git it started without blocking, and returns what fn
-- did. Closing the task stops that git.
function M.await(fn)
    awaited = {}
    local ok, result = pcall(fn)
    local started_by_fn = awaited
    awaited = nil
    assert(ok, result)
    for _, started in ipairs(started_by_fn) do
        if not started.exited then
            vim.async.await(function(callback)
                table.insert(started.callbacks, callback)
                return started.process
            end)
        end
    end
    -- Out of the exit callback, where the editor cannot be changed.
    vim.async.await(vim.schedule)
    return result
end

function M.run(...)
    return spawn({ ... }, function(output)
        return output
    end)()
end

-- Nil when HEAD and the ref share no history.
function M.merge_base(ref)
    return spawn({ "merge-base", "HEAD", ref }, vim.trim)
end

-- HEAD, its branch, the cwd's repo path and the git dir. Nil outside a repo.
function M.repo_info()
    return spawn(
        { "rev-parse", "HEAD", "--abbrev-ref", "HEAD", "--show-prefix", "--absolute-git-dir" },
        function(output)
            return unpack(vim.split(output, "\n"))
        end
    )
end

-- Branches, remote branches and tags.
function M.refs()
    local refs = M.run(
        "for-each-ref",
        "--format=%(refname:short)",
        "refs/heads",
        "refs/remotes",
        "refs/tags"
    ) or ""
    return vim.split(refs, "\n", { trimempty = true })
end

-- Reading objects

-- ObjectReader is a git cat-file --batch kept running, as starting git takes longer than reading a file.
---@class ObjectReader
---@field cwd string The repo is found from it
---@field process table? From vim.system, nil when git did not start
---@field chunks string[] Output not yet parsed
---@field received integer Bytes in chunks
---@field exited boolean
---@field reading boolean While a read waits, which runs callbacks that may read too
local ObjectReader = {}
ObjectReader.__index = ObjectReader

function ObjectReader.new(cwd)
    local self = setmetatable(
        { cwd = cwd, chunks = {}, received = 0, exited = false, reading = false },
        ObjectReader
    )
    local ok, process = pcall(vim.system, { "git", "-C", cwd, "cat-file", "--batch" }, {
        stdin = true,
        stdout = function(_, data)
            if data then
                self.chunks[#self.chunks + 1] = data
                self.received = self.received + #data
            end
        end,
    }, function()
        self.exited = true
    end)
    self.process, self.exited = ok and process or nil, not ok
    return self
end

-- Contents of each object, nil where missing. Nil when git exited or did not answer.
function ObjectReader:read(objects)
    if self.exited then
        return nil
    end
    self.process:write(table.concat(objects))
    -- Each answer is a header with type and size, then the contents. Missing objects have only the header.
    -- Rest is output not yet parsed, and needed how long it must get to parse the next answer.
    local contents, rest, answered, needed = {}, "", 0, 1
    local function parse()
        if #rest + self.received < needed then
            return self.exited
        end
        rest = rest .. table.concat(self.chunks)
        self.chunks, self.received = {}, 0
        local position = 1
        while answered < #objects do
            local header_end = rest:find("\n", position, true)
            if not header_end then
                needed = #rest - position + 2
                break
            end
            local object_type, size = rest:sub(position, header_end - 1):match(" (%a+) (%d+)$")
            local answer_end = size and header_end + size + 1 or header_end
            if answer_end > #rest then
                needed = answer_end - position + 1
                break
            end
            answered = answered + 1
            -- Without carriage returns, like the buffer.
            contents[answered] = object_type == "blob"
                    and (rest:sub(header_end + 1, answer_end - 1):gsub("\r\n", "\n"))
                or nil
            position = answer_end + 1
        end
        rest = rest:sub(position)
        return answered == #objects or self.exited
    end
    self.reading = true
    local done = vim.wait(10000, parse, 1)
    self.reading = false
    if not done or answered < #objects then
        self:close()
        return nil
    end
    return contents
end

function ObjectReader:close()
    if not self.exited then
        self.exited = true
        self.process:kill("sigterm")
    end
end

-- The review's reader, started on first use.
local reader

function M.close_reader()
    if reader then
        reader:close()
        reader = nil
    end
end

-- Started again when git exited or the cwd changed.
local function read_objects(objects)
    local cwd = vim.fn.getcwd()
    -- Its answers would mix with the waiting read's.
    if reader and reader.reading then
        local nested = ObjectReader.new(cwd)
        local contents = nested:read(objects)
        nested:close()
        return contents or {}
    end
    for _ = 1, 2 do
        if not reader or reader.exited or reader.cwd ~= cwd then
            M.close_reader()
            reader = ObjectReader.new(cwd)
        end
        local contents = reader:read(objects)
        if contents then
            return contents
        end
    end
    return {}
end

-- Contents by path, then revision, nil where missing. A revision can be a function of the cwd path returning an
-- object, like a blob hash.
function M.show_each(paths, revisions)
    local objects, object_index = {}, {}
    for i, path in ipairs(paths) do
        local cwd_path = vim.fn.fnamemodify(path, ":.")
        object_index[i] = {}
        for j, revision in ipairs(revisions) do
            local object = type(revision) == "function" and revision(cwd_path)
                or type(revision) == "string" and revision .. ":./" .. cwd_path
            if object then
                table.insert(objects, object .. "\n")
                object_index[i][j] = #objects
            end
        end
    end
    local contents = #objects > 0 and read_objects(objects) or {}
    local by_path = {}
    for i = 1, #paths do
        by_path[i] = {}
        for j, index in pairs(object_index[i]) do
            by_path[i][j] = contents[index]
        end
    end
    return by_path
end

function M.show(path, ...)
    return unpack(M.show_each({ path }, { ... })[1], 1, select("#", ...))
end

local function numstat(output)
    local files = {}
    for added, removed, path in output:gmatch("(%S+)\t(%S+)\t([^%z]+)%z") do
        -- Binary files count as "-".
        table.insert(
            files,
            { path = path, lines_added = tonumber(added), lines_removed = tonumber(removed) }
        )
    end
    return files
end

-- Every line added, like git counts a new file. Counts are nil for binary files.
local function untracked_file(path)
    local handle = io.open(path, "rb")
    local data = handle and handle:read("*a") or ""
    if handle then
        handle:close()
    end
    if data:find("\0", 1, true) then
        return { path = path, untracked = true }
    end
    local _, newlines = data:gsub("\n", "")
    local unterminated = data ~= "" and data:sub(-1) ~= "\n"
    return {
        path = path,
        lines_added = newlines + (unterminated and 1 or 0),
        lines_removed = 0,
        untracked = true,
    }
end

-- Changed since the merge base, committed or not, and untracked files that are not ignored, under the cwd.
function M.changed_files(ref)
    local wait_for_diff = spawn(
        { "diff", "--merge-base", ref, "--numstat", "--relative", "-z", "--no-renames" },
        numstat
    )
    local wait_for_untracked = spawn(
        { "ls-files", "--others", "--exclude-standard", "-z" },
        function(output)
            return vim.split(output, "\0", { trimempty = true })
        end
    )
    return function()
        local files, reason = wait_for_diff()
        local untracked = wait_for_untracked()
        if not files then
            return nil, reason
        end
        for _, path in ipairs(untracked or {}) do
            -- A repo inside is listed as its directory.
            if path:sub(-1) ~= "/" then
                table.insert(files, untracked_file(path))
            end
        end
        return files
    end
end

-- Waits for the HEAD blob hash of each file, by repo path, then caches them.
function M.head_hashes(paths)
    local hashes
    -- Without paths, the whole tree.
    local wait_for_tree = #paths > 0
        and spawn(
            { "ls-tree", "-r", "-z", "--full-name", "HEAD", "--", unpack(paths) },
            function(tree)
                return tree
            end
        )
    return function()
        if not hashes then
            hashes = {}
            for hash, repo_path in
                (wait_for_tree and wait_for_tree() or ""):gmatch("%S+ blob (%S+)\t([^%z]+)%z")
            do
                hashes[repo_path] = hash
            end
        end
        return hashes
    end
end

-- Waits for the blob hash of each file on disk, by repo path, like git would commit it, hashed on the first call,
-- then caches them. Not links, which git stores as their target. With write, git keeps the blobs, to read back.
function M.content_hashes(paths, prefix, write)
    local hashes
    return function()
        if hashes then
            return hashes
        end
        hashes = {}
        local files = vim.tbl_filter(function(path)
            local stat = vim.uv.fs_lstat(path)
            return stat and stat.type == "file"
        end, paths)
        if #files == 0 then
            return hashes
        end
        local args = write and { "hash-object", "-w", "--", unpack(files) }
            or { "hash-object", "--", unpack(files) }
        local output = spawn(args, function(output)
            return vim.split(output, "\n", { trimempty = true })
        end)()
        for i, hash in ipairs(output or {}) do
            hashes[prefix .. files[i]] = hash
        end
        return hashes
    end
end

-- Watching HEAD

local timer, watcher, on_change

-- Debounced, as a rebase moves HEAD for every commit.
function M.schedule_change()
    if timer then
        timer:stop()
        timer:start(200, 0, vim.schedule_wrap(on_change))
    end
end

-- Calls back when HEAD moves, which git appends to the HEAD reflog for.
function M.watch(git_dir, callback)
    on_change = callback
    timer = vim.uv.new_timer()
    watcher = vim.uv.new_fs_event()
    local reflog_path = git_dir .. "/logs/HEAD"
    local function start()
        watcher:start(reflog_path, {}, function(watch_error)
            if watch_error then
                return
            end
            -- Git may have replaced the file.
            watcher:stop()
            start()
            M.schedule_change()
        end)
    end
    start()
end

function M.unwatch()
    for _, handle in ipairs({ timer, watcher }) do
        if not handle:is_closing() then
            handle:close()
        end
    end
    timer, watcher = nil, nil
end

return M
