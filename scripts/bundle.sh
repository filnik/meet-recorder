#!/bin/bash
# Builds dist/Meet Recorder.app: a menu bar app (no dock icon), signed so macOS attaches Screen Recording and Microphone
# to the app, not to the terminal that launched it.
#   scripts/bundle.sh [--open]
#   --open          quit the running copy and open the new one
#   SIGN_IDENTITY   which "Developer ID Application" identity of the team, if the keychain has more than one
# With the team's Developer ID the permissions survive rebuilds. Without it the app is signed ad hoc, and macOS asks for
# them again after every build.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TEAM_ID=V82MZ523W9
BUNDLE_ID=dev.neednerd.meetrecorder
VERSION=0.1.0
BUILD=1
MIN_MACOS=15.0
APP="$PROJECT_DIR/dist/Meet Recorder.app"
ENTITLEMENTS="$PROJECT_DIR/scripts/MeetRecorder.entitlements"

swift build -c release --package-path "$PROJECT_DIR"
BIN_DIR="$(swift build -c release --package-path "$PROJECT_DIR" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MeetRecorder" "$APP/Contents/MacOS/MeetRecorder"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>it</string>
	<key>CFBundleExecutable</key><string>MeetRecorder</string>
	<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
	<key>CFBundleName</key><string>Meet Recorder</string>
	<key>CFBundleDisplayName</key><string>Meet Recorder</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundleVersion</key><string>$BUILD</string>
	<key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
	<key>LSUIElement</key><true/>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSAppleEventsUsageDescription</key><string>Meet Recorder apre una scheda di iTerm per continuare le note in Claude.</string>
	<key>NSMicrophoneUsageDescription</key><string>Meet Recorder registra la tua voce nelle call di Meet, in una traccia separata da quella degli altri.</string>
</dict>
</plist>
PLIST
plutil -lint -s "$APP/Contents/Info.plist"

# Only Developer ID Application identities of TEAM_ID count: the keychain may hold other teams' certificates.
FOUND="$(security find-identity -v -p codesigning | grep -F '"Developer ID Application: ' | grep -F "($TEAM_ID)\"" || true)"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then FOUND="$(grep -F -- "$SIGN_IDENTITY" <<<"$FOUND" || true)"; fi
case "$(grep -c . <<<"$FOUND" || true)" in
  0)
    IDENTITY=-
    KIND="ad hoc (no Developer ID of team $TEAM_ID in the keychain): macOS will ask for the permissions again after every build"
    ;;
  1)
    # The hash, not the name: two certificates can share a name.
    IDENTITY="$(awk '{print $2}' <<<"$FOUND")"
    KIND="Developer ID, team $TEAM_ID"
    ;;
  *)
    echo "$FOUND" >&2
    echo "bundle.sh: more than one identity of team $TEAM_ID: set SIGN_IDENTITY to one of the hashes above" >&2
    exit 1
    ;;
esac

# Hardened runtime needs the audio-input entitlement for the microphone and apple-events for the iTerm tab. No secure timestamp: a local build, not notarized.
codesign --force --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
if [[ "$IDENTITY" != "-" ]]; then
  TEAM="$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
  [[ "$TEAM" == "$TEAM_ID" ]] || { echo "bundle.sh: signed by team '$TEAM', not $TEAM_ID" >&2; exit 1; }
fi
echo "Built $APP"
echo "Signed: $KIND"

if [[ "${1:-}" == "--open" ]]; then
  pkill -f "^$APP/Contents/MacOS/MeetRecorder( |$)" || true
  open "$APP"
fi
