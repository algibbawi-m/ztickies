#!/bin/bash
# Films each motion (drop, rise, deal, collect, shortcut deal) into contact sheets and graphs.
# Debug only. Usage: scripts/film.sh [output folder] [slowdown] [app arguments...]
# Defaults: build/film, 6. Pass -ZtickiesSpreadCheck 90 to film 90 stored synthetic notes.
# -ZtickiesFilmGroups focus,keep films only those groups; -ZtickiesFilmFrames YES also writes each sheet's frames.
# It quits a running Debug build of Ztickies first; the windows stay invisible while it films (about 30 seconds).
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="${1:-$project_root/build/film}"
slowdown="${2:-6}"
if [ "$#" -gt 0 ]; then shift; fi
if [ "$#" -gt 0 ]; then shift; fi
app="$project_root/build/Build/Products/Debug/Ztickies.app"

"$project_root/scripts/bootstrap.sh"
xcodebuild -quiet -project "$project_root/Ztickies.xcodeproj" -scheme Ztickies \
    -configuration Debug -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$project_root/build" build
# Only this project's Debug build: a bare name would also quit the real app, with the owner's notes open.
pkill -f "$app/Contents/MacOS/Ztickies" 2>/dev/null && sleep 1 || true
# The sandboxed app can write only inside its own container; it prints the folder it used.
log="$("$app/Contents/MacOS/Ztickies" -ZtickiesFilm YES -ZtickiesFilmSlowdown "$slowdown" "$@" 2>&1 | grep '^ZtickiesFilm ' || true)"
echo "$log"
film="$(echo "$log" | sed -n 's/^ZtickiesFilm folder //p')"
if [ -z "$film" ] || [ ! -d "$film" ]; then echo "The film wrote nothing." >&2; exit 1; fi
rm -rf "$out"
mkdir -p "$out"
# -R: with -ZtickiesFilmFrames YES each scene also has a folder of its frames.
if [ -z "$(ls -A "$film")" ]; then echo "The film wrote nothing." >&2; exit 1; fi
cp -R "$film"/* "$out"/
ls "$out"
