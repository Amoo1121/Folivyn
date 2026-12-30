# Finder Quick Look validation

## Interactive JSON and YAML previews, 2026-12-30

On macOS 26.5.1 the installed extension opened `Harbors.yaml` through
Finder Space. The preview showed the read-only header and expanded
source. Clicking the chevron at `stations` hid 13 lines and kept
`archive` visible. Moving to `Forecast.json` opened a fresh preview.
Folding `readings` hid eight lines while the closing bracket and
`alert` remained visible. In the same panel, moving back and forth
could restore the folded JSON while the YAML retained its own state.
Closing the panel and pressing Space on the JSON again started fully
expanded. All five input checksums were unchanged.

The extension shares the editor's paragraph filter and indentation
guides. Its source remains selectable and read-only. The same controller
supports JSONC when macOS passes it such a file. Provider selection for
`.jsonc` was not established by the JSON and YAML checks. The extension
keeps the 200 KiB and 2,000-line prefix limits. The controller test
verifies that each new file request starts expanded. Finder may also
reuse a live view without sending another request. The two network-denied
runs exercise the controller directly. Finder was checked separately.

The opt-in render check switches from a truncated Python example to
a complete YAML document in the same controller. It clicks the arrow
and count, verifies their localized labels and compares the final text
and file bytes with the fixture. The two README examples show this
controller with a 490 × 320 point content area. Their output matched
across two runs with the network disabled.

## Partial previews in a narrow window, 2026-12-30

At `cff0814`, `./scripts/render-examples.sh` exercises the real
controller under denied network access in both English and Simplified
Chinese. A warning at the top identifies a partial file. The footer
keeps its encoding and the two limits. The earlier English layout
expanded a requested 320-point window to 336.5 points. The new title,
notice and footer fit at 320 points. The same controller then switches
to a 560-point dark view and retains its source and syntax colors.
The four renders matched a separate run byte for byte.

A controller test changes from a truncated file to a short file and
then repeats with a missing target. The notice disappears at the start
of the next request and stays hidden after both results. The rendered
test runs separately from the six ordinary controller tests. It changes
the test window's appearance only.

On the installed rebuild, Finder Space showed the new partial notice
above a 2,099-byte Python sample with more than 2,000 lines. The footer
showed UTF-8 and the limit of 200 KiB or 2,000 lines. The first lines
included Chinese. A marker beyond the cutoff was absent. A neighboring
38-byte Python file showed a Chinese and emoji string with no notice
or limit. Five switches in both directions, including a close and reopen
on the long file, displayed the correct state and left both hashes
unchanged. The running extension came from `~/Applications`.

With the short preview visible and the editor closed, 61 readings
over 60 seconds showed a 29.72–29.78 MiB footprint, a 39.06 MiB
lifetime peak and 0.47 ms of CPU time for the extension process.
This sample followed repeated displays of 2,000 lines. The earlier
file-type check below used much shorter inputs and a different
process history, so the two samples cannot isolate the cost of the
header.

Open with Folivyn launched the short file. Double-clicking the long
file opened it in a second editable tab. The marker was visible there.
Command-Down, Command-R and a round trip to the other tab retained
line 2,018, column 1 in the long file. Both files still matched their
original hashes after quit.

## Finder file types, 2026-12-30

With the main app closed, Finder displayed 26 local samples in list
order. The extension executable ran from the installation in
`~/Applications` at `2716cb3`. Each positive result required the
Folivyn read-only header and content from the selected file. The Open
with button alone was insufficient.

| Result | Samples |
| --- | --- |
| Folivyn, code and scripts | `.bash`, `.c`, `.cpp`, `.go`, `.h`, `.hpp`, `.java`, `.js`, `.ksh`, `.m`, `.py`, `.rs`, `.sh`, `.swift`, `.tsx`, `.zsh` |
| Folivyn, data and text | `.json`, `.log`, `.md`, `.toml`, `.tsv`, `.yaml` |
| System HTML table | `.csv` |
| System text preview | Three `.txt` files with UTF-8, UTF-8 BOM and UTF-16 LE BOM |

