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
"$project_root/scripts/bootstrap.sh"
swift test --package-path "$project_root/Packages/ZtickiesCore"
xcodebuild -project "$project_root/Ztickies.xcodeproj" -scheme Ztickies \
    -configuration Debug -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$project_root/build" build
check_migration_plist "$project_root/build/Build/Products/Debug/Ztickies.app" \
    org.zickies.app.dev Zickies-Dev org.ztickies.app.dev Ztickies-Dev
"$project_root/scripts/check-typing-helper.sh" "$project_root/build/Build/Products/Debug/Ztickies.app"

# No network, ever (AGENTS.md): the built app must have no network entitlement, and no networking code may
# appear in the app or the core.
entitlements="$(codesign -d --entitlements - "$project_root/build/Build/Products/Debug/Ztickies.app" 2>/dev/null)"
if [[ "$entitlements" == *com.apple.security.network* ]]; then
    echo "FAIL: the app has a network entitlement. Ztickies has no network access (AGENTS.md); remove it from project.yml." >&2
    exit 1
fi
echo "Entitlements: no network entitlement."
network_code="$(git -C "$project_root" grep -n --untracked -E 'URLSession|NWConnection|import Network|CFSocket|NSURLConnection' -- App Packages || true)"
if [[ -n "$network_code" ]]; then
    printf '%s\n' "$network_code" | while IFS= read -r hit; do
        echo "FAIL: networking code at $hit. Ztickies has no network access (AGENTS.md); remove it." >&2
    done
    exit 1
fi
echo "Network code: none in App or Packages."

# FluidAudio contains a model downloader; Ztickies never calls it (AGENTS.md). Only ParakeetEngine.swift
# imports FluidAudio, that file switches FluidAudio's offline mode on, and nothing in App or Packages
# names its download API. ([[:space:]], not \s: git grep -E on macOS does not know \s.)
fluid_fix="Ztickies never downloads (AGENTS.md). FluidAudio is reached only from App/Dictation/ParakeetEngine.swift, offline."
# Any import form: internal/private/@_exported/@preconcurrency, and `import class FluidAudio.X`.
fluid_imports="$(git -C "$project_root" grep -l --untracked -E '(^|[[:space:]])import[[:space:]]+([a-z]+[[:space:]]+)?FluidAudio([^A-Za-z0-9_]|$)' -- App Packages || true)"
if [[ -n "$fluid_imports" && "$fluid_imports" != "App/Dictation/ParakeetEngine.swift" ]]; then
    printf '%s\n' "$fluid_imports" | while IFS= read -r file; do
        [[ "$file" == "App/Dictation/ParakeetEngine.swift" ]] && continue
        echo "FAIL: $file imports FluidAudio. $fluid_fix" >&2
    done
    exit 1
fi
# Always checked, whatever the import list found; a commented-out line does not count.
if ! grep -qE '^[[:space:]]*ModelHub\.offlineMode = true' "$project_root/App/Dictation/ParakeetEngine.swift"; then
    echo "FAIL: App/Dictation/ParakeetEngine.swift does not set ModelHub.offlineMode = true (as live code, not a comment). $fluid_fix" >&2
    exit 1
fi
# FluidAudio's other loaders reach the downloader too: its sessions and managers that load their own models,
# and a loadModels() with no models given.
fluid_download="$(git -C "$project_root" grep -n --untracked -E 'downloadAndLoad|\.download\(|fetchFile|fetchWithAuth|HFClient|AssetDownloader|DownloadUtils|ModelRegistry|ModelHub\.(session|load|download)|SlidingWindowAsrSession|StreamingUnifiedAsrManager|UnifiedAsrManager|VadManager|\.loadModels\([[:space:]]*\)' -- App Packages || true)"
if [[ -n "$fluid_download" ]]; then
    printf '%s\n' "$fluid_download" | while IFS= read -r hit; do
        echo "FAIL: FluidAudio's download API at $hit. $fluid_fix" >&2
    done
    exit 1
fi
# AsrModels is an allow-list: loadLocal reads a folder on disk; every other AsrModels call may download.
fluid_asr="$(git -C "$project_root" grep -n -o --untracked -E 'AsrModels\.[A-Za-z_][A-Za-z0-9_]*\(' -- App Packages | grep -v ':AsrModels\.loadLocal($' || true)"
if [[ -n "$fluid_asr" ]]; then
    printf '%s\n' "$fluid_asr" | while IFS= read -r hit; do
        echo "FAIL: FluidAudio call at $hit. Only AsrModels.loadLocal( is allowed: read the model from the app's own folder with it. $fluid_fix" >&2
    done
    exit 1
fi
echo "FluidAudio: imported only by App/Dictation/ParakeetEngine.swift (offline), no download API in App or Packages."

