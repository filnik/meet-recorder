#!/bin/bash
# Render the offline Swift artwork as PNGs or an AppIcon.icns.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ $# == 2 ]] || { echo "usage: icon.sh iconset FOLDER | icns FILE" >&2; exit 2; }
case "$1" in
  iconset) swift "$SCRIPT_DIR/icon.swift" "$2" ;;
  icns)
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    swift "$SCRIPT_DIR/icon.swift" "$WORK/AppIcon.iconset"
    iconutil -c icns "$WORK/AppIcon.iconset" -o "$2"
    ;;
  *) echo "usage: icon.sh iconset FOLDER | icns FILE" >&2; exit 2 ;;
esac
