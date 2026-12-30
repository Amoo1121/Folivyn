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
./scripts/draw-icon.sh "$output/Folivyn.iconset" --examples
[[ -s "$output/documents.png" ]]
iconutil -c icns "$output/Folivyn.iconset" -o "$output/Folivyn.icns"
cp "$output/Folivyn.iconset/icon_128x128@2x.png" "$output/folivyn.png"
swift build --build-tests --scratch-path "$scratch" --disable-automatic-resolution -Xswiftc -DFOLIVYN_RENDER_CHECKS
bin="$(swift build --scratch-path "$scratch" --show-bin-path --disable-automatic-resolution)"
render() {
    local example="$1" test="$2" log="$output/$language-$1.log"
    printf 'Rendering %s in %s\n' "$example" "$language"
    if ! FOLIVYN_SHOT_EXAMPLE="$example" FOLIVYN_TEST_LANGUAGE="$language" \
        /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
        "$xctest" -AppleLanguages "($language)" -XCTest "$test" \
        "$bin/FolivynPackageTests.xctest" 2>&1 | awk '/^Usage: xctest/ {exit} {print}' > "$log" ||
        ! grep -q 'Executed 1 test, with 0 failures' "$log"; then
        grep -m 4 -E 'error:|failed|^Failure:' "$log" >&2 || true
        printf 'Could not render %s. See %s\n' "$example" "$log" >&2
        exit 1
    fi
}
for language in en zh-Hans; do
    export FOLIVYN_SHOT_DIR="$output/$language"
    for example in welcome Weather.py Cities.csv Forecast.json Harbors.yaml Stations.log; do
        render "$example" EditorAppTests.WindowRenderChecks/testEditorWindow
    done
    render QuickLook QuickLookControllerTests.PreviewRenderChecks/testPreviewWindow
    for file in welcome welcome-compact weather weather-compact cities forecast harbors stations \
                quick-look-light quick-look-dark quick-look-folded; do
        [[ -s "$output/$language/$file.png" ]] || exit 1
    done
done
printf '%s\n' "$output"
