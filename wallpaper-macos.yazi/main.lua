--- @since 26.5.6
-- Set the hovered file as the wallpaper on every connected macOS display.

local hovered = ya.sync(function()
	local file = cx.active.current.hovered
	if not file then
		return nil
	end
	return tostring(file.url), file.cha.is_dir
end)

local function notify(content, level)
	ya.notify({ title = "Wallpaper", content = content, level = level, timeout = 3 })
end

local function set_wallpaper(path)
	local last_err
	for _, binary in ipairs({ "desktoppr", "/opt/homebrew/bin/desktoppr", "/usr/local/bin/desktoppr" }) do
		local output, err = Command(binary):arg({ "all", path }):output()
		if output then
			return output, binary
		end
		last_err = err
	end
	return nil, nil, last_err
end

-- desktoppr prints its errors to stdout, so fall back to it and then to the exit code.
local function failure_detail(output)
	for _, text in ipairs({ output.stderr, output.stdout }) do
		local trimmed = text and text:match("^%s*(.-)%s*$")
		if trimmed and trimmed ~= "" then
			return trimmed
		end
	end
	return "exit code " .. tostring(output.status.code)
end

return {
	entry = function()
		if ya.target_os() ~= "macos" then
			notify("This plugin only supports macOS", "error")
			return
		end

		local path, is_dir = hovered()
		if not path then
			notify("No file hovered", "warn")
			return
		end
		if is_dir then
			notify("Directories are not supported", "warn")
			return
		end

		local output, binary, err = set_wallpaper(path)
		if not output or not output.status.success then
			local detail = output and failure_detail(output)
				or err
				or "desktoppr was not found in PATH, /opt/homebrew/bin, or /usr/local/bin"
			notify("desktoppr could not set the wallpaper: " .. tostring(detail), "error")
			return
		end

		notify("Set " .. (path:match("([^/]+)$") or path) .. " via " .. binary, "info")
	end,
}
