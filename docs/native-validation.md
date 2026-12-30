# Folivyn native acceptance validation

## Local build and tests, 2026-12-30

Application and suite revision `05a714d` on Apple M4, macOS 26.5.1,
Xcode 26.6 and Apple Swift 6.3.3. Reproduce with `./scripts/verify-local.sh`
after closing the generated app. All four processes completed the same XCTest suite with zero failures
and no skipped tests. Opt-in timing diagnostics are run separately.

| Process | XCTest cases | Elapsed suite time |
| --- | ---: | ---: |
| Debug | 491 | 43.3 s |
| Release | 491 | 40.5 s |
| Release, network denied, English | 491 | 40.9 s |
| Release, network denied, Simplified Chinese | 491 | 41.2 s |

The two sandboxed processes selected the requested interface language and
ran the seven preview-controller tests as part of the suite. The controller
uses the same Swift source as the standalone extension. [Finder checks](quick-look-validation.md)
record separate, interactive tests and provider selection. The [performance
report](resource-validation.md) distinguishes offscreen measurements,
actual file changes and idle app samples.

Production targets built with complete concurrency checking and warnings
as errors. A separate Release build in Swift 6 mode with warnings as
errors also passed. The package retains its Swift 5 language setting.
Neither command exercises older SDKs.

The release arm64 bundle contained 51 files, including the nested Quick
Look extension, app icon and Finder artwork, totaling 2,931,168 bytes
(2.80 MiB). Disk allocation was 2,976 KiB. Strict signature checks passed for the
app and extension. The root and bundled MIT licenses matched byte for
byte. The extension had its sandbox and user-selected read-only
entitlements. Both executables linked only to system libraries.

| Local executable | SHA-256 |
| --- | --- |
| Folivyn | `c70a099895e510d902f379896e6c512595a6d7a43fe887aa6900c0ec603d19fa` |
| FolivynPreview | `b68714a11bf1df70ead11e936435aa4e83a8963e9133ac613bba0724870728d5` |

The local signature is ad hoc. Developer ID distribution, notarization,
macOS 14, full VoiceOver workflows, cold storage and end-to-end
key-to-display latency remain unverified. [Native input checks](input-boundaries-validation.md)
include a limited VoiceOver session. The [navigation checks](navigation-validation.md)
cover another session with two file drops after the tab strip changes.
File replacement still has a final filesystem race.
See the [acceptance map](implementation-status.md) for other limits.

## Source folding, 2026-12-30

`SourceFoldMapTests` and `FoldingTextViewTests` exercise JSON, JSONC
and YAML. The editor and preview filter whole paragraphs in TextKit 2.
The original UTF-16 offsets and text storage remain available for saving,
recovery, line numbers and undo. The tests cover editing above a closed
block, undo inside it, line-ending conversion, deleting at both boundaries,
reloading, Find and Go to Line. Saving and recovery checks include CRLF,
combined accents, Chinese and emoji. The [syntax checks](syntax-validation.md)
include the boundary between a YAML script and a sibling setting.

In a network-denied Simplified Chinese window, folding to the second
level in `Harbors.yaml` collapsed `notifications` and `stations`.
Clicking **13 行** and **3 行** restored the two regions. The JSON tab
retained its own folds when moving between files. `⌥⌘[` and
`⌥⌘]` worked on the active source. In English, finding
`humidity` revealed the hidden match on line 14 while the native Find
bar remained open. Another block stayed folded.

In the installed Simplified Chinese build, `Steps.yaml` exposed seven
headers. Folding `env` left `metadata` visible. Collapsing and reopening
the parent kept `env` closed. Finder Space showed the same file with
seven expanded titles. Folding just `env` there left the editor state
independent. This sixth fixture also kept its original checksum.

Early accessibility actions changed the view but reported a failure to
the client. The updated control design exposes the visible native buttons
in line order. In the English installed app and an isolated Chinese build
the YAML example had eleven such buttons. Folding at line 8 left four,
including the command to unfold at line 8. Expanding restored the children.
The [Finder preview](quick-look-validation.md) supplied the same controls.
These were accessibility API checks. A full VoiceOver reading pass remains
open.

A magnified layout could lose a just-clicked header. Arrow and count
hit tests now cover 90%, 100% and 150% zoom. A separate case folds a
4,000-line block near its end. Another folds 800 siblings, scrolls one
page and jumps to line 1,599 with three different endings. Before the
fix a page request could move only 59 of 440 points. Asking TextKit to
lay out a zero-length position at the filtered end restores its estimate.

