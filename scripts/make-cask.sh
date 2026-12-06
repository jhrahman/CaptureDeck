#!/bin/bash
# Writes the Homebrew cask for a release: scripts/make-cask.sh 0.5.0 > capturedeck.rb
# It reads dist/SHA256SUMS.txt (made by package-release.sh), so the checksum is the one of the file you upload.
# Put the result in a tap (a repository named homebrew-capturedeck, in a Casks folder) so people can: brew install --cask jhrahman/capturedeck/capturedeck
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?usage: make-cask.sh <version>}"
SUMS="dist/SHA256SUMS.txt"
[ -f "$SUMS" ] || { echo "Run scripts/package-release.sh first: $SUMS is missing" >&2; exit 1; }
SHA="$(awk '/CaptureDeck.dmg/ {print $1}' "$SUMS")"
[ -n "$SHA" ] || { echo "No checksum for CaptureDeck.dmg in $SUMS" >&2; exit 1; }
sed -e "s/@VERSION@/$VERSION/g" -e "s/@SHA256@/$SHA/g" Packaging/homebrew/capturedeck.rb.template
