# yazi-plugins

A collection of Yazi plugins. They are developed on macOS; Windows and Linux support is planned.

Source: [Codeberg](https://codeberg.org/deppes/yazi-plugins) (primary) · [GitHub](https://github.com/deppess/yazi-plugins) (mirror)

Install an individual plugin with:

```sh
ya pkg add deppess/yazi-plugins:<name>
```

Each plugin README and its top-level `@since` annotation document the authoritative minimum Yazi version, platform, dependencies, configuration, and suggested keybindings. This collection is validated against Yazi 26.9.1.

## Plugins

| Plugin | Description |
|---|---|
| [archive-info.yazi](archive-info.yazi) | Previews an archive's stats and tests its integrity, including encrypted archives and multi-volume sets. |
| [crypter-macos.yazi](crypter-macos.yazi) | Mounts and locks an encrypted APFS volume at a configured path. |
| [fs-usage-macos.yazi](fs-usage-macos.yazi) | Shows the current filesystem's used space. |
| [media-search.yazi](media-search.yazi) | Searches folders under a configured media-library root. |
| [metaclean.yazi](metaclean.yazi) | Removes identity metadata from photos, video and audio without re-encoding. |
| [preview-git.yazi](preview-git.yazi) | Previews a repository's remotes, status and recent history when its `.git` folder is hovered. |
| [sfync.yazi](sfync.yazi) | Syncs, compares, transfers, and mounts sfync profiles. |
| [sudo.yazi](sudo.yazi) | Runs supported file operations through `sudo`. |
| [system-clipboard.yazi](system-clipboard.yazi) | Copies files as native macOS clipboard file references. |
| [timemachine-macos.yazi](timemachine-macos.yazi) | Browse and restore Time Machine backups, start a backup with status bar progress. |
| [translate-macos.yazi](translate-macos.yazi) | Writes translated subtitles for videos with on-device Apple speech and translation models. |
| [trash-empty-macos.yazi](trash-empty-macos.yazi) | Clears every macOS trash location. |
| [wallpaper-macos.yazi](wallpaper-macos.yazi) | Sets the hovered file through `desktoppr`. |
| [zoom.yazi](zoom.yazi) | Enlarges or shrinks the hovered image preview. |

## Verify

Releases are signed git tags, checked against the project's SSH keys (the second signed tags before December 2026):

```sh
echo 'deppes.git@pm.me namespaces="git" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJX21Jb4b349/xfKlNPQAMQ/z+Dak4+17q0gDtOjjlmK' > allowed_signers
echo 'deppes.git@pm.me namespaces="git" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGBmnkV3mJzMh3iEAOtorfKd7djleefAyyGk4BbanTIw' >> allowed_signers
git -c gpg.ssh.allowedSignersFile=allowed_signers verify-tag v0.4.0
```

Codeberg and GitHub also show signed commits and tags as Verified.

## Build and test

Requires [StyLua](https://github.com/JohnnyMorganz/StyLua) and Lua. `scripts/check` checks formatting, syntax and that every plugin is set up the same way. CI runs it on every push, along with the MetaClean tests (see [its README](metaclean.yazi/README.md)).

```sh
scripts/check
```

translate-macos.yazi also has a Swift helper, which needs the Xcode Command Line Tools:

```sh
translate-macos.yazi/build.sh /tmp/translate
```

## License

PolyForm Strict License 1.0.0 (`SPDX-License-Identifier: PolyForm-Strict-1.0.0`), except for the directories below. See [LICENSE](LICENSE).

Forks and adaptations keep their upstream licenses, shown in each directory's LICENSE file: fs-usage-macos.yazi, preview-git.yazi (GPL-3.0), system-clipboard.yazi and zoom.yazi.

I ask that this code not be used to train AI models. This is a request, not a license term.
