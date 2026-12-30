#!/bin/zsh
# Checks the macOS app's own code on drawn pictures.
set -euo pipefail
cd "$(dirname "$0")"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
# The app's source without the lines that start it, so the checks can have their own entry point.
sed '/^let app = NSApplication.shared$/,/^app.run()$/d' Sources/main.swift > "$T/App.swift"
swiftc -suppress-warnings -swift-version 5 -parse-as-library "$T/App.swift" Tests/Checks.swift -o "$T/checks"
"$T/checks" "$T"
