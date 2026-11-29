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
package.preload["telescope.previewers.utils"] = function()
    return { highlighter = function() end }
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

-- A thread on line 3 of file.txt, with the threads picker opened by the options and telescope's config.
local function pick_threads(opts, config)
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
                        resolved = false,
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
    assert(shown.display == "file.txt:3 reviewer: Why?", vim.inspect(shown))
    assert(shown.filename == "file.txt" and shown.lnum == 3, vim.inspect(shown))
    local opts = picked.opts
    assert(
        opts.prompt_prefix == "> " and opts.previewer == true and opts.layout_strategy == "vertical",
        vim.inspect(opts)
    )
end

-- The file, with the thread under its line like in the code.
function T.the_threads_picker_previews_the_thread_under_its_line()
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
    local id = vim.api.nvim_create_namespace("review_thread_preview")
    local found = vim.api.nvim_buf_get_extmarks(preview_buf, id, 0, -1, { details = true })
    vim.api.nvim_win_close(preview_win, true)
    vim.api.nvim_set_current_win(main)
    finish_threads()
    assert(#lines == 5 and lines[3] == "mod 3", vim.inspect(lines))
    assert(#found == 1 and found[1][2] == 2, vim.inspect(found))
    local text = table.concat(
        vim.tbl_map(function(chunks)
            return table.concat(vim.tbl_map(function(chunk)
                return chunk[1]
            end, chunks))
        end, found[1][4].virt_lines),
        "\n"
    )
    assert(text:find("reviewer", 1, true) and text:find("Why?", 1, true), text)
end

function T.picking_a_thread_steps_into_it()
    local spec, main = pick_threads()
    vim.cmd.enew()
    telescope.selected = spec.finder.entry_maker(spec.finder.results[1])
    replacement.action()
    local view = require("review.forge.state").open_view
    local parent, row = view and view.parent, vim.fn.line(".")
    local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main))
    finish_threads()
    assert(view and parent == main and row == 1, vim.inspect({ parent, main, row }))
    assert(vim.endswith(name, "file.txt"), name)
end

return T
