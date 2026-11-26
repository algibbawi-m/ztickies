#!/bin/bash
# The move check: does macOS move the old app's notes and settings into Ztickies, once, with no prompt?
#
# It never touches a real container of the app, old or new. Every bundle ID it uses starts with
# org.ztickiesmovecheck. and is new for each run. For each case it:
#   - builds a tiny seeder app (scripts/move-check-seeder.swift) under a made-up "old" ID, which writes
#     made-up notes and settings into its own container, the way the old app's Debug build did;
#   - builds Ztickies Debug under a matching made-up "new" ID, so its container-migration.plist names
#     the seeder's container;
#   - starts that Ztickies with -ZtickiesMoveCheck, which reports what arrived, and checks from outside the
#     sandbox what was left behind.
# Cases: "open" starts Ztickies with `open` (as scripts/run.sh does), "exec" runs its binary (as the click
# checks do), "fresh" has nothing to move.
#
# Run it from Terminal on an unlocked screen: scripts/move-check.sh. The windows it opens are brief and
# quit by themselves. It removes its test apps and containers at the end; macOS may refuse to delete a
# container, and then the script says which one and how to remove it by hand.
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"

# The made-up settings, in one place: the seeder writes them and MoveCheck expects them. None is a default.
# The shortcut is Control-Option-Shift-F18, not Control-Option-Z, so it cannot clash with a running copy of the old app.
seed_double_tap=false
seed_theme=dark
seed_motion=Minimal
seed_shortcut='{"carbonKeyCode":79,"carbonModifiers":6656}'
seed_shortcut_b64="$(printf '%s' "$seed_shortcut" | base64)"
# The second seed, after the move: different, so a second move would show.
reseed_theme=light

run_id="$(date +%Y%m%d%H%M%S)$RANDOM"
cases=(open exec fresh)
containers="$HOME/Library/Containers"
work="$project_root/build/move-check/$run_id"
derived="$project_root/build/move-check/dd"
leftovers="$project_root/build/move-check/leftover-containers.txt"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

old_id() { echo "org.ztickiesmovecheck.$run_id.$1.old.dev"; }
new_id() { echo "org.ztickiesmovecheck.$run_id.$1.new.dev"; }
# Each bundle sits in a folder named for its ID, so cleanup can tell it is a test path.
seeder_app() { echo "$work/$1/$(old_id "$1")/Seeder.app"; }
ztickies_app() { echo "$work/$1/$(new_id "$1")/Ztickies.app"; }

# --- Refuse before any write -------------------------------------------------------------------------
all_ids=()
for name in "${cases[@]}"; do all_ids+=("$(old_id "$name")" "$(new_id "$name")"); done
for id in "${all_ids[@]}"; do
    if [[ "$id" =~ ^org\.zt?ickies\.app ]] || [[ "$id" != org.ztickiesmovecheck.* ]]; then
        echo "REFUSED: $id is not a move-check test ID." >&2
        exit 1
    fi
    if [[ -e "$containers/$id" ]]; then
        echo "REFUSED: a container for $id already exists." >&2
        exit 1
    fi
done

# --- Cleanup: only paths with org.ztickiesmovecheck. in them -----------------------------------------
bundle_dirs=()
for name in "${cases[@]}"; do
    [[ "$name" == fresh ]] || bundle_dirs+=("$(dirname "$(seeder_app "$name")")")
    bundle_dirs+=("$(dirname "$(ztickies_app "$name")")")
