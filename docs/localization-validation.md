# Folivyn: English and Simplified Chinese validation

Folivyn uses English as its development language and includes Simplified Chinese. Menus, toolbar actions, status messages, dialogs, file errors, and plain-text highlighting labels use bundled translations. The interface follows macOS language preferences.

## December review, 2026-12-30

At `7546a5e` each locale has 239 interface strings, 15 file messages and six preview
strings. The property lists have matching keys and no empty translations.
The interface and file-message tests compare format placeholders. The
suite checks singular and plural counts in recovery, CSV, JSON and preview
status, plus localized suggested names for unsaved files.

The ten added keys cover folding commands, per-line descriptions
and hidden-line counts. The View menu offers level and bulk commands. Each visible block
has one accessible button labeled with its action and source line. The
adjacent count is another click target for the same action.

`./scripts/render-examples.sh` drew the welcome, source, table, JSON,
YAML, partial preview and folded Quick Look views in both languages with networking denied.
The Quick Look controller also switched between a 320-point light view
and a 560-point dark view without a change to system settings. The title,
partial warning and footer fit in both languages. The twelve editor and extension images in the
[English](../README.md) and [Simplified Chinese](../README.zh-CN.md)
guides have the same rendered content. Two consecutive runs produced
byte-identical PNGs. Older Python and CSV images differ from this run
in the embedded color profile, with unchanged image data.

`StatusBarAlignmentTests` draws matching labels and measures the center
of the painted text. Before the change, encoding and line endings sat
two points above the buttons. The test now checks a half-point tolerance
at 980 points in light mode with `UTF-8` and at 600 points in dark mode
with `纯文本`. Matching the letters separates layout errors from differences
between Chinese and Latin glyphs. The installed Chinese window also
showed the line, column, LF, UTF-8 and Python controls together.

`EditorThemeTests` checks foreground contrast against source, status
and selected-row backgrounds. On this Mac requesting a high-contrast
appearance by name resolved to the ordinary colors. A test appearance
now supplies the high-contrast matches to the same dynamic providers.
The tests verify at least 4.5 to 1 across the checked text pairs and
a contrast increase for ink, secondary text and separator rules against
the page. Testing the system's Increase Contrast switch on a live desktop
remains separate.

Run `./scripts/verify-local.sh` with Xcode to exercise both language
preferences in separate network-denied Release processes. The tests
verify that the selected language actually reaches the interface. See
[the local build record](native-validation.md) for the results, and
[draft recovery](recovery-validation.md) for restoring a Chinese-session
JSON import in an English session. These checks do not assess every
translation in every window width or with VoiceOver.

## Historical results from 2026-10-26

The following counts and measurements precede the final native-acceptance fixes.
These figures remain unchanged for traceability.

- 27 tests passed: 12 file-handling tests, 6 editing-session tests, 3 input-safety tests, and 6 localization tests.
- The same 27 tests passed with network access denied.
- English and Simplified Chinese resource keys and format placeholders match. Tests cover Unicode filenames, percent signs, file limits, and readable errors.
- The arm64 release app builds and passes `codesign --verify --deep --strict` with a local ad hoc signature.
- The packaged app contains both SwiftPM resource bundles under `Contents/Resources`. Resource loading checks that location before falling back to SwiftPM's development path.
- A separate Foundation executable compiled from the actual localization and file-error sources was placed in a temporary app bundle with copies of the shipped resources. Its SwiftPM development-path fallback was replaced with a fatal error. In network-denied processes, `AppleLanguages` values of `en`, `zh-Hans`, and `fr` resolved to English, Simplified Chinese, and English respectively for both UI and file-error text. No desktop interaction was used for this check.
- The Folivyn release app contains 10 files totaling 270,433 bytes (264.09 KiB). Filesystem allocation reported by `du -sh` is 292 KiB. The earlier 244 KiB result predates localization.

The application now also bundles the MIT license. Its text was checked against the standard GitHub license template, the packaged copy matches the repository file, and the rebuilt app passes strict signature verification. No Swift source changed for this packaging update.

### Original reproduction commands

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  swift test --scratch-path build/TestBuild

sandbox-exec -p '(version 1) (allow default) (deny network*)' \
  env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcrun xctest \
  build/TestBuild/arm64-apple-macosx/debug/FolivynPackageTests.xctest

./scripts/build-app.sh
codesign --verify --deep --strict "build/Folivyn.app"
```

## Native acceptance update: 2026-10-26 to 2026-10-27

This round of local functional acceptance is complete at code revision `3f93066`.
All 28 tests passed normally and with network access denied. The rebuilt arm64
Release app passes strict ad hoc signature verification; its 10 files total
270,785 bytes (264.44 KiB), with 292 KiB disk allocation and a matching bundled
MIT license.

Visible checks include English interaction, Chinese menus/buttons/status in a
network-denied process, real Pinyin input, Unicode byte preservation, and native
file-safety flows. The [native acceptance record](native-validation.md) documents
the observations and final highlighting-status regression check.

Pinyin candidate-window positioning was not visible in app-bound captures.
Automatic external-change notification on activation lacks independent UI
evidence; manual Reload and save conflicts were verified. Precise startup/input
P95, macOS 14 compatibility, Developer ID signing, and notarization remain
unverified. These results do not establish completion of the full V1 roadmap.
