<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="HAP Converter icon">
</p>

<h1 align="center">HAP Converter</h1>

<p align="center">
  A native macOS app for batch-converting video to <a href="https://hap.video">HAP</a>.<br>
  Hap and Hap Q, with or without alpha. FFmpeg is built in, so there's nothing else to install.
</p>

<p align="center">
  <img src="docs/screenshot.png" width="820" alt="HAP Converter converting a batch of videos to Hap Q">
</p>

## Features

- **All four HAP formats**: Hap, Hap Alpha, Hap Q and Hap Q Alpha, in QuickTime `.mov`
- **Batch conversion** of files and whole folders: drop them on the window or the Dock icon
- **Parallel jobs**, up to one per CPU core, with progress for each file
- **Command-line tool** (`hapconvert`) for scripts and batch jobs
- **Self-contained**: a minimal FFmpeg build ships inside the app
- **Non-destructive**: existing files are never overwritten, and stopped or failed jobs leave no partial files behind
- **Handles awkward sources**: frames are padded to the multiple-of-4 size HAP requires, and subtitle and data tracks are skipped

## Requirements

- A Mac with Apple silicon
- macOS 13 Ventura or later

## Installation

Download the latest `.dmg` from [Releases](../../releases/latest), open it and drag
**HAP Converter** to Applications.

> [!NOTE]
> Builds that aren't notarized by Apple show a "could not verify" warning the first
> time they're opened. Open the app once, then go to **System Settings › Privacy &
> Security** and click **Open Anyway**.

## Usage

1. **Add videos.** Drop files or folders onto the window, or choose **File › Add Files…** (⌘O).
2. **Pick Hap or Hap Q**, and tick **Alpha** to keep transparency.
3. **Click Convert** (⌘↩). **Stop** (⌘.) cancels the files in progress.

Converted files are named `<name>_HAP.mov`, `_HAPA.mov`, `_HAPQ.mov` or `_HAPQA.mov`
and saved to `~/Movies/HAP Converter`, or to a folder you choose. If a file fails, right-click
it and choose **Show ffmpeg Log…** to see why.

### Command line

