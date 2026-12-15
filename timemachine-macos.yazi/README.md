# timemachine-macos.yazi

Browse Time Machine backups from a Yazi overlay, restore files and folders, and start a backup with a progress item in the status bar.

The overlay has three columns like Yazi: the parent folder, the current folder and an info pane with size, kind, dates and how the item looks today. It opens at the folder you are in, as it was in the newest backup. `[` and `]` step through older and newer backups.

Each backup is mounted read-only from its APFS snapshot while the overlay is open and unmounted when it closes. Restores go beside the original as `name (restored YYYY-MM-DD)` and never overwrite anything.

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
```

Keys in the overlay: `j` `k` move, `h` `l` change folder, `[` `]` change backup, `space` marks, `r` restores the marked items or the hovered one, `b` starts a backup, `q` or `Esc` closes. Click selects, double-click opens a folder, scroll moves.

`setup()` takes optional `parent` (`"Status"` or `"Header"`), `align` (`"left"` or `"right"`), `order`, `label`, `fg`, `bg` and `rest`.

The terminal needs Full Disk Access to read protected folders in a backup.

Note that the keybindings above are just examples, please tune them as needed.

## License

PolyForm Strict License 1.0.0 (`SPDX-License-Identifier: PolyForm-Strict-1.0.0`).
