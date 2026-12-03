local h = require("tests.helpers")

local T = {}

-- Not installed in CI. Records what the picker asks telescope for.
local telescope = { config = {}, extensions = {} }
local picked, replacement

package.preload["telescope"] = function()
    return {
        register_extension = function(extension)
            return extension
        end,
        load_extension = function(name)
            if not telescope.extensions[name] then
                local extension = require("telescope._extensions." .. name)
                extension.setup(telescope.config[name])
                telescope.extensions[name] = extension.exports
            end
            return telescope.extensions[name]
        end,
    }
end
package.preload["telescope.make_entry"] = function()
    return {
        gen_from_file = function()
            return function(path)
                return {
                    value = path,
                    display = function()
                        return "icon " .. path, { { { 0, 4 }, "Icon" } }
                    end,
                }
            end
        end,
    }
end
package.preload["telescope.finders"] = function()
    return {
        new_table = function(finder)
            return finder
        end,
    }
end
package.preload["telescope.config"] = function()
    return {
        values = {
            file_sorter = function() end,
            generic_sorter = function() end,
        },
    }
end
package.preload["telescope.previewers"] = function()
    return {
        new_buffer_previewer = function(previewer)
            return previewer
        end,
    }
end
package.preload["telescope.pickers"] = function()
    return {
        new = function(opts, spec)
            return {
                find = function()
                    picked = { opts = opts, spec = spec }
                    spec.attach_mappings(0)
                end,
            }
        end,
    }
end
package.preload["telescope.actions"] = function()
    return {
        select_default = {
            replace_if = function(_, condition, action)
                replacement = { condition = condition, action = action }
            end,
            replace = function(_, action)
                replacement = { action = action }
            end,
        },
        close = function() end,
    }
end
package.preload["telescope.actions.state"] = function()
    return {
        get_selected_entry = function()
            return telescope.selected
        end,
    }
end

-- file.txt deleted and other.txt added, with the picker opened. Returns its spec and the main window.
local function pick(opts)
    h.repo(h.lines(5), h.lines(5))
    h.commit({ ["other.txt"] = { "a" } })
    h.git("rm", "-q", "file.txt")
    h.git("commit", "-qm", "delete")
    local main = h.review()
    telescope.config.review = { prompt_prefix = "> " }
    telescope.extensions = {}
    require("review").files(opts)
    return picked.spec, main
end

local function entry(spec, path)
    return spec.finder.entry_maker(path)
end

function T.the_picker_lists_the_changed_files()
    local spec = pick({ layout_strategy = "vertical" })
    require("review").stop()
    local results = vim.deepcopy(spec.finder.results)
    table.sort(results)
    assert(vim.deep_equal(results, { "file.txt", "other.txt" }), vim.inspect(results))
    -- Telescope's config for the extension, under the options given.
    assert(
        picked.opts.prompt_prefix == "> " and picked.opts.layout_strategy == "vertical",
        vim.inspect(picked.opts)
    )
end

