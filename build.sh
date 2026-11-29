#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/FloatPrompter.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
xcrun swiftc -module-cache-path build/ModuleCache -O -target "$(uname -m)-apple-macos15.0" Sources/main.swift -o "$app/Contents/MacOS/FloatPrompter"
codesign --force --sign - "$app"
ditto -c -k --keepParent "$app" build/FloatPrompter-macOS.zip
