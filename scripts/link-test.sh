#!/bin/bash
# Connecting and changing controllers (Tests/LinkTests/): the real hub and Bluetooth link against fake hardware.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SOURCES=()
for f in Sources/NS2Kit/*.swift; do case "$f" in */HIDLink.swift|*/VendorUSB.swift) ;; *) SOURCES+=("$f");; esac; done
swiftc -swift-version 5 -suppress-warnings -o "$WORK/link-test" "${SOURCES[@]}" Tests/LinkTests/*.swift
"$WORK/link-test"
