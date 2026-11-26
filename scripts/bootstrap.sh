#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"

if [[ "$(uname -m)" != arm64 ]]; then
    echo "Ztickies requires an Apple Silicon Mac." >&2
    exit 1
fi
if (( $(sw_vers -productVersion | cut -d. -f1) < 26 )); then
    echo "Ztickies requires macOS 26 or newer." >&2
    exit 1
fi
if ! developer_dir="$(xcode-select -p)" || [[ ! -d "$developer_dir/Platforms/MacOSX.platform" ]]; then
    echo "Install full Xcode and select it in Xcode Settings > Locations > Command Line Tools." >&2
    exit 1
fi
xcodebuild -version
xcrun --sdk macosx --show-sdk-version

# Keep the required build tool local and removable; no Homebrew or sudo needed.
xcodegen_version=2.46.0
xcodegen_sha256=4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806
xcodegen_path="$project_root/.tools/xcodegen/bin/xcodegen"
if [[ ! -x "$xcodegen_path" ]]; then
    mkdir -p .tools
    archive="$(mktemp "$project_root/.tools/xcodegen.XXXXXX")"
    trap 'rm -f "$archive"' EXIT
    curl --fail --location --silent --show-error --retry 2 \
        "https://github.com/yonaskolb/XcodeGen/releases/download/$xcodegen_version/xcodegen.zip" \
        --output "$archive"
    printf '%s  %s\n' "$xcodegen_sha256" "$archive" | shasum -a 256 --check
    unzip -q -o "$archive" -d .tools
fi
"$xcodegen_path" --version
"$xcodegen_path" generate --spec project.yml

# XcodeGen's project is disposable; keep the approved package resolution in the repository.
resolved_dir="$project_root/Ztickies.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
if [[ -f "$project_root/Package.resolved" ]]; then
    mkdir -p "$resolved_dir"
    cp "$project_root/Package.resolved" "$resolved_dir/Package.resolved"
fi

# The built-in voice model is not in git and bootstrap never fetches it (464 MB): say how to get it.
if [[ ! -d "$project_root/Models/parakeet-tdt-0.6b-v2-coreml" ]]; then
    echo "Note: The Parakeet model is not fetched. Run scripts/fetch-model.sh (464 MB, one time)."
fi
