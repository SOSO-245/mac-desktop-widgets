#!/bin/bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
folder="$(mktemp -d "${TMPDIR:-/tmp}/nikki-picker.XXXXXX")"
trap 'rm -rf "$folder"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -D UNIFIED_DESK \
    Sources/{Model,Controller,TrafficScope,MonitorCoordinator,SettingsView,SubscriptionRefresh}.swift \
    Hosted/NodePickerWindow.swift Tests/HostedNodePickerTests.swift -o "$folder/PickerTests"
CFFIXED_USER_HOME="$folder" HOME="$folder" "$folder/PickerTests"
