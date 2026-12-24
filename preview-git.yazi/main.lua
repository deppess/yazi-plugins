--- @since 26.9.1
-- Git preview: shows a repository's remotes, working tree status and recent
-- history when its `.git` folder is hovered. Derived from
-- AminurAlam/yazi-plugins preview-git.yazi.

local M = {}

local DEFAULT_LOG_LIMIT = 15

local get_log_limit = ya.sync(function(st)
	return st.log_limit
end)

local set_log_limit = ya.sync(function(st, value)
	st.log_limit = value
end)

-- Remote names, URLs, branch names and commit subjects come from the
-- repository and are untrusted. Keep git's own colors (SGR sequences) and
-- replace every other control character and bidirectional override.
local function clean(s)
	s = s:gsub("\t", " ")
	s = s:gsub("[%z\1-\9\11-\26\28-\31\127]", "?")
	s = s:gsub("\xC2[\x80-\x9F]", "?")
	s = s:gsub("\xE2\x80[\x8E\x8F\xAA-\xAE]", "?")
	s = s:gsub("\xE2\x81[\xA6-\xA9]", "?")
	return (
		s:gsub("\27(%[?[%d;]*m?)", function(rest)
			return rest:match("^%[[%d;]*m$") and "\27" .. rest or "?" .. rest
		end)
	)
end

-- The repository is trusted no further than its contents: its own config can
-- name programs that git would then run. Fetching is off, so a partial clone
-- can't reach one through a lazy fetch.
local function run_git(dir, args)
	return Command("git")
		:cwd(tostring(dir))
		:env("GIT_NO_LAZY_FETCH", "1")
		:arg({ "-c", "core.fsmonitor=false", "-c", "log.showSignature=false", "-c", "color.ui=always" })
		:arg({ "-c", "protocol.allow=never", "--no-optional-locks" })
		:arg(args)
		:stdout(Command.PIPED)
		:stderr(Command.NULL)
		:output()
end

local function git(dir, args)
	local out = run_git(dir, args)
	if out and out.status.success then
		return out.stdout
	end
end

-- `git status` runs the repository's filter commands. Their names are the
-- repository's choice, so no -c override can cover them. Filters from the
-- user's own config, such as Git LFS, are fine. Anything unexpected counts as
-- having filters.
local function has_own_filters(dir)
	local out = run_git(dir, {
		"config",
		"--includes",
		"--show-scope",
		"--name-only",
		"--get-regexp",
		[[^filter\..*\.(clean|smudge|process)$]],
	})
	if out and out.status.code == 1 then
		return false -- no filters anywhere
	elseif not (out and out.status.success) then
		return true
	end
	for scope in out.stdout:gmatch("([^\t\n]+)\t") do
		if scope == "local" or scope == "worktree" then
			return true
		end
	end
	return false
end

-- `git remote -v` lists each remote twice. Show one line per remote, and name
-- the direction only when fetch and push differ.
local function remotes(dir)
	local out = git(dir, { "remote", "-v" })
	if not out then
		return nil
	end

	local order, urls = {}, {}
	for line in out:gmatch("[^\n]+") do
		local name, url, kind = line:match("^(%S+)%s+(.-)%s+%((%a+)%)$")
		if name then
			if not urls[name] then
				urls[name] = {}
				order[#order + 1] = name
			end
			urls[name][kind] = url
		end
	end

	local lines = {}
	for _, name in ipairs(order) do
		local u = urls[name]
		if u.fetch and u.push and u.fetch ~= u.push then
			lines[#lines + 1] = string.format("%s %s (fetch)", name, u.fetch)
			lines[#lines + 1] = string.format("%s %s (push)", name, u.push)
		else
			lines[#lines + 1] = string.format("%s %s", name, u.fetch or u.push)
		end
	end
	return lines
end

local function heading(text)
	return "\27[1m" .. text .. "\27[0m"
end

local function body(job, limit)
	-- Hovering `.git` previews its repository, anything else previews itself.
	local url = job.file.url
	local dir = url.name == ".git" and url.parent or url
	if not git(dir, { "rev-parse", "--git-dir" }) then
		return { "Not a git repository." }
	end

	local lines = { heading("Remotes:") }
	for _, line in ipairs(remotes(dir) or {}) do
		lines[#lines + 1] = line
	end
	if #lines == 1 then
		lines[#lines + 1] = "none"
	end

	lines[#lines + 1] = ""
	lines[#lines + 1] = heading("Status:")
	if has_own_filters(dir) then
		lines[#lines + 1] = "Not shown: this repository sets its own filter commands,"
		lines[#lines + 1] = "which `git status` would run."
	else
		-- A submodule's config can set filters of its own.
		local out = git(dir, { "status", "-bs", "--ignore-submodules=all" })
		for line in (out or "Could not read the status."):gmatch("[^\n]+") do
			lines[#lines + 1] = line
		end
	end

	lines[#lines + 1] = ""
	lines[#lines + 1] = heading("Log:")
	local log = git(dir, {
		"log",
		"--graph",
		"--format=%C(auto)%h %s %C(magenta)(%cr)%C(auto)%d",
		"-n" .. limit,
	})
	if log and log ~= "" then
		for line in log:gmatch("[^\n]+") do
			lines[#lines + 1] = line
		end
	else
		lines[#lines + 1] = "No commits yet."
	end
	return lines
end

function M:peek(job)
	local lines = body(job, get_log_limit() or DEFAULT_LOG_LIMIT)
	for i, line in ipairs(lines) do
		lines[i] = clean(line)
	end

	-- Scrolled past the end: go back to the last full page.
	local skip = job.skip
	if skip > 0 and #lines - skip < job.area.h then
		return ya.emit("peek", { math.max(0, #lines - job.area.h), only_if = job.file.url, upper_bound = true })
	end

	local page = {}
	for i = skip + 1, math.min(#lines, skip + job.area.h) do
		page[#page + 1] = lines[i]
	end
	ya.preview_widget(job, {
		ui.Clear(job.area),
		ui.Text.parse(table.concat(page, "\n")):area(job.area),
	})
end

function M:seek(job)
	require("code"):seek(job)
end

function M:setup(opts)
	local limit = opts and tonumber(opts.log_limit)
	if limit and limit >= 1 then
		set_log_limit(math.floor(limit))
	end
end

return M
