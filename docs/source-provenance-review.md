# Source provenance review

## Updated editor and mark, 2026-12-30

At `eca7910` the history had 167 commits and no merges. There were
no submodules. The 189 tracked files included 72 Swift files under
`Sources` and `Extensions`
(13,000 lines including conditional diagnostics), and 64 Swift test
files (13,685 lines). The nine PNGs in `docs/images` were the only
tracked binaries. Two local render runs reproduced the published
icon, source, CSV, JSON and welcome images byte for byte.

The review covered the 57 changed source, test and script files since
`1c9234b`, imports, notices, URL references, application resources and
package metadata. The shared mark uses Core Graphics. No external
implementation or artwork input was identified in these changes.
SwiftPM listed no external dependency or artifact. The manifest and
MIT license were unchanged. [Package checks](native-validation.md)
include the license copy and system-library links in both executables.
These checks cannot rule out similarity to unrelated code or trademarks.

## Editor and artwork review, 2026-12-30

At `cff0814` the repository contained 176 tracked files and 134 commits
with no merges or submodules. The editor, shared modules and extension
had 68 Swift files (12,344 lines, including conditional diagnostics).
There were 58 Swift test files (12,338 lines). These counts exclude the
manifest and scripts. The seven PNGs under `docs/images` are the only
tracked binary files.

The review covered the changes since `420012e`, the tracked file list,
module imports, source notices, URL references, package dependencies
and generated resources. The product uses AppKit, CryptoKit, Darwin,
Foundation, QuickLookUI and the project's own modules. The local icon
generator uses Apple graphics frameworks. No third-party implementation,
grammar, font or media source was identified in these changes.

