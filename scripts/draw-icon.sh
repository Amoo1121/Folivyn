#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
work="$(mktemp -d "$(dirname "$1")/drawing.XXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun swiftc -parse-as-library "$root/Sources/EditorApp/FolivynMark.swift" \
    "$root/scripts/DocumentIcon.swift" "$root/scripts/DrawIcon.swift" -o "$work/draw"
"$work/draw" "$@"
