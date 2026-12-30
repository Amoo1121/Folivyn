# Read-only preview and file observation validation

## Searching a bounded preview, December 30

The editor displays the truncation warning above the text. The footer
identifies the byte and line budget, encoding and byte counts. In an
offline Release run, a 13,390,018-byte log contained three occurrences
of a synthetic marker. Two were within the first 2,000 lines and one
was beyond the cutoff. The native find bar counted exactly two.
Command-Option-F exposed no Replace control, and Save stayed disabled.
After Command-R closed the search bar, the Simplified Chinese window
returned focus to the preview. Page Down scrolled its visible text.

A separate AppKit test includes Chinese and emoji. It checks forward
and backward navigation, wraparound, every replacement action, an
empty hidden editor buffer, exact original bytes and a subsequent
unavailable file. This search covers only the displayed prefix. Quick
Look is a separate extension.

## Real directory replacement and conflicts, December 30

On `96ed0f1` we hid the network-denied editor with an unsaved change,
moved the parent directory aside, recreated the original path and
replaced the file atomically several times. Returning to Folivyn showed
the changed-on-disk warning and the original local edit. Save offered
Cancel or Save As. Cancel kept the draft, and Discard Changes and Reload
read the latest bytes at that path. Another atomic replacement while
the tab was in the background raised the warning again. A clean Reload
read that last version. The native observation does not distinguish the
file event from the activation check. An isolated controller test
exercises the directory reattachment path.

## Keeping the caret on reload, December 30

On the installed build from `393837f`, replacing the first line with a
longer one moved a second-line caret into the header after Command-R.
The old offset was 9 UTF-16 units. The new second line began at 18.

At `2716cb3` the worker prepares the new line index with the read. The
editor maps both ends of the selection that is current at completion,
reusing the new index for the gutter. It preserves logical line numbers
and character columns within the column-count budget. Shortened lines
clamp at their end. Missing lines clamp to the end of the file. Long
columns use bounded UTF-16 placement and failed indexing falls back to
clamped offsets. The editor avoids splitting a composed character or
CRLF. This does not track a statement moved to a different line.

Six tests cover the original failure, a selection changed while a read
was pending, equal-length updates with different line breaks, mixed
separators, shorter files, the indexing limit, long columns and Unicode.
The installed app repeated the original Finder workflow. It saved the
36 expected UTF-8 bytes including BOM, CRLF, Chinese and an emoji. An
external atomic replacement produced a 47-byte file and the on-disk
change warning. Command-R displayed the new text at line 2, column 1.
Inserting a comment prefix affected only that line. Undo returned to
a clean tab and the file still matched the 47 external bytes after quit.

## Optimized reload snapshots, December 30

The full Release suite found a stale reload which the Debug run missed.
Changing the first character of a local draft from precomposed to
decomposed text directly in text storage kept the session revision
unchanged. The optimized bridge from the text view's string to NSString
retained the mutable backing store. Both sides of the final comparison
then reflected the new text and Reload wrongly replaced it with disk data.

SavedText now explicitly creates an immutable string. Tests cover both
TextKit paths, equal-length and different-length replacements, equivalent
Unicode spellings, an 8,191-unit prefix and a 1 MiB ASCII prefix. Separate
checks capture a saved file, recovery content and an export, edit the
storage and compare against the exact pre-edit text and bytes. Those three
paths retained the expected data in the original experiment as well.
The focused 53 tests passed in Debug and Release after the fix.

## Background reload, December 30

Editable tabs read a new version off the main actor. The request captures
the revision, disk identity and exact UTF-16 text before a discard or copy
decision. A later edit, undo, save, close, superseding request or switch to
another tab cancels it. The callback also checks the active tab, input
composition, pending cell or line edit and sheet state. A file that now
requires preview leaves the full working document and undo stack intact.

Five controlled tests cover successful application, late results, direct
text-storage changes, marked text, composition during confirmation,
ineligible tabs, and binary, missing or redirected targets. All 42 focused
checks passed. The network-denied Simplified Chinese build opened a UTF-8
CRLF Python file. A local Chinese and emoji draft survived an external
atomic replacement with a UTF-16 LE BOM, LF file. The window showed both
unsaved and changed-on-disk indicators. Cancelling Cmd-R retained them.
Confirming discard via the toolbar then displayed the new text, encoding
and line endings. Cmd-Z did not bring back the old text. The external
bytes were unchanged after quit.

