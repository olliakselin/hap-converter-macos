# HAP Converter

A macOS app and command-line tool that batch-convert video to [HAP](https://hap.video)
(Hap, Hap Alpha, Hap Q, Hap Q Alpha) in QuickTime `.mov`. FFmpeg is built in.

<img src="docs/screenshot.png" width="820" alt="HAP Converter window">

Requires a Mac with Apple silicon and macOS 13 or later.

## Install

Download the `.dmg` from [Releases](../../releases/latest) and drag the app to Applications.
Builds aren't notarized, so on first launch open the app once, then click **Open Anyway** in
System Settings › Privacy & Security.

## App

Drop files or folders on the window, choose Hap or Hap Q (and **Alpha** to keep
transparency), then click Convert. Output goes to `~/Movies/HAP Converter` unless you
choose another folder, named `<name>_HAP.mov`, `_HAPA.mov`, `_HAPQ.mov` or `_HAPQA.mov`.
Existing files are never overwritten.

| Format | Alpha | Typical size |
|---|:---:|---|
| Hap | – | 1× |
| Hap Alpha | ✓ | 1.5–2× |
| Hap Q | – | 2× |
| Hap Q Alpha | ✓ | 2.5× |

All formats use Snappy with 12 chunks. Audio becomes 16-bit PCM, stereo, 48 kHz.

## Command line

`hapconvert` is inside the app and is also in the Releases as `hapconvert-<version>-macos-arm64.tar.gz`
(keep it next to its `ffmpeg`). To use the app's copy:

```bash
ln -s "/Applications/HAP Converter.app/Contents/MacOS/hapconvert" /usr/local/bin/hapconvert
```

```bash
hapconvert clip.mov                      # clip_HAP.mov next to the source
hapconvert -q hapq -a -o out/ footage/   # Hap Q Alpha, whole folder, into out/
```

| Option | Default | Purpose |
|---|---|---|
| `-q`, `--quality hap\|hapq` | `hap` | Hap or Hap Q |
| `-a`, `--alpha` | off | Keep transparency |
| `-o`, `--output DIR` | next to each source | Output folder |
| `-j`, `--jobs N` | `4` | Files converted at once |
| `--ffmpeg PATH` | bundled | Use another ffmpeg with the `hap` encoder |

Progress goes to stderr. Exit status: `0` all converted, `1` a file failed or none found,
`2` bad arguments or ffmpeg missing, `130` interrupted.

## Build

Needs Xcode 15+ or the Command Line Tools.

```bash
./scripts/build_app.sh
```

Writes `dist/hap-converter-<version>.dmg` and `dist/hapconvert-<version>-macos-arm64.tar.gz`;
the app is in `build/app.noindex/`. The first build downloads and compiles FFmpeg and Snappy
(checksum-verified). Environment variables: `VERSION`, `BUNDLE_ID`, `SIGN_ID` (default ad-hoc),
`NOTARY_PROFILE` (notarize with a Developer ID). For development, `swift run` uses
`HAP_CONVERTER_FFMPEG` or Homebrew's `ffmpeg-full`.

## Third-party software and license

HAP Converter is under the [MIT License](LICENSE). It bundles:

- **[FFmpeg](https://ffmpeg.org) 9.1**, LGPL 2.1 or later, built without GPL or non-free
  components and run as a separate program. `patches/ffmpeg-hap-q-alpha.patch` adds Hap Q
  Alpha encoding and is under the same license. The source is on
  [ffmpeg.org](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz) and attached to each release;
  `scripts/build_ffmpeg.sh` rebuilds the binary from it.
- **[Snappy](https://github.com/google/snappy) 1.3.1**, BSD 3-clause.

License texts and the build configuration are in the app under Help › Open-Source Licenses.
