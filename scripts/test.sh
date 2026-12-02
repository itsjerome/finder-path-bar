#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
mkdir -p build/ModuleCache
test_run="$(mktemp -d "$PWD/build/tests.XXXXXX")"
trap 'rm -rf "$test_run"' EXIT

check() {
    local name="$1"
    shift
    /usr/bin/xcrun swiftc -swift-version 5 -module-cache-path "$PWD/build/ModuleCache" \
        "$@" "scripts/check-$name.swift" -o "$test_run/$name"
    "$test_run/$name"
}

check input Sources/FolderInput.swift
check geometry Sources/TargetObserver.swift
check generation Sources/RequestGeneration.swift
check folder-worker Sources/FolderInput.swift Sources/FolderCheck.swift
check selection Sources/FinderBridge.swift
check navigation-timeout Sources/FinderBridge.swift