### Boundary probes

Additional optimized, offscreen checks on this Mac used generated text.
A temporary harness tried 12,000 combinations of punctuation, quoted
text, line breaks, emoji and non-Latin characters in each of the three
languages. It checked parent containment, source offsets, and paragraph
boundaries on the 7,347 inputs with detected blocks. A fold map only
describes display ranges. It cannot certify that an input is valid.

Over 25 runs, median indexing took 3.4 ms for 50,000 lines of YAML
(25,000 two-line records) and 1.9 ms for 50,000 lines of JSON. Adding
one line disabled folding. Separate scanner probes covered the
1,048,576 UTF-16 unit limit and the 128-level JSON nesting limit, with
no index produced at one unit or level over the limit.

The AppKit probe used a 730 × 500 point offscreen window with networking
denied. A fold of all 25,000 YAML siblings took 9.9–11.4 ms across four
calls. Eight 400-point scrolls advanced the clip view by 3,200 points.
The final record was reachable. A single block hiding 49,998 lines took
184.5 ms on the first collapse and 91.8–95.0 ms on the following two.
Very large single blocks can still cause a noticeable pause. These figures
cover the command and layout calls on one machine. They exclude screen
presentation, and the sample sizes are too small for a latency guarantee.

## Installed application, 2026-12-30

The app in `~/Applications` matched the verified bundle byte for byte.
The 78 extension probes resolved to the same installed applications
before and after this update. Folivyn handled 51 with a single installed
bundle URL. The other 27 retained their previous handlers, including
the video types for `.ts` and `.mts`. PlugInKit listed one enabled
Folivyn preview provider.

The graphite F and indigo pencil appear in the editor, the Dock icon and
the [document lineup](images/documents.png). All 32 document declarations
reference packaged icons and use `Alternate` priority. The 29 unique
document icon files occupy 427,725 bytes. Each has 16, 32 and 128 point
representations at both scales. The app icon has ten representations.

For all 51 handled probes, `NSWorkspace` returned the branded artwork at
16, 32 and 48 pixels. A separate 112-pixel comparison initially matched
the bundled render in 40 cases. All 51 matched on the final check.

Finder's list view initially showed Folivyn icons for 14 of 18 samples.
After relaunching Finder, Python and CSV showed the new icons immediately.
JSON and Markdown still showed their previous icons. For each of those
two files, **Get Info → Open with** already listed Folivyn as the default.
Each icon refreshed after closing its Get Info window. All 18 samples then
showed Folivyn icons in list view. The 78 default application checks and
all 18 file hashes were unchanged. We did not clear system caches or
assign custom icons to individual files.

Icon view can still show content thumbnails. In an earlier five-file
check, `Harbors.yaml` showed the branded page and the other four files
showed thumbnails.

### Earlier checks on the same date

