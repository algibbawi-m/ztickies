#!/bin/bash
# Fetches the built-in voice model (Parakeet TDT 0.6B V2, Core ML) once, into the git-ignored
# Models/parakeet-tdt-0.6b-v2-coreml/, from the revision pinned in App/Resources/parakeet-tdt-0.6b-v2.manifest.
# The model is not in git: its largest file is over GitHub's 100 MB limit. The app never fetches anything;
# only this script, run by a person building Ztickies, does.
#
#   scripts/fetch-model.sh                 fetch from Hugging Face (464 MB, one time)
#   scripts/fetch-model.sh --from <dir>    copy from a local folder instead, with the same checks
#   scripts/fetch-model.sh --verify        check the fetched folder against the manifest, change nothing
#   scripts/fetch-model.sh --verify --strict   the same, and fail on any file the manifest does not list
#                                          (release.sh, on the model inside the app)
#   --model <name>                         any of the above for another model: the manifest
#                                          App/Resources/<name>.manifest, the folder Models/<name>-coreml/
#                                          (parakeet-ultra: the Debug gate of the model-picker plan, 632 MB)
#
# The repository and the revision come from the manifest's "# Source:" and "# Revision:" lines.
# ZTICKIES_MODEL_DIR points the script at another folder (for its own tests).
# Every file's size and SHA-256 is checked before anything replaces the model folder.
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() { echo "FAIL: $*" >&2; exit 1; }

