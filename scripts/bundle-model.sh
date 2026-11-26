#!/bin/bash
# Copies the built-in voice model (Models/parakeet-tdt-0.6b-v2-coreml/, fetched by scripts/fetch-model.sh)
# into the app's Resources. Run by Xcode as a build phase.
#
# Only the files the manifest lists are copied: an extra file in the model folder (a Finder .DS_Store, say)
# never reaches the app, and one already in the app's copy is removed (--delete --delete-excluded).
# rsync -a keeps the files' times, so a build with an unchanged model copies nothing, and Core ML sees the
# same files as before (a fresh copy with new times may make it compile the model again, about 31 s).
# This phase checks sizes only, which is fast; the SHA-256 of every file is checked by fetch-model.sh,
# release.sh and the dictation check.
#
# Model missing: a Debug build still succeeds, with a warning, and the app reads the built-in engine as
# unavailable; a Release build fails. Every check comes before any write.
#
# The gate (model-picker plan, task A4): with ZTICKIES_GATE_MODEL=parakeet-ultra, a Debug build also gets
# Models/parakeet-ultra-coreml/ (scripts/fetch-model.sh --model parakeet-ultra) as
# Resources/gate-parakeet-ultra-coreml/, so the dictation check can run Parakeet Ultra
# (-ZtickiesDictationModel parakeetUltra). It is for Debug only: a Release build with the variable set fails,
# and every build without it removes any gate-* folder, so no gate folder is left in an app.
set -euo pipefail

fail() { echo "error: bundle-model.sh: $*" >&2; exit 1; }

for name in CONFIGURATION SRCROOT TARGET_BUILD_DIR UNLOCALIZED_RESOURCES_FOLDER_PATH; do
    [[ -n "${!name:-}" ]] || fail "$name is empty."
done
resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
source_dir="$SRCROOT/Models/parakeet-tdt-0.6b-v2-coreml"
manifest="$SRCROOT/App/Resources/parakeet-tdt-0.6b-v2.manifest"
dest="$resources/parakeet-tdt-0.6b-v2-coreml"
[[ -f "$manifest" ]] || fail "$manifest is missing."

gate="${ZTICKIES_GATE_MODEL:-}"
if [[ -n "$gate" ]]; then
    [[ "$CONFIGURATION" == "Debug" ]] || fail "ZTICKIES_GATE_MODEL=$gate is set, and a $CONFIGURATION build must never carry a gate model. Build Release without it."
    [[ "$gate" == "parakeet-ultra" ]] || fail "ZTICKIES_GATE_MODEL=$gate is not a gate model; the only one is parakeet-ultra."
    gate_source="$SRCROOT/Models/$gate-coreml"
    gate_manifest="$SRCROOT/App/Resources/$gate.manifest"
    gate_dest="$resources/gate-$gate-coreml"
    [[ -f "$gate_manifest" ]] || fail "$gate_manifest is missing."
    [[ -d "$gate_source" ]] || fail "ZTICKIES_GATE_MODEL=$gate is set but $gate_source is missing. Run scripts/fetch-model.sh --model $gate."
fi

# Reads a manifest before any write: a path must stay inside the model folder (relative, no ".." part) and be
# plain (no rsync pattern letters), and the count must match its "# Files:" line, so a lost last line (no final
# newline, say) is caught. Each file in `dir` must have its size. Sets `filters` for rsync; returns 1 on a
# missing or wrong-sized file. `|| [[ -n "$sha" ]]` reads a last line that has no newline.
read_manifest() { # manifest dir fix
    local manifest="$1" dir="$2" fix="$3" sha size path parent dir_part problems=0 entries=0 listed_count parents
    filters=()
    while read -r sha size path || [[ -n "$sha" ]]; do
        [[ -z "$sha" || "$sha" == \#* ]] && continue
        case "/$path/" in
            //* | */../*) fail "$manifest names '$path', which is outside the model folder. Every path must be relative, with no '..' part; fix the manifest." ;;
            *[\*\?\[\\]*) fail "$manifest names '$path', which has a * ? [ or \\ that rsync would read as a pattern; fix the manifest." ;;
        esac
        entries=$((entries + 1))
        if [[ ! -f "$dir/$path" ]]; then
            echo "error: bundle-model.sh: $path is missing from $dir. Run $fix." >&2
            problems=$((problems + 1))
        elif [[ "$(stat -f %z "$dir/$path")" != "$size" ]]; then
            echo "error: bundle-model.sh: $path is not $size bytes. Run $fix." >&2
            problems=$((problems + 1))
        fi
        # rsync walks into a folder only if the folder is included, so include each parent, then the file.
        parent="$(dirname "$path")" parents=()
        while [[ "$parent" != "." ]]; do parents=("/$parent/" "${parents[@]+"${parents[@]}"}"); parent="$(dirname "$parent")"; done
        for dir_part in "${parents[@]+"${parents[@]}"}"; do filters+=(--include="$dir_part"); done
        filters+=(--include="/$path")
    done < "$manifest"
    listed_count="$(awk '/^# Files: / { sub(/,.*/, "", $3); print $3; exit }' "$manifest")"
    [[ "$listed_count" =~ ^[0-9]+$ ]] || fail "$manifest has no '# Files: <count>,' line."
    (( entries == listed_count )) || fail "$manifest says '# Files: $listed_count' but lists $entries. Fix the manifest (a last line without a newline, or a line lost or added)."
    (( problems == 0 ))
}

builtin_present=0
if [[ -d "$source_dir" ]]; then
    builtin_present=1
    read_manifest "$manifest" "$source_dir" "scripts/fetch-model.sh" || exit 1
    builtin_filters=(${filters[@]+"${filters[@]}"})
elif [[ "$CONFIGURATION" != "Debug" ]]; then
    fail "The Parakeet model is not fetched. Run scripts/fetch-model.sh (464 MB, one time), then build again."
fi
if [[ -n "$gate" ]]; then
    read_manifest "$gate_manifest" "$gate_source" "scripts/fetch-model.sh --model $gate" || exit 1
    gate_filters=(${filters[@]+"${filters[@]}"})
fi

# Writes, after every check.
if (( builtin_present == 1 )); then
    mkdir -p "$dest"
    rsync -a --delete --delete-excluded ${builtin_filters[@]+"${builtin_filters[@]}"} --exclude='*' "$source_dir/" "$dest/"
else
    echo "warning: The Parakeet model is not fetched, so this Debug build has no built-in voice model. Run scripts/fetch-model.sh (464 MB, one time), then build again."
    # Leave no older copy behind: the app must read what this build has, not what an earlier one had.
    rm -rf "$dest"
fi
# A gate folder from an earlier build goes unless this build asks for that very one.
for old in "$resources"/gate-*; do
    [[ -e "$old" ]] || continue
    [[ -n "$gate" && "$old" == "$gate_dest" ]] && continue
    rm -rf "$old"
done
if [[ -n "$gate" ]]; then
    mkdir -p "$gate_dest"
    rsync -a --delete --delete-excluded ${gate_filters[@]+"${gate_filters[@]}"} --exclude='*' "$gate_source/" "$gate_dest/"
    echo "note: bundle-model.sh: Debug gate model $gate copied to $gate_dest."
fi
