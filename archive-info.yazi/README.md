# archive-info.yazi

Previews an archive's stats and tests its integrity, in the same layout as [mediainfo.yazi](https://github.com/boydaihungst/mediainfo.yazi), and extracts archives next to themselves. It replaces Yazi's built-in archive previewer, which only lists the files and shows a corrupted archive the same as a good one.

Requires Yazi 26.9.1 or newer and [7-Zip](https://www.7-zip.org) (`7zz` or `7z`) for the preview, and [unar](https://theunarchiver.com/command-line) for extracting. `bsdtar` is optional; macOS includes it.

## What it shows

The status comes first: Good, Damaged, Incomplete, Locked, Partly locked, Unchecked or Not an archive. Below it are an Archive section (format, size on disk, unpacked size, compression ratio, file and folder counts, methods, largest file, date range), a Protection section when the archive has a password, then Problems, Volumes and Contents.

Hovering an archive runs 7-Zip's full test, which reads every file's data and checks its checksum. Listing alone can't tell a corrupted archive from a good one. The stats appear at once and the status follows when the test finishes. Moving to another file stops the test, and results are kept for the session, so going back to an archive doesn't test it again. A short pause before each test keeps scrolling past archives from starting one per file.

- **Locked archives:** a password isn't a fault, so Locked is shown as a neutral state and never as an error. The file list and structure are still checked. Contents that need the password are reported as not checked rather than broken, and a 7z with encrypted file names is shown as locked with its names hidden. The Protection section gives the cipher (ZipCrypto is marked weak), whether file names are visible, and how many files are locked.
- **Multi-volume sets:** `.7z.001`, `.zip.001` and other numbered splits, spanned zips (`.z01` … `.zip`) and RAR volumes (`.part1.rar`, `.r00`). Hovering any part shows the whole set. Every volume is checked for gaps and for a size that differs from the others, so a missing or truncated part is named. When a file's data is damaged, the volumes that hold it are named where the format records file positions (zip). A solid 7z doesn't, so only the damaged files are named.
- **Compressed tar** (`.tar.gz`, `.tar.xz`, `.tar.zst`, `.tar.bz2` and so on): the compressed stream's checksum is tested and the tar inside is listed. Tar itself stores no data checksums. 7-Zip reports the extended-attribute headers macOS `tar` writes as a header error; when `bsdtar` reads every header cleanly, that is shown as a note instead.
- **Large archives:** an archive over 4 GiB is listed but not tested on hover (see `max_test_size`).

The contents list stops after 2,000 entries. File names and 7-Zip messages are untrusted, so control characters and bidirectional overrides are replaced before they are shown.

## Extracting

`plugin archive-info extract` extracts the selected archives, or the hovered one, into the folder they are in. Hovering or selecting any part of a multi-volume set extracts the whole set.

- Everything is extracted into a hidden folder first and moved into place only when it succeeds, so a wrong password or a failure leaves nothing behind.
- One top-level item is moved out; several get a folder named after the archive. A name that already exists gets a numbered name, so nothing is overwritten.
- A locked archive asks for its password with a hidden prompt, three tries, and the password that worked is tried first on the next archive in the same batch. It is never stored.
- unar only takes a password on its command line, so it is visible to other local processes while that archive extracts.

## Installation

```sh
ya pkg add deppess/yazi-plugins:archive-info
```

## Usage

```toml
# yazi.toml
[plugin]
prepend_previewers = [
  { mime = "application/{zip,rar,7z*,tar,gzip,xz,zstd,bzip*,lzma,compress,archive,cpio,arj,xar,ms-cab*}", run = "archive-info" },
  { url = "*.[0-9][0-9][0-9]", run = "archive-info" },
  { url = "*.z[0-9][0-9]", run = "archive-info" },
  { url = "*.r[0-9][0-9]", run = "archive-info" },
]

# Make Open extract archives.
[[opener.extract]]
run = "ya emit plugin archive-info extract"
desc = "Extract"
```

The first rule takes over every archive type Yazi's built-in previewer handles. The other three catch volumes whose names don't identify them as archives. Scroll the preview with `J` and `K`.

Pair the opener with an `open` rule such as `{ mime = "application/{zip,rar,7z*,tar,gzip,xz,zstd,bzip*,lzma,compress,archive,cpio,arj,xar,ms-cab*}", use = "extract" }`, or bind a key:

```toml
# keymap.toml
[[mgr.prepend_keymap]]
on = ["e", "x"]
run = "plugin archive-info extract"
desc = "Extract archives"
```

## Configuration

```lua
-- init.lua
require("archive-info"):setup({
  max_test_size = 4 * 1024 * 1024 * 1024, -- bytes; 0 tests every size
})
```

## License

This plugin is licensed under PolyForm Strict License 1.0.0 (`SPDX-License-Identifier: PolyForm-Strict-1.0.0`). See [LICENSE](LICENSE).
