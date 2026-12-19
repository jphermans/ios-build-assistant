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

# Default is Apple Silicon only (arm64). Override for a local Intel or universal build:
#   IOS_BUILD_ASSISTANT_ARCHS=x86_64 IOS_BUILD_ASSISTANT_DMG_SUFFIX=-intel ./scripts/make_dmg.sh
#   IOS_BUILD_ASSISTANT_ARCHS="arm64 x86_64" IOS_BUILD_ASSISTANT_DMG_SUFFIX=-universal ./scripts/make_dmg.sh
ARCHS_REQUESTED="${IOS_BUILD_ASSISTANT_ARCHS:-arm64}"
DMG_SUFFIX="${IOS_BUILD_ASSISTANT_DMG_SUFFIX:-}"
if [[ ! "$DMG_SUFFIX" =~ ^[A-Za-z0-9._-]*$ ]]; then
  echo "error: IOS_BUILD_ASSISTANT_DMG_SUFFIX may only contain letters, numbers, dots, underscores and dashes" >&2
  exit 1
fi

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
  ARCHS="$ARCHS_REQUESTED" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY=- \
  build

APP="$DERIVED/Build/Products/Release/$APP_NAME.app"
[[ -d "$APP" ]] || { echo "error: built app not found at $APP" >&2; exit 1; }

ARCHS_BUILT="$(lipo -archs "$APP/Contents/MacOS/$APP_NAME")"
normalise_archs() { tr ' ' '\n' | sed '/^$/d' | sort | tr '\n' ' ' | sed 's/ $//'; }
EXPECTED_NORMALISED="$(printf '%s' "$ARCHS_REQUESTED" | normalise_archs)"
BUILT_NORMALISED="$(printf '%s' "$ARCHS_BUILT" | normalise_archs)"
[[ "$BUILT_NORMALISED" == "$EXPECTED_NORMALISED" ]] || { echo "error: expected architecture(s) '$EXPECTED_NORMALISED', got: '$BUILT_NORMALISED'" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
DMG_NAME="iOS-Build-Assistant-${VERSION}${DMG_SUFFIX}.dmg"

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
