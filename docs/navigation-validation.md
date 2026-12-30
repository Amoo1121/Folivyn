# Daily navigation and opening validation

Dates: 2026-11-03 and 2026-11-04. Environment: Apple Silicon, macOS 26.5.1, Xcode 26.6.
Status: integrated with the scoped evidence below; complete V1 acceptance remains open.

## Line numbers during typing, December 30

A native key trial on a file with exactly 10 MiB of ASCII input lost
the line index after one additional character. Navigation now has
headroom up to 12 Mi UTF-16 units, with the original one-million-line
ceiling. The independent file write and command size limits still apply.

For documents up to 150,000 lines the gutter can now handle small
line splits and joins as well as typing within a line. It rechecks
line boundaries and coalesces related edits in an undo group. If the
reported edit covers too much text or the line endings are ambiguous,
the index falls back to a full scan. Synchronous rescans are limited
to 32,768 UTF-16 units. Larger scans retain debounce, cancellation and
revision checks. The bracket indicator avoids requesting a source
snapshot when neither adjacent character is a bracket.

Tests compare incremental results to full scans at every range of small
mixed-ending examples. A 10 MiB AppKit test checks immediate offsets,
a subsequent new line, and refusal to overwrite the original after growth.

## Recent files in the installed app, December 30

The first page and File menu use the same macOS recent document list.
With `836c67d` launched normally, an open from Finder appeared in English.
Choosing it again left one tab. After quitting and changing the launch
language to Simplified Chinese, the first page opened the same Python
file. The menu reflects a fresh system snapshot when requested.

With `sandbox-exec` denying all networking, existing recent entries
still opened, including a JSON document with its tree. The menu did
not acquire a newly opened CSV. Opening that CSV in a normal launch
added it. A second comparison used one Markdown file. It stayed
absent with IP traffic denied and with an allow-default sandbox.
Launching the executable directly without `sandbox-exec` added it.
The control reproduced the difference without any network deny rule.
The automated tests use an injected history to exercise registration,
deduplication, system limits and clearing. No test cleared the real
history. The application stores no second list of file paths.

## Moving tabs and reading text, December 30

A network-denied application window opened Markdown, CSV, JSON and
Python documents. Moving a tab preserved the selected document and
its text responder. Edits stayed on the original document and Undo
removed them. The menu and number shortcuts followed the new order.
Dropping the local tab token on the editor left the source unchanged.
An initial drag from an inactive window required activation in one
session. Subsequent foreground drags succeeded. The context menu
acted on a background file without changing the active one. Copy actions
used a private pasteboard in the automated tests.

Changing a background file on disk displayed a warning triangle.
Adding a local edit displayed a separate dot. Undo cleared the dot
while the triangle remained until a manual reload. At 600 points the
four example names fit by reclaiming padding around their labels.
The overflow list stays available when the reduced padding is insufficient.

In the editor, Command-plus, Command-equals, Command-minus and
Command-0 changed or reset the active text scale. The CSV table had
no active zoom commands. Switching between its source and table
preserved the source scale. The diagnostic drag check opened one
Python file, then a CSV and JSON together, and verified all three
file hashes after an additional tab reorder.

`EditorTextZoomTests` renders the actual window content offscreen.
Cases include a wrapped paragraph, a horizontal line beyond the
wrap limit, a 96,000-line document returning to a resized window,
read-only text, a CSV source and a JSON split. The tests check line
and character positions, text container width, attributes, selection,
undo and marked input. The reading position follows visible text.
A changed selection or revision invalidates a saved position.

## Window state, December 30

A network-denied Release restored one generated JSON draft as the sole
tab. It showed a singular recovery message, a one-member object and two
values. Source and Tree retained the Chinese text, emoji, CRLF and edited
state. Reload was disabled for this independent draft.

Opening two settings.toml files added alpha/src and beta/src to both
the tab labels and the native window title. Command-2 selected alpha,
including its source, path and enabled Reload button. After reloading
and closing alpha, beta used the short title again. Only the draft
required a quit decision. All three original files retained their bytes
and no draft remained after explicitly declining to save the test copy.

Window tests cover a 600-point-wide content view, control characters in
names, read-only and editable actions, recovery warnings and receiving
a second matching name while the active tab has unsaved edits.

## Queued opens, December 30

Finder, Open, Recent and file drops feed one ordered queue. File resolution,
reading, decoding and layout classification run off the main actor. Only one
open result awaits presentation. The window checks for a live tab before
and after reading. A changed selection, input, tab switch or sheet can
prevent a late read from taking focus. Only the untouched launch tab is
eligible for automatic removal. Other blank tabs keep their undo history.
Per-batch replies distinguish success, failure and cancellation.

