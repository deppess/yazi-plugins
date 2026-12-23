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

-- The repository is trusted no further than its contents: a repo's own config
-- can name a program for `core.fsmonitor` that `git status` would then run.
local function git(dir, args)
	local cmd = Command("git")
		:cwd(tostring(dir))
		:arg({ "-c", "core.fsmonitor=false", "-c", "log.showSignature=false", "-c", "color.ui=always" })
		:arg({ "--no-optional-locks" })
		:arg(args)
		:stdout(Command.PIPED)
		:stderr(Command.NULL)
	local out = cmd:output()
	if out and out.status.success then
		return out.stdout
	end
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
	local out = git(dir, { "status", "-bs" })
	if not out then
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
	for line in out:gmatch("[^\n]+") do
		lines[#lines + 1] = line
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
