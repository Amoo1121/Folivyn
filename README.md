# Folivyn

Folivyn is a lightweight, native text and code editor for macOS. Open a file, make your changes, and get on with your day.

**English** · [简体中文](README.zh-CN.md)

Folivyn is a personal project that is actively being improved. Feedback, bug reports, and ideas are welcome in [GitHub Issues](https://github.com/Amoo1121/Folivyn/issues).

## Features

- **Multiple tabs.** Keep files open together, with separate undo histories, selections, and scroll positions.
- **Reload from disk.** Pick up changes made by other tools. If you have unsaved edits, cancel, discard them, or save a copy before reloading.
- **Local syntax highlighting.** Read Python, Java, JavaScript, TypeScript, Swift, C/C++, Go, Rust, shell scripts, JSON, JSONC, YAML, TOML, SQL, Markdown, HTML, XML, and CSS with basic syntax colors. Other text formats open normally.
- **Everyday code editing.** Logical line numbers, jump to line, per-tab language selection, multiline indentation, line-comment toggling, current-line shading, and bounded bracket hints.
- **Find and replace.** Use the native find bar for literal search, next/previous matches, and replacement within the current tab.
- **Finder Quick Look.** The bundled extension provides a read-only, syntax-colored source preview. Python, JSON, Swift, Go, and Rust have been verified through Finder's Space key; provider selection for other types depends on macOS and installed apps.
- **CSV and TSV tables.** Read string-valued cells, choose comma or tab delimiters, use an optional display header, and edit one cell through the document's existing undo history.
- **JSON navigation.** Browse a collapsible tree beside the source, search keys and values, and copy unambiguous JSON Pointers. Duplicate keys and original number spellings remain intact.
- **Local draft recovery.** Periodic snapshots of unsaved text can be restored as independent tabs after an interrupted session, without overwriting the original files.
- **Bounded file previews.** Larger files open with an explicit read-only prefix. For binary or invalid text, open with the default application or reveal the file in Finder when Folivyn is already the default.
- **Careful file handling.** Preserve supported encodings, byte-order marks, and line endings. Check for external changes before saving and report conflicts.
- **Fully offline.** Editing and highlighting work without an account, connection, or downloaded language packs. No telemetry or online services.
- **Native and compact.** Built with Swift and AppKit, using macOS system frameworks and no third-party packages.

## Build and run

Requires an Apple Silicon Mac running macOS 14 or later and Xcode with Swift 5.9 or newer. Compatibility testing on macOS 14 is still pending.

```sh
git clone https://github.com/Amoo1121/Folivyn.git
cd Folivyn
./scripts/build-app.sh
open "build/Folivyn.app"
```

The script builds an arm64 release app and signs it locally. It selects `/Applications/Xcode.app` when available; set `DEVELOPER_DIR` to use another Xcode installation. The local build is not notarized by Apple.

## Using the editor

| Action | Shortcut |
| --- | --- |
| New file | `⌘N` |
| Open files | `⌘O` |
| Save | `⌘S` |
| Save as | `⇧⌘S` |
| Reload from disk | `⌘R` |
| Close tab | `⌘W` |
| Find / replace | `⌘F` / `⌥⌘F` |
| Next / previous match | `⌘G` / `⇧⌘G` |
| Find selected text | `⌘E` |
| Previous / next tab | `⇧⌘[` / `⇧⌘]` |
| Select one of the first nine tabs | `⌘1` – `⌘9` |

The Tabs menu lists every open file. Tabs with the same name show the folders that distinguish them. Hover over a file tab to see its full path.

A dot next to a tab's name indicates unsaved changes. The status bar shows its encoding, language, path, and any detected external changes. Local file events update the external-change indicator, including atomic replacements. The app also checks when becoming active and before saving; reloading is manual.

### Languages

English is the default language. Simplified Chinese is included. The interface follows your macOS language preference, with English as the fallback. All translations ship with the app.

### Supported files

- Text files up to **10 MiB**, encoded as UTF-8 (with or without BOM) or UTF-16 LE/BE with BOM.
- For **GBK, GB18030 or UTF-16 LE/BE without a BOM**, choose **File → Import Text with Encoding** and select the known encoding. Check the text in the unsaved UTF-8 copy before saving under a new name. Both the input and UTF-8 copy must fit in 10 MiB. Open, Reload and Quick Look do not guess these encodings.
- Basic syntax highlighting up to **200 KiB**, **20,000 lines**, and **16,000 colored spans**. Above any limit the source stays editable in plain text within the file and paragraph limits. Markup opens as source. The editor never runs scripts or loads linked resources.
- A paragraph over **204,800 UTF-16 units** switches its tab to horizontal scrolling until closed. Over **2,097,152 units**, files open in read-only preview and edits that would create such a paragraph are refused. An older recovery draft above that limit can be exported in full.
- CSV/TSV table views support **5 MiB** of decoded UTF-8 text, **100,000 records**, **256 columns**, and **250,000 fields**. Each cell is text; formulas are not executed and numbers are not inferred. Missing fields must be added in Source.
- JSON trees support **1 MiB** of decoded UTF-8 text, **128 nested containers**, and **100,000 values**. Trees are read-only; edit the source to change JSON. Invalid or over-budget structures keep their source editable. JSONC remains source-only.
- Quick Look reads at most **200 KiB** of encoded text or **2,000 lines**, marks truncated previews, and rejects invalid encoding or binary controls. It never edits or runs the file.

The main window also offers read-only previews bounded to **200 KiB** or **2,000 lines** for larger files. Preview tabs cannot be edited, saved, or saved as; Reload reads a new prefix. Binary or invalid text is shown as unavailable without replacement decoding. Symbolic links are saved through to their targets; files with multiple hard links must be saved to a new location. Saving checks for external changes, but simultaneous writes by other processes can still race the final check and replacement.

### Finder preview

Launch the built app once, then select a supported file in Finder and press Space. The preview header says **Folivyn · Read-only preview** when this extension is active. macOS may select another installed provider; CSV currently opens with Numbers' preview on the tested Mac. Folivyn does not request a default-app change; macOS resolves opening and preview providers from its file types and installed apps. See [Quick Look setup and verification](docs/quick-look-validation.md) for local-build registration, tested types, and limitations.

### Structured files

CSV and TSV open in Table view. Double-click an existing cell to edit its full value, including embedded line breaks, then choose Apply. The display uses `↵` for line breaks; the file keeps its original text. Use Source to edit text directly. Switching views, changing the delimiter, or using the first row as a header never rewrites the file.

JSON opens with Source and Tree side by side. Selecting a node locates its exact source token; selecting source text locates its containing node. Search the tree, then use Previous or Next to navigate results. Duplicate paths disable Copy JSON Pointer because they do not identify one unique value.

### Everyday editing

File > Open Recent reopens successfully read files. Drop local regular files into the window to use the same open path; file URLs are never inserted into source text or a CSV cell draft. A drop accepts at most 32 files.

Use `⌘L` to jump to a logical line; soft wrapping does not add line numbers. The status bar reports existing line endings without converting them. Edit > Convert Line Endings explicitly converts CR/LF/CRLF in the whole document to LF, CRLF, or CR as one undoable edit; it does not save the file. Edit > Language overrides filename detection for the current tab, including an explicit Plain text option. `⌘]` / `⌘[` add / remove four-space indentation, and `⌘/` toggles the language's line comment. JSON and plain text do not guess a comment syntax.

For files already on disk, `⌘S` saves a snapshot in the background.
Continue editing while it writes. Press `⌘S` again to queue the latest
changes. **File → Cancel Save** can stop a pending write until final
replacement. Closing the tab or quitting waits for the result.

Save and Save As panels include an encoding selector for UTF-8, UTF-8 BOM,
and UTF-16 LE/BE BOM. The default preserves the document's encoding. Ordinary
Save keeps that encoding; cancelling a panel changes neither the document nor
the file. Encoding selection does not normalize line endings. If the first
character of your text is U+FEFF, choose a BOM encoding so it remains part
of the text when reopened.

Choose **File → Export a Copy…** to write all the text to a new filename
without changing the current tab, undo history or save status. If an edit or
encoding conversion exceeds the 10 MiB save limit, the same action is
available from the warning. Oversized copies reopen in read-only preview.
An incomplete preview can never be exported as the full document.

For a read-only or protected file, save to a new location. On local APFS,
replacement preserves the tested Finder tags, access permissions and
creation time. See [file safety checks and limitations](docs/save-destination-validation.md).

### Draft recovery

Unsaved text is snapshotted locally after about 750 ms without an edit, with a
5-second maximum batching window while typing. The next launch offers Restore
All, Later, or Discard Recovered Drafts; File > Recover Drafts can reopen the list.
Restored tabs are unsaved copies and always ask for a save location. The original
path and encoding are hints only. Empty edited files are recoverable too.

Snapshots use a private directory under `~/Library/Application Support/Folivyn/Recovery`.
The store is bounded to 32 MiB per snapshot, 256 MiB total, and 128 drafts. Saving,
reloading, or explicitly closing a document clears its recovery copy. Cancelling
a multi-tab quit retains the drafts. Recent keystrokes, unfinished input-method
composition, and unapplied CSV cell drafts may not have reached a snapshot;
recovery is not a substitute for Save or a guarantee against storage failure.

## Development

Run the editor, file-handling and Quick Look tests with Xcode.

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  swift test --scratch-path build/TestBuild --disable-automatic-resolution
```

For the full local check, quit any running copy of `build/Folivyn.app` first. The script rebuilds that bundle. It requires Xcode and `sandbox-exec`.

```sh
./scripts/verify-local.sh
```

This runs Debug and Release, repeats the Release tests with networking denied in English and Simplified Chinese, and checks concurrency warnings, signing, bundled resources, linked libraries and size. Launch the rebuilt app once before testing Space in Finder. The automated tests exercise the preview controller directly. Finder chooses which provider handles each file.

`EditorApp` owns the AppKit interface. `EditorUI` provides shared highlighting and translations. `EditorCore` handles files and text models. `QuickLookController` lets the tests exercise the extension source. See the [architecture review](docs/architecture-review.md) for design decisions and their trade-offs.

See the [native acceptance record](docs/native-validation.md) for tested file-handling and editing flows, offline checks, and verification limits.
The [structured-view validation record](docs/structured-views-validation.md) covers CSV/JSON edits, navigation, and their remaining acceptance work.

## Roadmap

Further language coverage, performance measurements, accessibility, and release validation are in progress. See the [implementation map](docs/implementation-status.md) for the wider scope and remaining validation gates.

## Contributing

Bug reports, focused pull requests, and translation improvements are welcome. Please include your macOS version and steps to reproduce an issue. For file-handling bugs, provide a small, non-sensitive sample and describe the expected encoding and line endings.

See [Contributing](CONTRIBUTING.md) for code and asset provenance requirements.

## License

Folivyn is licensed under the [MIT License](LICENSE). Copyright (c) 2026 Amoo1121.
