#!/bin/bash
# Runs the Debug app's on-screen checks one at a time, on disposable notes. They click and type on the real
# screen: ask the owner for the screen first, and nobody touches the Mac while they run (AGENTS.md).
#
# Use: scripts/checks.sh                                               every check in scripts/onscreen-checks.list
#      scripts/checks.sh --list <file>                                 every check in another list
#      scripts/checks.sh <name> <flag> <value> [<flag> <value> ...]    one check
#
# Build first with scripts/test.sh. Logs go to build/checks/<name>.log. The exit code is 0 only when every
# check ran, exited 0 and printed no FAIL line.
#
# Guards: the app is never started unless the first flag is a -Ztickies...Check flag and every flag has a
# value (the Debug app must never start with no check flag). Nothing starts while the screen is locked. The
# display is kept awake for the run: on Nov 23, 2026 a run was cut short when the screen locked itself.
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
app=build/Build/Products/Debug/Ztickies.app/Contents/MacOS/Ztickies
out=build/checks
mkdir -p "$out"
[ -x "$app" ] || { echo "No Debug app at $app. Run scripts/test.sh first." >&2; exit 2; }

# The sandboxed app signals when to sample. Read its current resident size from the host, in KiB.
sample_idle_rss() {
    local line rss phase pid samples=0
    while IFS= read -r line; do
        echo "$line"
        if [[ "$line" =~ ^ZtickiesDictationCheck\ RSS\ (baseline|ten-minute)\ pid\ ([0-9]+)$ ]]; then
            phase=${BASH_REMATCH[1]}
            pid=${BASH_REMATCH[2]}
            rss=$(ps -o rss= -p "$pid")
            if [[ "$rss" =~ ^[[:space:]]*([0-9]+)[[:space:]]*$ ]]; then
                echo "RSS $phase: ${BASH_REMATCH[1]} KiB"
                samples=$((samples + 1))
            fi
        fi
    done
    if [ "$samples" -ne 2 ]; then echo "FAIL: missing RSS sample"; fi
}

run_one() {
    local name=$1; shift
    [ -x "$app" ] || { echo "refused ($name): the Debug executable is missing"; return 2; }
    local -a flags=("$@")
    if [ "${#flags[@]}" -lt 2 ] || [ $(( ${#flags[@]} % 2 )) -ne 0 ]; then
        echo "refused ($name): flags and values must come in pairs: ${flags[*]:-none}"; return 2
    fi
    case "${flags[0]}" in -Ztickies*Check) ;; *) echo "refused ($name): the first flag is not a check flag: ${flags[0]}"; return 2;; esac
    local i
    for ((i = 0; i < ${#flags[@]}; i += 2)); do
        case "${flags[$i]}" in -Ztickies*) ;; *) echo "refused ($name): not a flag: ${flags[$i]}"; return 2;; esac
        case "${flags[$((i + 1))]}" in -*|"") echo "refused ($name): no value for ${flags[$i]}"; return 2;; esac
    done
    local front
    front=$(lsappinfo info -only name "$(lsappinfo front)" | head -1)
    # The foreground app can briefly be loginwindow when the previous Debug fixture quits.
    case "$front" in
        *loginwindow*|"")
            sleep 1
            front=$(lsappinfo info -only name "$(lsappinfo front)" | head -1)
            ;;
    esac
    case "$front" in
        *loginwindow*) echo "refused ($name): the screen is locked"; return 3;;
        "") echo "refused ($name): the screen state is unavailable"; return 3;;
    esac
    local log="$out/$name.log"
    # Only the opt-in ten-minute idle measurement needs longer than seven minutes.
    local -a guarded=(lockf -k -t 7200 build/gui.lock perl -e 'alarm shift; exec @ARGV or die "Cannot run $ARGV[0]: $!"')
    local code passes fails
    if [[ "${flags[*]}" == "-ZtickiesDictationCheck YES -ZtickiesCheckIdleMemory YES" ]]; then
        "${guarded[@]}" 780 "$app" "${flags[@]}" 2>&1 | sample_idle_rss > "$log"
        code=${PIPESTATUS[0]}
    else
        "${guarded[@]}" 420 "$app" "${flags[@]}" > "$log" 2>&1
        code=$?
    fi
    if [ ! -s "$log" ]; then
        echo "FAIL: the process produced no check output" >> "$log"
    fi
    passes=$(grep -c ' PASS' "$log"); fails=$(grep -c 'FAIL' "$log")
    echo "$name | ${flags[*]} | exit $code | PASS $passes | FAIL $fails"
    grep -E 'FAIL|UNVERIFIED' "$log" | head -4 | cut -c1-400
    [ "$code" -eq 0 ] && [ "$fails" -eq 0 ]
}

# Keeps the display awake until this script ends.
caffeinate -d -u -w $$ &

date '+start %H:%M:%S'
status=0
if [ $# -eq 0 ] || [ "${1:-}" = "--list" ]; then
    list=${2:-scripts/onscreen-checks.list}
    [ -r "$list" ] || { echo "No list at $list." >&2; exit 2; }
    while IFS= read -r line; do
        case "$line" in ''|'#'*) continue;; esac
        read -r -a words <<< "$line"
        run_one "${words[@]}" || status=1
    done < "$list"
else
    run_one "$@" || status=1
fi
date '+end %H:%M:%S'
pgrep -fl 'Debug/Ztickies.app/Contents/MacOS/Ztickies' | cut -c1-120 || echo "no Debug app left running"
exit $status
