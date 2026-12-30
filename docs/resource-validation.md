# Resource measurements

## How to reproduce

Build the local release and create a new set of test files. The manifest in
the printed directory gives the size and SHA-256 of every file. Keep the
sampler output outside that directory so it cannot trigger a document watch.

```sh
./scripts/build-app.sh
python3 scripts/create-validation-fixtures.py --benchmarks
xcrun swiftc -O scripts/sample-resources.swift -o build/sample-resources
```

Launch Folivyn, verify the PID of the instance under test, and leave the app
idle after the document and line numbers appear. Run the following command
with its PID in place of 1234. It exits with an error if the process
disappears, its PID is reused or a sample misses its deadline by 500 ms.

```sh
build/sample-resources 1234 60 > build/idle.json
```

The standalone tool samples Darwin's `proc_pid_rusage` once per second. The
first and last readings span the requested interval. Physical footprint is
reported in bytes and MiB. Lifetime peak includes all activity since launch.
The change in user and system Mach ticks, converted with the host timebase,
is divided by elapsed time to give CPU use as a percentage of one core. The
tool is excluded from the application. Keep other processes such as the
Finder preview extension in separate reports.

## Visible window measurements, 2026-12-30

Use a Mac with an unlocked graphical session. These foreground runs
create and dismiss diagnostic windows. The keys mode waits for a person
or Computer Use to press 30 individual printable keys in the focused
editor after the 10 MiB file appears. Use digits, one per redraw.
The runner creates temporary copies of the generated fixtures. Its
Release bundle has its own identifier, no document type declarations,
network access denied and a private recovery directory. The shipping
build excludes the hooks and does not record input timing.

```sh
python3 scripts/measure-window.py /path/to/fixtures
python3 scripts/measure-window.py /path/to/fixtures --mode keys
```

### Tabs, zoom and local edits

The diagnostic Release at `ba97322` ran on the same Apple M4 and
macOS 26.5.1, with the same fixture hashes and draw requirements as the
earlier runs below. Use the default suite, `--mode data` and four
`--mode keys` launches. Times are milliseconds, using nearest-rank
percentiles. Load is the one-minute average at the start of each run.

| Visible window, 30 samples per row | P50 | P95 | Max | Load |
| --- | ---: | ---: | ---: | ---: |
| New process, 1 MiB Python, warm filesystem | 304.479 | 329.650 | 471.028 | 2.68 |
| Existing process, 1 MiB Python in a new tab | 22.302 | 24.771 | 25.781 | 3.29 |
| 10 MiB, replace first character and draw | 15.704 | 22.886 | 23.520 | 3.62 |
| 5 MiB CSV, 40,960 records | 303.606 | 324.295 | 327.646 | 3.21 |
| 1 MiB JSON, 65,537 values | 171.811 | 202.374 | 214.978 | 4.71 |
| 100 MiB log, bounded prefix only | 24.902 | 28.477 | 30.368 | 5.19 |

| 10 MiB, event timestamp through AppKit draw | P50 | P95 | Max | Load |
| --- | ---: | ---: | ---: | ---: |
| B | 5.210 | 12.253 | 13.826 | 2.52 |
| C | 6.309 | 12.105 | 13.341 | 4.11 |
| D | 7.018 | 13.360 | 18.257 | 3.33 |
| E | 6.297 | 15.908 | 22.212 | 2.93 |
| All 120 completed events | 6.258 | 12.253 | 22.212 | — |

Attempt A timed out waiting for the full set of inputs and produced
no complete report. B–E each received 30 software-generated digit
events at the start of the file, in groups of six individual key
presses. No event in those runs exceeded 30 ms. The earlier series
below includes one run over the target. Input pacing, process state
and load vary. These results cannot isolate the effect of one code
change. The clock stops before display composition. It excludes the
physical keyboard, cold storage and dispatch from Finder.

