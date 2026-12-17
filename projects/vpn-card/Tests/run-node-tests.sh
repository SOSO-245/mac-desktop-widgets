#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_build="$(mktemp -d "${TMPDIR:-/tmp}/flclash-node-tests.XXXXXX")"
trap 'rm -rf "$test_build"' EXIT
run_fixture() {
  xcrun swiftc "$@" -swift-version 5 -parse-as-library \
    "$project_root/Sources/Model.swift" "$project_root/Sources/Backend.swift" \
    "$project_root/Sources/NodeControl.swift" "$project_root/Tests/NodeControlTests.swift" \
  -o "$test_build/NodeControlTests"
  CFFIXED_USER_HOME="$test_build" HOME="$test_build" "$test_build/NodeControlTests"
}
run_fixture
run_fixture -D UNIFIED_DESK
