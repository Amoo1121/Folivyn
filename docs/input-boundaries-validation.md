# Native composition and Unicode checks

Tested on 2026-11-04 with `7e9f80b` on an Apple M4 running macOS 26.5.1.
The app ran with `sandbox-exec` denying network access and a separate synthetic
recovery directory. Computer Use supplied real key events and observed native
windows. These observations supplement the earlier
[native validation](native-validation.md) and automated marked-text tests.

## File drops, 2026-12-30

Run `python3 scripts/measure-window.py /path/to/fixtures --mode drop`
using the files from `scripts/create-validation-fixtures.py`. The separate
diagnostic app adds two local sources to the bottom of the window. Drag
them onto the editor before quitting the app. The script checks the two
copy results and verifies the three file hashes. The test areas exist
only in this build.

Computer Use performed four native drags on a network-denied release
build. The first opened a Python sample on the launch surface. After
a Unicode edit, dropping the CSV and JSON pair on the source added two
tabs in order. The JSON tree showed four values. Dropping the Python
URL on that tree selected the existing dirty tab, and one Undo restored
the exact original source. The table showed three rows, two columns,
`00123` and `with,comma`. Dropping Python on the table again selected
the same tab. Every session reported a copy and all samples remained
byte-identical. The source and destination belonged to one application.

The test `testWindowAndSourceDragHooksProtectCompositionAndRevalidateAtDrop`
calls the window and source drag methods with an `NSDraggingInfo` test
double and two real local URLs on a private pasteboard. A move-only offer
is rejected. A drop proposed before composition begins is checked again
at delivery, with marked text intact. A valid multi-file drop reaches the
open callback once, with both addresses in order. It preserves the dirty
draft, selection and first responder. Removing one file between proposal
and delivery rejects the whole request. This exercises the destination
callbacks separately from the physical Finder gesture.

## Keyboard and VoiceOver, 2026-12-30

The network-denied Release at `96ed0f1` ran on macOS 26.5.1 using only
synthetic files. On an Arabic paragraph, Command-Up and two Shift-Left
keystrokes visibly selected the two initial characters at the right edge.
Replacing them with a digit produced `8حبا بالعالم`. In a second paragraph
with Chinese, an emoji, a decomposed accent and English, moving left from
the end of the line and extending the selection replaced the first two
characters of `سلام`. Undo in each case restored the original and cleared
the dirty state. The original on disk retained its exact CRLF bytes.

In a fresh tab, five individual keystrokes for `nihao` produced marked
text. The separate Rime candidate window showed `你好` first. Selecting 1
committed it once and Undo returned to an empty, clean tab.

With VoiceOver temporarily enabled, we heard speech on tab changes,
Find, return to the source editor and Go to Line. The accessibility tree
confirmed that Escape returned focus to the editor. The system window
sharing control interrupted some announcements. This is a smoke test.
It does not establish uninterrupted narration or complete keyboard access.
The system switch and NSWorkspace both confirmed that VoiceOver returned
to its original off state.

## Input source and method

The active Chinese input method was **Rime (Squirrel)**, already installed on
the test Mac. We inspected its separate candidate window. Folivyn uses the
system text input APIs and ships without an input method. We used Caps Lock to
switch modes during this test. Apple Pinyin needs its own verification.

The automation's `typeText` operation inserted literal Latin text, so it was
not used as evidence of composition. Individual `pressKey` events produced
underlined marked text and the native candidate window. App-bound screenshots
and the separately cropped candidate window establish candidate contents.
The relative position of the two windows could not be observed.

## Observed results

- On an empty document, individual keys for `nihao` produced underlined marked
  text without making the document dirty. Escape removed it. The document
  returned to empty and clean.
- Individual keys for `shi` showed a candidate window with `椒` first and `是`
  third. Pressing `3` inserted exactly `是`, without a literal digit. Undo/redo
  restored the preceding edit state and the selected candidate respectively.
- Two independent file tabs contained `prefix 中文 🦊 e\u{301} مرحبا\r\n` and
  `second tab untouched\n`. Here the escape notation describes the exact
  decomposed accent and line endings.
- With `shi` still marked in the first tab, clicking the second tab committed
  the literal composition `shi` once in the first tab. The second tab remained
  unchanged and clean. Returning to the first tab showed no marked underline.
  One Undo restored the exact clean baseline and Redo restored `shi` once.
  Other input methods may handle focus changes differently.
- After Undo, another `shi` composition survived a round trip to Finder and
  back, still marked and without duplicates. Choosing candidate `3` then
  committed `是` once. Saving retained the original CRLF and all surrounding
  Unicode scalars.
- The mixed Arabic, Chinese, emoji and decomposed-accent line rendered in the
  native editor. Selecting `مرحبا` and pasting `العربية 🦊` replaced only that
  range. Undo restored the original Arabic and clean state. Saving preserved
  the exact expected bytes.

The saved files matched the expected bytes in an independent comparison.

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `first.txt` | 38 | `1079735d5f5d74e39a757872a2639ce09b752941a9f78d51e5ec0483bb7b6ad3` |
| `second.txt` | 21 | `2746b18960cbfac57c017d68f9c063ec43a637842157803da827214ea1a87d46` |

The first file is exactly `prefix 中文 🦊 e\u{301} مرحبا\r\n是` encoded as UTF-8.
The second file is unchanged. Only synthetic documents under
`build/validation-runs/20261104-ime-boundaries` were edited. The scratch
Untitled tab was discarded through the normal close prompt and the test
process exited successfully.

## Remaining coverage

Candidate positioning, additional input methods, additional RTL selection boundaries,
full VoiceOver navigation and the minimum supported macOS
still require their own observations. The network restriction covered only
the Folivyn process. The input method ran separately. No latency was measured.
