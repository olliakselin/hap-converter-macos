#!/usr/bin/env bash
# Builds a small, static, LGPL-licensed ffmpeg with the HAP encoder for
# Apple Silicon Macs running macOS 13 or later. No Homebrew needed at runtime.
#
#   Output: build/ffmpeg/bin/ffmpeg  (+ build/ffmpeg/licenses/)
#
# Homebrew's ffmpeg can't be bundled: it links ~85 Homebrew dylibs, its
# snappy only runs on the macOS it was built for, and plain `ffmpeg` has no
# HAP encoder at all.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
B="$ROOT/build"
MIN_MACOS=13.0
JOBS="$(sysctl -n hw.ncpu)"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
export MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS"

FFMPEG_VER=9.1
FFMPEG_URL="https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VER.tar.xz"
FFMPEG_SHA=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
SNAPPY_VER=1.3.1
SNAPPY_URL="https://github.com/google/snappy/archive/refs/tags/$SNAPPY_VER.tar.gz"
SNAPPY_SHA=893f708a0bf4b5529d555ffcee390e940e932fcf90261f682604475a76cd0247

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

fetch() { # url sha256 dest
  local url=$1 want=$2 dest=$3
  if [[ -f $dest && "$(sha "$dest")" == "$want" ]]; then return; fi
  mkdir -p "$(dirname "$dest")"
  curl -fL --retry 3 -o "$dest.part" "$url"
  local got; got="$(sha "$dest.part")"
  if [[ $got != "$want" ]]; then
    rm -f "$dest.part"; echo "Checksum mismatch for $url (got $got)" >&2; exit 1
  fi
  mv "$dest.part" "$dest"
}

echo "==> Fetching sources"
FFMPEG_TAR="$B/downloads/ffmpeg/ffmpeg-$FFMPEG_VER.tar.xz"
SNAPPY_TAR="$B/downloads/snappy/snappy-$SNAPPY_VER.tar.gz"
fetch "$FFMPEG_URL" "$FFMPEG_SHA" "$FFMPEG_TAR"
fetch "$SNAPPY_URL" "$SNAPPY_SHA" "$SNAPPY_TAR"

rm -rf "$B/src"; mkdir -p "$B/src"
tar -xf "$FFMPEG_TAR" -C "$B/src"
tar -xf "$SNAPPY_TAR" -C "$B/src"
F="$B/src/ffmpeg-$FFMPEG_VER"
S="$B/src/snappy-$SNAPPY_VER"

# Local changes to ffmpeg, e.g. Hap Q Alpha encoding (upstream only decodes it).
for p in "$ROOT"/patches/ffmpeg-*.patch; do
  [[ -e $p ]] || continue
  echo "==> Applying $(basename "$p")"
  patch -s -d "$F" -p1 < "$p"
done

# --- snappy: four .cc files, compiled directly (no cmake needed) -------------
echo "==> Building snappy $SNAPPY_VER"
SP="$B/snappy"
rm -rf "$SP"; mkdir -p "$SP/include" "$SP/lib" "$SP/obj"
IFS=. read -r SMAJ SMIN SPAT <<<"$SNAPPY_VER"
sed -e 's/\${HAVE_SYS_UIO_H_01}/1/g' \
    -e "s/\${PROJECT_VERSION_MAJOR}/$SMAJ/" \
    -e "s/\${PROJECT_VERSION_MINOR}/$SMIN/" \
    -e "s/\${PROJECT_VERSION_PATCH}/$SPAT/" \
    "$S/snappy-stubs-public.h.in" > "$SP/include/snappy-stubs-public.h"
cat > "$SP/obj/config.h" <<'EOF'
#ifndef THIRD_PARTY_SNAPPY_OPENSOURCE_CMAKE_CONFIG_H_
#define THIRD_PARTY_SNAPPY_OPENSOURCE_CMAKE_CONFIG_H_
#define HAVE_ATTRIBUTE_ALWAYS_INLINE 1
#define HAVE_BUILTIN_CTZ 1
#define HAVE_BUILTIN_EXPECT 1
#define HAVE_BUILTIN_PREFETCH 1
#define HAVE_FUNC_MMAP 1
#define HAVE_FUNC_SYSCONF 1
#define HAVE_LIBLZO2 0
#define HAVE_LIBZ 0
#define HAVE_LIBLZ4 0
#define HAVE_SYS_MMAN_H 1
#define HAVE_SYS_RESOURCE_H 1
#define HAVE_SYS_TIME_H 1
#define HAVE_SYS_UIO_H 1
#define HAVE_UNISTD_H 1
#define HAVE_WINDOWS_H 0
#define SNAPPY_HAVE_SSSE3 0
#define SNAPPY_HAVE_X86_CRC32 0
#define SNAPPY_HAVE_BMI2 0
#define SNAPPY_HAVE_NEON 1
#define SNAPPY_RVV_1 0
#define SNAPPY_RVV_0_7 0
#define SNAPPY_HAVE_NEON_CRC32 1
#define SNAPPY_IS_BIG_ENDIAN 0
#endif
EOF
for f in snappy snappy-c snappy-sinksource snappy-stubs-internal; do
  clang++ -std=c++11 -O2 -DNDEBUG -DHAVE_CONFIG_H -fno-exceptions -fno-rtti \
    -arch arm64 -mmacosx-version-min="$MIN_MACOS" \
    -I"$SP/obj" -I"$SP/include" -I"$S" -c "$S/$f.cc" -o "$SP/obj/$f.o"
