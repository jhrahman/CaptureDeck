#!/bin/bash
# End-to-end checks for CaptureDeck: the whole test suite, then the real-capture screenshot and recording pipelines.
#
# The real-capture suites record the actual screen, so they need Screen Recording permission for the app running this script
# and an UNLOCKED, awake screen. If the screen is locked they are reported as skipped (never as passed). This script keeps the
# display awake while it runs, but it cannot unlock a locked Mac.
#
# Four suites run one at a time because Vision text recognition and image encoding can stall when many tests use them in parallel
# in one process; run on their own they pass in about a second each. Usage: scripts/e2e.sh [extra swift test args]
set -uo pipefail
cd "$(dirname "$0")/.."
TEST="./scripts/test.sh"
LOG="$(mktemp -d)"
status=0

run() { # name, args...
  local name="$1"; shift
  echo "== $name"
  if caffeinate -d -u -i "$TEST" "$@" > "$LOG/$name.log" 2>&1; then echo "   passed"; else echo "   FAILED (see $LOG/$name.log)"; status=1; fi
  grep -E "Test run with|skipped" "$LOG/$name.log" | tail -2 | sed 's/^/   /'
}

SKIP=(--skip LanguageRecognitionTests --skip TesseractLanguageTests --skip TextDetectionTests --skip ModernFormatTests)
run everything "${SKIP[@]}" "$@"
for suite in ModernFormatTests TextDetectionTests LanguageRecognitionTests TesseractLanguageTests; do run "$suite" --filter "$suite"; done

echo
echo "Known to fail on a busy machine, with or without the latest changes (see HANDOFF in MACSHOT-COMPARISON.md):"
echo "  aRecordingHasVideoBothAudioTracksAndTheRightLength, autoRedactFindsAnEmailAndHidesItInOneUndoStep"
echo "Logs: $LOG"
exit $status
