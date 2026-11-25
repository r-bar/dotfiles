-- Integration with git

---@type ConfigPkg
local M = {}

local helpers = require("rbar/helpers")

function M.packages(use)
	use({
		"https://github.com/tpope/vim-fugitive.git",
		cmd = {
			"G",
			"GBrowse",
			"GDelete",
			"GMove",
			"GRemove",
			"GRename",
			"GUnlink",
			"Gbrowse",
			"GcLog",
			"Gcd",
			"Gclog",
			"Gdelete",
			"Gdiffsplit",
			"Gdrop",
			"Ge",
			"Gedit",
			"Ggrep",
			"Ghdiffsplit",
			"Git",
			"Gitsigns",
			"GlLog",
			"Glcd",
			"Glgrep",
			"Gllog",
			"Gmove",
			"Gpedit",
			"Gr",
			"Gread",
			"Gremove",
			"Grename",
			"Gsplit",
			"Gtabedit",
			"Gvdiffsplit",
			"Gvsplit",
			"Gw",
			"Gwq",
			"Gwrite",
		},
		dependencies = { "tpope/vim-rhubarb" },
	})

	use({
		"lewis6991/gitsigns.nvim",
		opts = {
			-- on_attach = M.on_attach,
			-- Configuration options
			signs = {
				add = { text = "┃" },
				change = { text = "┃" },
				delete = { text = "_" },
				topdelete = { text = "‾" },
				changedelete = { text = "~" },
				untracked = { text = "┆" },
			},
			signcolumn = true, -- Toggle with `:Gitsigns toggle_signs`
			numhl = false, -- Toggle with `:Gitsigns toggle_numhl`
			linehl = false, -- Toggle with `:Gitsigns toggle_linehl`
			word_diff = false, -- Toggle with `:Gitsigns toggle_word_diff`
			watch_gitdir = {
				follow_files = true,
			},
			auto_attach = true,
			attach_to_untracked = false,
			current_line_blame = false, -- Toggle with `:Gitsigns toggle_current_line_blame`
			current_line_blame_opts = {
				virt_text = true,
				virt_text_pos = "eol", -- 'eol' | 'overlay' | 'right_align'
				delay = 1000,
				ignore_whitespace = false,
				virt_text_priority = 100,
				use_focus = true,
			},
			current_line_blame_formatter = "<author>, <author_time:%R> - <summary>",
			sign_priority = 6,
			update_debounce = 100,
			status_formatter = nil, -- Use default
			max_file_length = 40000, -- Disable if file is longer than this (in lines)
			preview_config = {
				-- Options passed to nvim_open_win
				border = "single",
				style = "minimal",
				relative = "cursor",
				row = 0,
				col = 1,
			},
		},
		config = function()
			local gitsigns = require("gitsigns")

			--local function map(mode, l, r, opts)
			--  opts = opts or {}
			--  opts.buffer = bufnr
			--  vim.keymap.set(mode, l, r, opts)
			--end

			local map = vim.keymap.set

			-- Navigation
			map("n", "]c", function()
				if vim.wo.diff then
					vim.cmd.normal({ "]c", bang = true })
				else
					gitsigns.nav_hunk("next")
				end
			end)

			map("n", "[c", function()
				if vim.wo.diff then
					vim.cmd.normal({ "[c", bang = true })
				else
					gitsigns.nav_hunk("prev")
				end
			end)

			-- Actions
			map("n", "<leader>hs", gitsigns.stage_hunk, { desc = "GitSigns: stage hunk" })
			map("n", "<leader>hr", gitsigns.reset_hunk, { desc = "GitSigns: reset hunk" })
			map("v", "<leader>hs", function()
				gitsigns.stage_hunk({ vim.fn.line("."), vim.fn.line("v") })
			end, { desc = "GitSigns: stage hunk" })
			map("v", "<leader>hr", function()
				gitsigns.reset_hunk({ vim.fn.line("."), vim.fn.line("v") })
			end, { desc = "GitSigns: reset hunk" })
			map("n", "<leader>hS", gitsigns.stage_buffer, { desc = "GitSigns: stage buffer" })
			map("n", "<leader>hR", gitsigns.reset_buffer, { desc = "GitSigns: reset buffer" })
			map("n", "<leader>hp", gitsigns.preview_hunk, { desc = "GitSigns: preview hunk" })
			map("n", "<leader>hb", function()
				gitsigns.blame_line({ full = true })
			end, { desc = "GitSigns: show line blame" })
			map("n", "<leader>hb", gitsigns.toggle_current_line_blame, { desc = "GisSigns: toggle line blame" })
			map(
				"n",
				"<leader>hd",
				gitsigns.diffthis,
				{ desc = "GitSigns: perform a vimdiff on this file against the index" }
			)
			map("n", "<leader>hD", function()
				gitsigns.diffthis("~")
			end, { desc = "GitSigns: perform a vimdiff on this file against the last commit" })

			-- Text object
			map({ "o", "x" }, "ih", ":<C-U>Gitsigns select_hunk<CR>")
		end,
	})
end

function M.config()
	-- :GitLink copies a commit-pinned forge URL (GitHub, GitLab, Gitea,
	-- Bitbucket) for the current line or visual range to the clipboard.
	-- :GitLink! opens it in the browser instead. GitHub users can also use
	-- fugitive + rhubarb's :.GBrowse! which does the same for GitHub only.
	vim.api.nvim_create_user_command("GitLink", function(args)
		local url, err, warn = helpers.git_permalink(0, args.line1, args.line2)
		if not url then
			vim.notify("GitLink: " .. err, vim.log.levels.ERROR)
			return
		end
		if warn then
			vim.notify("GitLink: " .. warn, vim.log.levels.WARN)
		end
		if args.bang then
			vim.ui.open(url)
		else
			vim.fn.setreg("+", url)
			vim.fn.setreg('"', url)
			vim.notify("Copied " .. url)
		end
	end, { range = true, bang = true, desc = "Copy (or with ! open) a forge permalink to the current line(s)" })
	vim.keymap.set(
		{ "n", "x" },
		"<leader>hy",
		":GitLink<CR>",
		{ silent = true, desc = "Git: yank forge link to line(s)" }
	)
	vim.keymap.set(
		{ "n", "x" },
		"<leader>hY",
		":GitLink!<CR>",
		{ silent = true, desc = "Git: open forge link to line(s)" }
	)

	-- when a diff window (from gitsigns diffthis, Gdiffsplit, etc.) is closed
	-- with a plain :q, its sibling is left with diff/scrollbind/cursorbind
	-- still set, which then leaks into any future splits of that window. Once
	-- only one diff window remains in the tab, clear those options on it.
	vim.api.nvim_create_autocmd("WinClosed", {
		group = vim.api.nvim_create_augroup("rbar_diffoff", { clear = true }),
		callback = function()
			vim.schedule(function()
				local diff_wins = vim.tbl_filter(function(win)
					return vim.api.nvim_win_is_valid(win) and vim.wo[win].diff
				end, vim.api.nvim_tabpage_list_wins(0))
				if #diff_wins == 1 then
					vim.wo[diff_wins[1]].diff = false
					vim.wo[diff_wins[1]].scrollbind = false
					vim.wo[diff_wins[1]].cursorbind = false
				end
			end)
		end,
	})
end

return M
