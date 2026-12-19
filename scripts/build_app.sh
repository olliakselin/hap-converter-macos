#!/usr/bin/env bash
# Builds HAP Converter.app, dist/hap-converter-<version>.dmg and the command-line
# tool archive dist/hapconvert-<version>-macos-arm64.tar.gz.
#
# The app is assembled in build/app.noindex/. Spotlight skips folders ending in
# .noindex, so searches (and launchers that use Spotlight) only find the copy
# installed in Applications, not build output.
#
# Optional environment:
#   VERSION         app version (default 1.0)
#   BUNDLE_ID       bundle identifier (default com.hap-converter.app)
#   SIGN_ID         codesign identity. Default "-" (ad-hoc): works, but other
#                   Macs show a "could not verify" warning on first open.
#                   Use "Developer ID Application: Name (TEAMID)" to avoid it.
#   NOTARY_PROFILE  notarytool keychain profile. With a Developer ID, the DMG
#                   is notarized and stapled. Create one once with:
#                   xcrun notarytool store-credentials <profile> --apple-id ... --team-id ...
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="HAP Converter"
EXEC=HapConverter
VERSION="${VERSION:-1.0}"
BUNDLE_ID="${BUNDLE_ID:-com.hap-converter.app}"
SIGN_ID="${SIGN_ID:--}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
MIN_MACOS=13.0
FFMPEG=build/ffmpeg/bin/ffmpeg

# Build ffmpeg if it's missing or its build script or patches changed since.
if [[ ! -x $FFMPEG || -n "$(find scripts/build_ffmpeg.sh patches -newer "$FFMPEG" 2>/dev/null)" ]]; then
  ./scripts/build_ffmpeg.sh
fi

echo "==> Compiling app and command-line tool"
printf '// Rewritten from VERSION by scripts/build_app.sh.\nlet version = "%s"\n' "$VERSION" > Sources/hapconvert/Version.swift
swift build -c release --arch arm64
BINDIR="$(swift build -c release --arch arm64 --show-bin-path)"
BIN="$BINDIR/$EXEC"
CLI="$BINDIR/hapconvert"

echo "==> Icon"
if [[ ! -f build/AppIcon.icns || scripts/make_icon.swift -nt build/AppIcon.icns ]]; then
  rm -rf build/AppIcon.iconset
  swift scripts/make_icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

echo "==> Assembling bundle"
APP="build/app.noindex/$APP_NAME.app"
rm -rf build/app.noindex dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist
cp "$BIN" "$APP/Contents/MacOS/$EXEC"
cp "$FFMPEG" "$APP/Contents/MacOS/ffmpeg"
cp "$CLI" "$APP/Contents/MacOS/hapconvert"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R build/ffmpeg/licenses "$APP/Contents/Resources/Licenses"
cp LICENSE "$APP/Contents/Resources/Licenses/HAP-Converter-LICENSE.txt"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$EXEC</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.video</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Video</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array><string>public.movie</string><string>public.folder</string></array>
    </dict>
  </array>
</dict>
</plist>
EOF
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Signing (${SIGN_ID})"
TIMESTAMP=--timestamp
[[ $SIGN_ID == "-" ]] && TIMESTAMP=--timestamp=none
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" "$APP/Contents/MacOS/ffmpeg"
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" "$APP/Contents/MacOS/hapconvert"
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" "$APP"
codesign --verify --strict --deep "$APP"

echo "==> Command-line archive"
CLI_DIR="build/cli.noindex/hapconvert-$VERSION"
rm -rf build/cli.noindex; mkdir -p "$CLI_DIR"
cp "$APP/Contents/MacOS/hapconvert" "$APP/Contents/MacOS/ffmpeg" "$CLI_DIR/"
cp -R "$APP/Contents/Resources/Licenses" "$CLI_DIR/Licenses"
CLI_TAR="dist/hapconvert-$VERSION-macos-arm64.tar.gz"
tar -C build/cli.noindex -czf "$CLI_TAR" "hapconvert-$VERSION"
rm -rf build/cli.noindex

echo "==> Disk image"
STAGE=build/dmg.noindex
rm -rf "$STAGE"; mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
if [[ $SIGN_ID == "-" ]]; then
  cat > "$STAGE/If macOS blocks the app.txt" <<'EOF'
HAP Converter isn't notarized by Apple, so the first time you open it
macOS says it "could not verify" the app. To open it anyway:

1. Drag HAP Converter to Applications and try to open it once.
   Click Done (not Move to Trash).
2. Open System Settings > Privacy & Security, scroll down, and click
   "Open Anyway" next to the HAP Converter message. Confirm with your
   password.

You only need to do this once.

Or, in Terminal:
  xattr -dr com.apple.quarantine "/Applications/HAP Converter.app"
EOF
fi
DMG="dist/hap-converter-$VERSION.dmg"
hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

if [[ $SIGN_ID != "-" ]]; then
  codesign --sign "$SIGN_ID" --timestamp "$DMG"
  if [[ -n $NOTARY_PROFILE ]]; then
    echo "==> Notarizing"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
  fi
fi

echo "==> Done"
du -sh "$APP" "$DMG" "$CLI_TAR"
