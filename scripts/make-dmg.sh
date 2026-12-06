#!/bin/zsh
# Builds Presence in Release and packages it as a DMG in dist/.
#
# Without SIGN_IDENTITY the app is ad-hoc signed and NOT notarised: it runs, but
# macOS warns the first time it's opened (System Settings > Privacy & Security >
# Open Anyway). For public distribution, pass a Developer ID identity and notarise:
#
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/make-dmg.sh
#
# Beta builds stop working BETA_DAYS days after they're built (default 15).
# BETA_DAYS=0 builds a version with no end date.
#
# No credentials are stored in this script or the repository.
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

BUILD_DIR="$ROOT/build/release"
DIST_DIR="$ROOT/dist"
APP_NAME="Presence"
IDENTITY="${SIGN_IDENTITY:--}"
BETA_DAYS="${BETA_DAYS:-15}"

echo "==> Building $APP_NAME (Release)"
xcodebuild -project "$APP_NAME.xcodeproj" -scheme "$APP_NAME" -configuration Release \
  -derivedDataPath "$BUILD_DIR" build -quiet

APP="$BUILD_DIR/Build/Products/Release/$APP_NAME.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")

if [[ "$BETA_DAYS" -gt 0 ]]; then
  EXPIRY=$(date -u -v+"${BETA_DAYS}"d +%Y-%m-%dT%H:%M:%SZ)
  echo "==> Beta build: stops working on $EXPIRY (in $BETA_DAYS days)"
  /usr/libexec/PlistBuddy -c "Delete :PresenceBetaExpiry" "$APP/Contents/Info.plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :PresenceBetaExpiry string $EXPIRY" "$APP/Contents/Info.plist"
  SUFFIX="-beta"
else
  echo "==> No end date"
  SUFFIX=""
fi

echo "==> Signing with identity: $IDENTITY"
if [[ "$IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - "$APP"
else
  codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"

echo "==> Packaging DMG"
STAGING=$(mktemp -d)
trap 'rm -rf "$STAGING"' EXIT
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

mkdir -p "$DIST_DIR"
DMG="$DIST_DIR/$APP_NAME-$VERSION$SUFFIX.dmg"
rm -f "$DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG" -quiet

if [[ "$IDENTITY" != "-" ]]; then
  codesign --force --sign "$IDENTITY" --timestamp "$DMG"
fi

echo "==> Done: $DMG"
[[ "$IDENTITY" == "-" ]] && echo "    Not notarised: macOS will ask users to approve it the first time it opens."
