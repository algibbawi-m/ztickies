#!/bin/bash
# Writes still pictures of each surface (peek, spread, a hovered card, the editor, the toast), light and dark,
# from twelve made-up stickies. Debug only; the owner's notes are not opened. Usage: scripts/stills.sh [output folder]
# Default: build/stills. Plain surface: glass and blur cannot be photographed inside the app.
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="${1:-$project_root/build/stills}"
if [ "$#" -gt 0 ]; then shift; fi
app="$project_root/build/Build/Products/Debug/Ztickies.app"

"$project_root/scripts/bootstrap.sh"
xcodebuild -quiet -project "$project_root/Ztickies.xcodeproj" -scheme Ztickies \
    -configuration Debug -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$project_root/build" build
# Only this project's Debug build: a bare name would also quit the real app, with the owner's notes open.
pkill -f "$app/Contents/MacOS/Ztickies" 2>/dev/null && sleep 1 || true
log="$("$app/Contents/MacOS/Ztickies" -ZtickiesFilm YES -ZtickiesFilmStills YES -ZtickiesSpreadCheck 12 "$@" 2>&1 | grep '^ZtickiesFilm ' || true)"
echo "$log"
film="$(echo "$log" | sed -n 's/^ZtickiesFilm folder //p')"
if [ -z "$film" ] || [ ! -d "$film" ]; then echo "No pictures were written." >&2; exit 1; fi
rm -rf "$out"
mkdir -p "$out"
cp "$film"/* "$out"/
ls "$out"
