--- @since 25.5.31

-- Browse and restore Time Machine backups from a Yazi overlay, and start or
-- stop a backup with a progress item in the status bar.
--
--   plugin timemachine-macos -- browse  browse and restore backups
--   plugin timemachine-macos -- backup  start a backup now
--   plugin timemachine-macos -- stop    stop the running backup
--
-- Call require("timemachine-macos"):setup() in init.lua for the status bar item.
--
-- The overlay mounts each backup's APFS snapshot read-only, so browsing never
-- touches the backup disk, and unmounts everything when it closes.

local M = {}

local DOUBLE_CLICK = 0.4
local MOUNT_ROOT = (os.getenv("TMPDIR") or "/tmp"):gsub("/$", "") .. "/yazi-timemachine"
local PHASES = {
	FindingBackupVol = "Finding disk",
	MountingDiskImage = "Mounting disk",
	HealthCheckFsck = "Checking disk",
	PreparingSourceVolumes = "Preparing",
	FindingChanges = "Finding changes",
	Copying = "Copying",
	Finishing = "Finishing",
	ThinningPostBackup = "Cleaning up",
	ThinningPreBackup = "Cleaning up",
	Stopping = "Stopping",
}
local function set_of(words)
	local set = {}
	for word in words:gmatch("%S+") do
		set[word] = true
	end
	return set
end

local MEDIA = {
	image = set_of("jpg jpeg png gif heic heif tif tiff webp raf cr2 cr3 nef arw dng"),
	av = set_of("mp3 flac m4a aac wav ogg opus aiff mp4 mov mkv avi webm m4v"),
}

-- ── Helpers ───────────────────────────────────────────────────────────────

-- Set TM_YAZI_LOG to a file path to log every command the plugin runs, with
-- its result and stderr. Meant for debugging; nothing is logged otherwise.
local LOG = os.getenv("TM_YAZI_LOG")
local function log(msg)
	if LOG and LOG ~= "" then
		Command("sh")
			:arg({ "-c", 'printf "%s %s\\n" "$(date +%T)" "$1" >> "$2"', "sh", msg, LOG })
			:stdout(Command.PIPED)
			:stderr(Command.PIPED)
			:output()
	end
end

local function notify(opts)
	log("notify " .. (opts.level or "info") .. ": " .. tostring(opts.content):gsub("\n", " | "))
	ya.notify(opts)
end

local function run(cmd, args)
	local child = Command(cmd):arg(args):stdout(Command.PIPED):stderr(Command.PIPED):output()
	if not child then
		log("run " .. cmd .. " " .. table.concat(args, " ") .. " -> could not run")
		return nil, "could not run " .. cmd
	end
	if LOG then
		log(
			string.format(
				"run %s %s -> ok=%s out=%q err=%q",
				cmd,
				table.concat(args, " "),
				tostring(child.status.success),
				(child.stdout or ""):sub(1, 300),
				(child.stderr or ""):sub(1, 300)
			)
		)
	end
	return child.status.success and child.stdout or nil, child.stderr
end

local function human(n)
	n = tonumber(n) or 0
	local units = { "B", "KB", "MB", "GB", "TB" }
	local i = 1
	while n >= 1000 and i < #units do
		n = n / 1000
		i = i + 1
	end
	return i == 1 and string.format("%d B", n) or string.format("%.1f %s", n, units[i])
end

local function basename(p)
	return p:match("([^/]+)/*$") or p
end

local function dirname(p)
	local d = p:gsub("/+$", ""):match("^(.*)/[^/]*$")
	return (d == nil or d == "") and "/" or d
end

local function join(a, b)
	return (a:gsub("/+$", "")) .. "/" .. b
end

local function ext_of(name)
	return (name:match("%.([%w]+)$") or ""):lower()
end

-- ── State ─────────────────────────────────────────────────────────────────

local set_view = ya.sync(function(st, view)
	for k, v in pairs(view) do
		st["v_" .. k] = v
	end
	ui.render()
end)

local get_cwd = ya.sync(function()
	return tostring(cx.active.current.cwd)
end)

local push_action = ya.sync(function(st, action)
	st.pending = st.pending or {}
	table.insert(st.pending, action)
	ya.emit("which:dismiss", {})
end)

local take_action = ya.sync(function(st)
	local queue = st.pending
	if queue and #queue > 0 then
		return table.remove(queue, 1)
	end
end)

-- Stores the latest reading and returns the previous one. A backup we just
-- started may not report as running for a few seconds, so the placeholder is
-- kept until `tmutil status` catches up or the grace period ends.
local apply_status = ya.sync(function(st, status, force)
	local prev = st.tm_status
	if not force and not (status and status.running) and prev and prev.starting and ya.time() - prev.starting < 20 then
		return prev, prev
	end
	st.tm_status = status
	ui.render()
	return prev, status
end)

-- ── Backup status ─────────────────────────────────────────────────────────

