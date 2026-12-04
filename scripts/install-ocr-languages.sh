#!/bin/bash
# Optional: lets CaptureDeck read Bengali, Hindi, Urdu (exactly), Sinhala and Tamil in pictures.
# Apple's text recognition does not know these, so CaptureDeck can use Tesseract (https://github.com/tesseract-ocr/tesseract) when it
# is installed. Everything runs on this Mac; nothing is uploaded. Safe to run again.
#
#   ./scripts/install-ocr-languages.sh            # Bengali, Hindi, Urdu, Sinhala, Tamil
#   ./scripts/install-ocr-languages.sh hin ben    # only the ones you name (Tesseract codes)
set -euo pipefail

LANGS=("$@")
[[ ${#LANGS[@]} -eq 0 ]] && LANGS=(ben hin urd sin tam)
DIR="$HOME/Library/Application Support/CaptureDeck/tessdata"

if ! command -v tesseract >/dev/null 2>&1 && [[ ! -x /opt/homebrew/bin/tesseract && ! -x /usr/local/bin/tesseract ]]; then
  if ! command -v brew >/dev/null 2>&1; then
    echo "Tesseract is not installed, and Homebrew is not available to install it." >&2
    echo "Install Homebrew from https://brew.sh, then run this script again." >&2
    exit 1
  fi
  echo "Installing Tesseract with Homebrew…"
  brew install tesseract
fi

mkdir -p "$DIR"
for lang in "${LANGS[@]}"; do
  target="$DIR/$lang.traineddata"
  if [[ -s "$target" ]]; then echo "✓ $lang (already there)"; continue; fi
  echo "Downloading ${lang}…"
  curl -fsSL "https://github.com/tesseract-ocr/tessdata_fast/raw/main/$lang.traineddata" -o "$target.part"
  if [[ $(stat -f%z "$target.part") -lt 100000 ]]; then rm -f "$target.part"; echo "Could not download ${lang}" >&2; exit 1; fi
  mv "$target.part" "$target"
  echo "✓ $lang"
done
# English helps with the Latin words that often sit among these scripts.
[[ -s "$DIR/eng.traineddata" ]] || curl -fsSL "https://github.com/tesseract-ocr/tessdata_fast/raw/main/eng.traineddata" -o "$DIR/eng.traineddata"
echo "Done. Language data is in: $DIR"
