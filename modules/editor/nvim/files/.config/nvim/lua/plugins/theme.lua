-- Starlight via oasis.nvim — upstream switches dark/light on
-- vim.o.background; the editor's canvas follows the workstation theme pick
-- (~/.local/state/workstation/theme/current/tokens.json), live through a
-- directory watch on the pick.
-- The upstream port, not a scheme generated from the workstation themes:
-- the theme roles drive the terminal surfaces and the editor's canvas,
-- editor syntax rides oasis's full palette, the pick chooses the appearance
-- and the canvas colors.
local pick_dir = vim.fn.expand("~/.local/state/workstation/theme")
local tokens = pick_dir .. "/current/tokens.json"

local function read_tokens()
	local fd = io.open(tokens, "r")
	if not fd then
		return nil
	end
	local ok, data = pcall(vim.json.decode, fd:read("*a"))
	fd:close()
	if ok and type(data) == "table" then
		return data
	end
	return nil
end

local function appearance(data)
	if data and (data.appearance == "dark" or data.appearance == "light") then
		return data.appearance
	end
	return nil
end

-- the pick's canvas over the scheme's: the editor area reads as the theme's
-- background, not oasis's
local function paint(data)
	local p = data and data.palette
	if type(p) ~= "table" or type(p.bg) ~= "string" then
		return
	end
	local fg = type(p.text) == "string" and p.text or nil
	for _, group in ipairs({ "Normal", "NormalNC", "NormalFloat", "MsgArea" }) do
		vim.api.nvim_set_hl(0, group, { bg = p.bg, fg = fg })
	end
	for _, group in ipairs({ "SignColumn", "EndOfBuffer", "FoldColumn" }) do
		vim.api.nvim_set_hl(0, group, { bg = p.bg })
	end
end

local function follow()
	local data = read_tokens()
	local want = appearance(data)
	if want and vim.o.background ~= want then
		vim.o.background = want
	end
	paint(data)
end

local function watch()
	if vim.fn.isdirectory(pick_dir) == 0 then
		return
	end
	local handle = vim.uv.new_fs_event()
	if handle then
		handle:start(pick_dir, {}, vim.schedule_wrap(follow))
	end
end

local specs = {
	{
		"uhs-robert/oasis.nvim",
		lazy = false,
		priority = 1000,
		config = function()
			-- `style` is the setup contract key (README configuration block);
			-- `light_intensity` 3 is already the upstream default.
			require("oasis").setup({ style = "starlight" })
			follow()
			vim.cmd.colorscheme("oasis-starlight")
			-- a scheme change resets the canvas: re-apply the pick's colors
			vim.api.nvim_create_autocmd("ColorScheme", {
				callback = function()
					paint(read_tokens())
				end,
			})
			paint(read_tokens())
			watch()
		end,
	},

	{
		"LazyVim/LazyVim",
		opts = {
			colorscheme = "oasis-starlight",
		},
	},
}

return specs
