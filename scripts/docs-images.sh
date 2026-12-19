#!/bin/bash
# Render the documentation artwork from mock data, without launching the app.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT="$PROJECT_DIR/docs/images"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

MEET_RECORDER_RENDER_LANGUAGE=en swift run --build-system native --package-path "$PROJECT_DIR/ui" render "$WORK/ui"
MEET_RECORDER_RENDER_LANGUAGE=en swift run --build-system native --package-path "$PROJECT_DIR/notes" render "$WORK/notes"
"$PROJECT_DIR/scripts/icon.sh" iconset "$WORK/iconset"

mkdir -p "$WORK/images"
for scheme in light dark; do
  cp "$WORK/ui/popover-recording-$scheme.png" "$WORK/images/recording-$scheme.png"
  cp "$WORK/ui/docs-call-detected-$scheme.png" "$WORK/images/ask-$scheme.png"
  cp "$WORK/ui/pill-default-$scheme.png" "$WORK/images/pill-$scheme.png"
  cp "$WORK/ui/pill-end-$scheme.png" "$WORK/images/pill-end-$scheme.png"
  cp "$WORK/ui/menubar-modes-$scheme.png" "$WORK/images/modes-$scheme.png"
  cp "$WORK/ui/docs-call-recap-$scheme.png" "$WORK/images/recap-$scheme.png"
  cp "$WORK/ui/settings-release-$scheme.png" "$WORK/images/settings-$scheme.png"
  cp "$WORK/ui/setup-screen-ready-$scheme.png" "$WORK/images/setup-screen-$scheme.png"
  cp "$WORK/ui/setup-mic-ready-$scheme.png" "$WORK/images/setup-microphone-$scheme.png"
  cp "$WORK/ui/setup-notif-ready-$scheme.png" "$WORK/images/setup-notifications-$scheme.png"
  cp "$WORK/ui/setup-tools-model-download-$scheme.png" "$WORK/images/setup-notes-$scheme.png"
  cp "$WORK/ui/setup-projects-ready-$scheme.png" "$WORK/images/setup-projects-$scheme.png"
  cp "$WORK/ui/setup-prefs-first-release-$scheme.png" "$WORK/images/setup-preferences-$scheme.png"
  suffix=""
  if [[ "$scheme" == dark ]]; then suffix="-dark"; fi
  cp "$WORK/notes/pilot-full$suffix.png" "$WORK/images/notes-$scheme.png"
  cp "$WORK/notes/pilot-minutes$suffix.png" "$WORK/images/notes-minutes-$scheme.png"
  cp "$WORK/notes/pilot-transcript$suffix.png" "$WORK/images/notes-transcript-$scheme.png"
done

# Keep the longer guide pages light while retaining readable controls.
sips --resampleWidth 1240 "$WORK/images/"setup-*.png > /dev/null
sips --resampleWidth 1040 "$WORK/images/"settings-*.png > /dev/null

mkdir -p "$OUTPUT"
cp "$WORK/images/"*.png "$OUTPUT/"
cp "$WORK/iconset/icon_32x32@2x.png" "$PROJECT_DIR/docs/icon.png"
