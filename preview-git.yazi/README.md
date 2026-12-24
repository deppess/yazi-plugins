# preview-git.yazi

Previews a git repository when its `.git` folder is hovered: the remotes, the working tree status and the recent history.

Requires Yazi 26.9.1 or newer and `git`.

## What it shows

- **Remotes:** one line per remote. Fetch and push are listed separately only when their URLs differ.
- **Status:** the branch and its upstream, then the changed files, as `git status -bs` prints them.
- **Log:** the last 15 commits as a graph, with relative dates and branch and tag names.

Scroll the preview with `J` and `K`. Remote names, URLs and commit subjects come from the repository, so control characters and bidirectional overrides in them are replaced before they are shown. Git runs with `core.fsmonitor` turned off, so a repository's own config can't make the preview run a program.

Derived from [AminurAlam/yazi-plugins](https://github.com/AminurAlam/yazi-plugins/tree/main/preview-git.yazi). The local changes run git in the previewed repository, not in the folder Yazi was started from, merge duplicate remote lines, make the preview scrollable, handle folders that aren't repositories, show the log length as an option and sanitize repository text. See [LICENSE](LICENSE) for the license.

A repository whose own config sets `filter` commands shows no status, because `git status` would run them. Changes inside submodules aren't listed.

## Installation

```sh
ya pkg add deppess/yazi-plugins:preview-git
```

## Usage

```toml
# yazi.toml
[plugin]
prepend_previewers = [
  { url = "**/.git/", run = "preview-git" },
]
```

## Configuration

```lua
-- init.lua
require("preview-git"):setup({
  log_limit = 15, -- commits shown in the log
})
```

## License

This plugin is licensed under the GNU General Public License v3.0, like the plugin it is derived from. See the [LICENSE](LICENSE) file.
