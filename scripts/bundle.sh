#!/bin/bash
# Builds dist/Meet Recorder.app: a menu bar app (no dock icon), signed so macOS attaches Screen Recording and Microphone
# to the app, not to the terminal that launched it.
#   scripts/bundle.sh [--open]
#   --open          quit the running copy and open the new one
#   SIGN_IDENTITY   which "Developer ID Application" identity of the team, if the keychain has more than one
# With the team's Developer ID the permissions survive rebuilds. Without it the app is signed ad hoc, and macOS asks for
# them again after every build.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEAM_ID=V82MZ523W9
BUNDLE_ID=dev.neednerd.meetrecorder
VERSION=0.1.0
BUILD=1
MIN_MACOS=15.0
APP="$PROJECT_DIR/dist/Meet Recorder.app"
ENTITLEMENTS="$PROJECT_DIR/scripts/MeetRecorder.entitlements"
RELEASE_REPO=filnik/meet-recorder
UPDATE_FEED="https://github.com/$RELEASE_REPO/releases/latest/download/appcast.xml"
UPDATE_KEY_ACCOUNT=meet-recorder
UPDATE_PUBLIC_KEY="O39ivGmxlSwCOVfoZudlVDaIakOx+58AiWgmDPev274="
SPARKLE_TOOLS="$PROJECT_DIR/.build/artifacts/sparkle/Sparkle/bin"

fail() { echo "$(basename "$0"): $*" >&2; exit 1; }

require_update_key() {
  [[ "$UPDATE_PUBLIC_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] ||
    fail "set UPDATE_PUBLIC_KEY in scripts/bundle.sh to the Meet Recorder Sparkle public key"
}

# Only Developer ID Application identities of TEAM_ID count. Sign by hash to disambiguate renewals.
select_signature() {
  local mode="$1" found
  SIGN=(--sign - --timestamp=none)
  SIGN_KIND="ad hoc"
  [[ "$mode" != adhoc ]] || return 0
  found="$(security find-identity -v -p codesigning | grep -F '"Developer ID Application: ' | grep -F "($TEAM_ID)\"" || true)"
  if [[ -n "${SIGN_IDENTITY:-}" ]]; then found="$(grep -F -- "$SIGN_IDENTITY" <<<"$found" || true)"; fi
  case "$(grep -c . <<<"$found" || true)" in
    0)
      if [[ "$mode" == release ]]; then
        fail "no matching Developer ID Application identity for team $TEAM_ID"
      fi
      SIGN_KIND="ad hoc (no Developer ID of team $TEAM_ID in the keychain)"
      return 0
      ;;
    1) ;;
    *) echo "$found" >&2; fail "more than one identity for team $TEAM_ID: set SIGN_IDENTITY to a hash above" ;;
  esac
  SIGN=(--sign "$(awk '{print $2}' <<<"$found")" --timestamp=none)
  if [[ "$mode" == release ]]; then SIGN[2]=--timestamp; fi
  SIGN_KIND="Developer ID, team $TEAM_ID"
}

verify_signed_team() {
  [[ "${SIGN[1]}" == - ]] && return 0
  local team
  team="$(codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
  [[ "$team" == "$TEAM_ID" ]] || fail "$1 is signed by team '$team', expected $TEAM_ID"
}

sign_with_runtime() {
  local path="$1"
  shift
  codesign --force --options runtime "${SIGN[@]}" "$@" "$path"
  verify_signed_team "$path"
}

