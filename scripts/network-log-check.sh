#!/bin/bash
# Reads the Mac's log for network refusals of Ztickies between two times, for example over a run of the
# dictation check. Ztickies has no network entitlement (AGENTS.md), so if anything in it, FluidAudio
# included, tried to reach the network, the sandbox refused it.
#   scripts/network-log-check.sh "2026-11-17 21:00:00" ["2026-11-17 21:05:00"]
# Prints nothing and exits 0 when there is no refusal; prints each one and exits 1 otherwise; exits 2 when
# the log cannot be read (a bad time, for example), since then nothing was checked.
#
# What it looks for, and why: on macOS 27.0.1 the sandbox does not log its own denial of a socket connect.
# The app's network stack does: `com.apple.network` logs "connectx ... failed [1: Operation not permitted]"
# in Ztickies' own process (proven Nov 17 with a scratch URLSession call to 127.0.0.1:9 in a Debug build,
# never committed). A sandbox report naming Ztickies and the network is read too, in case a later macOS
# logs one.
set -euo pipefail
if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: scripts/network-log-check.sh \"YYYY-MM-DD HH:MM:SS\" [\"YYYY-MM-DD HH:MM:SS\"] (the run's start, and its end)" >&2
    exit 2
fi
range=(--start "$1")
[[ $# -eq 2 ]] && range+=(--end "$2")
predicate='(process == "Ztickies" AND subsystem == "com.apple.network" AND eventMessage CONTAINS[c] "Operation not permitted")
    OR ((sender == "Sandbox" OR subsystem == "com.apple.sandbox.reporting") AND eventMessage CONTAINS[c] "Ztickies"
        AND eventMessage CONTAINS[c] "deny" AND eventMessage CONTAINS[c] "network")'
# `log show` runs on its own, so a failure of its own (a bad date, say) stops the script instead of reading
# as "no refusal". It prints a header line first; only lines with a time are refusals.
if ! log_lines="$(/usr/bin/log show --style compact "${range[@]}" --predicate "$predicate")"; then
    echo "FAIL: log show could not read the log (above), so nothing was checked. Give the times as \"YYYY-MM-DD HH:MM:SS\"." >&2
    exit 2
fi
refusals="$(printf '%s\n' "$log_lines" | grep -E '^[0-9]{4}-' || true)"
if [[ -n "$refusals" ]]; then
    printf '%s\n' "$refusals" | while IFS= read -r line; do
        echo "FAIL: the sandbox refused Ztickies the network: $line" >&2
    done
    exit 1
fi
