#!/bin/bash
# Build the Apple Silicon release. All outputs live under dist/release.
# --adhoc makes a local DMG without a Developer ID, keychain profile, or Sparkle key.
set -euo pipefail

source "$(dirname "$0")/bundle.sh"
MODE=release
OUT="$PROJECT_DIR/dist/release"
DMG_NAME="Meet-Recorder-$VERSION.dmg"
case "${1:-}" in
  "") ;;
  --adhoc)
    MODE=adhoc
    OUT="$OUT/adhoc"
    DMG_NAME="Meet-Recorder-$VERSION-adhoc-UNSIGNED.dmg"
    ;;
  *) fail "usage: release.sh [--adhoc]" ;;
esac
[[ $# -le 1 ]] || fail "usage: release.sh [--adhoc]"

if [[ "$MODE" == release ]]; then
  require_update_key
  [[ -n "${NOTARY_PROFILE:-}" ]] || fail "set NOTARY_PROFILE to your notarytool keychain profile"
fi
select_signature "$MODE"
if [[ "$MODE" == release ]]; then
  if ! CHECK="$(xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" 2>&1)"; then
    tail -3 <<<"$CHECK" >&2
    fail "check NOTARY_PROFILE and the setup in docs/developer/releasing.md"
  fi
fi

mkdir -p "$OUT"
LOCK="$OUT/.release-lock"
mkdir "$LOCK" 2>/dev/null || fail "output is locked at $LOCK"
WORK=""
cleanup() {
  if [[ -n "$WORK" ]]; then rm -rf "$WORK"; fi
  rmdir "$LOCK"
}
trap cleanup EXIT
WORK="$(mktemp -d "$OUT/.release.XXXXXXXX")"

notarize() {
  local file="$1" result="$WORK/notary.json" status id
  xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$result" ||
    fail "notarytool could not submit $(basename "$file")"
  status="$(plutil -extract status raw "$result")"
  if [[ "$status" != Accepted ]]; then
    id="$(plutil -extract id raw "$result")"
    xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    fail "notarytool returned $status for $(basename "$file")"
  fi
  echo "Notarized $(basename "$file")"
}

APP="$OUT/Meet Recorder.app"
DMG="$WORK/$DMG_NAME"
build_bundle "$APP" "$MODE"
if [[ "$MODE" == release ]]; then
  [[ "$("$SPARKLE_TOOLS/generate_keys" --account "$UPDATE_KEY_ACCOUNT" -p)" == "$UPDATE_PUBLIC_KEY" ]] ||
    fail "the public key for the Sparkle account $UPDATE_KEY_ACCOUNT must match UPDATE_PUBLIC_KEY"
  # Staple separately so the ticket follows the app when it is dragged out of the disk image.
  ditto -c -k --keepParent "$APP" "$WORK/Meet Recorder.zip"
  notarize "$WORK/Meet Recorder.zip"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
fi

# Create the DMG directly from its staging directory. No Finder or AppleScript is needed: the window's layout is the
# committed dmg.DS_Store, written by scripts/dmg-window.py.
mkdir -p "$WORK/image/.background"
"$PROJECT_DIR/scripts/icon.sh" background "$WORK/image/.background/background.tiff"
cp "$PROJECT_DIR/scripts/dmg.DS_Store" "$WORK/image/.DS_Store"
ditto "$APP" "$WORK/image/Meet Recorder.app"
ln -s /Applications "$WORK/image/Applications"
hdiutil create -quiet -volname "Meet Recorder" -srcfolder "$WORK/image" -fs HFS+ -format UDZO "$DMG"
codesign "${SIGN[@]}" "$DMG"
verify_signed_team "$DMG"
codesign --verify --strict "$DMG"
if [[ "$MODE" == release ]]; then
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type execute -vv "$APP"
  spctl --assess --type open --context context:primary-signature -vv "$DMG"
fi
hdiutil verify -quiet "$DMG"

if [[ "$MODE" == release ]]; then
  python3 "$PROJECT_DIR/scripts/appcast.py" create "$APP/Contents/Info.plist" "$DMG" "$WORK/appcast.xml" \
    "$SPARKLE_TOOLS/sign_update" "$UPDATE_KEY_ACCOUNT"
fi

# Move verified artifacts into place on the same filesystem. A retry must never pair a new DMG with an old feed.
python3 - "$DMG" "$OUT" "$MODE" <<'PY'
from pathlib import Path
import sys

dmg, out = map(Path, sys.argv[1:3])
feed = out / "appcast.xml"
if sys.argv[3] == "release":
    feed.unlink(missing_ok=True)
dmg.replace(out / dmg.name)
if sys.argv[3] == "release":
    (dmg.parent / feed.name).replace(feed)
PY

DMG="$OUT/$DMG_NAME"
echo "Built $APP"
echo "Built $DMG ($(shasum -a 256 "$DMG" | cut -c1-64))"
if [[ "$MODE" == release ]]; then
  printf 'gh release create %q %q %q --repo %q --verify-tag --latest --title %q --notes-file %q\n' \
    "v$VERSION" "$DMG" "$OUT/appcast.xml" "$RELEASE_REPO" "Meet Recorder $VERSION" "$OUT/notes-$VERSION.md"
fi
