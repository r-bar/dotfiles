-- Configuration for core treesitter providers

---@class ConfigPkg
local M = {}

---Ensure all available tree-sitter parsers are installed and up-to-date.
---Cleans up orphaned parsers that were dropped from nvim-treesitter's registry.
---@param selected_parsers string[]? list of parser language names to ensure are installed (optional)
---@return nil
function M.ensure_parsers(selected_parsers)
	local timeout = nil
	local selected_parsers = selected_parsers or {}

	-- Filter roc out of the nvim-treesitter-managed list — we supply our own
	-- queries via after/queries/roc/ and use the upstream parser directly.
	-- This avoids the recompile-on-every-startup cycle caused by nvim-treesitter's
	-- bundled revision conflicting with the latest upstream parser.
	local managed_separately = { roc = true }
	local parsers_to_handle = vim.tbl_filter(function(lang)
		return not managed_separately[lang]
	end, selected_parsers)

	-- Also ensure roc is filtered out of the installed list before we check
	-- for orphans, so we don't accidentally uninstall it.
	local ts = require("nvim-treesitter")
	local installed = vim.tbl_filter(function(lang)
		return not managed_separately[lang]
	end, ts.get_installed())

	-- Clean up orphaned parsers (installed but removed from nvim-treesitter registry)
	local installed_set = {}
	for _, lang in ipairs(parsers_to_handle) do
		installed_set[lang] = true
	end
	local orphaned = vim.tbl_filter(function(lang)
		return not installed_set[lang]
	end, installed)
	if #orphaned > 0 then
		vim.notify(
			"Uninstalling tree-sitter parsers dropped from nvim-treesitter: " .. table.concat(orphaned, ", "),
			vim.log.levels.WARN
		)
		local parser_dir = require("nvim-treesitter.config").get_install_dir("parser")
		local query_dir = require("nvim-treesitter.config").get_install_dir("queries")
		for _, lang in ipairs(orphaned) do
			local parser_file = vim.fs.joinpath(parser_dir, lang) .. ".so"
			local query_path = vim.fs.joinpath(query_dir, lang)
			pcall(vim.fn.delete, parser_file)
			pcall(vim.fn.delete, query_path, "rf")
		end
	end

	-- Install missing parsers (excluding roc)
	local to_install = vim.tbl_filter(function(lang)
		return not vim.list_contains(installed, lang)
	end, parsers_to_handle)
	if #to_install > 0 then
		ts.install(to_install):wait(timeout)
	end

	-- Nuke stale bundled roc queries from site/. Our after/queries/roc/
	-- provides the correct queries for the latest upstream parser; the
	-- bundled ones reference old node types like "<-" that no longer
	-- exist and would cause a Query error on open.
	local query_dir = require("nvim-treesitter.config").get_install_dir("queries")
	if query_dir then
		local stale = vim.fs.joinpath(query_dir, "roc")
		if vim.fn.isdirectory(stale) == 1 then
			vim.fn.delete(stale, "rf")
		end
	end

	-- Now handle roc separately via the upstream repo (not nvim-treesitter's
	-- bunded revision). We build and copy the parser binary ourselves to
	-- avoid the ABI 14 vs 15 mismatch (the bunded revision is ABI 14, but
	-- Neovim 0.12 requires ABI 15).
	M.ensure_roc()
end

