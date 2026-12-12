#!/usr/bin/env bash
# CI only: turns the failing lines of a build/test log into one GitHub error annotation.
# Usage: scripts/ci-annotate.sh <log file>
set -euo pipefail

log="$1"
lines="$( {
    xcodebuild -version | tr '\n' ' '
    echo
    # Compiler errors, failed Swift Testing expectations, crashes and the xcodebuild summary.
    grep -E "error:|✘|Fatal error|signal |\*\* (BUILD|TEST)|Failing tests:|^Testing failed" "$log" | awk '!seen[$0]++' | head -50
    echo "--- last lines ---"
    tail -15 "$log"
} | cut -c1-300)"
# Workflow commands are one line: percent-encode what would break them.
printf '%s\n' "$lines" | tr -d '\r' | sed 's/%/%25/g' | awk 'BEGIN { printf "::error title=Failures::" } { printf "%s%%0A", $0 } END { print "" }'
