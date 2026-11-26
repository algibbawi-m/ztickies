#!/bin/bash
# Makes the app icon's pictures (App/Resources/Assets.xcassets/AppIcon.appiconset) from the drawing in
# scripts/icon.swift. Run it again after changing that file, and commit the pictures.
# Usage: scripts/icon.sh                     (writes the icon set)
#        scripts/icon.sh --preview out.png   (one sheet to look at)
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -O -parse-as-library "$project_root/scripts/icon.swift" -o "$work/icon"
if [ "${1:-}" = "--preview" ]; then
    "$work/icon" "$1" "${2:?Give a file name for the sheet.}"
else
    "$work/icon" "$project_root/App/Resources/Assets.xcassets/AppIcon.appiconset"
fi
