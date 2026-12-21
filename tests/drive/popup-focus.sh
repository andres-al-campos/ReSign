#!/bin/bash
# Feature check: the popup opens with no focus ring, each time, and Tab still reaches a control
# (dev/features/watching.md). Compiles the app's sources with a harness that renders the real
# popup off-screen, with a home and a project list of its own and no scheduler running.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home"
# shellcheck disable=SC2046
if ! swiftc -target arm64-apple-macos14 -o "$tmp/popup-focus" tests/drive/popup-focus/main.swift \
    $(find Sources -name '*.swift' ! -name ReSignApp.swift) 2> "$tmp/err"; then
    echo "✗ popup-focus: the harness didn't compile. Update tests/drive/popup-focus/main.swift to match what changed:"
    grep "error:" "$tmp/err" | sed 's/^/    /' | head -20
    exit 1
fi
CFFIXED_USER_HOME="$tmp/home" "$tmp/popup-focus" "$tmp"