done
guarded() {
    if [[ "$1" != *org.ztickiesmovecheck.* ]]; then
        echo "REFUSED cleanup of $1: not a move-check path." >&2
        return 1
    fi
}
cleanup() {
    set +e
    for dir in "${bundle_dirs[@]}"; do
        guarded "$dir" || continue
        for app in "$dir"/*.app; do [[ -d "$app" ]] && "$lsregister" -u "$app" >/dev/null 2>&1; done
        rm -rf "$dir"
    done
    for id in "${all_ids[@]}"; do
        local path="$containers/$id"
        guarded "$path" || continue
        [[ -e "$path" ]] || continue
        rm -rf "$path" 2>/dev/null
        if [[ -e "$path" ]]; then
            echo "WARN container $id left"
            mkdir -p "$(dirname "$leftovers")"
            echo "$id" >> "$leftovers"
            echo "     To remove it by hand: in Finder choose Go, Library, Containers, and drag $id to the Bin."
        fi
    done
    echo "Logs kept in $work"
}
trap cleanup EXIT

# --- Results ------------------------------------------------------------------------------------------
passes=0
fails=0
check() { # ok? description
    if [[ "$1" == yes ]]; then passes=$((passes + 1)); echo "PASS $2"; else fails=$((fails + 1)); echo "FAIL $2"; fi
}
is() { if [[ "$1" == "$2" ]]; then echo yes; else echo no; fi; }
files_in() { if [[ -d "$1" ]]; then find "$1" -type f | wc -l | tr -d ' '; else echo missing; fi; }

# --- Build --------------------------------------------------------------------------------------------
mkdir -p "$work"
echo "Move check $run_id: building (logs in $work)"
"$project_root/scripts/bootstrap.sh" > "$work/bootstrap.log" 2>&1

seeder_bin="$work/seeder"
swiftc -swift-version 6 -parse-as-library -target arm64-apple-macos26.0 -module-name MoveCheckSeeder \
    "$project_root/scripts/move-check-seeder.swift" \
    $(find "$project_root/Packages/ZtickiesCore/Sources" -name '*.swift') -o "$seeder_bin"
cat > "$work/sandbox.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.app-sandbox</key>
	<true/>
</dict>
</plist>
PLIST

make_seeder() { # case
    local id app
    id="$(old_id "$1")"
    app="$(seeder_app "$1")"
    mkdir -p "$app/Contents/MacOS"
    cp "$seeder_bin" "$app/Contents/MacOS/Seeder"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key><string>$id</string>
	<key>CFBundleExecutable</key><string>Seeder</string>
	<key>CFBundleName</key><string>Seeder</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>26.0</string>
	<key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
    codesign -s - --force --entitlements "$work/sandbox.entitlements" "$app" 2>/dev/null
}

make_ztickies() { # case
    local old new app plist source
    old="$(old_id "$1")"
    new="$(new_id "$1")"
    app="$(ztickies_app "$1")"
    if ! xcodebuild -project "$project_root/Ztickies.xcodeproj" -scheme Ztickies -configuration Debug \
            -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
            APP_BUNDLE_ID="$new" OLD_BUNDLE_ID="$old" build > "$work/build-$1.log" 2>&1; then
        tail -20 "$work/build-$1.log" >&2
        echo "STOP: the Ztickies build for case $1 failed." >&2
        exit 1
    fi
    mkdir -p "$(dirname "$app")"
    ditto "$derived/Build/Products/Debug/Ztickies.app" "$app"
    # Before any launch: this copy must move only the test pair, and its signature must still hold.
    plist="$app/Contents/Resources/container-migration.plist"
    source="$(plutil -extract Move.0.0 raw -o - "$plist" 2>/dev/null || true)"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")" == "$new" ]] \
        || { echo "STOP: case $1 copy does not have the bundle ID $new." >&2; exit 1; }
    [[ "$source" == *"/Containers/$old/"* && "$source" == */Zickies-Dev ]] \
        || { echo "STOP: case $1 plist does not move $old's Zickies-Dev: $source" >&2; exit 1; }
    if plutil -convert xml1 -o - "$plist" | grep -qE 'org\.zt?ickies\.app'; then
        echo "STOP: case $1 plist names a real bundle ID of the app, old or new." >&2
        exit 1
    fi
    codesign --verify --strict --deep "$app" || { echo "STOP: case $1 copy fails codesign --verify." >&2; exit 1; }
}

for name in "${cases[@]}"; do
    [[ "$name" == fresh ]] || make_seeder "$name"
    make_ztickies "$name"
done

# --- Steps --------------------------------------------------------------------------------------------
seed() { # case notes trash theme
    local out
    out="$("$(seeder_app "$1")/Contents/MacOS/Seeder" --notes "$2" --trash "$3" --folder Zickies-Dev \
        --double-tap "$seed_double_tap" --theme "$4" --motion "$seed_motion" --shortcut "$seed_shortcut_b64" 2>&1 || true)"
    check "$(is "$out" seeded)" "$1: the seeder wrote $2 notes and $3 in Trash${out:+ ($out)}"
}

pref() { # plist key want: the key's value, waiting up to 15 s for it to be `want`
    # cfprefsd writes a settings file a few times after the app quits, first with only some keys and
    # sometimes with values it held from before (seen Nov 17), so one early read can be wrong.
    local value=absent tries=0
    while (( tries < 30 )); do
        value="$(plutil -extract "$2" raw -o - "$1" 2>/dev/null || echo absent)"
        [[ "$value" == "$3" ]] && break
        sleep 0.5
        tries=$((tries + 1))
    done
    echo "$value"
}

