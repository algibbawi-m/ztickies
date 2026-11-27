#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# The container-migration.plist in the built app must move exactly this build's pair. The expected text
# keeps the literal ${Library} and ${ApplicationSupport}: if a shell expanded them, macOS would move nothing.
check_migration_plist() { # app old_id old_folder new_id new_folder
    local plist="$1/Contents/Resources/container-migration.plist" actual expected
    expected='{"Move":[["${Library}\/Containers\/'"$2"'\/Data\/Library\/Application Support\/'"$3"'","${ApplicationSupport}\/'"$5"'"],["${Library}\/Containers\/'"$2"'\/Data\/Library\/Preferences\/'"$2"'.plist","${Library}\/Preferences\/'"$4"'.plist"]]}'
    if [[ ! -f "$plist" ]]; then
        echo "FAIL: $plist is missing; the \"Container migration plist\" build phase did not run." >&2
        exit 1
    fi
    actual="$(plutil -convert json -o - "$plist")"
    if [[ "$actual" != "$expected" ]]; then
        printf 'FAIL: %s moves the wrong items.\n  expected: %s\n  actual:   %s\n' "$plist" "$expected" "$actual" >&2
        exit 1
    fi
    echo "Migration plist matches: $3 in $2 -> $5 in $4"
}
# codesign's entitlement listing as sorted "key=value" lines. A value that is not a plain true or false
# shows as "key=other", so it can never match the expected list.
entitlement_list() {
    printf '%s\n' "$1" | awk '$1=="[Key]"{if(key!="")print key"=other"; key=$2} $1=="[Bool]"&&key!=""{print key"="$2; key=""} END{if(key!="")print key"=other"}' | sort
}
if [[ "${1:-}" == "--print-entitlement-list" ]]; then entitlement_list "$(cat)"; exit 0; fi
"$project_root/scripts/bootstrap.sh"
# The Release app must carry the whole built-in voice model; check every file's SHA-256 before building.
"$project_root/scripts/fetch-model.sh" --verify
xcodebuild -project "$project_root/Ztickies.xcodeproj" -scheme Ztickies \
    -configuration Release -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$project_root/build" build

# Stage a complete, signed bundle before replacing the previous build output.
# Packaging never launches the app or accesses a notes folder.
mkdir -p "$project_root/dist"
staging_dir="$(mktemp -d "$project_root/dist/.release.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT
ditto "$project_root/build/Build/Products/Release/Ztickies.app" "$staging_dir/Ztickies.app"
codesign --verify --deep --strict "$staging_dir/Ztickies.app"
"$project_root/scripts/check-typing-helper.sh" "$staging_dir/Ztickies.app"
# The model as signed into the app, file by file, against the committed manifest; strict, so no file the
# manifest does not list (a .DS_Store, say) can ship.
ZTICKIES_MODEL_DIR="$staging_dir/Ztickies.app/Contents/Resources/parakeet-tdt-0.6b-v2-coreml" \
    "$project_root/scripts/fetch-model.sh" --verify --strict
check_migration_plist "$staging_dir/Ztickies.app" org.zickies.app Zickies org.ztickies.app Ztickies
# Dictation needs the microphone and nothing else: audio input yes, network never (AGENTS.md). The Debug
# check's spoken fixture must not ship.
entitlements="$(codesign -d --entitlements - "$staging_dir/Ztickies.app" 2>/dev/null)"
if [[ "$entitlements" == *com.apple.security.network* ]]; then
    echo "FAIL: the Release app has a network entitlement. Ztickies has no network access (AGENTS.md); remove it from project.yml." >&2
    exit 1
fi
if [[ "$entitlements" != *com.apple.security.device.audio-input* ]]; then
    echo "FAIL: the Release app has no audio-input entitlement, so dictation cannot use the microphone; add it in project.yml." >&2
    exit 1
fi
# The shipped app must not let another process attach to it as a debugger. Xcode adds this entitlement to an
# ad hoc signed build by itself unless CODE_SIGN_INJECT_BASE_ENTITLEMENTS is NO for Release (project.yml).
if [[ "$entitlements" == *com.apple.security.get-task-allow* ]]; then
    echo "FAIL: the Release app has the get-task-allow entitlement, so a debugger may attach to it; set CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO for Release in project.yml." >&2
    exit 1
