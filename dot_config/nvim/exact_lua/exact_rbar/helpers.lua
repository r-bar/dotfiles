local M = {}

---@return nil
function M.close_floats()
	for _, win in ipairs(vim.api.nvim_list_wins()) do
		if vim.api.nvim_win_get_config(win).relative == "win" then
			vim.api.nvim_win_close(win, false)
		end
	end
end

---@return string
function M.generate_uuid()
	math.randomseed(os.time())
	local random = math.random
	local template = "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"
	local uuid = template:gsub("[xy]", function(c)
		local v = (c == "x") and random(0x0, 0xf) or random(0x8, 0xb)
		return string.format("%x", v)
	end)
	return uuid
end

--[[ Generate a uuid and place it at current cursor position --]]
---@return nil
function M.insert_uuid()
	-- Get row and column cursor,
	-- use unpack because it's a tuple.
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	local uuid = M.generate_uuid()
	-- Notice the uuid is given as an array parameter, you can pass multiple strings.
	-- Params 2-5 are for start and end of row and columns.
	-- See earlier docs for param clarification or `:help nvim_buf_set_text.
	vim.api.nvim_buf_set_text(0, row - 1, col, row - 1, col, { uuid })
	vim.api.nvim_win_set_cursor(0, { row, col + uuid:len() })
end

---@param path string
---@return string
local function escape_wildcards(path)
	local escaped, _ = path:gsub("([%[%]%?%*])", "\\%1")
	return escaped
end

---@param start_path string
---@param func fun(path: string): string|nil
---@return string|nil
function M.search_ancestors(start_path, func)
	local path = start_path
	while true do
		local result = func(path)
		if result ~= nil then
			return result
		end
		local parent = vim.fs.dirname(path)
		if parent == path then
			return nil
		end
		path = parent
	end
end

--- Returns a function which matches a filepath against the given glob/wildcard patterns.
---@param ... string
---@return fun(startpath: string): string|nil
function M.root_pattern(...)
	local patterns = M.tbl_flatten({ ... })
	return function(startpath)
		-- startpath = M.strip_archive_subpath(startpath)
		for _, pattern in ipairs(patterns) do
			local match = M.search_ancestors(startpath, function(path)
				for _, p in ipairs(vim.fn.glob(table.concat({ escape_wildcards(path), pattern }, "/"), true, true)) do
					if vim.uv.fs_stat(p) then
						return path
					end
				end
			end)

			if match ~= nil then
				local real = vim.uv.fs_realpath(match)
				return real or match -- fallback to original if realpath fails
			end
		end
	end
end

---@param ... string
---@return fun(startpath: string): string|nil
function M.root_pattern_or_cwd(...)
	local root_fn = M.root_pattern(...)
	return function(startpath)
		if type(startpath) == "number" then
			startpath = vim.api.nvim_buf_get_name(startpath)
		end
		return root_fn(startpath) or vim.uv.cwd()
	end
end

---@param t table
---@return table
function M.tbl_flatten(t)
	return vim.iter(t):flatten(math.huge):totable()
end

--- Parse a git remote URL into its host and "owner/repo" path.
--- Handles scp-like (git@host:owner/repo.git), ssh:// (with optional user and
--- port) and https:// forms.
---@param url string
---@return string|nil host, string|nil repo
function M.parse_git_remote(url)
	url = vim.trim(url):gsub("%.git$", ""):gsub("/+$", "")
	local host, repo
	local rest = url:match("^%a[%w+.-]*://(.*)$")
	if rest then
		rest = rest:gsub("^[^@/]+@", "") -- strip user[:password]@
		host, repo = rest:match("^([^/]+)/(.+)$")
		if host then
			host = host:gsub(":%d+$", "") -- strip port
		end
	else
		host, repo = url:match("^[^@]+@([^:]+):/?(.+)$")
	end
	return host, repo
end

--- Forge URL templates for a permalink to a line range. Placeholders:
--- %h host, %r owner/repo, %c commit, %p path, %a first line, %b last line.
--- Host matching uses vim.g.git_link_forges (host -> forge name) first, then
--- substring matching on the host name, then falls back to github.
M.git_link_forges = {
	github = { single = "https://%h/%r/blob/%c/%p#L%a", range = "https://%h/%r/blob/%c/%p#L%a-L%b" },
	gitlab = { single = "https://%h/%r/-/blob/%c/%p#L%a", range = "https://%h/%r/-/blob/%c/%p#L%a-%b" },
	gitea = { single = "https://%h/%r/src/commit/%c/%p#L%a", range = "https://%h/%r/src/commit/%c/%p#L%a-L%b" },
	bitbucket = { single = "https://%h/%r/src/%c/%p#lines-%a", range = "https://%h/%r/src/%c/%p#lines-%a:%b" },
}

---@param host string
---@return string
local function detect_forge(host)
	local overrides = vim.g.git_link_forges or {}
	if overrides[host] then
		return overrides[host]
	end
	for _, name in ipairs({ "gitlab", "bitbucket", "gitea", "forgejo", "codeberg" }) do
		if host:find(name, 1, true) then
			return (name == "forgejo" or name == "codeberg") and "gitea" or name
		end
	end
	return "github"
end

--- Build a permanent (commit-pinned) web URL for a line range of a buffer on
--- its git forge (GitHub, GitLab, Gitea/Forgejo, Bitbucket). The remote is
--- taken from the branch's upstream, falling back to "origin".
---@param bufnr integer
---@param line1 integer
---@param line2 integer
---@return string|nil url, string|nil err, string|nil warn
function M.git_permalink(bufnr, line1, line2)
	local file = vim.api.nvim_buf_get_name(bufnr)
	if file == "" then
		return nil, "buffer has no file name"
	end
	local dir = vim.fs.dirname(file)

	---@param ... string
	---@return string|nil out, string|nil err
	local function git(...)
		local res = vim.system({ "git", "-C", dir, ... }, { text = true }):wait()
		if res.code ~= 0 then
			return nil, vim.trim(res.stderr or ("git exited with " .. res.code))
		end
		return vim.trim(res.stdout)
	end

	local rel, err = git("ls-files", "--full-name", "--error-unmatch", "--", file)
	if not rel then
		return nil, "not a tracked git file: " .. (err or "")
	end
	local sha
	sha, err = git("rev-parse", "HEAD")
	if not sha then
		return nil, err
	end

	local upstream = git("rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}")
	local remote_name = upstream and upstream:match("^([^/]+)/") or "origin"
	local remote_url
	remote_url, err = git("remote", "get-url", remote_name)
	if not remote_url then
		return nil, err
	end
	local host, repo = M.parse_git_remote(remote_url)
	if not host or not repo then
		return nil, "could not parse remote url: " .. remote_url
	end

	local forge = detect_forge(host)
	local templates = M.git_link_forges[forge] or M.git_link_forges.github
	local template = (line2 > line1) and templates.range or templates.single
	local subs = { h = host, r = repo, c = sha, p = rel, a = tostring(line1), b = tostring(line2) }
	local url = template:gsub("%%(%a)", subs)

	local warn
	if upstream and not git("merge-base", "--is-ancestor", "HEAD", "@{upstream}") then
		warn = ("HEAD (%s) is not pushed to %s; link may 404"):format(sha:sub(1, 8), upstream)
	end
	return url, nil, warn
end

return M
