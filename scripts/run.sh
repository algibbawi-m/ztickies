#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$project_root/scripts/bootstrap.sh"
xcodebuild -project "$project_root/Ztickies.xcodeproj" -scheme Ztickies \
    -configuration Debug -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$project_root/build" build
open "$project_root/build/Build/Products/Debug/Ztickies.app"
