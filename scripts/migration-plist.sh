#!/bin/bash
# Writes container-migration.plist into the app's Resources. macOS reads it once, when it first makes
# the app's container, and moves the old app's notes folder and settings file into it before the app
# runs. Run by Xcode as a build phase; it reads only APP_BUNDLE_ID, OLD_BUNDLE_ID, DATA_FOLDER and
# OLD_DATA_FOLDER from project.yml. Every check comes before any write.
set -euo pipefail

fail() { echo "error: migration-plist.sh: $*" >&2; exit 1; }

for name in APP_BUNDLE_ID PRODUCT_BUNDLE_IDENTIFIER OLD_BUNDLE_ID DATA_FOLDER OLD_DATA_FOLDER \
            CONFIGURATION SRCROOT TARGET_BUILD_DIR UNLOCALIZED_RESOURCES_FOLDER_PATH; do
    [[ -n "${!name:-}" ]] || fail "$name is empty; set it per config in project.yml."
done
[[ "$PRODUCT_BUNDLE_IDENTIFIER" == "$APP_BUNDLE_ID" ]] \
    || fail "PRODUCT_BUNDLE_IDENTIFIER ($PRODUCT_BUNDLE_IDENTIFIER) is not APP_BUNDLE_ID ($APP_BUNDLE_ID); set only APP_BUNDLE_ID."
[[ "$OLD_BUNDLE_ID" != "$APP_BUNDLE_ID" ]] || fail "OLD_BUNDLE_ID and APP_BUNDLE_ID are the same ($APP_BUNDLE_ID)."

# The Debug build must never move the Release notes, and the Release build never the Debug ones.
if [[ "$CONFIGURATION" == "Debug" ]]; then
    for value in "$APP_BUNDLE_ID" "$OLD_BUNDLE_ID"; do
        [[ "$value" == *.dev ]] || fail "Debug bundle ID $value does not end in .dev."
    done
    for value in "$DATA_FOLDER" "$OLD_DATA_FOLDER"; do
        [[ "$value" == *-Dev ]] || fail "Debug data folder $value does not end in -Dev."
    done
else
    for value in "$APP_BUNDLE_ID" "$OLD_BUNDLE_ID"; do
        [[ "$value" != *.dev ]] || fail "$CONFIGURATION bundle ID $value ends in .dev."
    done
    for value in "$DATA_FOLDER" "$OLD_DATA_FOLDER"; do
        [[ "$value" != *-Dev ]] || fail "$CONFIGURATION data folder $value ends in -Dev."
    done
fi

file_layout="$SRCROOT/Packages/ZtickiesCore/Sources/ZtickiesCore/Store/FileLayout.swift"
grep -qF "\"$DATA_FOLDER\"" "$file_layout" \
    || fail "DATA_FOLDER ($DATA_FOLDER) in project.yml is not a folder FileLayout.swift opens; make them the same."

resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
out="$resources/container-migration.plist"
mkdir -p "$resources"

# ${Library} and ${ApplicationSupport} are macOS's own placeholders. They must reach the plist as
# written, so the template is a quoted heredoc and the four values go in afterwards.
template=$(cat <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Move</key>
	<array>
		<array>
			<string>${Library}/Containers/@OLD_BUNDLE_ID@/Data/Library/Application Support/@OLD_DATA_FOLDER@</string>
			<string>${ApplicationSupport}/@DATA_FOLDER@</string>
		</array>
		<array>
			<string>${Library}/Containers/@OLD_BUNDLE_ID@/Data/Library/Preferences/@OLD_BUNDLE_ID@.plist</string>
			<string>${Library}/Preferences/@APP_BUNDLE_ID@.plist</string>
		</array>
	</array>
</dict>
</plist>
PLIST
)
template=${template//@OLD_BUNDLE_ID@/$OLD_BUNDLE_ID}
template=${template//@OLD_DATA_FOLDER@/$OLD_DATA_FOLDER}
template=${template//@DATA_FOLDER@/$DATA_FOLDER}
template=${template//@APP_BUNDLE_ID@/$PRODUCT_BUNDLE_IDENTIFIER}
printf '%s\n' "$template" > "$out"
plutil -lint "$out"
