#!/bin/bash
# Feature check: with three apps the popup keeps its height and shows no scrollbar as a build starts,
# fails and succeeds (dev/features/watching.md). Renders the real popup off-screen, with a home and a
# project list of its own and no scheduler running.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home"
# shellcheck disable=SC2046
if ! swiftc -target arm64-apple-macos14 -o "$tmp/popup-height" tests/drive/popup-height/main.swift \
    $(find Sources -name '*.swift' ! -name ReSignApp.swift) 2> "$tmp/err"; then
    echo "✗ popup-height: the harness didn't compile. Update tests/drive/popup-height/main.swift to match what changed:"
    grep "error:" "$tmp/err" | sed 's/^/    /' | head -20
    exit 1
fi
CFFIXED_USER_HOME="$tmp/home" "$tmp/popup-height" "$tmp"
