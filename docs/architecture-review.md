# Folivyn architecture decision, December 2026

**Keep Swift, AppKit, TextKit 2, and the existing document model. Refactor
the places where file safety, responsiveness or testing suffer.** Revisit
the editor engine if measured typing, layout or input correctness still
fails on ordinary documents after those changes.

## Evidence

The review started at `aafa772`. The app, extension and shared libraries
had 8,061 Swift lines across 33 files. The test suite had 7,603 Swift
lines. Counts describe the review scope, they do not measure quality.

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
- Opening and ordinary saving still do synchronous file work. The original
  save logic mixes user confirmation and destination identity. A raw
  byte comparison alone cannot distinguish a redirected path with
  identical contents. The preview reader and full-document reader also
  have independent path handling.
- The extension is built separately from the SwiftPM test suite. A
  signed bundle and a successful reader test cannot tell which provider
  Finder selected. Keep [native checks](quick-look-validation.md)
  alongside isolated controller tests.

## Changes in order of risk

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