build_bundle() {
  local app="$1" mode="$2" bin_dir framework nested bundle language
  local build=(swift build -c release --package-path "$PROJECT_DIR")
  if [[ "$mode" == release ]]; then require_update_key; fi
  if [[ "$mode" != development ]]; then build+=(--arch arm64); fi
  "${build[@]}"
  bin_dir="$("${build[@]}" --show-bin-path)"

  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
  cp "$bin_dir/MeetRecorder" "$app/Contents/MacOS/MeetRecorder"
  # Bundle.module searches the app's Resources directory for each SwiftPM resource bundle.
  for bundle in MeetRecorder_MeetRecorder MeetRecorder_MeetRecorderCore MeetRecorder_MeetRecorderIntegration \
                MeetRecorderUI_MeetRecorderUI MeetRecorderNotes_MeetRecorderNotes; do
    [[ -d "$bin_dir/$bundle.bundle" ]] || fail "missing SwiftPM resource bundle: $bundle"
    ditto "$bin_dir/$bundle.bundle" "$app/Contents/Resources/$bundle.bundle"
  done
  for language in en it; do
    mkdir -p "$app/Contents/Resources/$language.lproj"
    cp "$PROJECT_DIR/Sources/MeetRecorder/Resources/$language.lproj/InfoPlist.strings" \
      "$app/Contents/Resources/$language.lproj/"
  done
  cp "$PROJECT_DIR/LICENSE" "$PROJECT_DIR/THIRD-PARTY-NOTICES.txt" "$app/Contents/Resources/"
  "$PROJECT_DIR/scripts/icon.sh" icns "$app/Contents/Resources/AppIcon.icns"
  # Copy the shipped skill files. Local overrides and Python caches stay in the checkout.
  local skill="$PROJECT_DIR/skill/call-notes" bundled_skill="$app/Contents/Resources/call-notes"
  mkdir -p "$bundled_skill/references" "$bundled_skill/scripts" "$bundled_skill/tests"
  cp "$skill"/{README.md,SKILL.md,notes.schema.json,run.json} "$bundled_skill/"
  cp "$skill/references/rules.md" "$bundled_skill/references/"
  cp "$skill"/scripts/{prepare,place_notes,verify_quotes}.py "$bundled_skill/scripts/"
  cp "$skill"/tests/{fixture,test_place_notes,test_prepare,test_verify_quotes}.py "$bundled_skill/tests/"
  framework="$app/Contents/Frameworks/Sparkle.framework"
  ditto "$bin_dir/Sparkle.framework" "$framework"
  # As in Sparkle's non-sandboxed setup, Autoupdate and Updater.app handle the update.
  rm -rf "$framework/XPCServices" "$framework/Versions/Current/XPCServices"

  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>en</string>
	<key>CFBundleLocalizations</key><array><string>en</string><string>it</string></array>
	<key>CFBundleExecutable</key><string>MeetRecorder</string>
	<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
	<key>CFBundleName</key><string>Meet Recorder</string>
	<key>CFBundleDisplayName</key><string>Meet Recorder</string>
	<key>CFBundleIconFile</key><string>AppIcon.icns</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundleVersion</key><string>$BUILD</string>
	<key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
	<key>LSUIElement</key><true/>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSAppleEventsUsageDescription</key><string>Meet Recorder opens an iTerm tab to continue your notes session with Claude or Codex.</string>
	<key>NSMicrophoneUsageDescription</key><string>Meet Recorder records your voice on a separate audio track in Meet calls.</string>
	<key>SUFeedURL</key><string>$UPDATE_FEED</string>
	<key>SUEnableAutomaticChecks</key><true/>
	<key>SUAllowsAutomaticUpdates</key><false/>
	<key>SUAllowsPackageUpdates</key><false/>
	<key>SUEnableSystemProfiling</key><false/>
	<key>SUVerifyUpdateBeforeExtraction</key><true/>
</dict>
</plist>
PLIST
  if [[ "$mode" == release ]]; then
    plutil -insert SUPublicEDKey -string "$UPDATE_PUBLIC_KEY" "$app/Contents/Info.plist"
    lipo "$app/Contents/MacOS/MeetRecorder" -verify_arch arm64
  fi
  plutil -lint -s "$app/Contents/Info.plist"

  # Sign inside out. The entitlements for capture and Apple Events belong to the host app only.
  for nested in "$framework/Autoupdate" "$framework/Updater.app" "$framework"; do
    sign_with_runtime "$nested"
  done
  sign_with_runtime "$app" --entitlements "$ENTITLEMENTS"
  codesign --verify --deep --strict "$framework"
  codesign --verify --deep --strict "$app"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  case "${1:-}" in
    ""|--open) [[ $# -le 1 ]] || fail "usage: bundle.sh [--open]" ;;
    *) fail "usage: bundle.sh [--open]" ;;
  esac
  select_signature development
  build_bundle "$APP" development
  echo "Built $APP"
  echo "Signed: $SIGN_KIND"
  if [[ "${1:-}" == --open ]]; then
    pkill -f "^$APP/Contents/MacOS/MeetRecorder( |$)" || true
    open "$APP"
  fi
fi
