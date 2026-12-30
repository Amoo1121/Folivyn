<img src="docs/images/folivyn.png" alt="" width="80">

# Folivyn

**English** · [简体中文](README.zh-CN.md)

Folivyn is a lightweight, native code and text editor for macOS. Open a script from Finder, correct a cell in a CSV, or trace a JSON value back to its source. Everything works offline.

![Python source with syntax colors, four file tabs and the current line highlighted](docs/images/code.png)

Folivyn is a personal open-source project under active development. [Report a bug or suggest an improvement](https://github.com/Amoo1121/Folivyn/issues).

## Features

- **Multiple tabs.** Drag tabs to reorder them. Each file keeps its own undo history, selection, reading position and text size.
- **Reload from disk.** Pick up changes made by other tools. Folivyn keeps your selection on the same lines when possible. If you have unsaved edits, cancel, discard them, or save a copy before reloading.
- **Local syntax highlighting.** Read Python, Java, JavaScript, TypeScript, Swift, C/C++, Go, Rust, shell scripts, JSON, JSONC, YAML, TOML, SQL, Markdown, HTML, XML, and CSS with basic syntax colors. Other text formats open normally.
- **Everyday code editing.** Logical line numbers, jump to line, per-tab language selection, multiline indentation, line-comment toggling, current-line shading, and bounded bracket hints.
- **Find and replace.** Use the native find bar for literal search, next/previous matches, and replacement within the current tab.
- **Source folding.** Collapse multiline blocks in JSON, JSONC and YAML. Indent guides trace each level and highlight the block at the caret.
- **Finder Quick Look.** The bundled extension provides a read-only, syntax-colored source preview. Finder Space has been tested with Python, JSON, YAML, Swift, Go and Rust. macOS chooses the provider.
- **CSV and TSV tables.** Read fields as text and edit cells with the same Undo history as the source. Switch delimiters and toggle a display header without changing the file.
- **JSON navigation.** Browse a collapsible tree beside the source, search keys and values, and copy unambiguous JSON Pointers. Duplicate keys and original number spellings remain intact.
- **Local draft recovery.** Periodic snapshots of unsaved text can be restored as independent tabs after an interrupted session, without overwriting the original files.
- **Bounded file previews.** Search the start of a large log in a clearly marked read-only preview. For binary or invalid text, open with the default application or reveal the file in Finder when Folivyn is already the default.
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

### Open files from Finder

For daily use, copy `build/Folivyn.app` to `~/Applications` and open it there once. To make it your editor for a file type, select a sample in Finder, press `⌘I`, choose **Open with → Folivyn**, then **Change All**. Check the file kind first. For example, macOS may treat `.ts` as video even when the file contains TypeScript. You can always open an individual file from Folivyn with `⌘O`.

![Folivyn and its Python, Swift, JSON, YAML, CSV, Markdown and plain text document icons](docs/images/documents.png)

Document icons use a colored corner and a format label. Small sizes keep just the corner and the F with its pencil. Finder may show a thumbnail, a system icon or a cached icon instead. Folivyn never writes icons into your files.

## Using the editor

Start typing on the [first page](docs/images/welcome.png), drop files into the window, or choose **Open Recent**. The first file replaces the untouched blank tab.

| Action | Shortcut |
| --- | --- |
| New file | `⌘N` |
| Open files | `⌘O` |
| Save | `⌘S` |
| Save as | `⇧⌘S` |
| Reload from disk | `⌘R` |
| Close tab | `⌘W` |
| Zoom text in / out | `⌘+` or `⌘=` / `⌘-` |
| Reset text size | `⌘0` |
| Go to line | `⌘L` |
| Fold / unfold current block | `⌥⌘[` / `⌥⌘]` |
| Find / replace | `⌘F` / `⌥⌘F` |
| Next / previous match | `⌘G` / `⇧⌘G` |
| Find selected text | `⌘E` |
| Previous / next tab | `⇧⌘[` / `⇧⌘]` |
| Select one of the first nine tabs | `⌘1` – `⌘9` |

**Tabs.** Drag a tab or use **Tabs → Move Tab Left** or **Move Tab Right**. The menu lists every file. Matching filenames show their distinguishing folders. Right-click a file tab to reveal it in Finder, copy its full path or filename, or close it.

**Changes.** A dot marks unsaved edits. A warning triangle means the file changed on disk, even in a background tab. Both can appear at the same time. Folivyn checks local file events, checks again on activation and before saving, and waits for you to reload.

**Text size.** The View menu scales the current tab’s source or read-only preview from 80% to 200%. The CSV grid and JSON tree keep their original size. Zoom lasts until you close the tab.

Click the path in the status bar to reveal the file in Finder, the line and column to jump to another line, or the language to change syntax highlighting. Columns and selections count characters. If the text from the line start through the end of the selection exceeds 4,096 UTF-16 units, the bar switches to UTF-16 counts and labels them.

### Languages

English is the default language. Simplified Chinese is included. The interface follows your macOS language preference, with English as the fallback. All translations ship with the app.

### Supported files

- Text files up to **10 MiB**, encoded as UTF-8 (with or without BOM) or UTF-16 LE/BE with BOM.
- For **GBK, GB18030 or UTF-16 LE/BE without a BOM**, choose **File → Import Text with Encoding** and select the known encoding. Check the text in the unsaved UTF-8 copy before saving under a new name. Both the input and UTF-8 copy must fit in 10 MiB. Open, Reload and Quick Look do not guess these encodings.
- Basic syntax highlighting up to **200 KiB**, **20,000 lines**, and **16,000 colored spans**. Above any limit the source stays editable in plain text within the file and paragraph limits. Markup opens as source. The editor never runs scripts or loads linked resources.
- A paragraph over **204,800 UTF-16 units** switches its tab to horizontal scrolling until closed. Over **2,097,152 units**, files open in read-only preview and edits that would create such a paragraph are refused. An older recovery draft above that limit can be exported in full.
- CSV/TSV table views support **5 MiB** of decoded UTF-8 text, **100,000 records**, **256 columns**, and **250,000 fields**. Each cell is text; formulas are not executed and numbers are not inferred. Missing fields must be added in Source.
- JSON trees support **1 MiB** of decoded UTF-8 text, **128 nested containers**, and **100,000 values**. Trees are read-only; edit the source to change JSON. Invalid or over-budget structures keep their source editable. JSONC remains source-only.
- Source folding handles up to **1,048,576 UTF-16 units**, **50,000 lines** and **128 levels**. Larger files still show the source. YAML folding follows common indentation patterns and does not validate the document.
- Quick Look reads at most **200 KiB** of encoded text or **2,000 lines**, marks truncated previews, and rejects invalid encoding or binary controls. It never edits or runs the file.

The main window also offers read-only previews bounded to **200 KiB** or **2,000 lines** for larger files. Use `⌘F` to search only the displayed text. Reload reads a fresh preview. Editing, replacement and saving are disabled. Binary or invalid text is shown as unavailable without replacement decoding. Symbolic links are saved through to their targets; files with multiple hard links must be saved to a new location. Saving checks for external changes, but simultaneous writes by other processes can still race the final check and replacement.

### Finder preview

Launch the built app once. In Finder, select a file and press Space. The **Folivyn · Read-only preview** header identifies this extension. **Partial preview** means you are seeing only the beginning of the file. The footer shows the encoding and the limit of 200 KiB or 2,000 lines.

When Finder uses Folivyn for JSON or YAML, the preview starts fully expanded. Click a chevron to collapse a block. Click the chevron or the hidden line count to expand it. Reopening the file starts a fresh preview.

<img src="docs/images/quick-look.png" width="490" alt="Read-only YAML in Quick Look with notifications folded and sensor values visible">

macOS chooses the preview provider separately from the default editor. For example, Finder displayed a system table for CSV even when double-clicking the file opened Folivyn. The app never changes your defaults. See [Quick Look setup and verification](docs/quick-look-validation.md) for registration and tested file types.

### Structured files

#### Folding JSON, JSONC and YAML

Click a chevron beside a line number to collapse a block. Here `notifications` hides three lines, and the stronger guide marks the current `humidity` block. Click **3 lines** to reopen it. For an overview, choose **View → Fold to Level 1** or **Fold to Level 2**. You can also fold or unfold all blocks.

![YAML with the notifications block folded and the active humidity sensor highlighted](docs/images/yaml.png)

Line numbers stay tied to the source. Find, Go to Line and navigation from the JSON tree reveal hidden matches. Saving keeps all the text. Reloading clears the folds.

#### CSV and TSV

Nonempty files open as tables. Use the arrow keys to select an existing cell and press `Return`, or double-click it. Edit the full value, including embedded line breaks, then press `⌘Return` to apply. The table shows embedded line breaks as `↵`. Changing the delimiter or using the first row as a header only affects the view.

![A CSV with the header row enabled and a temperature cell selected](docs/images/csv.png)

Empty files open in Source so you can start typing. Choose **Show in Source** to locate a cell in the original text. `⌘F` also switches to Source.

#### JSON

Drag the divider to give the source or tree more room. Select a tree node to locate its exact token or select source text to reveal its containing node. Search keys and values, then press `Return` or `⇧Return` to step through matches. **Copy JSON Pointer** is disabled for ambiguous paths through duplicate keys.

![Folded location and a temperature selected in both the JSON source and tree](docs/images/json.png)

### Everyday editing

**File → Open Recent** uses the macOS recent documents list. You can drop up to 32 local files at once. Folivyn opens them in tabs and keeps their paths out of the source text and any CSV cell draft.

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

Run `./scripts/render-examples.sh` to render editor and Quick Look examples in both languages from synthetic files. It prints a new output directory under `build/RenderChecks`.

`EditorApp` owns the AppKit interface. `EditorUI` shares highlighting, folding and translations with Quick Look. `EditorCore` handles files and text models. `QuickLookController` lets the tests exercise the extension source. See the [architecture review](docs/architecture-review.md) for design decisions and their trade-offs.

See the [native acceptance record](docs/native-validation.md) for tested file-handling and editing flows, offline checks, and verification limits.
The [structured-view validation record](docs/structured-views-validation.md) covers CSV/JSON edits, navigation, and their remaining acceptance work.

## Roadmap

Further language coverage, performance measurements, accessibility, and release validation are in progress. See the [implementation map](docs/implementation-status.md) for the wider scope and remaining validation gates.

## Contributing

Bug reports, focused pull requests, and translation improvements are welcome. Please include your macOS version and steps to reproduce an issue. For file-handling bugs, provide a small, non-sensitive sample and describe the expected encoding and line endings.

See [Contributing](CONTRIBUTING.md) for code and asset provenance requirements.

## License

Folivyn is licensed under the [MIT License](LICENSE). Copyright (c) 2026 Amoo1121.