-- Reads `tmutil status`, a plist-ish dump: flat key = value lines with the
-- nested Progress block, so one pass over `key = value;` pairs is enough.
local function read_status()
	local out = run("perl", { "-e", "alarm shift; exec @ARGV", "5", "tmutil", "status" })
	if not out then
		return nil
	end
	local kv = {}
	for key, value in out:gmatch('([%w_]+)%s*=%s*"?([^";\n]-)"?;') do
		kv[key] = value
	end
	if kv.Running ~= "1" then
		return { running = false }
	end
	local phase = kv.BackupPhase or ""
	local pct = tonumber(kv.Percent)
	local frac = tonumber(kv.FractionOfProgressBar) or 0
	local progress
	if phase == "Copying" and pct and pct >= 0 then
		-- Earlier phases fill the first slice of the bar.
		progress = frac > 0 and ((1 - frac) + frac * pct) or pct
	elseif phase == "Finishing" or phase == "ThinningPostBackup" then
		progress = 1
	else
		progress = (phase == "FindingChanges" and 0.05) or nil
	end
	return {
		running = true,
		phase = PHASES[phase] or phase,
		progress = progress,
		bytes = tonumber(kv.bytes),
		total = tonumber(kv.totalBytes),
	}
end

-- `tmutil latestbackup` needs root-level access to the backup and can come back
-- empty, so the preferences Time Machine keeps for itself are the fallback:
-- they list every snapshot date (in UTC) and need no privileges or mounts.
local function last_backup_from_prefs()
	local out = run("defaults", { "read", "/Library/Preferences/com.apple.TimeMachine", "Destinations" })
	local block = (out or ""):match("SnapshotDates%s*=%s*%((.-)%)")
	local last
	for stamp in (block or ""):gmatch('"(%d+%-%d+%-%d+ %d+:%d+:%d+) %+0000"') do
		last = stamp
	end
	if not last then
		return nil
	end
	local local_time = run("sh", {
		"-c",
		'date -r "$(date -j -u -f "%Y-%m-%d %H:%M:%S" "$1" +%s)" "+%Y-%m-%d %H:%M"',
		"sh",
		last,
	})
	return local_time and local_time:gsub("%s+$", "") or nil
end

local function last_backup()
	local out = run("perl", { "-e", "alarm shift; exec @ARGV", "15", "tmutil", "latestbackup" })
	local y, mo, d, h, mi = (out or ""):match("(%d+)-(%d+)-(%d+)-(%d%d)(%d%d)%d*%.backup")
	if y then
		return string.format("%s-%s-%s %s:%s", y, mo, d, h, mi)
	end
	log("latestbackup gave nothing, using the preferences")
	return last_backup_from_prefs()
end

-- One read of `tmutil status`, never a loop: a polling loop is a Yazi task, and
-- a task that lasts as long as a backup makes quitting prompt about it and
-- keeps redrawing the screen. The status bar item refreshes on navigation
-- instead (see setup). `tmutil status` is system wide, so any Yazi session
-- picks up a backup started by another one, or by hand.
local function watch_backup()
	local s = read_status()
	if not s then
		return
	end
	local prev, now = apply_status(s.running and s or nil)
	if prev and prev.starting and not (now and now.running) then
		-- Never saw it running: either it finished between two looks or it never
		-- started. A newer latest backup than before the start tells which.
		local when = last_backup()
		if when and when ~= prev.before then
			notify({ title = "Time Machine", content = "Backup finished, latest " .. when, timeout = 5 })
		else
			notify({ title = "Time Machine", content = "Backup did not start", level = "warn", timeout = 5 })
		end
	elseif prev and prev.running and not (now and now.running) then
		local when = last_backup()
		notify({
			title = "Time Machine",
			content = "Backup finished" .. (when and (", latest " .. when) or ""),
			timeout = 5,
		})
	end
end

-- Whether the system schedules backups itself. Read only: switching automatic
-- backups on or off is done in System Settings.
local function auto_enabled()
	local out = run("defaults", { "read", "/Library/Preferences/com.apple.TimeMachine", "AutoBackup" })
	if not out then
		return nil
	end
	return out:match("^%s*1") ~= nil
end

