# Find and structured-view validation

## Keeping selections through a refresh, December 30

- A CSV or TSV header change tracks the first visible source record, the
  selected record and column, and the horizontal scroll position. A narrow
  AppKit table test changes the header preference while a parse is pending.
- After a JSON parse, the tree uses the current source selection. A range
  spanning multiple values reveals their smallest enclosing node. A
  selection outside the root clears a stale pointer. The tests cover
  moving the caret during a reparse and selecting across keys.
- `EditorThemeTests` checks selected rows against the actual value and
  placeholder colors. The lowest measured ratios in the selected-row
  palette were 4.83 in light mode and 4.82 in dark mode. These checks
  compare sRGB colors, without measuring antialiased edge pixels.

## Editor window checks, December 30, 2026

The [README examples](../README.md#structured-files) show both views.
Reproduce them with `./scripts/render-examples.sh`. That test draws
the editor area of a real AppKit window to a bitmap from local sample
data. It renders light and dark examples in both languages. The title
bar, desktop and other applications are outside the image.

The following checks used the network-denied Release app with local files.

- An empty CSV opened in Source, ready to type. Switching to Table
  explained how to start a record. The empty JSON showed a neutral prompt.
  Entering Chinese text as part of a JSON object populated a four-value
  tree. Undo returned to the empty prompt.
- In a table with a header, the selection moved to record 2, column 3.
  The editor applied `时区, "UTC+0"`. Show in Source selected the exact
  15-character field `"时区, ""UTC+0"""` at line 2, column 17. Undo
  recovered the original text. An unfinished quoted field offered a
  jump to line 2, column 3. Command-F from Table opened the native
  source find bar with replacement available.
- Searching JSON for `value` returned three results. Return and Shift-Return
  moved the tree selection and the source token together. The displayed
  pointer changed between `/readings/0/value` and `/readings/1/value`.
  A malformed document offered a jump to line 1, column 29.
- An offscreen narrow window with a 15-level object exposed keys crossing
  into the value column. Native indentation could produce a negative
  key width. The revised outline keeps labels and disclosure buttons
  together inside that column. A 32-level test covers both narrow and
  wide panes, collapse, expansion and the complete pointer.
- A separate AppKit responder test starts with focus in the search
  field, uses Show Error, inserts the missing JSON value and returns
  to search. The correction takes focus in the source. Moving between
  search hits keeps the search field active. The original file is
  unchanged.

See also [preview search](preview-validation.md) and the
[Finder checks](quick-look-validation.md).

## Earlier empty-file behavior at `96ed0f1`

On the network-denied Release at `96ed0f1` we opened two zero-byte files
and two incomplete documents together. The CSV warning located an
unclosed quote at row 2, column 3. Show in Source, Command-Right and an
ASCII quote restored two rows and two columns. Undo from the table
restored the warning and the clean state. In JSON, Show Error in Source
placed the caret before the unmatched brace. Repairing the array
restored a five-value tree and Undo restored the parse diagnostic without
writing the file. The empty CSV required switching to Source, and the
empty JSON showed an end-of-input diagnostic.

## November 3, 2026 baseline

### Native Find and Replace

- Replaced all occurrences of `alpha` with `替换 🦊` through the native Find UI.
  One Undo restored the preceding text; Redo reapplied the replacement.
- Saved the result and checked the fixture's UTF-8 bytes against the expected
  content.
- Performed a single replacement in a second tab. The first tab's text remained
  unchanged.
- Used `Cmd-E` with a Chinese selection to populate the native find query.

These checks establish the observed fixture workflows, not every finder option
or large-file latency target.

## Native CSV table and local edits

The `table.csv` fixture opened in table view by default. The window displayed
`00123` with its leading zeros, formula-like content as strings, Chinese text,
and a field containing a quoted LF. It did not execute or coerce cell values.

The following editing sequence was observed:

1. Enabled the first-row header option. It changed the display without making
   the document dirty.
2. Double-clicked the second source record's second column. The cell editor
   sheet contained the complete value `00123`.
3. Entered this replacement value, including the actual newline:

   ```text
   00999, "中文"
   next
   ```

4. Pressed `Cmd-Q` while the sheet held that draft. Quit was refused and the
   entered value remained available.
5. Applied the cell edit. The table updated and the document became dirty.
   With table focus, `Cmd-Z` restored `00123` and cleared dirty state. Redo
   reapplied the cell change, and Save wrote the expected bytes.
6. Used Show in Source. The selection covered exactly the edited field's quoted
   source range, including its CSV escaping.
7. Changed `short` to `short edited` in Source. The first Undo reverted only
   this source edit. The next Undo reverted the earlier cell edit. Redo restored
   the saved cell version; the table and source agreed, dirty state cleared, and
   the document matched the disk version.
8. Double-clicked a missing-field placeholder. It did not open an editor or add
   a field.

The saved fixture was compared byte for byte with the expected result. Other
fields, existing CRLF record separators, and the unrelated quoted LF were
preserved. This is evidence of a local field replacement through the shared
document history, rather than whole-table serialization.

The first native pass also exposed a rendering defect: a quoted newline was
drawn across adjacent fixed-height table rows. The rebuilt Chinese interface showed each value on one line with a visible `↵` marker; the full cell editor retained the original newline.

## Native JSON tree and source navigation

- `tree.json` showed both occurrences of a duplicate key. The large integer
  retained its literal digits, and `1.2300e+04` retained its original numeric
  spelling.
- Copy Pointer was disabled for an ambiguous duplicate-key location, with a
  tooltip explaining the ambiguity.
- Searching for `needle` and choosing Next expanded the path to
  `/nested/items/2`. Search-field focus was retained while the tree navigated to
  the result.
- In Source, changed `true` to `tru`. The tree cleared and reported an error at
  line 5, UTF-16 column 27. The invalid source remained editable. Undo restored
  the valid source, clean state, and the tree.

The first native pass identified an uneven initial source/tree split and
horizontal scrolling during tree-to-source navigation. The rebuilt window showed an equal split. Keyboard tree navigation and source-to-tree selection preserved horizontal scroll at zero. An accessibility row-click can itself scroll a row horizontally; that tool behavior was distinguished from keyboard navigation.

## Automated evidence

At 20:56 on 2026-11-03, the integrated suite passed **91 tests** normally;
the same 91 passed under `(deny network*)` at 20:57. This included nine CSV
controller tests, eight JSON controller tests, three presentation tests, and
14 JSON parser tests. Later line-ruler/file-opening foundation tests and the
new CSV first-responder regression are additional work; counts from these
checkpoints must not be added together.

After the focus correction and committed line/file-opening/language foundations,
a fresh complete run passed **117 tests** at 21:10:44; the same compiled test
bundle passed **117 tests** under denied network access at 21:11:50. These are
the latest complete suite results for this increment. The normal command used
`swift test --scratch-path build/TestBuild`; the offline command used
`sandbox-exec` with `(version 1) (allow default) (deny network*)` to run Xcode's
`usr/bin/xctest` against that built test bundle.

After the CSV controller changes, its focused suite passed **9 tests** on
2026-11-03. It checks:

- header/display-row to source-record mapping and delimiter changes without
  source writes;
- leading zeros, read-only missing fields, and configuration locking while a
  cell draft is pending;
- exact local replacements through a real `NSTextView`, its existing undo
  manager, and one Undo/Redo operation;
- rejection of stale revisions and canonically equivalent but byte-distinct
  Unicode source changes;
- cancellation and late parser results, including a worker deliberately
  returning after cancellation;
- invalid-source recovery, bounded cell rendering, and visible newline markers
  without changing the full cell value or source.

Command used for this focused run:

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  swift test --scratch-path build/CSVUITests --filter CSVTableControllerTests
```

The focused count overlaps the integrated suite. A later first-responder
regression also passed: a newly created CSV table must accept keyboard focus
before its asynchronous first parse completes.

## Rebuilt native and offline checks

A process launched through `sandbox-exec` with `(deny network*)` and
`-AppleLanguages '(zh-Hans)'` successfully opened the CSV/JSON fixtures,
edited a CSV cell to `00007 离线`, applied and saved it, displayed localized
JSON errors, and undid an invalid JSON edit. Exact saved CSV bytes were checked;
JSON disk bytes remained unchanged. The process quit with exit code zero.
This directly covers these workflows, not every finder option or UI state.

| Defect | Correction and observed result |
| --- | --- |
| CSV quoted newlines overflowed rows | Bounded labels display `↵`; full values remain unchanged. Confirmed in the rebuilt Chinese window and focused tests. |
| Uneven JSON split | Initial divider is set after tab layout. Rebuilt window showed 50:50. |
| JSON horizontal jumps | Reveal preserves horizontal offset and skips repeated selection. Keyboard/source navigation retained offset zero. |
| CSV Reload targeted hidden source | Focus now returns to the active presentation. Reload then Down selected the first table row. |
| Save As to CSV lost focus | The table now creates its row-number column before parsing; a columnless native table refused first responder. Save As from `.txt` to `.csv` then Down selected a row. An offscreen AppKit regression verifies this before parse completion. |

Save As from CSV to text and back preserved the full source bytes, including
CRLF, the quoted LF, Chinese, and Emoji. Extension changes rebuilt the available
views without replacing the document's source or undo manager.

## Package checkpoint and limits

The 21:09 local arm64 build occupied **888 KiB** on disk and **847,106 logical
bytes across 21 files**, including the extension and translations. The main
executable SHA-256 was
`fe6ceaa1ba77d5375baec26939c7e1421ef27ef293f48aafcacc01238b0d0bc7`.
Strict nested ad-hoc signature verification passed; the packaged LICENSE
matched the root MIT license. No third-party dependency or asset was added.
This checkpoint also includes the independently committed line-ruler and file
opening foundations, before their main-window integration.

Empty/error and narrow-window states, large-input native cancellation,
CSV/JSON performance targets, minimum macOS compatibility, VoiceOver, and the
remaining [implementation map](implementation-status.md) still need their own
evidence. A local ad-hoc build is not a signed/notarized public release.
