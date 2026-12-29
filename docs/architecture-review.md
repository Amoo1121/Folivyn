# Folivyn architecture decision, December 2026

**Keep Swift, AppKit, TextKit 2, and the existing document model. Refactor
the places where file safety, responsiveness or testing suffer.** Revisit
the editor engine if measured typing, layout or input correctness still
fails on ordinary documents after those changes.

## December results through `420012e`

The December review retained the native engine. Open, Reload and Finder
preview now share bounded reads. Each tab has a single editable source.
The package still has zero external dependencies. The [verified local
build](native-validation.md) takes 1.75 MiB including Quick Look. Four
test runs passed with 392 cases each, including two network-denied
Release runs.

| Responsibility | Code | Evidence |
| --- | --- | --- |
| Source, selection, history and dirty state | `EditorSession`, `SavedText` | A 10 MiB clean check fell from 83.6 to 3.3 ms at the median in [30-trial runs](resource-validation.md). An [optimized build test](preview-validation.md) exposed an accidental reference to mutable text. Explicit copying protects the reload confirmation. |
| Tab identity and presentation | `DocumentTabs`, `EditorWindowContent`, `DocumentPresentation` | The same distinct names appear in [tabs, window and menus](navigation-validation.md). The CSV table and JSON tree are projections. Closing a tab cancels work and detaches callbacks. |
| Opening and reloading | `DocumentOpenQueue`, `DocumentReload` | Open reads batches in order on a background worker. Reload checks the document revision and literal text again. A tab switch, edit or input composition can prevent late focus or replacement. [Native reload tests](preview-validation.md) include a changed disk encoding. |
| Saving and export | `DocumentSavePanel`, `DocumentOperations`, `AtomicDocumentWriter` | [Tests](save-destination-validation.md) cover redirected names, concurrent changes, read-only files, metadata and failed writes. Export never adopts a baseline. Imported and recovered copies need a new name. |
| Bounded rendering | `TextLayoutBudget`, `SyntaxHighlighter` | A single enormous paragraph caused rapid memory growth in wrapped layout. [Measurements](resource-validation.md) support horizontal TextKit 1 layout for long editable paragraphs and a bounded preview above the limit. Ordinary text stays on TextKit 2. |
| Finder | `QuickLookController`, `TextPreview`, `RegularFileReader` | [Five controller tests](quick-look-validation.md) cover offline behavior, cancellation and reappearance. Finder Space checks separately establish which provider macOS chose. |

The entry file went from 990 to 714 lines while features were added. The
more important change is that a reload decision, a destination check or a
window refresh can now be tested without starting the application delegate.
The app still owns menus, close and quit decisions, and recovery orchestration.

The save measurement used actual changes and the editor's text storage.
On a local 10 MiB UTF-8 file, calculating the byte count and then
transcoding the same text added two expensive passes. With [bounded
UTF-8 conversion](resource-validation.md#changed-files-and-the-save-panel),
the median Save fell from 58.2 ms to 35.4 and 33.7 ms in separate runs.
No permission, identity, metadata, sync or conflict check was removed.

### Remaining decisions

- Test **ordinary Save** and destination capture on slower storage.
  Both still run synchronously on the main thread. If the UI stalls,
  move file work behind an immutable source and destination snapshot, keep editing
  available, and only mark the saved revision clean. A simultaneous edit,
  cancellation, close or quit must be a tested case before switching.
- Preserve exact content checks and bounded syntax work. Consider incremental
  indexing or an alternative text store only if recorded large-file edits
  or real-world inputs repeatedly miss the interaction budget.
- Validate process startup, visible input latency, accessibility and the
  minimum system on target hardware. Offscreen rendering is useful for
  comparing changes but cannot establish these release gates. See the
  [current acceptance map](implementation-status.md).

## Initial evidence

The review started at `aafa772`. The app, extension and shared libraries
had 8,061 Swift lines across 33 files. The test suite had 7,603 Swift
lines. These counts describe the review scope.

- The package has no external dependencies. File handling, CSV and JSON
  models are independent of AppKit. The main app and Finder extension
  share decoding and syntax code. A local Release build with both
  processes was [about 1.5 MB](resource-validation.md).
- Each editable tab owns one text storage and undo manager. Structured
  views hold disposable projections. [Focused tests and native
  checks](structured-views-validation.md) exercise byte preservation,
  stale edits, input composition and undo across projections. Replacing
  this contract would put those behaviors at risk.
- The 990-line application entry file included a whole document session,
  file decisions, modal dialogs, menu validation, window updates, recovery
  and termination. One change refreshed every tab. An unchanged 10 MiB
  tab took 83.6 ms per dirty query at the median in a Release test.
  [Targeted changes](resource-validation.md#repeatable-appkit-checks)
  reduced this to 3.6 ms without trusting a cached flag on close.
- Opening and ordinary saving did synchronous file work. The original
  save logic mixed user confirmation and destination identity. A raw
  byte comparison alone cannot distinguish a redirected path with
  identical contents. The preview reader and full-document reader also
  had independent path handling.
- The extension was built separately from the SwiftPM test suite. A
  signed bundle and a successful reader test cannot tell which provider
  Finder selected. Keep [native checks](quick-look-validation.md)
  alongside isolated controller tests.

## Original priorities

1. Separate session state and cleanup from the app delegate. Limit
   refresh to the affected tab. Preserve literal equality for unsaved
   changes, including canonically equivalent Unicode text.
2. Separate save panels, file-operation decisions and document mutations.
   A successful Save may change the baseline. A failed Save, export,
   failed reload or discarded late result must leave the working text
   recoverable. Test redirected paths, same-name aliases and metadata.
3. Bound background work and defer expensive snapshots. Keep the editor
   interactive during long I/O. Revalidate tab ownership and revision
   before applying asynchronous results. Measure large inputs and
   pathological shapes separately.
4. Keep scanners small, local and cancellable. Test the extension without
   network access, and repeat real Finder switches for supported types.

Avoid adding a second writable model, an external runtime, or an abstraction
per file type. Introduce a new package boundary only if it isolates a real
dependency or a separately testable contract. The app can adopt more of
the system document infrastructure later if measured file coordination
problems justify the migration.

## When to reconsider

A reproducible loss of marked text, broken undo at the text-system layer,
or a persistent missed [performance budget](validation-roadmap.zh-CN.md)
on ordinary files merits a small alternative-engine experiment using the
same inputs. A wholesale rewrite requires evidence that multiple existing
contracts cannot meet correctness, responsiveness and footprint targets
together. Neither an implementation date nor the size of one source file
supplies that evidence.
