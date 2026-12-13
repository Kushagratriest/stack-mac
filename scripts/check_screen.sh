#!/bin/bash
# Compile the app with only the given Screen_*.swift files real; every other screen uses its placeholder.
# Lets several people build different screens at once without tripping over each other's unfinished files.
# Usage: scripts/check_screen.sh Screen_Todo.swift [Screen_Claude.swift ...]
set -e
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/stack-check.XXXXXX)
cp Sources/*.swift "$tmp/"
cp Sources_placeholders/Screen_*.swift "$tmp/"
for f in "$@"; do cp "Sources/$f" "$tmp/$f"; done
for f in Sources/*.swift; do b=$(basename "$f"); [ -e "Sources_placeholders/$b" ] || cp "$f" "$tmp/$b"; done
swiftc -O "$tmp"/*.swift -o "$tmp/Stack" && echo "OK: compiled ($tmp/Stack)"