check_old() { # case notes-files trash-files theme
    local data="$containers/$(old_id "$1")/Data/Library"
    local prefs="$data/Preferences/$(old_id "$1").plist"
    check "$(is "$(files_in "$data/Application Support/Zickies-Dev/Notes")" "$2")" "$1: the old container has $2 files in Notes"
    check "$(is "$(files_in "$data/Application Support/Zickies-Dev/Trash")" "$3")" "$1: the old container has $3 files in Trash"
    local found
    found="$(pref "$prefs" doubleTapControl "$seed_double_tap")"
    check "$(is "$found" "$seed_double_tap")" "$1: old settings have doubleTapControl $seed_double_tap (found $found)"
    found="$(pref "$prefs" theme "$4")"
    check "$(is "$found" "$4")" "$1: old settings have theme $4 (found $found)"
    found="$(pref "$prefs" motion "$seed_motion")"
    check "$(is "$found" "$seed_motion")" "$1: old settings have motion $seed_motion (found $found)"
    found="$(pref "$prefs" KeyboardShortcuts_openZickies "$seed_shortcut")"
    check "$(is "$found" "$seed_shortcut")" "$1: old settings have the made-up shortcut (found $found)"
}

launch() { # case log args...
    local name="$1" log="$2" app="$(ztickies_app "$1")" rc=0
    shift 2
    if [[ "$name" == exec ]]; then
        "$app/Contents/MacOS/Ztickies" "$@" > /dev/null 2> "$log" || rc=$?
    else
        open -W -n --stderr "$log" "$app" --args "$@" || rc=$?
    fi
    grep '^ZtickiesMoveCheck ' "$log" | sed 's/^/    /' || true
    local done_line=no
    grep -q '^ZtickiesMoveCheck DONE ' "$log" && ! grep -q '^ZtickiesMoveCheck FAIL' "$log" \
        && ! grep -q 'FAIL watchdog' "$log" && done_line=yes
    check "$done_line" "$name: Ztickies reported DONE with no FAIL (exit $rc)"
}

moved_args=(-ZtickiesMoveCheck moved -ZtickiesMoveCheckNotes 3 -ZtickiesMoveCheckTrash 1
    -ZtickiesMoveCheckDoubleTap "$seed_double_tap" -ZtickiesMoveCheckTheme "$seed_theme"
    -ZtickiesMoveCheckMotion "$seed_motion" -ZtickiesMoveCheckShortcut "$seed_shortcut_b64")

for name in open exec; do
    echo "--- case $name"
    old_data="$containers/$(old_id "$name")/Data/Library"
    new_data="$containers/$(new_id "$name")/Data/Library"
    seed "$name" 3 1 "$seed_theme"
    check_old "$name" 6 2 "$seed_theme"
    launch "$name" "$work/$name-first.log" "${moved_args[@]}"
    check "$(is "$([[ -e "$old_data/Application Support/Zickies-Dev" ]] && echo there || echo gone)" gone)" \
        "$name: the old Zickies-Dev folder is gone"
    check "$(is "$([[ -e "$old_data/Preferences/$(old_id "$name").plist" ]] && echo there || echo gone)" gone)" \
        "$name: the old settings file is gone"
    check "$(is "$(files_in "$new_data/Application Support/Ztickies-Dev/Notes")" 8)" "$name: the new container has 8 files in Ztickies-Dev/Notes"
    check "$(is "$([[ -f "$new_data/Preferences/$(new_id "$name").plist" ]] && echo there || echo gone)" there)" \
        "$name: the new container has $(new_id "$name").plist"
    # Nothing is moved twice: a second seed stays where it is, and Ztickies keeps the first one.
    seed "$name" 1 0 "$reseed_theme"
    check_old "$name" 2 0 "$reseed_theme"
    launch "$name" "$work/$name-second.log" "${moved_args[@]}"
    check "$(is "$(files_in "$old_data/Application Support/Zickies-Dev/Notes")" 2)" "$name: the second seed stayed in the old container"
    found="$(pref "$old_data/Preferences/$(old_id "$name").plist" theme "$reseed_theme")"
    check "$(is "$found" "$reseed_theme")" "$name: the old container keeps theme $reseed_theme (found $found)"
done

echo "--- case fresh"
launch fresh "$work/fresh.log" -ZtickiesMoveCheck fresh
check "$(is "$([[ -d "$containers/$(new_id fresh)" ]] && echo there || echo gone)" there)" "fresh: the new container exists"
check "$(is "$([[ -e "$containers/$(old_id fresh)" ]] && echo there || echo gone)" gone)" "fresh: no old container was made"

echo "Move check $run_id: pass=$passes fail=$fails"
if (( fails > 0 )); then exit 1; fi