---Ensure the roc parser binary is present, compiled from the upstream
---source (faldor20/tree-sitter-roc@master).  Does nothing if the binary
---already exists and its ABI matches what Neovim expects.
function M.ensure_roc()
	local parser_dir = require("nvim-treesitter.config").get_install_dir("parser")
	if not parser_dir then
		return
	end

	local parser_path = vim.fs.joinpath(parser_dir, "roc") .. ".so"
	local needs_build = false

	-- Check if the ABI version is sufficient (NVim 0.12 requires ABI 15).
	if vim.fn.filereadable(parser_path) == 1 then
		local ok, lang = pcall(vim.treesitter.language.inspect, "roc")
		if not ok or not lang or (lang.abi_version or 0) < 15 then
			needs_build = true
		end
	else
		needs_build = true
	end

	if not needs_build then
		return
	end

	vim.notify("roc: building parser from upstream (faldor20/tree-sitter-roc@master)", vim.log.levels.INFO)

	-- Clone or update the upstream repo in the NVim cache directory.
	local cache = vim.fn.stdpath("cache")
	local repo_dir = vim.fs.joinpath(cache, "tree-sitter-roc")
	if vim.fn.isdirectory(repo_dir) ~= 1 then
		vim.fn.system({ "git", "clone", "--depth=1", "https://github.com/faldor20/tree-sitter-roc.git", repo_dir })
	else
		vim.fn.system({ "git", "-C", repo_dir, "pull", "--ff-only" })
	end

	-- Compile the parser from source.
	local src_dir = vim.fs.joinpath(repo_dir, "src")
	local cc = vim.fn.executable("cc") == 1 and "cc" or vim.fn.executable("gcc") == 1 and "gcc" or nil
	if not cc then
		vim.notify("roc: no C compiler found, skipping parser build", vim.log.levels.WARN)
		return
	end

	local out_path = vim.fs.joinpath(repo_dir, "parser.so")
	local cmd = {
		cc,
		"-shared",
		"-fPIC",
		"-fvisibility=hidden",
		"-I",
		src_dir,
		"-o",
		out_path,
		vim.fs.joinpath(src_dir, "parser.c"),
		vim.fs.joinpath(src_dir, "scanner.c"),
		"-lstdc++",
	}
	local ret = vim.fn.system(cmd)
	if vim.v.shell_error ~= 0 then
		vim.notify("roc: failed to build parser: " .. (ret or ""), vim.log.levels.ERROR)
		return
	end

	-- Install the compiled parser.
	vim.fn.system({ "cp", out_path, parser_path })
	local head = vim.fn.system({ "git", "-C", repo_dir, "rev-parse", "HEAD" }):gsub("%s+$", "")
	local revfile =
		vim.fs.joinpath(require("nvim-treesitter.config").get_install_dir("parser-info") or cache, "roc.revision")
	local f, err = io.open(revfile, "w")
	if f then
		f:write(head)
		f:close()
	end
end

function M.packages(use)
	use({
		"nvim-treesitter/nvim-treesitter",
		branch = "main",
		run = ":TSUpdate",
		build = ":TSUpdate",
		config = function()
			local ts = require("nvim-treesitter")

			-- • {tier}  `(integer?)` Only return languages of specified {tier}
			-- (`1`: stable, `2`: unstable, `3`: unmaintained, `4`: unsupported)
			-- For the current support list see:
			-- https://raw.githubusercontent.com/nvim-treesitter/nvim-treesitter/refs/heads/main/SUPPORTED_LANGUAGES.md
			local available_parsers = {}
			vim.list_extend(available_parsers, ts.get_available(1)) -- stable
			vim.list_extend(available_parsers, ts.get_available(2)) -- unstable
			vim.list_extend(available_parsers, ts.get_available(3)) -- unmaintained
			M.ensure_parsers(available_parsers)

			-- Build filetype list from all available parsers
			local filetypes = {}
			for _, lang in ipairs(available_parsers) do
				for _, ft in ipairs(vim.treesitter.language.get_filetypes(lang)) do
					table.insert(filetypes, ft)
				end
			end
			local ts_start = function(ev)
				vim.treesitter.start(ev.buf)
			end

			-- WARN: Do not use "*" here - snacks.nvim is buggy and vim.notify triggers FileType events internally causing infinite callback loops
			vim.api.nvim_create_autocmd("FileType", {
				desc = "Start treesitter",
				group = vim.api.nvim_create_augroup("start_treesitter", { clear = true }),
				pattern = filetypes,
				callback = ts_start,
			})
		end,
		dependencies = {
			"https://github.com/pest-parser/tree-sitter-pest.git",
		},
	})
	use({
		"nvim-treesitter/nvim-treesitter-textobjects",
		branch = "main",
		opts = {
			select = {
				-- Automatically jump forward to textobj, similar to targets.vim
				lookahead = true,
				-- You can choose the select mode (default is charwise 'v')
				--
				-- Can also be a function which gets passed a table with the keys
				-- * query_string: eg '@function.inner'
				-- * method: eg 'v' or 'o'
				-- and should return the mode ('v', 'V', or '<c-v>') or a table
				-- mapping query_strings to modes.
				selection_modes = {
					["@parameter.outer"] = "v", -- charwise
					["@function.outer"] = "V", -- linewise
					-- ['@class.outer'] = '<c-v>', -- blockwise
				},
				-- If you set this to `true` (default is `false`) then any textobject is
				-- extended to include preceding or succeeding whitespace. Succeeding
				-- whitespace has priority in order to act similarly to eg the built-in
				-- `ap`.
				--
				-- Can also be a function which gets passed a table with the keys
				-- * query_string: eg '@function.inner'
				-- * selection_mode: eg 'v'
				-- and should return true of false
				include_surrounding_whitespace = false,
			},
		},
	})
end

return M
