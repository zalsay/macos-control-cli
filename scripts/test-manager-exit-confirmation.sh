#!/bin/bash
# Exercise only the hosted exit dialogs; never start or stop any Safarier services.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
  Sources/Safarier/ManagerGUI/{LiquidGlass,ManagerExitConfirmation}.swift \
  Tests/Fixtures/ManagerExitConfirmation/Main.swift -o "$tmp/exit-confirmation"
"$tmp/exit-confirmation"
