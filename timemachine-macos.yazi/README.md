# timemachine-macos.yazi

Browse Time Machine backups from a Yazi overlay, restore files and folders, and run backups by hand with a progress item in the status bar. Automatic backups can be switched off, so a backup only happens when you start one.

The overlay has three columns like Yazi: the parent folder, the current folder and an info pane with size, kind, dates and how the item looks today. It opens at the folder you are in, as it was in the newest backup. `[` and `]` step through older and newer backups.

Each backup is mounted read-only from its APFS snapshot while the overlay is open and unmounted when it closes. Restores go beside the original as `name (restored YYYY-MM-DD)` and never overwrite anything.

Requires macOS with Time Machine, and a Time Machine destination such as a NAS share or disk.

## Installation

```sh
ya pkg add deppess/yazi-plugins:timemachine-macos
```

## Usage

```lua
-- init.lua: adds the progress item (shown only while a backup runs)
require("timemachine-macos"):setup()
```

```toml
# keymap.toml
[[mgr.prepend_keymap]]
on   = ["B", "b"]
run  = "plugin timemachine-macos -- browse"
desc = "Browse Time Machine"

[[mgr.prepend_keymap]]
on   = ["B", "s"]
run  = "plugin timemachine-macos -- backup"
desc = "Start a Time Machine backup"

[[mgr.prepend_keymap]]
on   = ["B", "x"]
run  = "plugin timemachine-macos -- stop"
desc = "Stop the Time Machine backup"

[[mgr.prepend_keymap]]
on   = ["B", "i"]
run  = "plugin timemachine-macos -- info"
desc = "Show Time Machine status"
```

`info` shows whether automatic backups are on, the running phase and percentage, and the latest backup. Switching automatic backups on or off is done in System Settings; with them off, a backup runs only when you start one with `backup`.

Progress comes from `tmutil status`, which is system wide: any Yazi session, even one opened mid backup, shows the item and says when the backup finishes. It refreshes as you move around, not on a timer, and it hides itself on narrow terminals.

Keys in the overlay: `j` `k` move, `h` `l` change folder, `[` `]` change backup, `space` marks, `r` restores the marked items or the hovered one, `b` starts a backup, `q` or `Esc` closes. Click selects, double-click opens a folder, scroll moves.

`setup()` takes optional `parent` (`"Status"` or `"Header"`), `align` (`"left"` or `"right"`), `order`, `label`, `bg` (the accent text) and `rest` (the pill fill).

The terminal needs Full Disk Access to read protected folders in a backup.

Note that the keybindings above are just examples, please tune them up as needed to ensure they don't conflict with your other actions/plugins.

## License

This plugin is licensed under PolyForm Strict License 1.0.0 (`SPDX-License-Identifier: PolyForm-Strict-1.0.0`). For more information check the [LICENSE](LICENSE) file.
