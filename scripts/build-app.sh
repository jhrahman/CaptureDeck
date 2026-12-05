#!/bin/bash
# Builds a universal (arm64 + x86_64) CaptureDeck.app into ./build
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
ASSETS="CaptureDeck-brand-assets"
APP="build/CaptureDeck.app"

# Build each architecture separately and merge with lipo. This works with only the
# Command Line Tools (a single `--arch arm64 --arch x86_64` build needs full Xcode).
for ARCH in arm64 x86_64; do
  swift build -c "$CONFIG" --triple "$ARCH-apple-macosx13.0"
done
mkdir -p build
BIN="build/CaptureDeck-universal"
lipo -create -output "$BIN" \
  "$(swift build -c "$CONFIG" --triple arm64-apple-macosx13.0 --show-bin-path)/CaptureDeck" \
  "$(swift build -c "$CONFIG" --triple x86_64-apple-macosx13.0 --show-bin-path)/CaptureDeck"

# Drop the local symbol names: about 55% of an unstripped release binary, and not needed to run (Xcode does the same for release builds).
# Set NO_STRIP=1 to keep them, for example to read a crash log. This must happen before signing.
if [[ "${NO_STRIP:-0}" != "1" ]]; then
  strip -x "$BIN"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv "$BIN" "$APP/Contents/MacOS/CaptureDeck"
cp Packaging/Info.plist "$APP/Contents/Info.plist"

# App icon: build .icns from the brand iconset (unmodified)
iconutil -c icns "$ASSETS/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
# The license travels with every copy of the app
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
cp NOTICE "$APP/Contents/Resources/NOTICE.txt"
# Menu bar images: idle, paused, and recording for dark and light menu bars (1x + 2x)
cp "$ASSETS"/menubar/*.png "$APP/Contents/Resources/"

# Sign. Prefer the stable local identity (scripts/setup-dev-signing.sh) so the Screen Recording
# permission survives rebuilds; fall back to ad hoc (permission resets on every build).
IDENTITY="${SIGN_IDENTITY:-CaptureDeck Dev}"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  echo "Note: '$IDENTITY' not found; signing ad hoc. Run scripts/setup-dev-signing.sh once."
  codesign --force --sign - "$APP"
fi
echo "Built $APP"
lipo -archs "$APP/Contents/MacOS/CaptureDeck"