# FluidAudio stays at exactly 0.18.3, in project.yml and in the committed Package.resolved: a new version may
# use the network on load, so it needs the owner's yes and a network review first.
fluid_pin_fix="FluidAudio must stay at 0.18.3; a new version needs the owner's yes and a network review."
fluid_yml="$(awk '/^packages:/ { p = 1; next } p && /^[^ ]/ { p = 0 } p && /^  [A-Za-z]/ { f = ($1 == "FluidAudio:") }
    p && f && /^    exactVersion:/ { print $2 }' "$project_root/project.yml")"
if [[ "$fluid_yml" != "0.18.3" ]]; then
    echo "FAIL: project.yml does not pin FluidAudio with exactVersion: 0.18.3 (found: ${fluid_yml:-none}). $fluid_pin_fix" >&2
    exit 1
fi
fluid_version="0.18.3"
# The commit the 0.18.3 tag named on Nov 17; a tag moved to other code must not pass.
fluid_revision="c8b41f98eae668794dd0083bbe028fe7e6585051"
fluid_resolved="" fluid_resolved_rev="" pin=0
while identity="$(plutil -extract "pins.$pin.identity" raw -o - "$project_root/Package.resolved" 2>/dev/null)"; do
    if [[ "$identity" == fluidaudio ]]; then
        fluid_resolved="$(plutil -extract "pins.$pin.state.version" raw -o - "$project_root/Package.resolved" 2>/dev/null || true)"
        fluid_resolved_rev="$(plutil -extract "pins.$pin.state.revision" raw -o - "$project_root/Package.resolved" 2>/dev/null || true)"
    fi
    pin=$((pin + 1))
done
if [[ "$fluid_resolved" != "$fluid_version" ]]; then
    echo "FAIL: Package.resolved does not pin fluidaudio at version $fluid_version (found: ${fluid_resolved:-none}). $fluid_pin_fix" >&2
    exit 1
fi
if [[ "$fluid_resolved_rev" != "$fluid_revision" ]]; then
    echo "FAIL: Package.resolved pins fluidaudio $fluid_version at revision ${fluid_resolved_rev:-none}, not $fluid_revision; the tag may have moved. $fluid_pin_fix" >&2
    exit 1
fi
echo "FluidAudio pin: $fluid_version ($fluid_revision) in project.yml and Package.resolved."
# Two dependencies and no third (AGENTS.md): anything else needs the owner's yes first.
packages="$(grep -o '"identity" : "[^"]*"' "$project_root/Package.resolved" | sed 's/.*: "//; s/"$//' | sort | tr '\n' ' ')"
if [[ "$packages" != "fluidaudio keyboardshortcuts " ]]; then
    echo "FAIL: Package.resolved lists these packages: ${packages:-none}. Ztickies has exactly two, fluidaudio and keyboardshortcuts (AGENTS.md); a new one needs the owner's yes." >&2
    exit 1
fi
echo "Dependencies: fluidaudio and keyboardshortcuts only."

# Names left: the app is Ztickies. The old name may stay only where it names the old app's stored data
# or the move from it. Each allowed place is a file and a pattern; a "§" pattern allows a whole section
# of a Markdown file. The old name is built from two parts, so this file does not match itself.
old="Z""ickies"
allowed=(
    "App/Main/Shortcuts.swift|Self\\(\"open$old\""
    "App/Debug/MoveCheck.swift|KeyboardShortcuts_open$old"
    "scripts/move-check-seeder.swift|KeyboardShortcuts_open$old"
    "scripts/move-check.sh|KeyboardShortcuts_open$old|$old-Dev"
    "project.yml|OLD_DATA_FOLDER: $old(-Dev)?\$"
    "scripts/test.sh|org\\.zickies\\.app\\.dev $old-Dev "
    "scripts/release.sh|org\\.zickies\\.app $old "
    "README.md|§## Moving from $old"
    "docs/MANUAL_CHECKS.md|§### The move from $old"
)
is_allowed() { # file line text
    local rule file pattern heading
    for rule in "${allowed[@]}"; do
        file="${rule%%|*}" pattern="${rule#*|}"
        [[ "$file" == "$1" ]] || continue
        if [[ "$pattern" == §* ]]; then
            heading="$(awk -v n="$2" 'NR > n { exit } /^#+ / { h = $0 } END { print h }' "$project_root/$1")"
            [[ "$heading" == "${pattern#§}"* ]] && return 0
        elif [[ "$3" =~ $pattern ]]; then
            return 0
        fi
    done
    return 1
}
misses=0
while IFS=: read -r file line text; do
    if ! is_allowed "$file" "$line" "$text"; then
        echo "FAIL: the old name \"$old\" is left at $file:$line: $text" >&2
        misses=$((misses + 1))
    fi
done < <(git -C "$project_root" grep -n --untracked "$old" -- . ':!codex' ':!docs/STATUS.md' \
    ':!docs/DECISIONS.md' ':!OWNER-DECISIONS.md' ':!docs/plans' || true)
if (( misses > 0 )); then
    echo "Fix: say Ztickies on each line above. If a line must name the old app (its stored data or the move" >&2
    echo "from it), add its file and a pattern to the allowed list at the end of scripts/test.sh." >&2
    exit 1
fi
echo "Names left: only the allowed places name $old."
