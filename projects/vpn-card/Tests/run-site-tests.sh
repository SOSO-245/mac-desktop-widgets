#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_build="$(mktemp -d "${TMPDIR:-/tmp}/site-card-tests.XXXXXX")"
trap 'rm -rf "$test_build"' EXIT
cp -R "$project_root/Assets/SiteIcons" "$test_build/SiteIcons"
xcrun swiftc -swift-version 5 -parse-as-library \
 "$project_root/Sources/Model.swift" "$project_root/Sources/Backend.swift" \
 "$project_root/Sources/ShadowrocketBackend.swift" "$project_root/Sources/ShadowrocketNodeControl.swift" "$project_root/Sources/ShadowrocketReader.swift" "$project_root/Sources/SiteLatency.swift" \
 "$project_root/Tests/SiteTests.swift" -o "$test_build/SiteTests"
"$test_build/SiteTests"
xcrun swiftc -swift-version 5 -parse-as-library -D UNIFIED_DESK \
  "$project_root/Sources/Model.swift" "$project_root/Sources/Backend.swift" \
  "$project_root/Sources/ShadowrocketBackend.swift" "$project_root/Sources/ShadowrocketNodeControl.swift" "$project_root/Sources/ShadowrocketReader.swift" \
  "$project_root/Sources/SiteLatency.swift" "$project_root/Hosted/NativeProbe.swift" \
  "$project_root/Tests/SiteTests.swift" -o "$test_build/NativeTests"
"$test_build/NativeTests"
