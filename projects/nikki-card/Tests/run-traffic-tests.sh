#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_build="$(mktemp -d "${TMPDIR:-/tmp}/flclash-traffic-tests.XXXXXX")"
trap 'rm -rf "$test_build"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library "$project_root/Sources/Model.swift" "$project_root/Sources/TrafficScope.swift" "$project_root/Tests/TrafficScopeTests.swift" -o "$test_build/TrafficScopeTests"
"$test_build/TrafficScopeTests"
xcrun swiftc -swift-version 5 -parse-as-library -D UNIFIED_DESK \
  "$project_root/Sources/Model.swift" "$project_root/Sources/TrafficScope.swift" \
  "$project_root/Tests/DualTrafficTests.swift" -o "$test_build/HostedTrafficTests"
"$test_build/HostedTrafficTests"
