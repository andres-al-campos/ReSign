#!/bin/bash
# Feature check: a project moved or renamed on disk keeps rebuilding (dev/features/watching.md).
# Compiles ProjectStore with swiftc and runs it on a scratch folder.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -o "$tmp/moved-project" Sources/Models/ManagedProject.swift Sources/Models/GlobalProblem.swift \
    Sources/Utilities/DateHelpers.swift Sources/Services/ProjectDiscovery.swift Sources/Services/ProjectStore.swift \
    tests/drive/moved-project/main.swift
"$tmp/moved-project" "$tmp"