Seven tests use a controlled slow read and synthetic files. They exercise
alias reuse, order, the main thread remaining free, reselecting the initial
tab, typing and undo, marked text, Save As racing a read, waiting for a
sheet, mixed success and failure, cancellation and an uncooperative reader.
The complete test run passed 336 tests. In a network-denied Release build,
Open selected CSV, JSON and Python together in that order. The third tab
took focus. Reopening a dirty Python file from the JSON tab reused the
dirty tab. Undo restored its original source. Cycling forward wrapped to
the three-row table. The application quit normally. A system input-method
wake-up diagnostic appeared once in the log without an observed edit failure.

Local paths are validated before standardization. Tests reject authorities
other than localhost, credentials, queries, fragments, encoded slashes
and encoded NULs. A filename with literal percent sequences, CJK text,
emoji and punctuation still opens and saves. Files on mounted network
volumes can still block a kernel operation. This experiment does not
measure their latency or change their availability.

## Observed native behavior in November

- JSON displayed logical line numbers 1–7 in its source pane. Cmd-L opened a
  localized-ready native dialog; choosing line 5 placed the caret before that
  line without changing text or dirty state. Its status reported UTF-8, JSON,
  and LF.
- Open Recent showed exactly one submenu, listed the successfully opened
  synthetic fixture, and reopened it by focusing the existing tab.
- A new unnamed document containing Python could be switched to Python through
  Edit > Language. Its source received keyword/string colors; the JSON tab
  retained JSON after switching tabs. Language selection did not rename files.
- Native testing found blank gutter labels after opening JSON and then creating
  a text tab, plus a divider extending into the toolbar/status area. The ruler
  now explicitly clips drawing to its bounds (macOS 14 changed the default).
  Repeating this sequence on November 4 displayed lines 1–3 correctly, with
  the divider confined to the gutter. A full-content bitmap regression checks
  real glyph pixels and the region above the ruler, not just calculated labels.
- Cmd-] indented two Python lines by four spaces, preserving Chinese and Emoji.
  Cmd-/ added a line comment after indentation. One Cmd-Z undid comments;
  the next Cmd-Z restored the original unindented source.

## Automated foundations

- TextLineIndex: seven cases for Unicode/CRLF/mixed endings, EOF, budgets and
  cancellation; LineNumberRuler: six passing viewport/bounds/stale-result
  and full-content plain-tab rendering cases.
- EditorNavigationTests: two passing integration tests for revision-checked
  jumps, invalid lines, shared undo, independent language choices and marked
  text protection.
- FileOpenSupportTests: nine passing cases for local regular-file URL
  validation, count limits, canonical deduplication, modal rejection, native
  text drag types, history and file payload refusal in a cell editor. Ordinary
  text paste remains available.
- SyntaxLanguageTests: four passing cases for manual/automatic language
  selection, clearing colors, stale requests, unchanged source/undo and limits.

- EditorTextCommandTests: seven passing tests, also repeated under denied
  network access. They verify mixed-ending source and shared native undo, plus
  controlled late worker results after selection/revision/IME/host eligibility
  changes or starting a CSV cell draft. No late result may overwrite that work.

The file-drop routing is connected to the main window, source text view and
CSV cell editor. Actual cross-window Finder dragging is not yet recorded here;
a synthetic pasteboard test is not a claim that this native gesture passed.
Recent history uses NSDocumentController's public API. The test did not clear
any existing system recent list or change file associations.

Package checkpoint before gutter repair: 952 KiB including the extension.
Final whole-suite, translated native workflow and package evidence are recorded
at the end of this document when measured.

## Final integration checkpoint — 2026-11-04

At 19:16:05 the complete worktree suite passed **168 tests**. The same compiled
bundle passed **168 tests** through `sandbox-exec` with `(deny network*)` at
19:16:59. This checkpoint includes independent recovery/bracket foundations
being developed in parallel; it does not mean their user-facing integration is
complete. Later commits must record their own results.

A separately launched network-denied app with `-AppleLanguages '(zh-Hans)'`
showed translated menus, line-range dialog, and CRLF status. It completed a line
jump, manual Python selection, multiline indentation/comment toggling and Save.
The saved synthetic file was checked against exact expected UTF-8 bytes,
including CRLF, Chinese and Emoji. No network/account/download prompt appeared.

The measured local arm64 package contains **1,195,926 logical bytes** and
occupies **1,224 KiB**. Main executable SHA-256:
`60833e7b45d8e2401549a2f500440b50075a31563785af9afdd957b3d7a51760`.
Strict nested ad-hoc signature verification passed and the packaged MIT license
matched the repository. This size includes the parallel foundations; it is not
a notarized distribution artifact or a performance result.
