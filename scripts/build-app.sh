#!/bin/bash
# Builds CheckUrThermals.app from the Swift package. No Xcode project and no Glaze needed.
#
#   ./scripts/build-app.sh            # build into build/CheckUrThermals.app
#   ./scripts/build-app.sh --install  # build, then copy to /Applications
#   CONFIG=debug ./scripts/build-app.sh
#   VERSION=2.1.0 BUILD_NUMBER=7 ./scripts/build-app.sh  # stamp a release version
#
# To package the app as a drag-to-install DMG, use ./scripts/make-dmg.sh.
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${CONFIG:-release}"
APP_NAME="CheckUrThermals"
APP="build/$APP_NAME.app"

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "CheckUrThermals reads Apple silicon sensors and only runs on arm64 Macs." >&2
  exit 1
fi

echo "==> Building ($CONFIG)"
swift build -c "$CONFIG" --arch arm64
BIN="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp "$BIN/CheckUrThermalsFanHelper" "$APP/Contents/MacOS/CheckUrThermalsFanHelper"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# The desktop widget is an app extension inside the app bundle.
WIDGET="$APP/Contents/PlugIns/CheckUrThermalsWidget.appex"
mkdir -p "$WIDGET/Contents/MacOS"
cp "$BIN/CheckUrThermalsWidget" "$WIDGET/Contents/MacOS/CheckUrThermalsWidget"
cp Resources/Widget/Info.plist "$WIDGET/Contents/Info.plist"

# Releases stamp the version from the git tag (see .github/workflows/release.yml).
# The widget always carries the same version as the app.
for PLIST in "$APP/Contents/Info.plist" "$WIDGET/Contents/Info.plist"; do
  if [[ -n "${VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION#v}" "$PLIST"
  fi
  if [[ -n "${BUILD_NUMBER:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
  fi
done

echo "==> Signing (ad hoc)"
# Inside out: nested code first, then the app that seals it. The widget must be
# sandboxed for macOS to load it.
codesign --force --sign - --entitlements Resources/Widget/Widget.entitlements "$WIDGET"
codesign --force --sign - "$APP/Contents/MacOS/CheckUrThermalsFanHelper"
codesign --force --sign - "$APP"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> Installing to /Applications"
  # Quit a running copy first; the fan helper returns the fans to automatic when it disconnects.
  pkill -x "$APP_NAME" 2>/dev/null && sleep 1 || true
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" "/Applications/$APP_NAME.app"
  echo "Installed /Applications/$APP_NAME.app"
  # Register the app (and its widget) with Launch Services before opening it.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/$APP_NAME.app" 2>/dev/null || true
  open "/Applications/$APP_NAME.app"
else
  echo "Built $(pwd)/$APP"
  echo "Run it with: open \"$(pwd)/$APP\""
fi