Adding a space to the 1 MiB single-line JSON showed the localized tree
size limit with no syntax-error navigation. Undo restored the two-value
tree, the clean indicator and the original bytes.

## Earlier acceptance

2026-11-04, Apple M4 arm64, macOS 26.5.1, Xcode 26.6. These results
cover the local development build, not a notarized release or macOS 14.
Synthetic files live in the ignored `build/validation-runs/20261104-preview`.

## Native checks with networking denied

The main app was launched using `sandbox-exec` with `(deny network*)`, in English.

- A 100 MiB log opened in a distinct read-only tab, showing exactly 204,800
  displayed bytes and the 104,857,600-byte source size. The prefix and 200 KiB /
  2,000-line limits were visible. Save was disabled; Command-S, Shift-Command-S
  and paste left the view unchanged. The editable session's source remains empty.
- NUL/control data and invalid UTF-8 opened as unavailable previews with specific
  errors. No replacement decoding or writable document was created.
- Switching between preview and editable tabs kept each source separate. After
  an external prefix change, Reload displayed `RELOADED LARGE PREVIEW` while
  retaining the read-only limit and disabled Save state.
- With the editor frontmost, a plain write and an atomic path replacement each
  updated the external-change warning without Save, Reload or activation. Text
  stayed at the prior baseline until explicitly reloaded.
- With local edits, Reload > Save a Copy to an already-open binary preview was
  refused after the native replacement dialog. The target's original 18 bytes
  were verified unchanged. Local edits remained in the source tab.
- Replacing the source with NUL-containing data, then choosing Discard and Reload,
  produced a read-only-required message and retained the complete local draft.
  Saving that draft to a fresh path preserved exact UTF-8 and CRLF bytes.
- The Python fixture visibly showed current-line shading, correctly positioned
  paired parentheses, line numbers, Chinese and Emoji. Selection/caret navigation
  created no dirty state.

A second denied-network launch in Simplified Chinese verified the 100 MiB
prefix, byte counts, disabled Save and binary-control error in the translated UI.

Finder Space was separately rechecked after unlock against the existing 10 MiB
Python fixture. The actual Finder panel displayed `Folivyn · Read-only preview`
and the partial-preview budget. This Finder run was not independently launched
under a deny-network sandbox; the main-app offline evidence must not be treated
as extension first-use offline evidence.

## Automated coverage

FileOpeningDecision's 8 new tests cover strict UTF-8/UTF-16 classification,
control characters after decoding, oversized files and symlinks, invalid paths,
readonly session source/undo isolation, and cancellation before a task begins.
All 8 also pass with networking denied. The 18-test preview/presentation set passes.

DocumentFileObservation has 7 race/lifecycle tests; two session-integration tests
cover first-save binding and readonly exclusion. Real file tests include atomic
replacement, deletion/recreation, and parent-directory reconnection. A blocked
reader verifies one active read plus one coalesced follow-up, stale Save As/save/
reload results, stop and deallocation. The 9-test set passes.

The first combined run found one offscreen decoration test failure: the baseline
image already contained the new session-owned decoration. The fixture now
explicitly disables that controller before capturing the unadorned baseline;
the pixel assertion is retained. A production attachment check also prevents a
superseded controller from restarting. The resulting combined suite passes
208 tests (`build/decorations-complete-tests.log`). The same compiled bundle
also passes all 208 tests with network access denied (`build/preview-complete-offline.log`).
The initial offline command lacked DEVELOPER_DIR, so the two child-process
recovery tests could not locate xctest; rerunning with the explicit Xcode path
resolved that invocation error.

## Limits

Previewing is a bounded prefix, not indexed navigation/search over an entire
large file. A cancelled worker cannot publish stale results, but an already
blocked filesystem read may need to return before its worker exits. File metadata
is observed separately from prefix content. Preview tabs reload manually.

File events are hints and may be coalesced; fresh bounded reads compare against
the session baseline. This does not eliminate every cross-process save race or
establish network/cloud-volume behavior. When Folivyn is itself the default or no
other app is registered, the read-only action is labeled Show in Finder.
It never calls back into the same editor or silently changes a reveal to
an external launch. Tests simulate an association change in each direction.
External third-party apps were not launched as part of these tests.

The [recovery record](recovery-validation.md) covers startup and interrupted sessions. Broader acceptance and release gates remain in the
[implementation map](implementation-status.md).