fi
# Exactly four entitlements, each true: the sandbox, the microphone, files the person picks and Reminders. Without the
# sandbox the app would have the network whatever else is listed, so a missing or extra key fails here.
have_entitlements="$(entitlement_list "$entitlements")"
want_entitlements=$'com.apple.security.app-sandbox=true\ncom.apple.security.device.audio-input=true\ncom.apple.security.files.user-selected.read-write=true\ncom.apple.security.personal-information.calendars=true'
if [[ "$have_entitlements" != "$want_entitlements" ]]; then
    printf 'FAIL: the Release app must have exactly the sandbox, audio-input, user-selected read-write and calendars entitlements. Fix project.yml.\n  expected:\n%s\n  actual:\n%s\n' "$want_entitlements" "$have_entitlements" >&2
    exit 1
fi
# No recording ships: the Debug checks' spoken fixtures are the only .m4a files in the project.
recordings="$(find "$staging_dir/Ztickies.app" -name '*.m4a' -print)"
if [[ -n "$recordings" ]]; then
    printf 'FAIL: a recording is in the Release app; exclude it from Release in project.yml (EXCLUDED_SOURCE_FILE_NAMES).\n%s\n' "$recordings" >&2
    exit 1
fi
debug_model="$(find "$staging_dir/Ztickies.app/Contents/Resources" -name '*parakeet-ultra*' -print)"
if [[ -n "$debug_model" ]]; then
    printf 'FAIL: an experimental voice model resource is in the Release app.\n%s\n' "$debug_model" >&2
    exit 1
fi
echo "Release entitlements: sandbox, audio input, user-selected files and calendars for Reminders. No recording in the app."
executable="$staging_dir/Ztickies.app/Contents/MacOS/Ztickies"
typing_executable="$staging_dir/Ztickies.app/Contents/XPCServices/ZtickiesTyping.xpc/Contents/MacOS/ZtickiesTyping"
for binary in "$executable" "$typing_executable"; do
    if LC_ALL=C grep -aqF "$project_root/" "$binary"; then
        echo "FAIL: $(basename "$binary") contains absolute paths from the build checkout. Check the Release strip settings in project.yml." >&2
        exit 1
    fi
done
if LC_ALL=C grep -aqE 'Ztickies(Dictation|Editor|TypingService)Check|This is a sample note for testing storage' "$executable"; then
    echo "FAIL: the Release executable contains Debug note or check fixtures." >&2
    exit 1
fi
echo "Release executables: no checkout paths. The main app contains no Debug note fixtures."
# The licences ask that their notices travel with every copy: Ztickies' own (MIT), KeyboardShortcuts (MIT),
# FluidAudio (Apache 2.0) and the Parakeet model (CC BY 4.0).
notices="$staging_dir/Ztickies.app/Contents/Resources/Acknowledgements.txt"
for words in "Ztickies is open source under the MIT licence" "Copyright (c) Sindre Sorhus" "Apache License" "Creative Commons Attribution 4.0"; do
    if ! grep -qF "$words" "$notices"; then
        echo "FAIL: the Release app's Acknowledgements.txt does not hold \"$words\"; restore it in App/Resources/Acknowledgements.txt." >&2
        exit 1
    fi
done
echo "Licence notices: Ztickies, KeyboardShortcuts, FluidAudio and the voice model are in the app."
# FluidAudio's traits are off (project.yml): no text-to-speech resources may ship.
lux="$(find "$staging_dir/Ztickies.app" -name '*LuxTtsG2pResources*' -print)"
if [[ -n "$lux" ]]; then
    echo "FAIL: FluidAudio's text-to-speech resources are in the Release app ($lux); its traits must be off (traits: [] in project.yml)." >&2
    exit 1
fi
echo "FluidAudio: no text-to-speech resources in the Release app."
rm -rf "$project_root/dist/Ztickies.app"
mv "$staging_dir/Ztickies.app" "$project_root/dist/Ztickies.app"

printf 'Release app built: %s\n' "$project_root/dist/Ztickies.app"
