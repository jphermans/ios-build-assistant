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

# Optional Developer ID signing + Apple notarization. With no signing identity the
# script keeps the default local ad-hoc signed build.
#   IOS_BUILD_ASSISTANT_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   IOS_BUILD_ASSISTANT_NOTARY_PROFILE="AC_PASSWORD" ./scripts/make_dmg.sh
# Set IOS_BUILD_ASSISTANT_SKIP_NOTARIZE=1 to sign with Developer ID without submitting.
SIGN_IDENTITY="${IOS_BUILD_ASSISTANT_SIGN_IDENTITY:-${SIGN_IDENTITY:-}}"
NOTARY_PROFILE="${IOS_BUILD_ASSISTANT_NOTARY_PROFILE:-AC_PASSWORD}"
SKIP_NOTARIZE="${IOS_BUILD_ASSISTANT_SKIP_NOTARIZE:-0}"
if [[ -n "$SIGN_IDENTITY" ]]; then
  if [[ -z "$NOTARY_PROFILE" && "$SKIP_NOTARIZE" != "1" ]]; then
    echo "error: IOS_BUILD_ASSISTANT_NOTARY_PROFILE must not be empty when notarizing (or set IOS_BUILD_ASSISTANT_SKIP_NOTARIZE=1)" >&2
    exit 1
  fi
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
DMG_PATH="$DIST/$DMG_NAME"

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "Signing nested executables and helpers inside $APP_NAME.app with Developer ID…"
  # Sign nested Mach-O files (helpers, frameworks, dylibs, extensions) first, deepest
  # paths first, then any nested bundles, then the main app bundle with hardened runtime.
  while IFS= read -r -d '' nested_file; do
    if file -b "$nested_file" | grep -q 'Mach-O'; then
      codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$nested_file"
    fi
  done < <(find "$APP/Contents" -type f ! -path '*/_CodeSignature/*' ! -path "$APP/Contents/MacOS/$APP_NAME" -print0 | sort -rz)

  while IFS= read -r -d '' nested_bundle; do
    case "$nested_bundle" in
      *.framework|*.appex|*.xpc|*.bundle|*.app)
        codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$nested_bundle"
        ;;
    esac
  done < <(find "$APP/Contents" \( -name '*.framework' -o -name '*.appex' -o -name '*.xpc' -o -name '*.bundle' -o -name '*.app' \) -print0 | sort -rz)

  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
  codesign --verify --deep --strict "$APP"
  echo "Verified Developer ID signature for $APP_NAME.app"
else
  # Default local build: explicit ad-hoc signing, exactly as before.
  codesign --force --deep --sign - "$APP"
  codesign --verify --deep --strict "$APP"
fi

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
rm -f "$DMG_PATH"
hdiutil create \
  -volname "$APP_NAME $VERSION" \
  -srcfolder "$STAGE" \
  -format UDZO \
  -ov \
  "$DMG_PATH"

hdiutil verify "$DMG_PATH"

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "Signing $DMG_NAME with Developer ID…"
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
  codesign --verify --verbose=2 "$DMG_PATH"

  if [[ "$SKIP_NOTARIZE" == "1" ]]; then
    echo "Skipping notarization (IOS_BUILD_ASSISTANT_SKIP_NOTARIZE=1); DMG is Developer ID signed only."
  else
    echo "Submitting $DMG_NAME to Apple notarization (profile: $NOTARY_PROFILE)…"
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    spctl -a -t open --context context:primary-signature -v "$DMG_PATH"
    echo "Notarization accepted, stapled and verified by Gatekeeper."
  fi
fi

echo
echo "Built $APP_NAME $VERSION (build $BUILD)"
echo "DMG: $DMG_PATH"
echo "Size: $(du -h "$DMG_PATH" | awk '{print $1}')"
