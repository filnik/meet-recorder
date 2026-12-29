#!/bin/bash
# Render the offline Swift artwork as PNGs, an AppIcon.icns or the DMG window's background (@1x and @2x in one TIFF).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { echo "usage: icon.sh iconset FOLDER | icns FILE | background FILE" >&2; exit 2; }
[[ $# == 2 ]] || usage
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
case "$1" in
  iconset) swift "$SCRIPT_DIR/icon.swift" iconset "$2" ;;
  icns)
    swift "$SCRIPT_DIR/icon.swift" iconset "$WORK/AppIcon.iconset"
    iconutil -c icns "$WORK/AppIcon.iconset" -o "$2"
    ;;
  background)
    swift "$SCRIPT_DIR/icon.swift" background "$WORK"
    tiffutil -cathidpicheck "$WORK/background.png" "$WORK/background@2x.png" -out "$2"
    ;;
  *) usage ;;
esac
