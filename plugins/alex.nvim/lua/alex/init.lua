-- Order is important.

if not require("alex.environments").should_setup then
    return
end
if not require("shared.plugin").supports("alex.nvim", "0.13") then
    return
end

require("alex.cwd")
require("alex.options")
require("alex.pack")
require("alex.native")
require("alex.keymaps")
