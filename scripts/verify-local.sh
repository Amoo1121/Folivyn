#!/bin/bash
# Local checks only. No installation, provider selection or association changes.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

fail() { printf 'Verification failed — %s\n' "$*" >&2; exit 1; }
[[ -x /usr/bin/sandbox-exec ]] || fail "sandbox-exec is required for the offline runs"
xctest="$(xcrun --find xctest)"
scratch="$PWD/build/LocalChecks"
mkdir -p "$scratch"
chmod 700 "$scratch"
unset suite_count
swift --version
swift package dump-package --disable-automatic-resolution > "$scratch/manifest.json"
[[ "$(plutil -extract dependencies raw "$scratch/manifest.json")" == 0 ]] || fail "unexpected package dependencies"

# Run both configurations. Optimized Swift/Objective-C bridging has previously
# exposed a reload race that was invisible in the Debug tests.
run_suite() {
    local name="$1" log count
    shift
    log="$scratch/$name.log"
    printf 'Running %s\n' "$name"
    # The XCTest usage page can dump the environment on an argument error.
    # Keep it out of both the saved report and the terminal.
    if ! "$@" 2>&1 | awk '/^Usage: xctest/ {usage=1} !usage || /^Failure:/ {print}' > "$log"; then
        grep -m 12 -E 'error:|failed \(|^Failure:' "$log" >&2 || true
        fail "$name. See $log"
    fi
    count="$(awk '/^Test Suite .*All tests.* passed/ {all=1; next}
                  all && /Executed [0-9]+ tests?, with 0 failures/ {n=$2; all=0}
                  END {print n+0}' "$log")"
    [[ "$count" -gt 0 ]] || fail "no complete successful XCTest run in $log"
    if [[ -z "${suite_count:-}" ]]; then suite_count="$count"; fi
    [[ "$count" == "$suite_count" ]] || fail "different test counts in $name and Debug"
    printf '%s passed (%s tests)\n' "$name" "$count"
}
for mode in debug release; do
    run_suite "$mode" swift test -c "$mode" --scratch-path "$scratch" --disable-automatic-resolution
done
release_bin="$(swift build -c release --scratch-path "$scratch" --show-bin-path --disable-automatic-resolution)"
for language in en zh-Hans; do
    run_suite "offline-$language" env FOLIVYN_TEST_LANGUAGE="$language" \
        /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
        "$xctest" -AppleLanguages "($language)" -XCTest All "$release_bin/FolivynPackageTests.xctest"
done

swift build -c release --scratch-path "$scratch" --disable-automatic-resolution \
    -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors
./scripts/build-app.sh
app=build/Folivyn.app
preview="$app/Contents/PlugIns/FolivynPreview.appex"
codesign --verify --deep --strict "$app"
cmp LICENSE "$app/Contents/Resources/LICENSE"
icon="$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist")"
[[ "$icon" == Folivyn.icns && -s "$app/Contents/Resources/$icon" ]] || fail "missing application icon"
icon_preview="$(mktemp -d "$scratch/icon.XXXXXX")"
iconutil -c iconset "$app/Contents/Resources/$icon" -o "$icon_preview/Folivyn.iconset"
for points in 16 32 128 256 512; do
    for suffix in "" "@2x"; do
        [[ -s "$icon_preview/Folivyn.iconset/icon_${points}x${points}${suffix}.png" ]] \
            || fail "missing icon representation $points $suffix"
    done
done
document_count="$(plutil -extract CFBundleDocumentTypes raw "$app/Contents/Info.plist")"
(( document_count > 0 )) || fail "missing file type declarations"
for ((i = 0; i < document_count; i++)); do
    entry="CFBundleDocumentTypes.$i"
    artwork="$(plutil -extract "$entry.CFBundleTypeIconFile" raw "$app/Contents/Info.plist")"
    [[ "$artwork" =~ ^Folivyn-[A-Z]+\.icns$ && -s "$app/Contents/Resources/$artwork" ]] \
        || fail "missing file icon $artwork"
    [[ "$(plutil -extract "$entry.LSHandlerRank" raw "$app/Contents/Info.plist")" == Alternate ]] \
        || fail "unexpected file handler priority"
    folder="$icon_preview/${artwork%.icns}.iconset"
    if [[ ! -d "$folder" ]]; then
        iconutil -c iconset "$app/Contents/Resources/$artwork" -o "$folder"
        for points in 16 32 128; do
            for suffix in "" "@2x"; do
                [[ -s "$folder/icon_${points}x${points}${suffix}.png" ]] \
                    || fail "missing representation $artwork $points $suffix"
            done
        done
    fi
done
printf 'Verified %s document type declarations and their icons\n' "$document_count"
rm -rf "$icon_preview"
[[ "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$preview/Contents/Info.plist")" == com.apple.quicklook.preview ]] \
    || fail "missing Quick Look entry point"
codesign --display --entitlements - --xml "$preview" > "$scratch/preview-entitlements.plist"
for key in com.apple.security.app-sandbox com.apple.security.files.user-selected.read-only; do
    [[ "$(/usr/libexec/PlistBuddy -c "Print :$key" "$scratch/preview-entitlements.plist")" == true ]] \
        || fail "missing preview entitlement $key"
done

for root in "$app" "$preview"; do
    plist="$root/Contents/Info.plist"
    binary="$root/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$plist")"
    [[ "$(lipo -archs "$binary")" == arm64 ]] || fail "wrong architecture for $binary"
    otool -L "$binary" | awk 'NR>1 && $1 !~ /^\/(System\/Library|usr\/lib)\// { print $1; failed=1 } END { exit failed }' \
        || fail "unexpected linked library in $binary"
    for module in EditorCore EditorUI; do
        resources="$root/Contents/Resources/Folivyn_$module.bundle"
        for locale in en zh-hans; do
            plutil -lint -s "$resources/$locale.lproj/Localizable.strings"
        done
    done
done
for locale in en zh-Hans; do
    plutil -lint -s "$preview/Contents/Resources/$locale.lproj/Localizable.strings"
done

bytes="$(find "$app" -type f -exec stat -f '%z' {} + | awk '{n += $1} END {print n}')"
blocks="$(du -sk "$app" | awk '{print $1}')"
printf 'Folivyn.app including Quick Look — %s bytes, %s KiB allocated\n' "$bytes" "$blocks"
(( bytes <= 15 * 1024 * 1024 && blocks <= 15 * 1024 )) || fail "15 MiB app budget exceeded"
printf 'Local checks passed. Logs are in %s\n' "$scratch"