local function show_info()
	local lines = {}
	local auto = auto_enabled()
	lines[#lines + 1] = "Automatic backups: " .. (auto == nil and "unknown" or (auto and "on" or "off (manual only)"))
	local s = read_status()
	if s and s.running then
		local pct = s.progress and string.format(" %d%%", math.min(100, math.floor(s.progress * 100))) or ""
		local size = (s.phase == "Copying" and s.total) and (", " .. human(s.bytes) .. " / " .. human(s.total)) or ""
		lines[#lines + 1] = "Running: " .. (s.phase or "working") .. pct .. size
		apply_status(s)
	else
		lines[#lines + 1] = "Running: no"
		apply_status(nil)
	end
	lines[#lines + 1] = "Latest backup: " .. (last_backup() or "unknown")
	notify({ title = "Time Machine", content = table.concat(lines, "\n"), timeout = 8 })
end

local function start_backup()
	local before = last_backup()
	local _, err = run("tmutil", { "startbackup" })
	if err and err ~= "" and not run("tmutil", { "status" }) then
		notify({ title = "Time Machine", content = "Could not start: " .. err, level = "error", timeout = 6 })
		return
	end
	notify({ title = "Time Machine", content = "Backup started", timeout = 3 })
	apply_status({ running = true, phase = "Starting", starting = ya.time(), before = before })
end

local function stop_backup()
	local s = read_status()
	if s and not s.running then
		apply_status(nil, true)
		return notify({ title = "Time Machine", content = "No backup is running", timeout = 3 })
	end
	run("tmutil", { "stopbackup" })
	-- A cancel is not a finish: drop the item now, without the finished notice.
	apply_status(nil, true)
	notify({ title = "Time Machine", content = "Backup cancelled", timeout = 3 })
end

-- ── Reachability ──────────────────────────────────────────────────────────

-- The backup disk lives on the NAS, so away from home nothing in here can
-- work. Probing the share's SMB port first lets every entry point back out
-- quietly instead of hanging in tmutil or failing half way.
local function probe(host)
	local ok = run("nc", { "-z", "-G", "2", host, "445" })
	return ok ~= nil
end

local function reachable()
	local info = run("perl", { "-e", "alarm shift; exec @ARGV", "5", "tmutil", "destinationinfo" })
	if not info then
		return false
	end
	local url = info:match("URL%s*:%s*(%S+)")
	if not url then
		-- A locally attached backup disk is available while it is mounted.
		return info:match("Mount Point%s*:%s*/") ~= nil
	end
	local host = url:match("@([^/:]+)") or url:match("//([^/:@]+)")
	return host ~= nil and probe(host)
end

local function unavailable()
	notify({
		title = "Time Machine",
		content = "Backup disk not reachable, not on the home network",
		level = "info",
		timeout = 2,
	})
end

-- ── Snapshots ─────────────────────────────────────────────────────────────

-- The APFS device holding the backups, while the backup disk is attached.
local function destination_device()
	local out = run("mount", {})
	return (out or ""):match("(/dev/%S+) on /Volumes/Backups of [^(]- %(apfs")
end

local function list_backups()
	local out = run("tmutil", { "listbackups" })
	local list = {}
	for path in (out or ""):gmatch("[^\n]+") do
		local name = path:match("/([^/]+)%.backup$")
		if name then
			table.insert(list, { name = name })
		end
	end
	return list
end

-- Time Machine may already have the snapshot mounted itself (a restore or a
-- running backup does that); mounting it again fails as "Resource busy", so
-- reuse that mount. We never unmount those, only our own under MOUNT_ROOT.
local function existing_mount(snapshot)
	local out = run("mount", {})
	for mnt in (out or ""):gmatch(snapshot:gsub("%p", "%%%0") .. "@%S+ on ([^\n(]-) %(") do
		return mnt
	end
end

local function data_root(mnt, name)
	local base = join(mnt, name .. ".backup")
	for entry in (run("ls", { "-1", base }) or ""):gmatch("[^\n]+") do
		if entry:match(" %- Data$") then
			return join(base, entry)
		end
	end
end

local function snapshot_root(b, dev)
	if b.root then
		return b.root
	end
	local snapshot = "com.apple.TimeMachine." .. b.name .. ".backup"
	local mnt = existing_mount(snapshot)
	if not mnt then
		mnt = join(MOUNT_ROOT, b.name)
		run("mkdir", { "-p", mnt })
		local ok, err = run("mount_apfs", { "-o", "rdonly,nobrowse", "-s", snapshot, dev, mnt })
		if not ok then
			return nil, (err or "mount failed"):gsub("%s+$", "")
		end
	end
	b.root = data_root(mnt, b.name)
	if not b.root then
		return nil, "Snapshot has no data volume"
	end
	return b.root
end

-- `mount` reports the resolved path (/private/var/...), so match on the
-- folder name rather than on MOUNT_ROOT as spelled.
local function unmount_all()
	local out = run("mount", {})
	for mnt in (out or ""):gmatch(" on (/[^\n]-/yazi%-timemachine/[^\n(]-) %(") do
		run("diskutil", { "unmount", "force", mnt })
	end
	-- rmdir only removes empty folders, so anything still mounted stays.
	for name in (run("ls", { "-1", MOUNT_ROOT }) or ""):gmatch("[^\n]+") do
		run("rmdir", { join(MOUNT_ROOT, name) })
	end
	run("rmdir", { MOUNT_ROOT })
end

-- ── Directory listing and info ────────────────────────────────────────────

local function list_dir(path)
	local out = run("sh", {
		"-c",
		'cd "$1" 2>/dev/null && stat -f "%HT|%z|%N" -- .[!.]* ..?* * 2>/dev/null; true',
		"sh",
		path,
	})
	local entries = {}
	for kind, size, name in (out or ""):gmatch("([^|\n]*)|(%d+)|([^\n]+)") do
		table.insert(entries, { name = name, dir = kind == "Directory", size = tonumber(size) })
	end
	table.sort(entries, function(a, b)
		if a.dir ~= b.dir then
			return a.dir
		end
		return a.name:lower() < b.name:lower()
	end)
	return entries
end

local function stat_of(path)
	local out = run("stat", { "-f", "%z|%m|%Sp|%HT|%Su", path })
	if not out then
		return nil
	end
	local size, mtime, perm, kind, owner = out:match("^(%d+)|(%d+)|([^|]*)|([^|]*)|([^\n]*)")
	return { size = tonumber(size), mtime = tonumber(mtime), perm = perm, kind = kind, owner = owner }
end

local function when(ts)
	return os.date("%Y-%m-%d %H:%M", ts)
end

-- How the item looks today compared to the backup.
local function live_state(live, st)
	local now = stat_of(live)
	if not now then
		return "Deleted since this backup", "warn"
	end
	if st.kind ~= now.kind then
		return "Replaced by a different kind of item", "warn"
	end
	if st.kind == "Directory" then
		return "Folder still exists", "ok"
	end
	if now.size == st.size and now.mtime == st.mtime then
		return "Unchanged since this backup", "ok"
	end
	return "Changed since this backup", "warn"
end

local function media_rows(path, name)
	local e = ext_of(name)
	local rows = {}
	if MEDIA.av[e] then
		local out = run("mediainfo", { "--Inform=General;%Duration/String3%|%Format%|%OverallBitRate/String%", path })
		local dur, fmt, rate = (out or ""):match("^([^|]*)|([^|]*)|([^\n]*)")
		if dur and dur ~= "" then
			table.insert(rows, { "Duration", dur })
		end
		if fmt and fmt ~= "" then
			table.insert(rows, { "Format", fmt })
		end
		if rate and rate ~= "" then
			table.insert(rows, { "Bitrate", rate })
		end
	elseif MEDIA.image[e] then
		local out = run("exiftool", { "-S", "-ImageSize", "-Make", "-Model", "-DateTimeOriginal", path })
		for key, value in (out or ""):gmatch("(%w+): ([^\n]+)") do
			table.insert(rows, { key == "ImageSize" and "Size" or key, value })
		end
	end
	return rows
end

-- Rows are {label, value, level}; {section = "Name"} starts a new block.
local function build_info(path, entry, live, backup_label)
	local st = stat_of(path)
	if not st then
		return { { section = "Unreadable" } }
	end
	local rows = {
		{ section = "File" },
		{ "Kind", st.kind },
		{ "Size", entry.dir and (#list_dir(path) .. " items") or human(st.size) },
		{ "Modified", when(st.mtime) },
		{ "Mode", st.perm },
		{ "Owner", st.owner },
		{ section = "Backup" },
		{ "Taken", backup_label },
	}
	local text, level = live_state(live, st)
	table.insert(rows, { "Today", text, level })
	local media = media_rows(path, entry.name)
	if #media > 0 then
		table.insert(rows, { section = "Media" })
		for _, row in ipairs(media) do
			table.insert(rows, row)
		end
	end
	return rows
end

-- ── Restore ───────────────────────────────────────────────────────────────

-- "name (restored DATE).ext" for files, "name (restored DATE)" for folders.
local function restore_name(name, is_dir, stamp)
	local tag = " (restored " .. stamp .. ")"
	local stem, ext = name:match("^(.+)(%.[%w]+)$")
	if is_dir or not stem then
		return name .. tag
	end
	return stem .. tag .. ext
end

local function exists(path)
	return (run("stat", { "-f", "%z", path })) ~= nil
end

local function restore_one(src, live, is_dir)
	local dest_dir = dirname(live)
	local stamp = os.date("%Y-%m-%d")
	local target = join(dest_dir, restore_name(basename(live), is_dir, stamp))
	local n = 2
	while exists(target) do
		target = join(dest_dir, restore_name(basename(live), is_dir, stamp .. "-" .. n))
		n = n + 1
	end
	if not exists(dest_dir) then
		return nil, "The original folder no longer exists"
	end
	local ok, err = run("ditto", { "--noacl", src, target })
	if not ok and not exists(target) then
		return nil, (err or "ditto failed"):gsub("\n.*", "")
	end
	return target
end

-- ── Overlay component ─────────────────────────────────────────────────────

local function hook_mouse(st)
	if st.mouse_hooked then
		return
	end
	st.mouse_hooked = true
	local click, scroll = Root.click, Root.scroll
	local function hit(event)
		local area = st.overlay and st.overlay_area
		return area and area:contains(ui.Rect({ x = event.x, y = event.y }))
	end
	function Root:click(event, up)
		if hit(event) then
			Root._dragging = nil
			return M.click(st, event, up)
		end
		return click(self, event, up)
	end
	function Root:scroll(event, step)
		if hit(event) then
			return M.scroll(st, event, step)
		end
		return scroll(self, event, step)
	end
end

local overlay_open = ya.sync(function(st)
	hook_mouse(st)
	st.pending = {}
	st.v_title, st.v_date, st.v_bidx = "", "", ""
	st.v_parent, st.v_cur, st.v_info = {}, {}, {}
	st.v_cur_sel, st.v_parent_sel, st.v_marks = 1, 1, {}
	st.v_empty = "Loading..."
	if not st.overlay then
		st.overlay = Modal:children_add(st, 10)
	end
	ui.render()
end)

local overlay_close = ya.sync(function(st)
	if st.overlay then
		Modal:children_remove(st.overlay)
		st.overlay = nil
	end
	st.pending = nil
	ui.render()
end)

function M:new(area)
	self:layout(area)
	return self
end

function M:layout(area)
	local w = math.max(60, math.min(area.w - 4, math.floor(area.w * 0.94)))
	local h = math.max(12, math.min(area.h - 2, 40))
	local rect = ui.Rect({
		x = area.x + (area.w - w) // 2,
		y = area.y + (area.h - h) // 2,
		w = w,
		h = h,
	})
	-- Header and status line, with the three panes between (yazi's 1:3:4).
	local body_h = rect.h - 2
	local w1 = rect.w // 8
	local w2 = (rect.w * 3) // 8
	local w3 = rect.w - w1 - w2
	local function pane(x, pw)
		return ui.Rect({ x = x, y = rect.y + 1, w = pw, h = body_h })
	end
	self.overlay_area, self._area = rect, rect
	self.pane_rects = { pane(rect.x, w1), pane(rect.x + w1, w2), pane(rect.x + w1 + w2, w3) }
	self.col_rects = {}
	for i, r in ipairs(self.pane_rects) do
		self.col_rects[i] = r:pad(ui.Pad(1, 1, 1, 1))
	end
	self.header_rect = ui.Rect({ x = rect.x, y = rect.y, w = rect.w, h = 1 })
	self.status_rect = ui.Rect({ x = rect.x, y = rect.y + rect.h - 1, w = rect.w, h = 1 })
end

function M:reflow()
	return { self }
end

local function visible_top(sel, top, rows)
	top = math.max(1, math.min(top or 1, sel))
	if sel >= top + rows then
		top = sel - rows + 1
	end
	return top
end

function M:scroll(_, step)
	push_action({ kind = "move", step = step })
end

function M:click(event, up)
	if up or not event.is_left then
		return
	end
	local cur = self.col_rects and self.col_rects[2]
	local par = self.col_rects and self.col_rects[1]
	local pos = ui.Rect({ x = event.x, y = event.y })
	if cur and cur:contains(pos) then
		local i = (self.cur_top or 1) + (event.y - cur.y)
		local now, last = ya.time() or 0, self.last_click
		if last and last.i == i and now - last.t <= DOUBLE_CLICK then
			self.last_click = nil
			push_action({ kind = "select", index = i, open = true })
		else
			self.last_click = { i = i, t = now }
			push_action({ kind = "select", index = i })
		end
	elseif par and par:contains(pos) then
		push_action({ kind = "up" })
	end
end

local ACCENT, DIM, HOVER, DIRFG = "#7aa2f7", "#565f89", "#3b4261", "#7aa2f7"
local OK, WARN, MARK = "#9ece6a", "#e0af68", "#ff9e64"
local ICON_DIR, ICON_FILE = "\u{f07b}", "\u{f15b}"
local CAP_L, CAP_R = "\u{e0b6}", "\u{e0b4}"

local function pill(text, fg, bg)
	return {
		ui.Span(CAP_L):fg(bg),
		ui.Span(" " .. text .. " "):fg(fg):bg(bg):bold(),
		ui.Span(CAP_R):fg(bg),
	}
end

local function append(list, items)
	for _, item in ipairs(items) do
		list[#list + 1] = item
	end
end

-- One row: icon and name on the left, size on the right, like yazi's size linemode.
local function entry_line(e, width, hovered, marked, with_size)
	local size = with_size and not e.dir and e.size and human(e.size) or ""
	local size_w = with_size and 9 or 0
	local name_w = math.max(1, width - size_w - 4)
	local name = ui.truncate(e.name, { max = name_w })
	local left = " " .. (e.dir and ICON_DIR or ICON_FILE) .. " " .. name
	local pad = math.max(0, width - ui.width(left) - ui.width(size) - (with_size and 1 or 0))
	local text = left .. string.rep(" ", pad) .. size .. (with_size and " " or "")
	local style = ui.Style()
	if e.dir then
		style = style:fg(DIRFG)
	end
	if marked then
		style = ui.Style():fg(MARK):bold()
	end
	if hovered then
		style = style:bg(HOVER):bold()
	end
	return ui.Line({ ui.Span(text):style(style) })
end

local function draw_list(entries, sel, top, rect, marks, dir_path, with_size)
	local lines = {}
	for i = top, math.min(#entries, top + rect.h - 1) do
		local e = entries[i]
		local marked = dir_path and marks[join(dir_path, e.name)]
		lines[#lines + 1] = entry_line(e, rect.w, i == sel, marked, with_size)
	end
	return ui.Text(lines):area(rect):wrap(ui.Wrap.NO)
end

local function key_hint(spans, key, desc)
	spans[#spans + 1] = ui.Span(key):fg(ACCENT):bold()
	spans[#spans + 1] = ui.Span(" " .. desc .. "   "):fg(DIM)
end

function M:redraw()
	local rect = self.overlay_area
	local cols, panes = self.col_rects, self.pane_rects
	local marks = self.v_marks or {}
	local parent, cur = self.v_parent or {}, self.v_cur or {}
	local psel, csel = self.v_parent_sel or 1, self.v_cur_sel or 1
	local border = (th.mgr and th.mgr.border_style) or ui.Style():fg(HOVER)

	if self.top_for ~= self.v_cur_path then
		self.cur_top, self.top_for = 1, self.v_cur_path
	end
	self.cur_top = visible_top(csel, self.cur_top, cols[2].h)
	local ptop = visible_top(psel, 1, cols[1].h)

	local out = { ui.Clear(rect) }

	-- Header: where you are, and which backup.
	local head = {}
	append(head, pill("Time Machine", "#1a1b26", ACCENT))
	head[#head + 1] = ui.Span("  " .. (self.v_title or "")):fg(ACCENT):bold()
	local right = {}
	append(right, pill((self.v_date or "") .. "  " .. (self.v_bidx or ""), "#c0caf5", HOVER))
	out[#out + 1] = ui.Text({ ui.Line(head) }):area(self.header_rect)
	out[#out + 1] = ui.Text({ ui.Line(right):align(ui.Align.RIGHT) }):area(self.header_rect)

	for _, r in ipairs(panes) do
		out[#out + 1] = ui.Border(ui.Edge.ALL):area(r):type(ui.Border.ROUNDED):style(border)
	end

	out[#out + 1] = draw_list(parent, psel, ptop, cols[1], {}, nil, false)
	if #cur == 0 then
		out[#out + 1] = ui.Text({ ui.Line(" " .. (self.v_empty or "(empty)")):fg(DIM) }):area(cols[2])
	else
		out[#out + 1] = draw_list(cur, csel, self.cur_top, cols[2], marks, self.v_cur_path, true)
	end

	-- Info pane in the mediainfo style: name first, then sectioned rows.
	local info = {}
	local hover = cur[csel]
	if hover then
		info[#info + 1] = ui.Line({
			ui.Span((hover.dir and ICON_DIR or ICON_FILE) .. " "):fg(hover.dir and DIRFG or DIM),
			ui.Span(hover.name):bold(),
		})
	end
	for _, row in ipairs(self.v_info or {}) do
		if row.section then
			info[#info + 1] = ui.Line("")
			info[#info + 1] = ui.Line({ ui.Span(row.section):fg(ACCENT):bold() })
		else
			local color = row[3] == "warn" and WARN or row[3] == "ok" and OK or nil
			local value = ui.Span(row[2])
			if color then
				value = value:fg(color)
			end
			info[#info + 1] = ui.Line({
				ui.Span(string.format("%-9s", row[1])):fg(DIM),
				value,
			})
		end
	end
	out[#out + 1] = ui.Text(info):area(cols[3]:pad(ui.Pad(0, 1, 0, 1))):wrap(ui.Wrap.NO)

	-- Status line: keys on the left, selection state on the right.
	local keys = {}
	key_hint(keys, "[ ]", "backup")
	key_hint(keys, "space", "mark")
	key_hint(keys, "r", "restore")
	key_hint(keys, "b", "backup now")
	key_hint(keys, "q", "close")
	local state = {}
	local marked = 0
	for _ in pairs(marks) do
		marked = marked + 1
	end
	if marked > 0 then
		append(state, pill(marked .. " marked", "#1a1b26", MARK))
	end
	append(state, pill(string.format("%d/%d", #cur > 0 and csel or 0, #cur), "#c0caf5", HOVER))
	out[#out + 1] = ui.Text({ ui.Line(keys) }):area(self.status_rect)
	out[#out + 1] = ui.Text({ ui.Line(state):align(ui.Align.RIGHT) }):area(self.status_rect)
	return out
end

-- ── Status bar ────────────────────────────────────────────────────────────

local BAR_W = 12

-- Called from init.lua. Adds a progress item that only exists while a backup
-- runs, and starts the watcher that feeds it.
function M:setup(opts)
	opts = opts or {}
	local st = self
	local parent = opts.parent == "Header" and Header or Status
	local align = parent[opts.align == "left" and "LEFT" or "RIGHT"]
	local bg = opts.bg or "#7aa2f7"
	local rest = opts.rest or "#292e42"
	local label = opts.label or " Time Machine "

	parent:children_add(function(self)
		local s = st.tm_status
		if not s or not s.running then
			return
		end
		-- The status bar shares its row with mode, size, name and permissions,
		-- so shrink to fit and vanish on narrow panes instead of squeezing them.
		local width = (self._area and self._area.w) or 0
		if width < 70 then
			return
		end
		local full = width >= 120
		-- One rounded pill, like the percentage and position pills beside it:
		-- caps from the theme's right separators, accent text on the dark fill.
		local sep = (th.status and th.status.sep_right) or {}
		local body = { ui.Span(full and label or " TM "):fg(bg):bg(rest):bold() }
		if s.progress then
			local pct = string.format("%d%% ", math.min(100, math.floor(s.progress * 100)))
			if full then
				local filled = math.floor(s.progress * BAR_W + 0.5)
				if s.phase == "Copying" and s.total then
					pct = pct .. string.format("· %s / %s ", human(s.bytes), human(s.total))
				end
				body[#body + 1] =
					ui.Span(string.rep("█", filled) .. string.rep("░", BAR_W - filled) .. " "):fg(bg):bg(rest)
			end
			body[#body + 1] = ui.Span(pct):fg(bg):bg(rest)
		elseif full then
			body[#body + 1] = ui.Span((s.phase or "Working") .. "… "):fg(bg):bg(rest)
		else
			body[#body + 1] = ui.Span(""):bg(rest)
		end
		local spans = { ui.Span(sep.open or ""):fg(rest) }
		for _, span in ipairs(body) do
			spans[#spans + 1] = span
		end
		spans[#spans + 1] = ui.Span(sep.close or ""):fg(rest)
		return ui.Line(spans)
	end, opts.order or 2500, align)

	-- Check for a running backup (auto backups included) on navigation.
	local last = 0
	local function check(force)
		local now = ya.time()
		if force ~= true and now - last < 2 then
			return
		end
		last = now
		ya.emit("plugin", { st._id, "watch" })
	end
	ps.sub("cd", check)
	ps.sub("tab", check)
	ps.sub("hover", check)
	check(true)
end

-- ── Browse ────────────────────────────────────────────────────────────────

local KEYS = {
	{ on = "j", act = "next" },
	{ on = "<Down>", act = "next" },
	{ on = "k", act = "prev" },
	{ on = "<Up>", act = "prev" },
	{ on = "h", act = "parent" },
	{ on = "<Left>", act = "parent" },
	{ on = "l", act = "child" },
	{ on = "<Right>", act = "child" },
	{ on = "<Enter>", act = "child" },
	{ on = "g", act = "first" },
	{ on = "G", act = "last" },
	{ on = "<C-d>", act = "page_down" },
	{ on = "<C-u>", act = "page_up" },
	{ on = "<Space>", act = "mark" },
	{ on = "[", act = "older" },
	{ on = "]", act = "newer" },
	{ on = "r", act = "restore" },
	{ on = "b", act = "backup" },
	{ on = "q", act = "quit" },
	{ on = "<Esc>", act = "quit" },
	{ on = "<C-c>", act = "quit" },
}

local function backup_label(name)
	local y, mo, d, h, mi = name:match("(%d+)-(%d+)-(%d+)-(%d%d)(%d%d)")
	if not y then
		return name
	end
	return string.format("%s-%s-%s %s:%s", y, mo, d, h, mi)
end

local function map_dir(root, live)
	local p = live
	while p ~= "/" and p ~= "" and not exists(root .. p) do
		p = dirname(p)
	end
	return (p == "/" or p == "") and root or root .. p
end

local function browse()
	local backups = list_backups()
	if #backups == 0 then
		notify({ title = "Time Machine", content = "No backups found", level = "warn", timeout = 5 })
		return
	end
	local dev = destination_device()
	if not dev then
		notify({
			title = "Time Machine",
			content = "The backup disk isn't mounted. Start a backup or open Time Machine once, then try again.",
			level = "warn",
			timeout = 8,
		})
		return
	end

	unmount_all()
	local live_cwd = get_cwd()
	overlay_open()

	local m = { bi = #backups, marks = {}, sel = 1 }

	local function load_backup(i, live_dir)
		local b = backups[i]
		local root, err = snapshot_root(b, dev)
		if not root then
			notify({
				title = "Time Machine",
				content = "Could not open this backup: " .. (err or ""),
				level = "error",
				timeout = 6,
			})
			return false
		end
		m.bi, m.root, m.marks = i, root, {}
		m.dir = map_dir(root, live_dir)
		return true
	end

	local function title()
		local rel = m.dir:sub(#m.root + 1)
		return rel == "" and "/" or rel
	end

	local function hovered()
		return m.entries[m.sel]
	end

	local function refresh_info()
		local e = hovered()
		if not e then
			set_view({ info = { { section = "Empty folder" } }, cur_sel = 1 })
			return
		end
		local path = join(m.dir, e.name)
		set_view({
			info = build_info(path, e, path:sub(#m.root + 1), backup_label(backups[m.bi].name)),
			cur_sel = m.sel,
		})
	end

	local function refresh_lists(select_name)
		m.entries = list_dir(m.dir)
		m.sel = 1
		if select_name then
			for i, e in ipairs(m.entries) do
				if e.name == select_name then
					m.sel = i
				end
			end
		end
		local parent, psel = {}, 1
		if m.dir ~= m.root then
			parent = list_dir(dirname(m.dir))
			for i, e in ipairs(parent) do
				if e.name == basename(m.dir) then
					psel = i
				end
			end
		end
		set_view({
			title = title(),
			date = backup_label(backups[m.bi].name),
			bidx = m.bi .. "/" .. #backups,
			cur = m.entries,
			cur_path = m.dir,
			parent = parent,
			parent_sel = psel,
			marks = m.marks,
			empty = "(empty folder)",
		})
		refresh_info()
	end

	local function move(to)
		if #m.entries == 0 then
			return
		end
		m.sel = math.max(1, math.min(to, #m.entries))
		refresh_info()
	end

	local function toggle_mark()
		local e = hovered()
		if not e then
			return
		end
		local path = join(m.dir, e.name)
		m.marks[path] = (not m.marks[path]) or nil
		set_view({ marks = m.marks })
		move(m.sel + 1)
	end

	local function restore()
		local targets = {}
		for path in pairs(m.marks) do
			targets[#targets + 1] = path
		end
		table.sort(targets)
		if #targets == 0 and hovered() then
			targets[1] = join(m.dir, hovered().name)
		end
		local done, failed = {}, nil
		for _, src in ipairs(targets) do
			local live = src:sub(#m.root + 1)
			local is_dir = (stat_of(src) or {}).kind == "Directory"
			notify({ title = "Time Machine", content = "Restoring " .. basename(src) .. "…", timeout = 2 })
			local target, err = restore_one(src, live, is_dir)
			if target then
				done[#done + 1] = basename(target)
			else
				failed = err
				break
			end
		end
		m.marks = {}
		set_view({ marks = m.marks })
		if failed then
			notify({ title = "Time Machine", content = "Restore failed: " .. failed, level = "error", timeout = 8 })
		elseif #done > 0 then
			notify({
				title = "Time Machine",
				content = "Restored beside the original:\n" .. table.concat(done, "\n"),
				timeout = 6,
			})
		end
	end

	if not load_backup(m.bi, live_cwd) then
		overlay_close()
		unmount_all()
		return
	end
	refresh_lists()

	while true do
		local act = take_action()
		if not act then
			local idx = ya.which({ cands = KEYS, silent = true })
			act = idx and { kind = KEYS[idx].act } or take_action()
		end
		local kind = act and act.kind
		if kind == "quit" then
			break
		elseif kind == "next" then
			move(m.sel + 1)
		elseif kind == "prev" then
			move(m.sel - 1)
		elseif kind == "move" then
			move(m.sel + act.step)
		elseif kind == "first" then
			move(1)
		elseif kind == "last" then
			move(#m.entries)
		elseif kind == "page_down" then
			move(m.sel + 10)
		elseif kind == "page_up" then
			move(m.sel - 10)
		elseif kind == "select" then
			move(act.index)
			if act.open and hovered() and hovered().dir then
				m.dir = join(m.dir, hovered().name)
				refresh_lists()
			end
		elseif kind == "parent" or (kind == "up") then
			if m.dir ~= m.root then
				local name = basename(m.dir)
				m.dir = dirname(m.dir)
				refresh_lists(name)
			end
		elseif kind == "child" then
			local e = hovered()
			if e and e.dir then
				m.dir = join(m.dir, e.name)
				refresh_lists()
			end
		elseif kind == "mark" then
			toggle_mark()
		elseif kind == "older" or kind == "newer" then
			local i = m.bi + (kind == "older" and -1 or 1)
			if i >= 1 and i <= #backups then
				local live_dir = m.dir:sub(#m.root + 1)
				local keep = hovered() and hovered().name
				if load_backup(i, live_dir == "" and "/" or live_dir) then
					refresh_lists(keep)
				end
			end
		elseif kind == "restore" then
			restore()
		elseif kind == "backup" then
			start_backup()
		end
	end

	overlay_close()
	unmount_all()
end

-- ── Entry ─────────────────────────────────────────────────────────────────

function M:entry(job)
	local arg = tostring(job.args and job.args[1] or ""):gsub("[\"']", "")
	if arg ~= "watch" then
		log("entry " .. arg)
	end
	if arg == "browse" then
		if reachable() then
			-- Whatever goes wrong, never leave the overlay or mounts behind.
			local ok, err = pcall(browse)
			if not ok then
				overlay_close()
				unmount_all()
				notify({ title = "Time Machine", content = tostring(err), level = "error", timeout = 8 })
			end
		else
			unavailable()
		end
	elseif arg == "backup" then
		if not reachable() then
			return unavailable()
		end
		start_backup()
	elseif arg == "stop" then
		stop_backup()
	elseif arg == "info" then
		show_info()
	elseif arg == "watch" then
		watch_backup()
	end
end

return M