The Objective-C sample offered Open with Xcode while displaying the
Folivyn preview. CSV and plain text offered Open with Folivyn while a
different provider displayed them. A plain source preview does not
imply language-specific highlighting. The sample with the TypeScript
identifier used `.tsx`. No video type was reassigned.

Seven quick Up presses ended on the expected TOML, and a later sequence
ended on the Korn shell file. A switch to the log followed by immediate
dismissal and reopening displayed the log. No cancellation latency was
inferred from the time taken by the automation.

The [resource sampler](resource-validation.md#how-to-reproduce) took
61 readings of the extension over 60 seconds after those switches.
The footprint ranged from 14.95 to 15.00 MiB, the lifetime peak was
23.78 MiB and CPU time increased by 0.32 ms. The main editor was
closed. These figures exclude Finder, cover one warm session and
precede the updated header.

## Installed editor and provider, 2026-12-30

Finder Space on a Python file showed the source and offered Open with
Folivyn. That button launched the [verified installation](native-validation.md)
at `2716cb3`. A double-click on the same file reused the tab. The
earlier `393837f` installation opened Python, JSON and CSV by double-click
in one window, with the Python source, a 20-value tree and an eight-row
table. Switching back to Python from Finder preserved the tab count.

A local preference check used 19-byte samples with 78 extensions.
After explicit choices made outside the product and a bundle replacement,
51 extensions across 40 macOS types resolved to the installed app. The
other 27 probes retained their prior handlers. Two of these, `.ts` and
`.mts`, resolved to video types. Results depend on local registrations,
and a single type can have more than one extension. The app, tests and
build scripts do not modify default handlers.

## Local installation and Finder routing, 2026-12-30

The local build with source at `420012e` was retested after registration.
With Folivyn closed, Space in Finder displayed the Folivyn read-only
header and UTF-8 content for Python, JSON, Swift, Go, Rust, C++, Java,
Shell, Markdown, YAML, TOML and TSV. The JSON showed Chinese text and
emoji. The 10 MiB Python input identified the 200 KiB or 2,000-line
partial preview. Plain text, CSV, HTML, XML and SQL did not show the
Folivyn header. TypeScript requires care because .ts can be a video
container on this Mac. An editor for a file and the provider for Space
are independent choices.

After installing in `~/Applications`, explicit local choices were made
through macOS outside the product. No startup, build or test code changes
default apps. A direct Finder double-click on a Python file launched
Folivyn. Double-clicking CSV and JSON added tabs, showing an eight-row
table and a 20-value tree. Opening the Python file again selected the
original tab. Opening Markdown and plain text yielded five distinct tabs.
The last one preserved CRLF, Chinese, a supplementary character, a
decomposed accent and Arabic. The test files were closed without edits.

## Earlier native retest on 2026-12-30

The local Release at `4300a4e` registered its nested extension on launch.
With the editor closed, Finder Space on `sample.py` showed the Folivyn
read-only header, gray comment, green string and UTF-8 status. Moving left
showed the JSON sample. Six more alternating arrow keys ended on the
expected JSON, including the number, Chinese text and emoji. The Python and
JSON open buttons still targeted PyCharm and WebStorm respectively.

The neighboring CSV used a system HTML preview with an Open with Numbers
button. The editor's own table worked in the same run. Space on the 10 MiB
Python sample showed the correct first line and the 200 KiB / 2,000-line
limit, including after closing and immediately reopening the preview. No
default handler was changed. The main app ran with network access denied.
Finder's separate extension host was outside that restriction.

### Registration after rebuilding

Replacing the local build directory can remove the old development
registration. After [the final December rebuild](native-validation.md)
at `420012e`, the identifier query returned no match. Registering just
the signed nested extension with `pluginkit -a` restored a single enabled
entry at the new build path. No provider preference or default file
association was set. The screen was locked for this last registration
check. The visual Finder results above and below are from the earlier
interactive runs. The final test suite also exercised the controller in
both languages.

### Controller and offline coverage

The Swift package now compiles the extension controller and its two string
tables as a test dependency. The release still uses the extension entry
point and its own resource bundle. No test product is copied into the app.
The five controller tests passed in separate network-denied XCTest runs
with English and Simplified Chinese language preferences. They exercise
the AppKit view, real bounded reads, unavailable files and a slow first
request completing after a newer one. Both requests must finish exactly
once. The obsolete request reports cancellation.

An immediate dismissal before the next run loop turn previously missed
the request altogether. The hidden view received the text and the host
received success. The controller now registers the cancellable task during
Quick Look's main-thread preparation callback. The read stays off the
main actor. A regression test requires a cancellation result and empty
text. Production targets also built with complete concurrency checks and
in Swift 6 mode, with compiler warnings treated as errors.

In the repackaged build, Finder showed the Folivyn header with the editor
closed. Five rapid left/right switches from Python ended on the JSON
sample with Chinese text and emoji. Closing and reopening immediately
kept the JSON. Switching right and closing in one sequence, then pressing
Space again, showed only the Python source. No default application changed.

A separate regression reproduced missing syntax colors when hiding a ready
preview within the coloring delay. Both controllers now resume coloring
the original snapshot on reappearance. The test edits the disk file while
the preview is hidden and checks that the displayed text hasn't changed.
Both readers now use the same regular-file descriptor validation, including
rejection of a symlink substituted after resolution.

To rerun the controller in isolation after a SwiftPM debug test build, use
the path of the generated test bundle and repeat with `(zh-Hans)`.

```sh
sandbox-exec -p '(version 1) (allow default) (deny network*)' \
  "$(xcrun --find xctest)" -AppleLanguages '(en)' \
  -XCTest QuickLookControllerTests.QuickLookControllerTests \
  .build/arm64-apple-macosx/debug/FolivynPackageTests.xctest
```

The isolated controller and actual Finder tests cover different things.
The tests do not change system connectivity or assert that a separate
Finder process ran under the test sandbox.

Native Finder checks: 2026-10-27. Environment: Apple Silicon, macOS 26.5.1 (25F80),
Xcode 26.6 (17F113). These observations cover the local development build;
they do not establish a notarized release or compatibility with macOS 14.
Cancellation review, automated retest, and rebuilt Finder smoke check: 2026-11-03.

## Additional language routing — 2026-11-04

Finder Space displayed the Folivyn header and source colors for Swift, Go and
Rust fixtures, including Chinese/emoji, nested comments, raw strings and Rust
lifetimes. The original file hashes remained unchanged. The Swift action stayed
Open with Xcode; the final Go and Rust previews showed Open with Visual Studio
Code. These Finder invocations were not independently network-denied. A separate
main-app Chinese run denied networking and verified the Rust tab and language
menu; the combined 277-test suite also passed with networking denied.

Initially Go showed only a file icon. Go/Rust had dynamic identifiers inheriting
only `public.data`, so the source/text preview types did not match. The app now
imports fallback `.go` / `.rs` declarations under its own namespace:
`io.github.amoo1121.folivyn.go-source` and `.rust-source`, conforming to source
code and text. These are not claimed to be official Go/Rust identifiers.
The extension explicitly accepts them. The metadata was independently written
from [Apple's type-declaration documentation](https://developer.apple.com/documentation/uniformtypeidentifiers/defining-file-and-data-types-for-your-app).

An intermediate exact Editor/Alternate association made macOS choose Folivyn as
the Go opening app. That extra association was removed. The final app retains its
previous broad text/source Alternate declarations; a rebuild and targeted local
Launch Services registration restored Visual Studio Code while retaining Folivyn
previews. No default-association setter or global registry reset was used.
`Alternate` does not guarantee that macOS can never select an app; fresh installs
and other app combinations still need validation. See [Apple's handler-rank keys](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/CoreFoundationKeys.html).

The final arm64 app, including current save protections, totals **1,505,901 logical
bytes** and **1,532 KiB** allocated. Executable SHA-256:
`8623651ed72a14b74457ecdae389f224f0bfa997c68d553ccb61da89fbaf5d8f`.
Strict nested ad hoc signature verification and packaged MIT license comparison
pass. This remains a local development build, not a notarized distribution.

## What was observed in Finder

The native UI checks used Finder's Space key on files in the ignored fixture
directory `build/validation-runs/20261026T141419Z-aae6ef29`. The identifying
header **Folivyn · Read-only preview** distinguished this extension from a
system or third-party fallback. Screenshots were inspected in the native
automation session; no screenshot files are included in this report.

| Fixture / action | Observed result |
| --- | --- |
| `sample.json` | Folivyn header, readable English/Chinese/Emoji, and syntax colors. |
| `saved-as.py` | Initially used a plain system preview. After adding the exact `public.python-script` type, displayed the Folivyn header, gray comments, and green strings. |
| `source-10485760.py` (10 MiB) | A bounded prefix and the explicit partial-preview message: 200 KiB or 2,000 lines. |
| `ql-utf16.py` | UTF-16 LE BOM identified correctly; Chinese and `👩🏽‍💻` displayed correctly. |
| `ql-binary.py` | Binary-control-character error shown instead of editable or repaired content. |
| `ql-invalid.py` | Invalid-encoding error shown. |
| `ql-empty.py` | Empty-file state shown. |
| `ql-refresh.py` | Closing the preview, deliberately changing the fixture on disk, and pressing Space again displayed the new contents. |
| Source preservation | The operator compared six preview-fixture hashes before/after previewing and recorded no changes. The later deliberate refresh-fixture write was separate. |
| `sample.csv` | Finder chose a Numbers-provided table. The Folivyn header was absent, so this is **not** a Folivyn CSV-preview pass. No global default application was changed. |

The CSV observation is a provider-selection limitation. Declaring CSV support
does not prove that Finder chooses Folivyn when another provider handles the
same type. The current extension displays read-only source text, not an editable
CSV table or JSON tree. Its selection, scrolling, and text copying do not write
to the previewed file.

## Type routing

The extension declares specific text/source UTIs in
[`Extensions/QuickLook/Info.plist`](../Extensions/QuickLook/Info.plist).
Listing a broad parent type was not sufficient for the Python fixture in this
environment. Each advertised type still requires a real Finder check; the
manifest is a routing request, not evidence that all listed types have passed.

The local type database reports `.ts` primarily as
`public.mpeg-2-transport-stream`, with `com.microsoft.typescript` as another
declared type. `.mts` resolves to `public.avchd-mpeg-2-transport-stream`.
Folivyn declares `com.microsoft.typescript` but does not claim either video
type or overwrite those extension mappings. Consequently, a TypeScript file
that Finder identifies as video is not guaranteed to use this text preview.
Unknown extensions returning dynamic `dyn.*` identifiers are also not a
published coverage guarantee. Apple advises against hard-coding those dynamic
identifiers. [Uniform Type Identifiers](https://developer.apple.com/videos/play/tech-talks/10696/)

## Build, signature, and development registration

From the repository root, build the app and its embedded extension:

```sh
./scripts/build-app.sh
```

The script creates a fresh staging bundle, copies local resources and the root
MIT license, compiles the extension with the system `_NSExtensionMain` entry,
signs the extension before the containing app, and verifies the nested bundle
before replacing `build/Folivyn.app`. It produces an arm64 build only.

For local development, the following commands explicitly register and enable
only Folivyn's extension, then inspect its selected version and path:

```sh
preview_path="$PWD/build/Folivyn.app/Contents/PlugIns/FolivynPreview.appex"
pluginkit -a "$preview_path"
pluginkit -e use -i io.github.amoo1121.Folivyn.Preview
pluginkit -m -A -D -v -i io.github.amoo1121.Folivyn.Preview
codesign --verify --deep --strict build/Folivyn.app
```

Close existing previews before replacing a development build. Confirm that
`pluginkit` reports the intended path; then select a fixture in Finder and press
Space. A registry entry or a successful signature check alone is not a preview
test. On this machine, the query showed one enabled instance at the path above.

`pluginkit` documents its add/remove operations as development interventions;
macOS maintains the normal registry automatically. To remove a development
registration, use `pluginkit -r "$preview_path"`; a bundle still present in a
discoverable location may be registered again. For an installed app, Quick Look
extensions can be enabled in System Settings > General > Login Items &
Extensions > Quick Look. A fresh-user installation has not yet been tested.
[Apple's extension settings](https://support.apple.com/guide/mac-help/mtusr003/mac)

The inspected extension has **ad-hoc signing**, no TeamIdentifier, and no
notarization ticket. This was sufficient for the recorded local development
checks, not proof that an internet-downloaded copy passes Gatekeeper or loads
on another Mac. A normal external release still needs its signing,
notarization, installation, and first-launch validation.
[Apple notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

## Bounds, process behavior, and cancellation

The preview uses a separate `QLPreviewingController` process and immutable text
snapshot. The view is noneditable, does not enable undo, and uses only local
resources. [`TextPreview`](../Sources/EditorCore/TextPreview.swift) opens files
read-only, checks the opened descriptor is a regular file, and reads at most
200 KiB plus seven lookahead/BOM bytes. It validates only this prefix, then
limits the displayed text to 2,000 lines. It never claims that unseen bytes in
a truncated file are valid. A Unicode scalar is not split at the byte boundary;
a combining sequence can extend beyond that boundary.

The controller cancels previous tasks and checks its request revision before
applying results. Review found that the underlying reader originally did not
observe cancellation. This was corrected with cancellation checks before
opening, between 16 KiB reads, during UTF-8/UTF-16 and line scanning, and before
returning. A `CancellationError` remains a cancellation rather than becoming a
file-read error. **Cancellation cannot interrupt a synchronous kernel read
already in progress**, including a stalled network-volume read. The byte budget
is not a wall-clock deadline.

After this correction, 14 focused `TextPreviewTests` passed on 2026-11-03
at 20:43:59 +0800 with:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  swift test --scratch-path build/QuickLookReviewTests --filter TextPreviewTests
```

These tests cover all supported encodings and empty files, exact Unicode
boundaries, malformed encoding, newline variants, the independent line limit,
an 8 GiB sparse file with an unread invalid tail, binary controls, directories,
missing files, FIFO rejection, hard links, read-only files, unchanged bytes,
and cancellation at every checkpoint exercised by the fixtures. A separate
test confirms the default callback observes an actually cancelled Swift Task
before attempting to open a missing file.

At 21:10 on 2026-11-03, the rebuilt extension was registered at the development
bundle path and checked through Finder Space again. Python and JSON both
showed the Folivyn header and expected content. The 10 MiB Python fixture showed
`Partial preview · Limited to 200 KiB or 2,000 lines`. Closing and immediately
reopening that preview showed the same correct bounded content, without a
stale-result or crash. This smoke check is not a latency/cancellation stress
benchmark. The extension executable SHA-256 for this check was
`4e34d6b280645f314cbc54690f9b3bb421ef53f4cb087d193422c34d3f029e71`.


## Sandboxing and measured resources

Inspection of the signed extension confirmed only these entitlements:

- `com.apple.security.app-sandbox`
- `com.apple.security.files.user-selected.read-only`

No network-client/server entitlement is present, no third-party dependency is
bundled, and the inspected executable links to system libraries. This supports
the offline design, but the **Finder-hosted extension has not yet been tested
in a separate deny-network run**. Earlier denied-network checks of the editor
do not prove this new process's runtime acceptance.

Before the cancellation correction, the inspected bundle occupied 568 KiB on
disk (`du -sh`): 525,870 bytes across 21 files, including a 228,434-byte extension.
The extension executable's SHA-256 was
`662f2210d4d2c96a1c39236f7e17e58d8725f3c21e02c5aa886132751107c885`.
The manifest's SHA-256 was
`c800ba5fe7d3be105868bc2b812abbade8b70bd2510eeb7b4ad8989497709177`.
These values identify that inspected artifact; later rebuilds may differ.

On 2026-10-27 at 00:40:42 +0800, `vmmap -summary` on the live Finder-hosted `FolivynPreview`
process reported physical footprint **16.3M**, with process-history peak
**22.0M**. This was one observation after mixed preview activity. It is not a
fixed-fixture benchmark, a cold-start measurement, an idle-leak test, or a P95.
It excludes the main editor and Finder processes.

## Remaining acceptance

- Measure initial presentation and cancellation timing in the Finder host.
- Verify first use in a separate offline Finder environment, including a
  Simplified Chinese system and live system appearance changes. Controller
  testing covers both languages and themes in an isolated process.
- Check other registrations and hosts. The 26 samples do not exercise
  every abstract or encoding-specific identifier in the manifest.
- Test the minimum supported macOS and a notarized Developer ID build on
  a fresh account or Mac.