mode=fetch from_dir="" strict=0 model=""
while (( $# > 0 )); do
    case "$1" in
        --verify) mode=verify ;;
        --strict) strict=1 ;;
        --from) [[ $# -ge 2 ]] || fail "--from needs a folder."; from_dir="$2"; shift ;;
        --model) [[ $# -ge 2 ]] || fail "--model needs a name."; model="$2"; shift ;;
        *) fail "unknown argument $1. Use --from <dir>, --verify, --verify --strict or --model <name>." ;;
    esac
    shift
done
(( strict == 0 )) || [[ "$mode" == verify ]] || fail "--strict goes with --verify."

# No --model: the built-in model, exactly as before (release.sh and bootstrap.sh call it so).
name="${model:-parakeet-tdt-0.6b-v2}"
# A plain name, so it can only name a manifest in App/Resources and a folder in Models.
[[ "$name" =~ ^[a-z0-9][a-z0-9.-]*$ && "$name" != *..* ]] || fail "--model '$name' is not a plain model name (lower-case letters, digits, '.' and '-')."
manifest="$project_root/App/Resources/$name.manifest"
model_dir="${ZTICKIES_MODEL_DIR:-$project_root/Models/$name-coreml}"
command="scripts/fetch-model.sh${model:+ --model $model}"

[[ -f "$manifest" ]] || fail "$manifest is missing."
revision="$(awk '/^# Revision: / { print $3; exit }' "$manifest")"
[[ "$revision" =~ ^[0-9a-f]{40}$ ]] || fail "the manifest has no '# Revision:' line with a 40-letter commit id."
# Only Hugging Face, and only a plain <owner>/<repo>: the URL below is built from it.
repo_url="$(awk '/^# Source: / { print $3; exit }' "$manifest")"
[[ "$repo_url" =~ ^https://huggingface\.co/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || fail "the manifest has no '# Source: https://huggingface.co/<owner>/<repo>' line."
total_mb="$(awk '/^# Files: / { print int($5 / 1000000); exit }' "$manifest")"
label="$name"
if [[ -z "$model" ]]; then
    label="Parakeet"
    not_fetched="The Parakeet model is not fetched. Run scripts/fetch-model.sh (464 MB, one time)."
else
    not_fetched="The $name model is not fetched. Run $command (${total_mb:-?} MB, one time)."
fi

# The manifest is read once, before anything is written. A path must stay inside the model folder (relative,
# no ".." part), and the count must match the "# Files:" line, so a lost last line (no final newline, say) or
# a stray one is caught. `|| [[ -n "$sha" ]]` reads a last line that has no newline.
shas=() sizes=() paths=()
while read -r sha size path || [[ -n "$sha" ]]; do
    [[ -z "$sha" || "$sha" == \#* ]] && continue
    case "/$path/" in
        //* | */../*) fail "the manifest names '$path', which is outside the model folder. Every path must be relative, with no '..' part; fix the manifest." ;;
    esac
    shas+=("$sha") sizes+=("$size") paths+=("$path")
done < "$manifest"
listed_count="$(awk '/^# Files: / { sub(/,.*/, "", $3); print $3; exit }' "$manifest")"
[[ "$listed_count" =~ ^[0-9]+$ ]] || fail "the manifest has no '# Files: <count>,' line."
(( ${#paths[@]} == listed_count )) || fail "the manifest says '# Files: $listed_count' but lists ${#paths[@]}. Fix the manifest (a last line without a newline, or a line lost or added)."

# Prints one line per problem (missing file, wrong size, wrong SHA-256, and with "strict" a file the manifest
# does not list) and returns 1 if there is any.
check_folder() { # dir [strict]
    local dir="$1" i size path found actual problems=0 listed file rel
    for i in "${!paths[@]}"; do
        path="${paths[$i]}" size="${sizes[$i]}"
        if [[ ! -f "$dir/$path" ]]; then
            echo "  missing: $path" >&2; problems=$((problems + 1)); continue
        fi
        found="$(stat -f %z "$dir/$path")"
        if [[ "$found" != "$size" ]]; then
            echo "  wrong size: $path ($found bytes, expected $size)" >&2; problems=$((problems + 1)); continue
        fi
        actual="$(shasum -a 256 "$dir/$path" | cut -d' ' -f1)"
        if [[ "$actual" != "${shas[$i]}" ]]; then
            echo "  wrong SHA-256: $path" >&2; problems=$((problems + 1))
        fi
    done
    if [[ "${2:-}" == strict ]]; then
        listed=$'\n'"$(printf '%s\n' "${paths[@]}")"$'\n'
        while IFS= read -r file; do
            rel="${file#"$dir"/}"
            if [[ "$listed" != *$'\n'"$rel"$'\n'* ]]; then
                echo "  not in the manifest: $rel" >&2; problems=$((problems + 1))
            fi
        done < <(find "$dir" \( -type f -o -type l \) -print)
    fi
    (( problems == 0 ))
}

if [[ "$mode" == verify ]]; then
    [[ -d "$model_dir" ]] || fail "$not_fetched"
    if (( strict == 1 )); then
        check_folder "$model_dir" strict || fail "the Parakeet model in $model_dir does not match the manifest (above). Only the files it lists may ship: scripts/bundle-model.sh copies just those, so build again; if a file is missing or wrong, run scripts/fetch-model.sh first."
    else
        check_folder "$model_dir" || fail "the $label model in $model_dir does not match the manifest (above). Run $command again."
    fi
    echo "$label model matches the manifest: $model_dir"
    exit 0
fi

if [[ -n "$from_dir" ]]; then
    [[ -d "$from_dir" ]] || fail "$from_dir is not a folder."
    from_dir="$(cd "$from_dir" && pwd)"
fi

# Fetch into a temporary folder; the model folder is replaced only after every file passes.
mkdir -p "$project_root/build"
staging="$(mktemp -d "$project_root/build/model-fetch.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
for i in "${!paths[@]}"; do
    path="${paths[$i]}" size="${sizes[$i]}"
    mkdir -p "$staging/$(dirname "$path")"
    if [[ -n "$from_dir" ]]; then
        [[ -f "$from_dir/$path" ]] || fail "$from_dir has no $path."
        cp "$from_dir/$path" "$staging/$path"
    else
        echo "Fetching $path ($size bytes)"
        curl -fL --retry 3 --silent --show-error "$repo_url/resolve/$revision/$path" --output "$staging/$path"
    fi
done
check_folder "$staging" || fail "the fetched files do not match the manifest (above); the model folder is unchanged."

mkdir -p "$(dirname "$model_dir")"
chmod 755 "$staging" # mktemp makes it private to this user; the model folder is an ordinary folder
rm -rf "$model_dir"
mv "$staging" "$model_dir"
trap - EXIT
echo "$label model ready: $model_dir"
