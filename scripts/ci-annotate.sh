#!/usr/bin/env bash
# CI only: turns the failing lines of a build/test log into one GitHub error annotation.
# Usage: scripts/ci-annotate.sh <log file>
set -euo pipefail

log="$1"
lines="$( {
    xcodebuild -version | tr '\n' ' '
    echo
    # Compiler errors, failed Swift Testing expectations, crashes and xcodebuild's summary.
    grep -E "error:|✘|Fatal error|signal |\*\* (BUILD|TEST)|Failing tests:|^Testing failed" "$log" | awk '!seen[$0]++' | head -50
    echo "--- last lines ---"
    tail -15 "$log"
} | cut -c1-300)"
# Workflow commands are one line: percent-encode what would break them.
lines="${lines//'%'/%25}"
lines="${lines//$'\r'/}"
echo "::error title=Failures::${lines//$'\n'/%0A}"