The app includes a command-line tool, `hapconvert`, for scripts and headless use. Link it
into your `PATH` (the app's own ffmpeg is found through the link):

```bash
ln -s "/Applications/HAP Converter.app/Contents/MacOS/hapconvert" /usr/local/bin/hapconvert
```

It's also on the [Releases](../../releases/latest) page as `hapconvert-<version>-macos-arm64.tar.gz`,
with ffmpeg beside it. Unpack it anywhere and keep the two files together.

```bash
hapconvert clip.mov                       # clip_HAP.mov, next to the source
hapconvert -q hapq -a -o out/ footage/    # Hap Q Alpha, every video in a folder, into out/
hapconvert --help
```

| Option | Default | Purpose |
|---|---|---|
| `-q`, `--quality hap\|hapq` | `hap` | Hap (smallest files) or Hap Q (better quality) |
| `-a`, `--alpha` | off | Keep transparency: Hap Alpha or Hap Q Alpha |
| `-o`, `--output DIR` | next to each source | Save into `DIR`, created if needed |
| `-j`, `--jobs N` | `4` | Files to convert at once |
| `--ffmpeg PATH` | the bundled one | Use a different ffmpeg (it needs the `hap` encoder) |
| `-h`, `--help`, `--version` | | Show help or the version |

Inputs can be files and folders, mixed. Folders are searched recursively for video files.
Unlike the app, the output goes next to each source unless you pass `-o`. Names and
overwrite protection are the same as in the app: `clip_HAP.mov`, then `clip_HAP 2.mov`
if that exists.

Progress is written to stderr: a live status line in a terminal, and one `✓` or `✗` line
per file when it's redirected, so stdout stays clean. Ctrl-C stops ffmpeg and removes
unfinished files.

| Exit status | Meaning |
|---|---|
| `0` | Every file converted |
| `1` | At least one file failed, or no video files were found |
| `2` | Bad arguments, a missing input, or ffmpeg not found |
| `130` | Interrupted with Ctrl-C |

Scripting examples:

```bash
# Hap Q Alpha for every video under ~/Footage, one file at a time
hapconvert -q hapq -a -j 1 -o ~/Movies/hap ~/Footage

# Stop a script if any conversion fails
hapconvert -o out/ clips/ || { echo "some files failed" >&2; exit 1; }

# Keep a log of what was written
hapconvert -o out/ clips/ 2> convert.log
```

If `hapconvert` can't find ffmpeg, put it next to the tool, pass `--ffmpeg`, or set
`HAP_CONVERTER_FFMPEG`.

### Formats

| Format | Texture compression | Alpha | Typical file size |
|---|---|:---:|---|
| Hap | DXT1 | – | 1× |
| Hap Alpha | DXT5 | ✓ | about 1.5–2× |
| Hap Q | Scaled YCoCg DXT5 | – | about 2× |
| Hap Q Alpha | Scaled YCoCg DXT5 + RGTC1 alpha | ✓ | about 2.5× |

Every format uses Snappy compression with 12 chunks, so the files decode on multiple
threads. Audio is converted to 16-bit PCM stereo at 48 kHz.

> [!TIP]
> Each conversion already uses every CPU core, so running more than 4–6 files at once
> rarely makes a batch finish sooner.

## Building from source

Requires Xcode 15 or later, or the Command Line Tools. Homebrew isn't needed.

```bash
./scripts/build_app.sh
```

The disk image and the command-line archive are written to `dist/` and the app to `build/app.noindex/`, a folder
Spotlight skips, so searching for the app only finds the installed copy.

The first build downloads the FFmpeg and Snappy sources, checks them against known
SHA-256 checksums and compiles them, which takes a few minutes. Later builds reuse
the result.

The build can be configured with environment variables:

| Variable | Default | Purpose |
|---|---|---|
| `VERSION` | `1.0` | App version |
| `BUNDLE_ID` | `com.hap-converter.app` | Bundle identifier |
| `SIGN_ID` | `-` (ad-hoc) | Code-signing identity, such as `Developer ID Application: Name (TEAMID)` |
| `NOTARY_PROFILE` | none | A `notarytool` keychain profile. With a Developer ID, the DMG is notarized and stapled |

For example, a signed and notarized release:

```bash
SIGN_ID="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=hap-converter VERSION=1.1 ./scripts/build_app.sh
```

### Project layout

| Path | Contents |
|---|---|
| `Sources/HapConverter/` | The SwiftUI app |
| `Sources/hapconvert/` | The command-line tool |
| `Sources/HapCore/` | Code shared by both: formats, ffmpeg arguments and process handling |
| `scripts/build_ffmpeg.sh` | Builds a minimal static FFmpeg with only the HAP and PCM encoders |
| `patches/` | Changes applied to FFmpeg before building (Hap Q Alpha encoding) |
| `scripts/build_app.sh` | Builds, bundles, signs and packages the app |
| `scripts/make_icon.swift` | Draws the app icon |

For development, `swift run` starts the app without bundling it. It uses the FFmpeg at
`HAP_CONVERTER_FFMPEG` if that's set, otherwise Homebrew's `ffmpeg-full`.

## Third-party software

HAP Converter includes:

- **[FFmpeg](https://ffmpeg.org) 9.1**, under the LGPL 2.1 or later. It's built without
  GPL or non-free components and runs as a separate helper program. Upstream FFmpeg can
  decode Hap Q Alpha but not encode it, so `patches/ffmpeg-hap-q-alpha.patch` adds an
  encoder for it.
- **[Snappy](https://github.com/google/snappy) 1.3.1**, under the BSD 3-clause licence.

Their licence texts, the FFmpeg patch and the exact build configuration are in the app
under **Help › Open-Source Licenses**. The FFmpeg source is available from
[ffmpeg.org](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz), and
`scripts/build_ffmpeg.sh` rebuilds the bundled binary from it.

## License

HAP Converter is released under the [MIT License](LICENSE).

The FFmpeg patch in `patches/` changes FFmpeg's own source code, so it's licensed like
FFmpeg itself, under the LGPL 2.1 or later.
