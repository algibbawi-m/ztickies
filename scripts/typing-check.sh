#!/bin/bash
# Uses the real Debug helper, a window with invented text, and the system Accessibility permission.
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:-}"
host_mode="$mode"
case "$mode" in
    probe) exec scripts/checks.sh typing-probe -ZtickiesTypingServiceCheck probe ;;
    caret) host_mode=insert ;;
    grant|insert|plain|no-field|read-only|denied) ;;
    *)
        echo "Use scripts/typing-check.sh {probe|grant|insert|caret|plain|no-field|read-only|denied}" >&2
        exit 2
        ;;
esac

log_dir="$PWD/build/typing-check"
debug_app="$PWD/build/Build/Products/Debug/Ztickies.app"
mkdir -p "$log_dir"
front="$(lsappinfo info -only name "$(lsappinfo front)" | head -1)"
case "$front" in
    *loginwindow*|"") echo "The Mac must be unlocked for the typing check." >&2; exit 3 ;;
esac

check_host() {
    local output="$log_dir/host-$mode.log"
    : > "$output"
    # LaunchServices grants access to the app bundle. A shell-launched executable is attributed to its terminal.
    lockf -k -t 60 build/gui.lock perl -e 'alarm shift; exec @ARGV' 420 open -n -g -W \
        --stdout "$output" --stderr "$output" "$debug_app" --args -ZtickiesTypingServiceCheck "$host_mode"
    cat "$output"
    grep -q '^ZtickiesTypingServiceCheck PASS' "$output"
}

if [ "$mode" = grant ]; then
    check_host
    exit
fi

app=build/typing-check/ZtickiesTypingReceiver.app
binary="$app/Contents/MacOS/ZtickiesTypingReceiver"
log="build/typing-check/receiver-$mode.log"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.example.ztickies-typing-receiver</string>
<key>CFBundleName</key><string>Ztickies Typing Receiver</string>
<key>CFBundleExecutable</key><string>ZtickiesTypingReceiver</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc -swift-version 6 -default-isolation MainActor scripts/typing-check-receiver.swift -o "$binary"
codesign --force --sign - "$app"
"$binary" "$mode" > "$log" 2>&1 &
receiver=$!
trap 'kill "$receiver" 2>/dev/null || true; wait "$receiver" 2>/dev/null || true' EXIT
for ((i = 0; i < 50; i++)); do
    grep -q '^RECEIVER READY' "$log" && break
    sleep 0.1
done
grep -q '^RECEIVER READY' "$log"
check_host
case "$mode" in
    insert|caret|plain)
        if ! grep -qx 'RECEIVER EXACT MATCH' "$log" || grep -q '^RECEIVER DIFFERS' "$log"; then
            echo "FAIL the receiver did not get the expected text. See $log." >&2
            exit 1
        fi
        if ! grep -qx 'RECEIVER CLIPBOARD UNCHANGED' "$log" || grep -q '^RECEIVER CLIPBOARD CHANGED' "$log"; then
            echo "FAIL the clipboard changed during insertion. See $log." >&2
            exit 1
        fi
        echo "PASS exact multiline insertion with the clipboard untouched."
        ;;
    *)
        if grep -qE '^RECEIVER (EXACT MATCH|DIFFERS)' "$log"; then
            echo "FAIL the receiver changed. See $log." >&2
            exit 1
        fi
        echo "PASS the receiver’s text was left alone."
        ;;
esac
