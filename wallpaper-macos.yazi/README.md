# wallpaper-macos.yazi

Sets the hovered file as the wallpaper on every connected macOS display.

Requires Yazi 26.5.6 or newer and [desktoppr](https://github.com/scriptingosx/desktoppr). The plugin checks `PATH`, `/opt/homebrew/bin/desktoppr`, then `/usr/local/bin/desktoppr`.

## Installation

```sh
ya pkg add deppess/yazi-plugins:wallpaper-macos
```

## Usage

```toml
# keymap.toml
[[mgr.prepend_keymap]]
on = ["n", "w"]
run = "plugin wallpaper-macos"
desc = "Set wallpaper"
```

## License

PolyForm Strict License 1.0.0 (`SPDX-License-Identifier: PolyForm-Strict-1.0.0`). See [LICENSE](LICENSE).