Separate, uncommitted AppKit probes measured **availability of line
numbers**, including any delayed rescan. For 18 splits and joins near
the start of the 104,858-line fixture, median wait fell from 195.358 to
0.505 ms. For eight undo and redo actions across four groups of edits
it fell from 196.255 to 1.164 ms. In a 202,500-unit UTF-16 buffer,
3,000 caret refreshes away from brackets went from 3,000 requests for
a snapshot to zero. These are exploratory observations. The checked-in
[line index tests](navigation-validation.md#line-numbers-during-typing-december-30)
assert correctness and availability without a timing threshold.

### Initial visible window baseline

The baseline used the editor at `b03afc6` with the timing hooks enabled.
The host was an Apple M4 on macOS 26.5.1. Each row has 30 observations,
with nearest-rank percentiles in milliseconds. Load is the one-minute
load average at the start of each series. The script records every sample,
fixture hashes and all three load averages in `build/WindowChecks/*.json`.

| Scenario | P50 | P95 | Max | Load |
| --- | ---: | ---: | ---: | ---: |
| New process, 1 MiB Python, warm filesystem | 541.461 | 605.957 | 826.983 | 3.31 |
| Running process, 1 MiB in a new tab | 33.997 | 36.849 | 39.534 | 3.89 |
| 10 MiB, replace one character at the start | 11.168 | 12.298 | 20.487 | 3.92 |
| 10 MiB, Computer Use keystroke to draw | 11.015 | 17.245 | 24.750 | 3.94 |

Cold timing starts in the parent before launching `sandbox-exec`. Warm
timing starts just before enqueueing a new URL in the running editor.
Each open must draw the selected document in a visible, editable text
view with first responder status. The two editing runs measure from the
AppKit insertion call or the key-down event timestamp until the next
visible draw completes with an updated revision. Only durations and
counts are logged. The 1 MiB file SHA-256 is
`c04a96be20439b54685101297ac423c5d0ac6495891d60c0467789d5c485e2fa`.
The 10 MiB file matches the resource sample below. Both sizes exceed
the lexical color budget. Timing excludes the later line index, Finder
dispatch, first Gatekeeper check, cold storage, hardware keyboard and
final screen scanout. The key trial grew the file beyond the original
indexing limit after its first keystroke.

### Updated editor and visible data views

The diagnostic code in `161eb2a` includes the window icon, tab strip,
toolbar, live status bar, line indexing and background save support.
It uses the same two Python fixtures and timing definitions above. Run
`python3 scripts/measure-window.py /path/to/fixtures --mode data` to
include the table, tree and read-only views. Each data run starts a
new process, opens one unmeasured warm-up document, then alternates
two fresh copies of the same fixture. Only the previous and current
tabs coexist. The second copy has a different path, so every trial
performs a real open. All times are in milliseconds.

| Visible AppKit window, 30 trials each | P50 | P95 | Max | Load |
| --- | ---: | ---: | ---: | ---: |
| New process, 1 MiB Python, warm filesystem | 575.673 | 643.509 | 695.627 | 3.14 |
| Running process, 1 MiB Python in a new tab | 24.207 | 37.620 | 45.797 | 3.04 |
| 10 MiB, replace first character and draw | 13.403 | 21.720 | 22.286 | 2.96 |
| 5 MiB CSV, 40,960 records | 318.194 | 336.677 | 358.822 | 2.66 |
| 1 MiB JSON, 65,537 values | 180.924 | 184.936 | 190.010 | 3.23 |
| 100 MiB log, first 2,000 lines | 37.133 | 44.887 | 45.219 | 3.60 |

Data timing starts before enqueueing each file. A table or tree must
have the expected record or value count and a visible row draw. The
first and last visible rows must have a populated column view. The
log requires a draw from a loaded, truncated preview of 200,000 bytes.
Each measurement ends on the main queue after that draw pass. The
preferred control must be first responder in a visible window. These
measurements do not include the display compositor. The log workload
does not read or search all 100 MiB.

| Synthetic input | SHA-256 |
| --- | --- |
| `table-5m.csv` | `9fc71af5cdd8144cdf3483609eb1a675e6a3af9d6ef114fabe015ddd7a45ec9d` |
| `tree-1m.json` | `24235ebe1c9c667f2e72dfb0b7196a47ab054bf4e25e69cc87efee158dc55b72` |
| `log-100m.log` | `e0f335459302366a4f230d5b34113d67d99e491b560b8fbbc4e7cf014840251a` |

### Native input variability

Four independent launches each received 30 printable digits at the
start of the 10 MiB source. The first trial exceeded the 30 ms P95
goal. `25d4fb8` then added timestamps before and after AppKit's
`keyDown` in the diagnostic build. The same timing endpoints were
used throughout, and no slow events were removed.

| Run | P50 | P95 | Max | Load |
| --- | ---: | ---: | ---: | ---: |
| Original, including two slow initial events | 12.293 | 37.041 | 40.032 | 2.96 |
| With component times, A | 11.973 | 23.002 | 25.474 | 3.35 |
| With component times, B | 10.050 | 27.767 | 34.462 | 3.34 |
| With component times, C | 12.325 | 22.905 | 23.221 | 3.15 |
| All 120 events | 12.019 | 26.714 | 40.032 | — |

Three of 120 events exceeded 30 ms. In the three instrumented runs,
delivery to the text view took 10.5–13.9 ms at P95, key handling took
12.0–16.2 ms and the following redraw took 2.4–2.6 ms. These percentiles
describe different events and cannot be summed. The original slower
run has no component breakdown. The pooled P95 meets the goal, with
run-to-run variation that warrants more hardware coverage.

### Installed application, December 30

The [installed Release](native-validation.md) at `836c67d` ran in
Simplified Chinese with the network denied and an isolated recovery
directory. The first sample covered the untouched welcome page.
Opening `ordinary-10m.py` through the default application replaced
that page. The second sample began after the line and column controls
appeared. Each interval has 61 readings over 60 seconds in the same
process. The peak is cumulative. The sample file's hash was unchanged.

| One visible tab | Physical footprint (MiB) | Lifetime peak (MiB) | CPU time over 60 s | CPU (% of a core) |
| --- | ---: | ---: | ---: | ---: |
| Empty editor with launch hint | 40.74–41.80 | 42.05 | 5.55 ms | 0.0092 |
| 10 MiB Python | 114.00–117.02 | 187.58 | 3.68 ms | 0.0061 |

Both settled measurements meet the 100 MiB empty-window and 250 MiB
single-document budgets on this host. The earlier run below had a
higher startup peak and lower settled memory with the document open.

#### Earlier installed sample

The network-denied Simplified Chinese app with the production sources
at `5e50916` ran in a private recovery directory. Two 60-second samples
of the same process each used 61 readings. Between runs a temporary
draft was created and undone. The Python tab opened through its default
association, the blank tab closed and the line number control was ready
before sampling resumed. The peak is cumulative from process launch.

| One visible tab | Physical footprint (MiB) | Lifetime peak (MiB) | CPU time over 60 s | CPU (% of a core) |
| --- | ---: | ---: | ---: | ---: |
| Empty editor with launch hint | 46.52–49.58 | 110.36 | 4.74 ms | 0.0079 |
| 10 MiB Python | 108.86–111.91 | 183.61 | 1.44 ms | 0.0024 |

The 100 MiB empty-window budget applies after settling. Startup peaked
above that level. The separate 250 MiB large-document target was met.

## Initial run on 2026-12-30

Apple M4, macOS 26.5.1, Swift 6.3.3. The arm64 Release built from the code in
`ed94722` ran with network access denied, English UI and an isolated recovery
folder. Main executable SHA-256
`e194e8b0b3862d38fa5ea5a3d370489442f44617d1a250dcdf82c8236ec6fe20`.
The app contained 1,505,901 bytes, including the extension and license.

| Window | Physical footprint (MiB) | Lifetime peak (MiB) | CPU time over 60 s | CPU (% of a core) |
| --- | ---: | ---: | ---: | ---: |
| One empty Untitled tab | 38.14 | 95.84 | 0.69 ms | 0.0011 |
| One 10 MiB source tab | 113.31–113.35 | 197.45 | 0.86 ms | 0.0014 |

The second interval followed the first in the same process. The file open
panel replaced the empty tab. Each interval included 61 readings and no
interaction with the editor. The file `ordinary-10m.py` has 104,858 logical
lines, a final unterminated line, and SHA-256
`e9d7278a873d293bd688a9772937fb0c5c47f24b4ffad5cab7af633594828c7f`.
The first viewport showed lines 1–33 in plain text mode. Go to Line initially
reported the last line, exposing an offscreen insertion point.

The initial selection now starts at offset zero. The new regression failed on
the original behavior and passed after the fix, alongside 11 related session,
navigation and recovery checks. In the rebuilt offline app, Go to Line showed
1, a first keystroke appeared before the first word and Undo restored the
clean buffer. The file hash did not change.

These two observations fall within the 100 and 250 MiB steady-state goals.
Repeats, different document shapes and editing workloads may produce different
peaks. These intervals provide no measurement of startup or keystroke latency.

## Repeatable AppKit checks

Run this optional test after generating the benchmark fixtures. Set the path
to the directory containing `ordinary-10m.py`. The flag only enables test code.

```sh
FOLIVYN_BENCHMARK_FIXTURES=/path/to/fixtures swift test -c release \
  --scratch-path build/Benchmarks --disable-automatic-resolution \
  -Xswiftc -DFOLIVYN_BENCHMARKS --filter EditorPerformanceChecks
```

The test uses a 960 × 640 offscreen tab, an ordinary 10 MiB source, a warm
filesystem cache and 30 successive samples per row. The clean query checks
whether an unchanged document needs saving. A same-length replacement near
EOF includes one such query. The insertion and bitmap draw loops model the
multiple queries made during a window update and recovery scheduling. They
exclude hardware input, compositor latency, async tasks and real window
presentation. Never use them as input-to-display or startup measurements.

Initial run on the same M4 with application code at `aafa772`, in milliseconds.

| Operation | P50 | P95 | Max |
| --- | ---: | ---: | ---: |
| Clean document query | 83.602 | 90.187 | 115.355 |
| Visible gutter labels | 0.016 | 0.018 | 0.058 |
| Replace last unit and query | 84.112 | 97.037 | 119.353 |
| Insert near start | 0.214 | 0.368 | 0.519 |
| Replace at start and draw offscreen | 23.591 | 25.666 | 25.912 |

After replacing the Swift UTF-16 iterator with literal 8,192-unit blocks
from the saved text and current storage, on the same workload and host:

| Operation | P50 | P95 | Max |
| --- | ---: | ---: | ---: |
| Clean document query | 3.567 | 9.115 | 12.595 |
| Visible gutter labels | 0.017 | 0.019 | 0.066 |
| Replace last unit and query | 3.458 | 3.553 | 7.723 |
| Insert near start | 0.206 | 0.292 | 0.321 |
| Replace at start and draw offscreen | 24.082 | 25.296 | 26.118 |

The benchmark keeps the same synthetic number of checks for comparison.
The application also stops scanning unrelated tabs on a document update.
The same-length, identical-content case still reads all UTF-16 units. Scratch
space is capped at 32 KiB. Tests cover changes within an editing group, equal
length canonical equivalents and surrogate pairs split across block edges.

A later test did ten rapid line-index refreshes followed by ten viewport
queries and unchanged refreshes. The ruler requested 31 snapshots in the
old implementation. It now reads the source once after typing pauses and
uses only revision numbers during drawing. Plain-text mode also skips
identical color writes while still clearing a stray color anywhere in the
buffer. The 10 MiB edit and bitmap draw took 21.737 ms at P50, 22.973 ms
at P95 and at most 24.878 ms over 30 runs, compared with 25.507, 26.216 and
26.440 ms in the preceding run. Removing a duplicate window notification
reduced the simulated synchronous dirty reads from 480 to 300 in that test.

### Immutable reload snapshots

The [optimized-build regression](preview-validation.md) requires a genuine
copy of the text view's backing string. Constructing a new NSString took
7.702 ms at P50 on the 10 MiB fixture. Requesting its immutable copy allowed
Foundation to share storage until an edit. The final 30-trial run measured
0.001 ms at P50, 0.003 ms at P95 and 0.132 ms maximum to capture the reload
request. A separate loop kept the snapshot alive while replacing a single
unit at EOF and took 0.006 ms at P50 and 0.008 ms at P95. Those operations
exclude the full comparison, disk read, layout and undo.

The separate original workload measured 3.326 ms at P50 and 3.651 ms at
P95 for the clean query. Editing and drawing took 23.124 ms at P50 and
25.976 ms at P95. An earlier mixed run that changed the backing store
before the drawing loop reached 45.189 ms at P95. The two tests now use
separate sessions. These values describe one machine and synthetic inputs.

## Opening and drawing different file shapes

The same command also runs `testOpenAndDraw`. It opens a file in an
existing 960 × 640 AppKit window, waits for its requested projection if any,
then draws the tab to a bitmap. Timings are cumulative from the start of
classification, including decoding. The plain source needs no projection.
The harness excludes Finder, the open panel, disk observation and the
window server. It does not wait for optional decorations. These are warm
in-process measurements with 30 samples per fixture on the M4. Times in
milliseconds at `f565b71`.

| Input | Ready P50 | Ready P95 | Drawn P50 | Drawn P95 | Drawn max |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 MiB multiline Python | 9.390 | 18.587 | 34.335 | 63.995 | 112.678 |
| 5 MiB CSV, 40,960 records | 277.703 | 303.202 | 348.838 | 377.261 | 378.791 |
| 1 MiB JSON, 65,537 values | 154.693 | 173.169 | 208.483 | 237.026 | 292.046 |
| 100 MiB log, prefix only | 17.801 | 22.145 | 38.096 | 41.939 | 42.899 |

The earlier JSON run with a 120 ms typing delay on initial display took
268.579 ms at the median and 294.298 ms at P95 to show the structure.
Subsequent edits still coalesce. No stopwatch here measures first visible
screen or key-to-display latency.

### Updated offscreen drawing

Repeated at `5e50916` with 30 iterations per file. These four rows
use the same in-process harness and timing definitions as the earlier
offscreen measurements. They exclude the title bar and toolbar.

| Input | Ready P50 | Ready P95 | Drawn P50 | Drawn P95 | Drawn max |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 MiB Python | 9.712 | 10.286 | 27.102 | 28.094 | 31.427 |
| 5 MiB CSV | 302.689 | 341.139 | 340.475 | 390.297 | 422.133 |
| 1 MiB JSON | 167.336 | 175.641 | 209.764 | 222.139 | 227.504 |
| 100 MiB log prefix | 29.672 | 50.232 | 47.682 | 66.209 | 69.260 |

On the 10 MiB source the P95 was 6.715 ms for a clean-document query,
0.018 ms for visible gutter labels and 17.598 ms for a single-character
edit and offscreen draw. The window shares a single live dirty check
between presentation and recovery scheduling for each synchronous
change. Save, close and reload still check the live text independently.

### Extreme paragraphs

Set `FOLIVYN_BENCHMARK_FILE=single-1m.json` or
`FOLIVYN_BENCHMARK_FILE=single-10m.txt` and `FOLIVYN_BENCHMARK_COUNT=1`
to isolate the two stress inputs. In the initial experiment, wrapped
TextKit 2 drawing for the single-line JSON test had reached 1,547,088 KiB
of process RSS after about eight seconds and was stopped. The sampled
stack was drawing line fragments. The multiline JSON fixture did not
reproduce this behavior.

With the paragraph budget at `d7c744e`, a single check of each input
completed. The 1 MiB source and tree drew in 481 ms using horizontal
layout. The 10 MiB file drew a read-only prefix in 149 ms. Sampled
test-process RSS reached 156,096 and 100,048 KiB respectively. These are
individual diagnostics. Sampling can miss peaks and RSS includes XCTest.
They are independent of the idle application footprint above.

In the local network-denied app, the JSON opened at line 1 with two tree
values. Jumping to the end moved the horizontal scrollbar to its maximum.
Adding a space disabled the over-budget tree. Undo restored both values
and the clean tab. The 10 MiB single line opened in a second tab with
Save disabled and 204,800 bytes displayed. Tests also exercise the ruler
at both ends of a wide line, the final empty line, multi-range edits,
line joins and a reload above the editing limit.

## Dense syntax

The opt-in `testDenseColoring` resets a native text view and applies
precomputed, alternating number and punctuation spans. It deliberately
raises the scanner cap in the test so the baseline remains reproducible.
Thirty Release trials on the same machine included text assignment and
foreground attributes, excluding scanning, visible layout and compositor
work. Times are in milliseconds.

| Spans | P50 | P95 | Max |
| ---: | ---: | ---: | ---: |
| 4,000 | 1.760 | 2.003 | 15.523 |
| 8,000 | 3.625 | 3.683 | 3.737 |
| 16,000 | 7.229 | 7.346 | 7.386 |
| 32,000 | 14.260 | 15.434 | 16.151 |
| 100,000 | 29.382 | 30.017 | 30.081 |

The production cap is 16,000 spans to leave time for layout and other UI
work. The scanner stops on the first excess span. The source remains
plain and a current tab reports the limit. A new edit can re-enable
coloring. The same budget applies to the app and preview extension.

## Full document encoding and decoding

`EditorPerformanceChecks.testFileIO` uses an exact 10 MiB local file per
encoding, warm cache, Release and 30 trials on the same M4. UTF-8 uses
ASCII. The UTF-16 variants include Chinese and supplementary scalars.
Times are in milliseconds. Read includes the strict decode and digest.
Unchanged Save includes encoding, reading and checking the original, and
the output digest. It skips physical replacement when the bytes match.
These figures exclude the window, file chooser and storage latency of a
changed write.

| Operation | Before P50 | Before P95 | After P50 | After P95 | After max |
| --- | ---: | ---: | ---: | ---: | ---: |
| UTF-8 read | 4.439 | 4.473 | 4.696 | 4.780 | 5.122 |
| UTF-8 unchanged save | 7.372 | 8.296 | 7.368 | 7.542 | 8.845 |
| UTF-16 LE read | 299.536 | 312.172 | 33.769 | 35.273 | 35.938 |
| UTF-16 LE unchanged save | 232.525 | 307.863 | 11.525 | 12.536 | 13.342 |
| UTF-16 BE read | 303.280 | 340.559 | 34.781 | 35.880 | 35.945 |
| UTF-16 BE unchanged save | 243.530 | 258.633 | 12.561 | 13.475 | 14.445 |

The baseline uses production code at `071a1c1`. The second run includes the
[leading character fix](text-conversion-validation.md) and bulk UTF-16
conversion via the system codec. An odd trailing byte is rejected before
decoding. Both endiannesses must reproduce every input byte. Tests include
unpaired surrogates, U+0000, U+FEFF, noncharacters and U+10FFFF.

### External change checks

The file observer and Save As destination capture now consume the same bounded
reader in chunks of at most 1 MiB. Only a path-bound byte count and digest
return to the observer. This avoids decoding the entire source on activation
or when a sibling file changes. The window refreshes only on a change to the
indicator. An explicit Reload still reads and validates the full document.

In a separate 30-trial run of `testFileIO` with identical files, the median
snapshot took 4.192 ms for ASCII, 3.575 ms for UTF-16 LE and 3.542 ms for
UTF-16 BE. Full reads in that same run took 4.867, 33.555 and 34.576 ms.
The test checks every result against the path-bound snapshot from Save.
Other tests cover cancellation, sizes around chunk boundaries, invalid
bytes at EOF, missing files and replacement by a same-content symlink.

### Changed files and the save panel

`EditorPerformanceChecks.testChangedSave` replaces the final UTF-16 unit
of a private file with an alternating ASCII digit before each Save. Each
trial verifies a changed disk snapshot and an unchanged byte count. The
test compares the final on-disk contents to the editor after 30 writes.
It also times the save panel's snapshot of the same file before each edit.
This opt-in test writes approximately 630 MiB of temporary data per run.
It never changes an input fixture.

At `4c1cd64` on the local M4 and APFS volume, a warm Release run measured
the following times in milliseconds. Save includes AppKit text access,
conversion, conflict checks, file replacement and synchronous tab and
recovery-state checks. Timing excludes opening the sheet, the user edit,
waiting for a window draw and asynchronous recovery and observer work.

| Input | Destination P50 | Destination P95 | Save P50 | Save P95 | Save max |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 MiB UTF-8, ASCII | 0.641 | 1.798 | 7.375 | 9.907 | 11.793 |
| 10 MiB UTF-8, ASCII | 4.374 | 6.608 | 58.156 | 70.079 | 79.845 |
| 10 MiB UTF-16 LE, Chinese and emoji | 3.993 | 4.335 | 12.826 | 14.011 | 14.485 |

The unchanged-file benchmark passes a native Swift String. The editor
supplies text backed by AppKit. On the 10 MiB ASCII text, measuring
the UTF-8 length and then creating Data separately from that backing
store consumed about 36 ms in a standalone diagnostic.

For AppKit-backed UTF-8 text the writer now asks Core Foundation to
transcode directly into a bounded buffer, with replacement disabled. A
partial result cannot be written. Only the failure path needs an extra
length calculation. Swift-native contiguous UTF-8 and UTF-16 files retain
their original conversion path. Two more 30-trial runs measured the
following end-to-end save operations in the same test.

| Input | Run 1 P50 | Run 1 P95 | Run 1 max | Run 2 P50 | Run 2 P95 | Run 2 max |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 MiB UTF-8 | 5.487 | 7.146 | 7.663 | 4.147 | 4.743 | 4.808 |
| 10 MiB UTF-8 | 35.425 | 41.519 | 64.974 | 33.654 | 35.095 | 35.903 |
| 10 MiB UTF-16 LE | 14.357 | 19.326 | 32.368 | 15.310 | 17.087 | 17.163 |

The UTF-16 control also varied between runs. Ordinary Save remains
synchronous. Slower drives, cloud-backed paths, other file systems and
cold storage need independent measurements. A regression test checks
literal bytes from edited AppKit storage, including a supplementary
scalar ending exactly at the 10 MiB boundary with and without a BOM.
One extra byte causes the entire save to fail and preserves the original.
