#!/bin/bash
# Packages CheckUrThermals.app into a drag-to-install disk image:
# build/CheckUrThermals-<version>-arm64.dmg
#
#   ./scripts/make-dmg.sh                 # build the app, then the DMG
#   VERSION=2.1.0 ./scripts/make-dmg.sh   # stamp a version into the app first
#   SKIP_BUILD=1 ./scripts/make-dmg.sh    # package the existing build/CheckUrThermals.app
#
# The window layout is in scripts/dmg-settings.py and the background in
# Resources/dmg/. dmgbuild writes Finder's layout file directly, so nothing has
# to script Finder, and it behaves the same here and on GitHub's Mac runners.
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="CheckUrThermals"
APP="build/$APP_NAME.app"

if [[ -z "${SKIP_BUILD:-}" ]]; then
  ./scripts/build-app.sh
fi
if [[ ! -d "$APP" ]]; then
  echo "No $APP yet. Run ./scripts/build-app.sh first." >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="build/$APP_NAME-$VERSION-arm64.dmg"

# dmgbuild is a small Python tool. It lives in its own environment under build/,
# so nothing is installed system-wide.
VENV="build/.dmg-venv"
if [[ ! -x "$VENV/bin/dmgbuild" ]]; then
  echo "==> Installing dmgbuild into $VENV"
  python3 -m venv "$VENV"
  "$VENV/bin/python" -m pip install --quiet --upgrade pip || true
  "$VENV/bin/python" -m pip install --quiet dmgbuild
fi

echo "==> Creating $DMG"
rm -f "$DMG"
"$VENV/bin/dmgbuild" \
  -s scripts/dmg-settings.py \
  -D app="$APP" \
  -D background=Resources/dmg/background.png \
  -D icon=Resources/AppIcon.icns \
  "$APP_NAME $VERSION" "$DMG"

hdiutil verify "$DMG" >/dev/null
echo "Built $(pwd)/$DMG"
