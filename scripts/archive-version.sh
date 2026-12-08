#!/bin/bash
# Copies the packaged app into "App Versions/v<version>[ beta]/", with the version in each file name.
# Run by package-release.sh. The folder is local only (gitignored).
# The channel follows the git branch: main and stable are final releases, any other branch is beta.
# Override with CHANNEL=stable or CHANNEL=beta. Packaging the same version again replaces its folder.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/CaptureDeck.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
if [ -z "${CHANNEL:-}" ]; then
  case "$(git branch --show-current)" in
    main|stable) CHANNEL=stable ;;
    *) CHANNEL=beta ;;
  esac
fi
case "$CHANNEL" in
  stable) LABEL="v$VERSION" ;;
  beta) LABEL="v$VERSION beta" ;;
  *) echo "CHANNEL must be stable or beta, not '$CHANNEL'" >&2; exit 1 ;;
esac
DEST="${ARCHIVE_DIR:-App Versions}/$LABEL"
NAME="CaptureDeck $LABEL"

rm -rf "$DEST"
mkdir -p "$DEST"
ditto "$APP" "$DEST/$NAME.app"
cp dist/CaptureDeck.dmg "$DEST/$NAME.dmg"
cp dist/CaptureDeck.zip "$DEST/$NAME.zip"
(cd "$DEST" && shasum -a 256 "$NAME.dmg" "$NAME.zip" > SHA256SUMS.txt)
echo "Archived: $DEST"
