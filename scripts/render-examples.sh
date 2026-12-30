#!/bin/bash
# Draw Folivyn's editor area with synthetic files. No screen capture, changes
# to the system appearance, or writes outside the build output by this script.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
scratch="$PWD/build/RenderChecks"
mkdir -p "$scratch"
output="$(mktemp -d "$scratch/examples.XXXXXX")"
xctest="$(xcrun --find xctest)"
xcrun swift scripts/DrawIcon.swift "$output/Folivyn.iconset"
iconutil -c icns "$output/Folivyn.iconset" -o "$output/Folivyn.icns"
cp "$output/Folivyn.iconset/icon_128x128@2x.png" "$output/folivyn.png"
swift build --build-tests --scratch-path "$scratch" --disable-automatic-resolution -Xswiftc -DFOLIVYN_RENDER_CHECKS
bin="$(swift build --scratch-path "$scratch" --show-bin-path --disable-automatic-resolution)"
export FOLIVYN_SHOT_ICON="$output/Folivyn.icns"
for language in en zh-Hans; do
    export FOLIVYN_SHOT_DIR="$output/$language"
    for example in welcome Weather.py Cities.csv Forecast.json Stations.log; do
        printf 'Rendering %s in %s\n' "$example" "$language"
        log="$output/$language-$example.log"
        if ! FOLIVYN_SHOT_EXAMPLE="$example" /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
            "$xctest" -AppleLanguages "($language)" -XCTest EditorAppTests.WindowRenderChecks/testEditorWindow \
            "$bin/FolivynPackageTests.xctest" 2>&1 | awk '/^Usage: xctest/ {exit} {print}' > "$log" ||
            ! grep -q 'Executed 1 test, with 0 failures' "$log"; then
            grep -m 4 -E 'error:|failed|^Failure:' "$log" >&2 || true
            printf 'Could not render %s. See %s\n' "$example" "$log" >&2
            exit 1
        fi
    done
    for file in welcome weather cities forecast stations; do
        [[ -s "$output/$language/$file.png" ]] || exit 1
    done
done
printf '%s\n' "$output"
