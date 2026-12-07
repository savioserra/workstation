local M = {}

local function lazy_operation(operation)
	local handler = assert(require("lazy")[operation], "unknown lazy operation: " .. operation)
	handler({ wait = true, show = false })
end

-- an empty revision (a forced refresh) for every installed language (a
-- parser or its queries) without one: the updater aborts on a missing
-- revision, and LazyVim's startup install races it
local function mark_unrevisioned(config)
	local info_dir = config.get_install_dir("parser-info")
	vim.fn.mkdir(info_dir, "p")
	for _, language in ipairs(config.get_installed()) do
		local revision = vim.fs.joinpath(info_dir, language .. ".revision")
		if vim.fn.filereadable(revision) == 0 then
			vim.fn.writefile({}, revision)
		end
	end
end

local operations = {
	["lazy-restore"] = function()
		lazy_operation("restore")
	end,
	mason = function()
		require("mason-lock").restore_from_lockfile()
	end,
	treesitter = function()
		local config = require("nvim-treesitter.config")
		local plugin = assert(require("lazy.core.config").plugins["nvim-treesitter"])
		local opts = require("lazy.core.plugin").values(plugin, "opts", false)
		local treesitter = require("nvim-treesitter")
		mark_unrevisioned(config)
		local installed = treesitter.install(opts.ensure_installed or {}, { summary = true }):wait(300000)
		assert(installed, "Tree-sitter parser install failed")
		mark_unrevisioned(config)
		local updated = treesitter.update(nil, { summary = true }):wait(300000)
		assert(updated, "Tree-sitter parser update failed")
	end,
}

function M.run(operation)
	local handler = assert(operations[operation], "unknown sync operation: " .. tostring(operation))
	handler()
end

return M
