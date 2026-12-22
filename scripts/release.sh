#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${VERSION:-1.0.0}"
UNIVERSAL="${UNIVERSAL:-1}"
ARCH_LABEL="universal"
if [[ "$UNIVERSAL" != "1" ]]; then
    ARCH_LABEL="$(uname -m)"
fi

RELEASE_DIR="$ROOT_DIR/build/release"
APP_DIR="$ROOT_DIR/build/VolWin.app"
DMG_STAGING="$ROOT_DIR/build/dmg-staging"
ZIP_NAME="VolWin-${VERSION}-${ARCH_LABEL}.zip"
DMG_NAME="VolWin-${VERSION}-${ARCH_LABEL}.dmg"

cd "$ROOT_DIR"

VERSION="$VERSION" UNIVERSAL="$UNIVERSAL" bash "$ROOT_DIR/scripts/build_app.sh"

rm -rf "$RELEASE_DIR" "$DMG_STAGING"
mkdir -p "$RELEASE_DIR" "$DMG_STAGING"

echo "Creating $ZIP_NAME..."
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$RELEASE_DIR/$ZIP_NAME"

echo "Creating $DMG_NAME..."
cp -R "$APP_DIR" "$DMG_STAGING/VolWin.app"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create -volname "VolWin" -srcfolder "$DMG_STAGING" -ov -format UDZO "$RELEASE_DIR/$DMG_NAME"
rm -rf "$DMG_STAGING"

echo "Writing SHA256SUMS.txt..."
(
    cd "$RELEASE_DIR"
    shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt
)

echo "Release artifacts ready in $RELEASE_DIR:"
ls -lh "$RELEASE_DIR"
cat "$RELEASE_DIR/SHA256SUMS.txt"