Finder Space showed Folivyn's read-only source preview for `Weather.py`
and `Forecast.json`. Opening the Python sample through Finder replaced
the untouched first page. Selecting it again in the English Open Recent
menu reused the existing tab. After a clean quit, the Simplified Chinese
welcome menu opened the same file. The JSON preview's Open with Folivyn
button added a second tab with a parsed tree and source focus. These
checks used synthetic documents and separate recovery directories.
See the [recent file tests](navigation-validation.md#recent-files-in-the-installed-app-december-30)
for the extra restrictions observed under `sandbox-exec`.

### Earlier installed checks

See the [updated Finder check](quick-look-validation.md) for the new
read-only header. At `2716cb3`, with the editor closed, Finder Space on
a Python sample showed its source. The preview's Open with Folivyn
button launched the installed executable. The [reload check](preview-validation.md#keeping-the-caret-on-reload-december-30)
used that process. A Finder double-click reused the same tab without
changing its insertion point. The app exited with a clean document.

## Multiple tabs, 2026-12-30

An offline Simplified Chinese Release run opened two local files named
`settings.toml`, each in a directory named `src`. The tabs and Tabs menu
distinguished `alpha/src` from `beta/src`. Command-1 and Command-2 moved
focus to the corresponding source. Applying a TOML comment marked just
the first tab and menu item. Selecting that menu item returned to the edit.
The Reload prompt identified `alpha/src`. Cancel preserved the edit and
Undo restored the original source. Closing it shortened the remaining tab
to its filename. Both files were unchanged after a clean exit.

`DocumentTabsTests` covers numbering, label collisions, selection state,
shortcut assignments through nine, blocked and stale menu actions,
Save As, and relabeling on close. These tests use session identifiers
and the existing text storage.

## October 2026 baseline


Test dates: 2026-10-26 to 2026-10-27. Final code revision: `3f93066`.

Environment: macOS 26.5.1 (25F80), arm64, Mac16,10, 16 GiB RAM;
Xcode 26.6 (17F113).

## Status

**This round of local functional acceptance is complete** for the current text
editor scope. Visible application checks, fixture-byte comparisons, automated
tests, and the final Release build are recorded below. This does not establish
completion of the full V1 roadmap or the unverified items listed at the end.
The earlier three failed desktop-control connection attempts produced no window
evidence; native observations were made after permissions were restored.

## Automated checks and final build

- All 28 tests passed both normally and in a process tree with network access
  denied: 12 file tests, 6 editor-session tests, 4 input-safety tests, and 6
  localization tests.
- Fixed an out-of-order disk-check result that could incorrectly clear a newer
  external-change warning. Each session now accepts only its latest check;
  saving or reloading invalidates earlier checks. Two deterministic regression
  tests cover reversed completions and unchanged-baseline saves/reloads.
- Input-safety tests exercise actual `NSTextView` text-input client methods:
  Unicode replacement, marked-text updates/commit, and completed highlighting.
  Text bytes, selection, dirty state, and undo/redo are checked. These tests use
  explicit undo groups and do not represent real keyboard input, system undo
  grouping, or a Pinyin candidate window.
- The arm64 Release app builds and passes strict ad hoc signature verification.
  Its 10 files total 270,785 bytes (264.44 KiB); disk allocation is 292 KiB.
  The packaged MIT license is byte-identical to the repository license.
- Reproducible, synthetic fixtures are generated into a unique ignored run
  directory. No user documents are needed or modified by fixture creation.

The earlier `d4121a6` preflight passed 27 tests and measured 270,433 bytes
(264.09 KiB), with the same 292 KiB disk allocation. Those measurements precede
the final highlighting-status fix and are retained here as historical results.

## Observed native checks

These checks used visible application interaction through CUA and, where noted,
byte or hash comparisons of synthetic fixture files.

- **Opening and tabs:** opened CSV, JSON, and Python fixtures together as three
  independent tabs. Reopening the CSV did not add a duplicate tab. Python syntax
  colors were visible in the captured window. `Cmd-Shift-[` / `Cmd-Shift-]`
  switched tabs and retained typing focus. Undo and redo in the JSON tab did not
  affect the Python tab's dirty state.
- **Saving and conflicts:** Save produced the expected bytes. After an external
  write, `Cmd-S` showed a conflict. Choosing Save As from that conflict and then
  cancelling preserved both the local buffer and the external disk version.
  A normal Save As to `saved-as.py` preserved the original file. Selecting an
  already-open `sample.json` as the Save As destination, including confirming
  the system Replace prompt, was rejected by the app; the JSON hash was unchanged.
- **Reload:** clean Reload and dirty Reload's Cancel, Discard, and Save a Copy
  paths were exercised, including cancelling the copy panel. Successful copy
  and reload produced the expected separate bytes in `local-copy.py` and
  `sample.py`. `Cmd-Z` after Reload did not restore the older version.
- **Rejected copy destinations:** Reload refused the source path as its own copy
  destination. Overwriting a hard-linked copy destination was also refused, and
  both links retained their original contents.
- **Copy succeeds, reload fails:** saving the local buffer to `before-invalid.txt`
  succeeded, then reading an invalid UTF-8 source reported an error. The local
  buffer remained dirty with undo available, and the invalid source bytes were
  unchanged. Separately, moving the source away and choosing Discard and Reload
  reported a missing file without clearing the local buffer; `Cmd-Z` could still
  restore its baseline.
- **Quit cancellation:** with two dirty tabs, `Cmd-Q` followed by Don't Save for
  the first tab and Cancel for the second kept both tabs open and dirty. Undo
  remained available in the first tab.
- **Last-tab close:** cancelling the close confirmation and the Save panel
  retained the last dirty tab. A hard-link-induced Save failure also kept the
  window and edits; a later quit still asked for confirmation. Saving a new
  last tab to `last-tab-saved.txt` wrote the expected bytes and exited the app.
- **Real input:** keyboard input of Pinyin `nihao` and `zhongwen` produced
  `你好中文`; Backspace correction and undo/redo worked. Mixed Chinese, Emoji,
  and a decomposed accent saved to `ime.txt` with the expected UTF-8 bytes.
  Captures showed marked-text underlining and committed text. The system Pinyin
  candidate window's position was not visually verified: it could not be
  captured in the app-bound screenshots used for this session.
- **Restricted Chinese-language session:** launched the Release app under
  `sandbox-exec` with `(deny network*)` and `-AppleLanguages '(zh-Hans)'`.
  Chinese menus, buttons, and status text displayed correctly with no obvious
  clipping in the observed windows. This restricted process opened a UTF-16 LE
  file, edited and saved it, saved a copy as `offline-copy.txt`, and reloaded an
  external edit with `Cmd-R`.
- **Encoding and rejected inputs:** in that restricted process, saving the three
  supported BOM variants (UTF-8, UTF-16 LE, and UTF-16 BE) preserved the expected
  BOM, CRLF, Emoji, and combining-character bytes. Opening invalid UTF-8 and a
  file of 10 MiB plus one byte produced Chinese error messages. The existing
  unsaved Untitled buffer remained intact.
- **Selection and scrolling:** in a 300-line `scroll.py`, selected the unique
  line 0200 and scrolled to the bottom. Switching to another tab and back retained
  the selection and the scrollbar value of 1. After shortening the source,
  Reload displayed its new first line and clamped the caret to the new end.
- **Finder entry:** in a new Finder test window, Open With > Folivyn delivered
  `sample.py` to the same network-restricted process and added a tab. The default
  file association was not changed.
- **Large-file boundaries:** the rebuilt app opened `many-lines.py` with 20,001
  lines (140,007 bytes) and showed the Large text status. Replacing it with short
  code cleared that status; `Cmd-Z` restored the long text and status, and
  `Cmd-Shift-Z` restored the short text without the status. The exactly 10 MiB
  `source-10485760.py` opened, allowed editing and undo, and showed plain-text
  fallback. The earlier check rejected 10 MiB plus one byte.
- **Earlier small-file memory observation:** `footprint -p 25625 --noCategories`
  reported a current
  footprint of 38 MB and a peak of 92 MB. This was one process sample with four
  small-file tabs, after opening panels and a system preview. It is not a memory
  benchmark or evidence of a performance target being met.
- **Final large-file memory observation:** in a new process with two tabs
  (`many-lines.py` and the 10 MiB file), after editing and undoing in the large
  file, five `footprint` samples at one-second intervals each reported
  `phys_footprint` of 94,946,288 bytes. The recorded peak was 174,556,144 bytes.
  These samples describe that process and workload; they do not establish P95
  timing or compliance with the roadmap's performance targets.

## Issue fixed during acceptance

The 20,000-line highlighting limit initially triggered plain-text fallback
without the corresponding status message. Revision `3f93066` unifies the
highlighting-limit decision and cached status, including undo/redo updates.
The additional regression test and the rebuilt-window checks described above
passed.

## Reproduce

```sh
python3 scripts/create-validation-fixtures.py
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  swift test --scratch-path build/TestBuild
sandbox-exec -p '(version 1) (allow default) (deny network*)' \
  env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcrun xctest build/TestBuild/arm64-apple-macosx/debug/FolivynPackageTests.xctest
./scripts/build-app.sh
codesign --verify --deep --strict "build/Folivyn.app"
```

## Verification boundaries

| Area | Unverified scope |
| --- | --- |
| Pinyin candidate window | Visually verify candidate positioning with an appropriate capture surface; app-bound screenshots have not established this result. |
| Automatic activation warning | There is no reliable independent native observation that app activation alone displayed the external-change warning. Manual Reload and the save-conflict paths were verified; the stale-check logic has automated coverage. |
| Performance | Precise visible/editable startup and input-latency measurements, including P95, were not performed. The footprint observations are not a performance acceptance result. |
| Supported systems and distribution | macOS 14 compatibility, Intel execution, Developer ID signing, and notarization were not validated. Only the local arm64 build and its ad hoc signature were verified. |

CSV/JSON specialized views, Finder Quick Look, and other remaining V1 features
are outside this round of local functional acceptance.
