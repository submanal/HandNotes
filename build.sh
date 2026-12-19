#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/HandNotes.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/module-cache
cat Sources/Design.swift Scripts/GenerateIcon.swift > build/generate-icon.swift
swift -module-cache-path build/module-cache build/generate-icon.swift "$app/Contents/Resources/HandNotes.icns"
swiftc -O -module-cache-path build/module-cache Sources/Design.swift Sources/Storage.swift Sources/main.swift -o "$app/Contents/MacOS/HandNotes"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
