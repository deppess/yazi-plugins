# Changelog

## 0.8.3 - 2026-12-24

First release of the whole collection.

### Security

- sudo: a crafted file name could run commands, including under `sudo`.
- sudo: the Helix action could load a project's `.helix/` settings as root.
- preview-git: hovering an untrusted repository could run its filter commands.
- sfync: push and pull no longer go through a shell.

### Fixed

- archive-info: ordinary archives failed to preview with a `tonumber` error.
- metaclean: JPEG, JPEG XL and HEIC files were skipped with FFmpeg 9.1 and ExifTool 13.68.
- sfync: mount and unmount failed on macOS, and push and pull could not run.

### Changed

- READMEs are consistent, state the minimum Yazi version and drop dead links.
