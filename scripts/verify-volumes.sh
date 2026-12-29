#!/bin/bash
# Opt-in. The capacity check and the hard cap apply even if a mount fails.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
scratch="$PWD/build/VolumesCheck"
mkdir -p "$scratch"
flags=(-c release --scratch-path "$scratch" --disable-automatic-resolution -Xswiftc -enable-testing -Xswiftc -DFOLIVYN_VOLUME_CHECKS)
swift build --build-tests "${flags[@]}"
bundle="$(swift build --show-bin-path "${flags[@]}")/FolivynPackageTests.xctest"
xctest="$(xcrun --find xctest)"
work="$(mktemp -d "$scratch/volume.XXXXXXXX")"
image="$work/checks.sparseimage"
export FOLIVYN_TEST_VOLUME="$work/mount"
mounted=0
cleanup() {
    if (( mounted )); then hdiutil detach "$FOLIVYN_TEST_VOLUME" || return 1; fi
    if [[ -d "$FOLIVYN_TEST_VOLUME" ]]; then rmdir "$FOLIVYN_TEST_VOLUME" || return 1; fi
    rm -f "$image"
    rmdir "$work"
}
trap cleanup EXIT
attach_image() {
    mkdir -p "$FOLIVYN_TEST_VOLUME"
    hdiutil attach -nobrowse -owners on -mountpoint "$FOLIVYN_TEST_VOLUME" "$@" "$image"
    mounted=1
    [[ "$(stat -f %d "$FOLIVYN_TEST_VOLUME")" != "$(stat -f %d "$work")" ]]
}
detach_image() {
    hdiutil detach "$FOLIVYN_TEST_VOLUME"
    mounted=0
}
check() {
    "$xctest" -XCTest "EditorAppTests.VolumeChecks/$1" "$bundle" 2>&1 | tee "$scratch/$1-${FOLIVYN_TEST_FULL:-0}.log"
    grep -q 'Executed 1 test, with 0 failures' "$scratch/$1-${FOLIVYN_TEST_FULL:-0}.log"
}

unset FOLIVYN_TEST_FULL
hdiutil create -size 128m -type SPARSE -fs 'Case-sensitive APFS' -volname FolivynChecks "$image"
attach_image
check testDistinctNames
detach_image
attach_image -readonly
check testFailurePreservesEditorAndBytes
detach_image
attach_image
# Allocate only on this freshly created, capacity-limited image. Keep ~3 MiB
# available for directory operations, too little to stage the 8 MiB save.
read -r blocks available < <(df -k "$FOLIVYN_TEST_VOLUME" | awk 'NR==2 {print $2, $4}')
(( blocks <= 131072 && available <= blocks && available > 102400 ))
dd if=/dev/zero of="$FOLIVYN_TEST_VOLUME/occupancy" bs=1m count="$((available / 1024 - 3))"
export FOLIVYN_TEST_FULL=1
check testFailurePreservesEditorAndBytes
echo "Verified distinct filenames, read-only media, insufficient space and retry."