Regenerating the icon and all six published editor views from `2716cb3`
produced byte-identical PNGs. At `cff0814`, the six editor views
still matched. The new opt-in preview examples use a synthetic Python
file and AppKit, with no screen capture. The [artwork](#december-2026-application-artwork)
and [editor examples](#editor-examples) sections describe the inputs.
These checks establish reproducibility on this Mac. They cannot establish
worldwide originality or exclude similarity to other work.

## Follow-up review, 2026-12-30

At `420012e`, the repository contained 142 tracked files, all text, and
92 commits without merges or submodules. The inventory included 52
production Swift files across the editor, shared modules and extension
(10,045 lines), and 51 test files (10,581 Swift lines). Counts exclude
support scripts and the package manifest. The initial record below
applies only to the much smaller October snapshot.

- Reviewed the file inventory and history, the source changes, external
  source markers, imports, manifest, resource directories, packaging
  scripts and the generated local application. The SwiftPM manifest and
  workspace list no external dependencies, artifacts or prebuilt packages.
- Swift code in the editor and extension imports the project's own targets
  and Apple platform modules. Scanners, text models, test inputs and
  file-handling logic were implemented for this repository. No external
  code, language grammars, themes, media, fonts or binary libraries were
  added. The generated test files stay outside the tracked tree.
- The application and preview executable link to system libraries only.
  Localized string tables, extension metadata and the repository's MIT
  license ship in the [verified bundle](native-validation.md). Standard
  property list declarations name the Apple DTD. Test URL strings such
  as `example.invalid` exercise rejection or tokenization.
- The review found no indication of unattributed third-party implementation
  or media. No external similarity service received the source. These
  checks cannot establish the independent origin of every historical line
  or guarantee worldwide rights clearance. Recheck new contributions and
  third-party material under [the contribution policy](../CONTRIBUTING.md).

## Original review

Date: 2026-10-26

Reviewed revision: `d44b57d8b01d7c3b1866b3ba012ce208ba7c3eef`

### Result

The review found no indication of uncredited third-party implementation code or
third-party media in the reviewed repository or inspected application bundle.
This is a finding within the scope below, not proof that every line is unique or
a guarantee of legal clearance.

### Scope and evidence

Two agents separately performed read-only reviews of the application and its
resources, and of the core implementation and tests. The review also covered
package configuration, the build script, tracked-file inventory, Git history,
documentation references, and the built application's linked libraries.

- The reviewed revision contains 24 tracked files, all text, and four commits.
  Its history has no merge commits or Git submodules.
- `Package.swift` declares no external package dependencies. The inspected
  SwiftPM workspace state also has empty dependency, artifact, and prebuilt
  inventories. No `Package.resolved` file is present.
- No vendored libraries, language grammars, query files, themes, images, icons,
  or fonts were found in the tracked files.
- The inspected `Folivyn.app` contains nine files: its executable, configuration,
  signing metadata, and English and Simplified Chinese localization resources.
  It contains no bundled third-party framework or media assets.
- `otool -L` lists only libraries under `/System/Library/Frameworks` or `/usr/lib`,
  including AppKit, Foundation, CryptoKit, and the system Swift runtime. The
  project uses these platform APIs; it does not claim ownership of them.
- The application uses AppKit/TextKit directly. Its syntax highlighting uses a
  small character scanner. No copied upstream copyright header or identifiable
  external implementation was found in the reviewed source.
- The technical plan cites Apple documentation, standards, and projects such as
  Scintilla, STTextView, CodeEdit, and tree-sitter. These are research references;
  those editor libraries and parsing packages are not integrated in this revision.

### Limits

A small number of exact searches for distinctive source phrases and identifier
combinations did not identify a matching external implementation. Search results
are incomplete: they do not cover all public code, unindexed material, private
code, or code with different wording. No exhaustive similarity scan was performed.

The initial implementation entered Git in one commit. Commit authorship and
timestamps establish repository history, but cannot independently establish the
origin of every line before that commit. Ordinary API usage, language keyword
lists, and common programming patterns are not, by themselves, copying evidence.

This review does not provide a legal opinion, a warranty of originality, or a
patent or trademark clearance. Future contributions and dependency changes need
their own provenance and license review. License and policy documents added after
the reviewed revision are outside this snapshot; a standard license text is not
third-party application implementation code.

## December 2026 application and document artwork

`Sources/EditorApp/FolivynMark.swift` constructs the F from three
pixel-aligned bars and draws an angled pencil using a path and cap.
It joins the cap to the shaft at small sizes. The toolbar and welcome
page use the mark with dynamic colors. `scripts/DrawIcon.swift` adds a
porcelain tile for the Dock. `scripts/DocumentIcon.swift` draws a folded
sheet with the mark, a colored corner and, at larger sizes, a file label.
These shapes were drawn for Folivyn without importing artwork, symbols,
or source from another product.

`scripts/draw-icon.sh` compiles the Swift drawing code locally. Core Text
renders document labels with the system-installed Helvetica Neue Bold.
No font files ship with the app. Standard controls elsewhere use AppKit
at runtime. macOS `iconutil` packages ten application representations and
six per document design. `Resources/Info.plist` maps 32 declarations to
29 document designs. The build checks unpack those assets for inspection.

## Source folding

The changes from `b93fb6d` through `05a714d` add a local UTF-16 scanner
and a TextKit 2 paragraph filter shared with Quick Look. The implementation
uses macOS SDK interfaces for text layout, controls and accessibility.
No parser, grammar, example implementation or third-party package was
imported. Regression inputs were written for this project. Reviewing this
diff and its inputs does not establish worldwide originality or trademark
clearance.

## Editor examples

The README images in `docs/images` are for documentation. The application
icon and document lineup come from the same local drawing code as the app.
Other images show Folivyn's editing area or its Quick Look controller.
The native title bar and desktop are outside the capture.
`scripts/render-examples.sh` runs `WindowRenderChecks` and `PreviewRenderChecks`
with network access denied, using their Python, CSV, JSON and YAML fixtures.
The readings are invented. AppKit supplies standard controls and typography.
No screenshots of third-party apps or personal documents were used.
