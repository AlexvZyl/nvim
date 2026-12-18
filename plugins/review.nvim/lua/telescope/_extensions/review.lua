-- `:Telescope review` picks a changed file, `:Telescope review threads` a thread. Configured with
-- `extensions.review` in telescope's setup, and the threads picker with its `threads` too.
local session = require("review.session")

-- Set by telescope's setup.
local defaults, thread_defaults = {}, {}

-- Strikes through deleted files' paths.
local function struck_through(opts)
    local make_entry = require("telescope.make_entry").gen_from_file(opts)
    return function(path)
        local entry = make_entry(path)
        local file = session.by_repo_path[session.cwd_prefix .. path]
        if file and file.is_deleted then
            local default_display = entry.display
            entry.display = function(this_entry)
                local text, highlights = default_display(this_entry)
                highlights = highlights or {}
                local path_start = opts.disable_devicons and 0
                    or (highlights[1] and highlights[1][1][2] or 0)
                table.insert(highlights, { { path_start, #text }, "ReviewPanelDeleted" })
                return text, highlights
            end
        end
        return entry
    end
end

local function pick(opts)
    opts = vim.tbl_deep_extend("force", defaults, opts or {})
    local telescope_config = require("telescope.config").values
    require("telescope.pickers")
        .new(opts, {
            prompt_title = "Review files",
            finder = require("telescope.finders").new_table({
                results = vim.tbl_map(function(file)
                    return file.path
                end, session.files),
                entry_maker = struck_through(opts),
            }),
            sorter = telescope_config.file_sorter(opts),
            attach_mappings = function(prompt_buf)
                local actions = require("telescope.actions")
                local action_state = require("telescope.actions.state")
                local function selected_is_deleted()
                    local entry = action_state.get_selected_entry()
                    local file = entry and session.by_repo_path[session.cwd_prefix .. entry.value]
                    return file and file.is_deleted
                end
                actions.select_default:replace_if(selected_is_deleted, function()
                    local path = action_state.get_selected_entry().value
                    actions.close(prompt_buf)
                    vim.api.nvim_win_set_buf(
                        0,
                        require("review.ui.deleted").open(session.cwd_prefix .. path)
                    )
                end)
                return true
            end,
        })
        :find()
end

-- Steps into the thread picked, with its line in the preview.
local function pick_threads(opts)
    opts = vim.tbl_deep_extend("force", thread_defaults, opts or {})
    local forge = require("review.forge")
    -- Resolved threads when asked for, or when they show under their lines too.
    local show_resolved = opts.show_resolved or require("review.config").options.forge.show_resolved
    local located = vim.tbl_filter(function(found)
        return show_resolved or not found.thread.resolved
    end, forge.located())
    if #located == 0 then
        return vim.notify(forge.missing_reason or "No threads", vim.log.levels.WARN)
    end
    local telescope_config = require("telescope.config").values
    require("telescope.pickers")
        .new(opts, {
            prompt_title = "Review threads",
            finder = require("telescope.finders").new_table({
                results = located,
                entry_maker = function(found)
                    -- The code shown, and the comments searched too.
                    local text = ("%s:%d %s"):format(found.path, found.line, vim.trim(found.code))
                    return {
                        value = found,
                        display = text,
                        ordinal = text .. " " .. found.label,
                        filename = found.path,
                        lnum = found.line,
                    }
                end,
            }),
            sorter = telescope_config.generic_sorter(opts),
            -- The thread, like under its line in the code.
            previewer = require("telescope.previewers").new_buffer_previewer({
                title = "Thread",
                define_preview = function(self, entry)
                    local marks = require("review.ui.threads.marks")
                    local state = self.state
                    local function draw()
                        if vim.api.nvim_win_is_valid(state.winid) then
                            marks.preview(state.bufnr, state.winid, entry.value)
                        end
                    end
                    draw()
                    -- Again after telescope's loaded event, as configs can turn on line numbers then.
                    vim.api.nvim_create_autocmd("User", {
                        pattern = "TelescopePreviewerLoaded",
                        once = true,
                        callback = draw,
                    })
                end,
            }),
            attach_mappings = function(prompt_buf)
                local actions = require("telescope.actions")
                actions.select_default:replace(function()
                    -- None when the prompt matches none.
                    local entry = require("telescope.actions.state").get_selected_entry()
                    if entry then
                        actions.close(prompt_buf)
                        forge.open(entry.value)
                    end
                end)
                return true
            end,
        })
        :find()
end

return require("telescope").register_extension({
    setup = function(opts)
        defaults = vim.deepcopy(opts or {})
        defaults.threads = nil
        thread_defaults = vim.tbl_deep_extend("force", defaults, (opts or {}).threads or {})
    end,
    exports = {
        -- Warns when no review is running.
        review = function(opts)
            require("review").files(opts)
        end,
        threads = function(opts)
            require("review").pick_threads(opts)
        end,
        pick = pick,
        pick_threads = pick_threads,
    },
})