function T.deleted_files_are_struck_through_in_the_picker()
    local spec = pick()
    local text, highlights = entry(spec, "file.txt"):display()
    local _, other_highlights = entry(spec, "other.txt"):display()
    require("review").stop()
    assert(
        vim.deep_equal(highlights[2], { { 4, #text }, "ReviewPanelDeleted" }),
        vim.inspect(highlights)
    )
    assert(#other_highlights == 1, vim.inspect(other_highlights))
end

function T.picking_a_deleted_file_opens_it_as_deleted()
    local spec, main = pick()
    telescope.selected = entry(spec, "file.txt")
    local replaced = replacement.condition()
    -- Telescope focuses the window it was opened from first.
    vim.api.nvim_set_current_win(main)
    replacement.action()
    local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main))
    telescope.selected = entry(spec, "other.txt")
    local other_replaced = replacement.condition()
    require("review").stop()
    assert(replaced and not other_replaced, vim.inspect({ replaced, other_replaced }))
    assert(name == "review://file.txt", name)
end

-- Threads

-- A thread on line 3 of file.txt, resolved or not, with the threads picker opened by the options and telescope's
-- config.
local function pick_threads(opts, config, resolved)
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local head = vim.trim(h.git("rev-parse", "HEAD"))
    local git_dir = vim.trim(h.git("rev-parse", "--absolute-git-dir"))
    require("review.forge.integrations.mock").write(git_dir .. "/review/mock-forge.json", {
        requests = {
            {
                id = 1,
                branch = "branch",
                threads = {
                    {
                        id = 1,
                        path = "file.txt",
                        line = 3,
                        commit = head,
                        resolved = resolved or false,
                        comments = { { author = "reviewer", body = "Why?\nSecond line" } },
                    },
                },
            },
        },
    })
    local options = require("review.config").options.forge
    options.enabled, options.mock_delay = true, 0
    local main = h.review("file.txt")
    vim.wait(1000, function()
        return #require("review.forge").threads > 0
    end)
    vim.api.nvim_set_current_win(main)
    telescope.config.review = config
    telescope.extensions = {}
    picked = {}
    require("review").pick_threads(opts)
    return picked.spec, main
end

local function finish_threads()
    require("review").stop()
    require("review.config").options.forge.enabled = false
end

-- With the threads' own options over the extension's.
function T.the_threads_picker_lists_threads_at_their_lines()
    local spec = pick_threads(
        { layout_strategy = "vertical" },
        { prompt_prefix = "> ", previewer = false, threads = { previewer = true } }
    )
    local shown = spec.finder.entry_maker(spec.finder.results[1])
    finish_threads()
    assert(shown.display == "file.txt:3 mod 3", vim.inspect(shown))
    assert(shown.ordinal:find("reviewer: Why?", 1, true), vim.inspect(shown))
    assert(shown.filename == "file.txt" and shown.lnum == 3, vim.inspect(shown))
    local opts = picked.opts
    assert(
        opts.prompt_prefix == "> " and opts.previewer == true and opts.layout_strategy == "vertical",
        vim.inspect(opts)
    )
end

-- Like under their lines, resolved threads are found only when shown.
function T.the_threads_picker_lists_resolved_threads_when_shown()
    local options = require("review.config").options.forge
    local listed = {}
    for _, show_resolved in ipairs({ false, true }) do
        options.show_resolved = show_resolved
        local notify = vim.notify
        vim.notify = function() end
        local spec = pick_threads(nil, nil, true)
        vim.notify = notify
        table.insert(listed, spec and #spec.finder.results or 0)
        finish_threads()
    end
    options.show_resolved = false
    assert(vim.deep_equal(listed, { 0, 1 }), vim.inspect(listed))
end

-- Only the thread, like under its line in the code.
function T.the_threads_picker_previews_the_thread()
    local spec, main = pick_threads()
    local preview_buf = vim.api.nvim_create_buf(false, true)
    local preview_win = vim.api.nvim_open_win(preview_buf, false, {
        relative = "editor",
        row = 0,
        col = 0,
        width = 80,
        height = 20,
    })
    local shown = spec.finder.entry_maker(spec.finder.results[1])
    spec.previewer.define_preview({ state = { bufnr = preview_buf, winid = preview_win } }, shown)
    local lines = vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false)
    local preview_namespace = vim.api.nvim_get_hl_ns({ winid = preview_win })
    local text_hl = vim.api.nvim_get_hl(preview_namespace, { name = "ReviewThreadText" })
    local placeholder_hl =
        vim.api.nvim_get_hl(preview_namespace, { name = "ReviewThreadPlaceholder" })
    local id = vim.api.nvim_create_namespace("review_thread_preview")
    local highlights = vim.api.nvim_buf_get_extmarks(preview_buf, id, 0, -1, {})
    vim.api.nvim_win_close(preview_win, true)
    vim.api.nvim_set_current_win(main)
    finish_threads()
    local text = table.concat(lines, "\n")
    assert(text:find("reviewer", 1, true) and text:find("Second line", 1, true), text)
    assert(not text:find("mod 3", 1, true) and #highlights > 0, text)
    -- No reply section, and no rail at the sides.
    assert(not text:find("Reply", 1, true), text)
    local rail = require("review.config").options.forge.rail
    assert(not text:find(rail.left, 1, true) and not text:find(rail.right, 1, true), text)
    -- Across the preview, on the code's background.
    for _, line in ipairs(lines) do
        assert(vim.fn.strdisplaywidth(line) == 80, vim.inspect(lines))
    end
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    assert(
        preview_namespace > 0 and text_hl.bg == normal.bg and placeholder_hl.bg == normal.bg,
        vim.inspect({ preview_namespace, text_hl, placeholder_hl })
    )
end

-- Without line numbers a config turns on once the previewer loaded, like after telescope's event.
function T.the_thread_preview_turns_off_line_numbers_turned_on_after_it()
    local spec, main = pick_threads()
    local preview_buf = vim.api.nvim_create_buf(false, true)
    local preview_win = vim.api.nvim_open_win(preview_buf, false, {
        relative = "editor",
        row = 0,
        col = 0,
        width = 80,
        height = 20,
    })
    local shown = spec.finder.entry_maker(spec.finder.results[1])
    spec.previewer.define_preview({ state = { bufnr = preview_buf, winid = preview_win } }, shown)
    vim.wo[preview_win].number = true
    vim.api.nvim_exec_autocmds("User", { pattern = "TelescopePreviewerLoaded" })
    local textoff = vim.fn.getwininfo(preview_win)[1].textoff
    local text_width = 80 - textoff
    local widths = vim.tbl_map(function(line)
        return vim.fn.strdisplaywidth(line)
    end, vim.api.nvim_buf_get_lines(preview_buf, 0, -1, false))
    vim.api.nvim_win_close(preview_win, true)
    vim.api.nvim_set_current_win(main)
    finish_threads()
    assert(textoff == 0, textoff)
    for _, width in ipairs(widths) do
        assert(width == text_width, vim.inspect({ widths, text_width }))
    end
end

function T.picking_a_thread_steps_into_it()
    local spec, main = pick_threads()
    vim.cmd.enew()
    telescope.selected = spec.finder.entry_maker(spec.finder.results[1])
    replacement.action()
    local open = require("review.forge.state").open_thread
    local parent, row = open and open.parent, vim.fn.line(".")
    local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main))
    finish_threads()
    assert(open and parent == main and row == 1, vim.inspect({ parent, main, row }))
    assert(vim.endswith(name, "file.txt"), name)
end

return T
