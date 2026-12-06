#!/bin/zsh
# Builds Presence in Release and packages it as a DMG in dist/.
#
# Without SIGN_IDENTITY the app is ad-hoc signed and NOT notarised: it runs, but
# macOS warns the first time it's opened (System Settings > Privacy & Security >
# Open Anyway). For public distribution, pass a Developer ID identity and notarise:
#
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/make-dmg.sh
#
# No credentials are stored in this script or the repository.
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

BUILD_DIR="$ROOT/build/release"
DIST_DIR="$ROOT/dist"
APP_NAME="Presence"
IDENTITY="${SIGN_IDENTITY:--}"

echo "==> Building $APP_NAME (Release)"
xcodebuild -project "$APP_NAME.xcodeproj" -scheme "$APP_NAME" -configuration Release \
  -derivedDataPath "$BUILD_DIR" build -quiet

APP="$BUILD_DIR/Build/Products/Release/$APP_NAME.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")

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
DMG="$DIST_DIR/$APP_NAME-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG" -quiet

if [[ "$IDENTITY" != "-" ]]; then
  codesign --force --sign "$IDENTITY" --timestamp "$DMG"
fi

echo "==> Done: $DMG"
[[ "$IDENTITY" == "-" ]] && echo "    Not notarised: macOS will ask users to approve it the first time it opens."
