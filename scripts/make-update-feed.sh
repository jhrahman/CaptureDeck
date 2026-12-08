#!/bin/bash
# Writes the update feed published with a release: scripts/make-update-feed.sh dist/update.json
# CaptureDeck reads it from releases/latest/download/update.json, so EVERY release must include it, or installed copies cannot update.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?usage: make-update-feed.sh <output file>}"
plist() { /usr/libexec/PlistBuddy -c "Print $1" Packaging/Info.plist; }
printf '{"version":"%s","minimumSystemVersion":"%s"}\n' "$(plist CFBundleShortVersionString)" "$(plist LSMinimumSystemVersion)" > "$OUT"
