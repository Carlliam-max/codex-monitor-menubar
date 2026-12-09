#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p dist
destination="dist/Codex Monitor.app"
if [[ -e "$destination" ]]; then
  echo "Move the existing app out of dist before rebuilding." >&2
  exit 1
fi
stage="$(mktemp -d "dist/.build.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Codex Monitor.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp snapshot.py context_token_inspector.py read_compressed.cjs LICENSE "$app/Contents/Resources/"
xcrun swiftc -swift-version 5 -O -target "$(uname -m)-apple-macosx14.0" \
  Monitor.swift -o "$app/Contents/MacOS/CodexMonitor"
/usr/bin/python3 - "$app/Contents/Info.plist" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "wb") as output:
    plistlib.dump({
        "CFBundleIdentifier": "local.codex-menu.monitor",
        "CFBundleExecutable": "CodexMonitor",
        "CFBundleName": "Codex Monitor",
        "CFBundleDisplayName": "Codex Monitor",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "1",
        "LSMinimumSystemVersion": "14.0",
        "LSUIElement": True,
    }, output)
PY
codesign --force --sign - "$app"
codesign --verify --strict "$app"
mv "$app" "$destination"
