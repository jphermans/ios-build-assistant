#!/usr/bin/env bash
# Build a Release app and package it as a drag-to-Applications DMG.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
unset SDKROOT

APP_NAME="iOS Build Assistant"
SCHEME="IOSBuildAssistant"
DERIVED="$ROOT/.build-release"
DIST="$ROOT/dist"

if [[ -x /opt/homebrew/bin/xcodegen ]]; then
  XCODEGEN=/opt/homebrew/bin/xcodegen
elif command -v xcodegen >/dev/null 2>&1; then
  XCODEGEN="$(command -v xcodegen)"
else
  echo "error: xcodegen is required (brew install xcodegen)" >&2
  exit 1
fi

"$XCODEGEN" generate

xcodebuild -project IOSBuildAssistant.xcodeproj \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED" \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY=- \
  build

APP="$DERIVED/Build/Products/Release/$APP_NAME.app"
[[ -d "$APP" ]] || { echo "error: built app not found at $APP" >&2; exit 1; }

ARCHS_BUILT="$(lipo -archs "$APP/Contents/MacOS/$APP_NAME")"
[[ "$ARCHS_BUILT" == "arm64" ]] || { echo "error: expected an Apple Silicon (arm64) only build, got: $ARCHS_BUILT" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
DMG_NAME="iOS-Build-Assistant-${VERSION}.dmg"

codesign --verify --deep --strict "$APP"

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/ios-build-assistant-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

# Give the mounted volume the app's own icon when the filesystem supports it.
if [[ -f "$APP/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
  /usr/bin/SetFile -a C "$STAGE" 2>/dev/null || true
fi

mkdir -p "$DIST"
rm -f "$DIST/$DMG_NAME"
hdiutil create \
  -volname "$APP_NAME $VERSION" \
  -srcfolder "$STAGE" \
  -format UDZO \
  -ov \
  "$DIST/$DMG_NAME"

hdiutil verify "$DIST/$DMG_NAME"
echo
echo "Built $APP_NAME $VERSION (build $BUILD)"
echo "DMG: $DIST/$DMG_NAME"
echo "Size: $(du -h "$DIST/$DMG_NAME" | awk '{print $1}')"
