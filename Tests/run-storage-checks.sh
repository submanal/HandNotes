#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
testdir="$(mktemp -d)"
trap 'rm -rf "$testdir"' EXIT
swiftc -D STORAGE_TEST -module-cache-path "$testdir/module-cache" \
    Sources/Design.swift Sources/Storage.swift Sources/main.swift Tests/StorageChecks.swift -o "$testdir/check"
"$testdir/check"