done
ar rcs "$SP/lib/libsnappy.a" "$SP"/obj/*.o
cp "$S/snappy.h" "$S/snappy-c.h" "$S/snappy-sinksource.h" "$SP/include/"
# ffmpeg's configure links "-lsnappy -lstdc++"; macOS only ships libc++.
ln -sf "$SDK/usr/lib/libc++.tbd" "$SP/lib/libstdc++.tbd"

# --- ffmpeg: every decoder/demuxer, but only the HAP + PCM encoders ---------
echo "==> Configuring ffmpeg $FFMPEG_VER"
OUT="$B/ffmpeg"
rm -rf "$OUT"; mkdir -p "$OUT/obj"
FFMPEG_FLAGS=(
  --prefix="$OUT"
  --cc=clang --arch=arm64
  --extra-cflags="-mmacosx-version-min=$MIN_MACOS -I$SP/include"
  --extra-ldflags="-mmacosx-version-min=$MIN_MACOS -L$SP/lib"
  --disable-autodetect --enable-zlib --enable-bzlib
  --enable-libsnappy
  --enable-static --disable-shared
  --disable-programs --enable-ffmpeg
  --disable-doc --disable-debug
  --disable-network --disable-devices
  --disable-encoders --enable-encoder=hap,pcm_s16le
  --disable-muxers --enable-muxer=mov
)
( cd "$OUT/obj" && "$F/configure" "${FFMPEG_FLAGS[@]}" )

echo "==> Building ffmpeg (a few minutes)"
make -C "$OUT/obj" -j"$JOBS"
make -C "$OUT/obj" install-progs

# --- licences + how it was built (for LGPL compliance) ----------------------
mkdir -p "$OUT/licenses"
cp "$F/COPYING.LGPLv2.1" "$OUT/licenses/ffmpeg-COPYING.LGPLv2.1"
cp "$S/COPYING" "$OUT/licenses/snappy-COPYING"
{
  echo "ffmpeg $FFMPEG_VER  (LGPL 2.1 or later)"
  echo "Source: $FFMPEG_URL"
  echo "SHA-256: $FFMPEG_SHA"
  echo
  echo "snappy $SNAPPY_VER  (BSD 3-clause)"
  echo "Source: $SNAPPY_URL"
  echo "SHA-256: $SNAPPY_SHA"
  echo
  echo "ffmpeg configure flags:"
  printf '  %s\n' "${FFMPEG_FLAGS[@]}" | sed "s|$ROOT/||g"
  echo
  echo "Patches applied to the ffmpeg source (included next to this file):"
  for p in "$ROOT"/patches/ffmpeg-*.patch; do [[ -e $p ]] && echo "  $(basename "$p")"; done
  echo
  echo "Rebuild with scripts/build_ffmpeg.sh from the HAP Converter source."
} > "$OUT/licenses/ffmpeg-build-info.txt"
for p in "$ROOT"/patches/ffmpeg-*.patch; do [[ -e $p ]] && cp "$p" "$OUT/licenses/"; done

# --- sanity checks -----------------------------------------------------------
BIN="$OUT/bin/ffmpeg"
"$BIN" -hide_banner -encoders | grep -q ' hap ' || { echo "HAP encoder missing!" >&2; exit 1; }
"$BIN" -hide_banner -h encoder=hap | grep -q 'hap_q_alpha' || { echo "Hap Q Alpha patch missing!" >&2; exit 1; }
if otool -L "$BIN" | tail -n +2 | grep -v -E '^\s+(/usr/lib/|/System/Library/)'; then
  echo "Non-system library linked (above) - binary would not be portable!" >&2; exit 1
fi
echo "==> Done: $BIN ($(du -h "$BIN" | cut -f1)), $(otool -l "$BIN" | awk '/minos/{print "macOS " $2 "+"; exit}')"
otool -L "$BIN"
