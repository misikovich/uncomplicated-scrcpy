#!/usr/bin/env bash
# Builds "Uncomplicated Scrcpy.app" into ./build.
#   scripts/build-app.sh            build only
#   scripts/build-app.sh --install  build, copy to /Applications and launch
#   scripts/build-app.sh --dmg      build and package a drag-to-install DMG
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Uncomplicated Scrcpy"
EXECUTABLE="UncomplicatedScrcpy"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"

cd "$ROOT"
echo "→ Compiling (release)…"
SWIFT_FLAGS=(-c release --triple arm64-apple-macosx26.0)   # Apple Silicon only
swift build "${SWIFT_FLAGS[@]}"
BIN_DIR="$(swift build "${SWIFT_FLAGS[@]}" --show-bin-path)"

echo "→ Assembling $APP_NAME.app…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

echo "→ Rendering app icon…"
ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET"
if swift "$ROOT/scripts/make-icon.swift" "$ROOT/assets/icon.svg" "$ICONSET" \
   && iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"; then
  rm -rf "$ICONSET"
else
  echo "  (icon generation failed; continuing without a custom icon)"
fi

# scrcpy loads scrcpy.png (window + Dock icon) and disconnected.png from SCRCPY_ICON_DIR.
echo "→ Rendering mirror session icons…"
SCRCPY_ICONS="$APP/Contents/Resources/ScrcpyIcons"
swift "$ROOT/scripts/make-icon.swift" "$ROOT/assets/session-icon.svg" "$SCRCPY_ICONS/scrcpy.png" 512 \
  && swift "$ROOT/scripts/make-icon.swift" "$ROOT/assets/session-disconnected.svg" "$SCRCPY_ICONS/disconnected.png" 256 \
  || { rm -rf "$SCRCPY_ICONS"; echo "  (session icon generation failed; scrcpy will use its own icon)"; }

echo "→ Bundling scrcpy and Android tools…"
bash scripts/bundle-tools.sh "$APP" "$BUILD_DIR/downloads"

echo "→ Signing (ad-hoc)…"
codesign --force --sign - --timestamp=none "$APP"

codesign --verify --deep --strict "$APP"
echo "✓ Built $APP"

if [[ "${1:-}" == "--dmg" ]]; then
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
  DMG="$BUILD_DIR/Uncomplicated-Scrcpy-$VERSION.dmg"
  STAGING="$BUILD_DIR/dmg-staging"
  echo "→ Packaging ${DMG}…"
  rm -rf "$STAGING" "$DMG"
  mkdir -p "$STAGING"
  ditto "$APP" "$STAGING/$APP_NAME.app"
  ln -s /Applications "$STAGING/Applications"   # drag-to-install target
  hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG"
  rm -rf "$STAGING"
  echo "✓ Packaged $DMG"
fi

if [[ "${1:-}" == "--install" ]]; then
  DEST="/Applications/$APP_NAME.app"
  echo "→ Installing to ${DEST}…"
  pkill -x "$EXECUTABLE" 2>/dev/null && sleep 1 || true
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "✓ Installed and launched"
fi
