# Save destination consent and race validation

## Case changes and directory replacement, December 30

An APFS case-only rename followed by another writer replacing the file
could make a second tab's Save As miss the open owner. Destination
checks now use the naming rules of the containing volume as well as
the existing file identity checks. On case-insensitive APFS the tab
keeps its original baseline until a manual reload. The reload accepts
the corrected spelling, updates the watch, and rejects a redirected
symbolic link. On case-sensitive APFS two distinct names can coexist.

`DocumentDestinationIdentityTests`, `DocumentReloadTests` and the
isolated volume checks exercise these cases. `DocumentFileObservationTests`
also replaces a parent directory, leaves it empty through the coalesced
event, and writes the watched name later. Folivyn reopens the watch
when the replacement directory exists. If the directory is still missing,
activation and pre-save checks remain important. No watcher grants
permission to replace a file or discard edits.

## Process exit during Save, December 30

`InterruptedSaveTests` launches disposable XCTest subprocesses in a
private temporary directory. Each one writes a recovery generation
containing edits newer than the snapshot being published. It then uses
the normal document writer, with an immediate process exit at one of
three boundaries. The parent checks the exit status, exact UTF-8 BOM,
combining accent, supplementary character, CRLF and recovery contents.

| Exit point | Destination on restart | Remaining staged files |
| --- | --- | --- |
| New file, after sync and before rename | Absent | One complete staged file |
| Existing file, after sync and before rename | Original bytes | One complete staged file |
| Existing file, immediately after successful replacement | New bytes | None |

In each case the prior recovery generation was readable with its
encoding and origin hint. An abrupt exit bypasses normal temporary
file cleanup. A hidden `.folivyn-<UUID>.tmp` beside the destination can
contain unpublished text. Folivyn does not remove unknown files by
matching their names at launch. The fixture cleans up its own private
directory. These checks exercise process exit on local APFS. They do
not cover storage failure during a write, power loss, or recovery of
keystrokes that have never reached a snapshot.

## Ordinary Save while editing, 2026-12-30

For an open file, Save captures an immutable copy of the text and
the original path and disk snapshot. Encoding, validating the path,
comparing the current bytes, staging, sync and replacement run on a worker.
A repeated Save keeps at most one additional requested snapshot. Each
success becomes the next expected disk version. Changes after the most
recent request remain unsaved. Close and Quit wait for the outcome, then
repeat the unsaved check. A failed write drops queued requests, leaves
the live text alone and cancels that close. Cancellation is cooperative.
A rename that has already succeeded is reflected in the baseline.

The tests block a writer for 200 ms and exercise editing, repeated saves,
canonical Unicode equivalents, Undo, draft recovery, two-tab conflicts
and cancellation before and after replacement. A controlled pause
isolates the scheduling behavior. Physical slow devices and cloud storage
remain unmeasured. Save As, the synchronous filename confirmation callback,
the reload-copy path and saving from a close prompt retain their modal flow.

In the network-denied Simplified Chinese Release, typing one extra
character in a 10 MiB file kept Go to Line available. Save offered
export. Cancelling, changing the first byte at the original length,
then pressing Command-S and Command-W closed only that tab. A byte
comparison verified the entire file. Pasting Chinese and emoji into
a second file, then pressing Command-S and Command-Q, retained the UTF-8
BOM and CRLF exactly. The isolated recovery folder contained only its lock.

## Mounted APFS checks, 2026-12-30

Run `./scripts/verify-volumes.sh` on macOS to build an opt-in Release
test and create a private 128 MiB case-sensitive sparse image. Its three
checks passed on macOS 26.5.1, Apple M4. The script detaches the image on
exit. The ordinary test suite never mounts an image.

- Two real files differing only by case opened as distinct destinations.
  A symlink to the upper-case name deduplicated with its target. Editing
  the other file left the original UTF-16 BE BOM, emoji and CRLF intact.
- Remounting the same image read-only allowed a read and refused both
  replacement and creation.
- After remounting writable, reserving 123 MiB on that image left too little
  room to stage an 8 MiB write. Save, Save As to an absent path and streaming
  export failed. No output or staging file remained. Releasing the reserved
  space let the same request succeed and Undo restored the previous text.

Both failure cases checked the original disk snapshot, current editor
contents, unsaved state and undo history. The new-file writes exercise
the writer directly. This covers capacity exhaustion on APFS only.
It does not simulate power loss or verify cloud providers.

## First save and path spelling, 2026-12-30

On case-insensitive APFS, a new file saved through an alternate spelling
of its parent directory kept that spelling in its snapshot. Reopening it
resolved the actual case, so the second Save incorrectly reported a
conflict. Resolving the existing directory separately gives both actions
the same destination. Tests cover a case-sensitive volume's distinct-path
behavior conditionally. That branch was not exercised on this volume.

The save panel also checks a still-missing filename through a linked
folder. Save and Export reject a newly redirected parent at the point
where an already confirmed path enters the writer. An oversized recovery
draft uses the same export path and cannot reuse its original name or an
open document's path. The checks below describe the remaining rename race.

## Existing files on local APFS, 2026-12-30

Regression tests reproduced two problems with the previous Foundation
atomic write. It lost a synthetic Finder tag, a custom xattr, a BSD flag,
an ACL and the creation time. It could also replace a read-only file in
a writable directory. The tests use newly created files owned by the
test process. No existing user documents or directory permissions change.

The save path now holds the checked source descriptor through publication.
It writes a separate file in the same directory, copies metadata with
`fcopyfile`, refreshes the modification time, checks ownership, mode, flags
and ACL, and syncs the staged file. Immediately before renaming, it checks
the directory entry and original path against the observed identity and
change times. Unchanged bytes skip replacement. The test set verifies
creation time, a synthetic Finder tag, a custom binary attribute, an ACL,
an executable mode, ownership, the no-dump flag and updated mtime.

The 64 focused tests passed, including late in-place writes, replacement,
deletion, parent rename, mode or link changes, and an injected ENOSPC
error after sync. Existing destinations with multiple links, missing write
permission, another owner, set-ID bits, compressed data or restricted flags
are refused. Use a new name to save a copy.

These checks do not provide a filesystem compare-and-swap. Another writer
could race the final check. A simulated full-disk error is not a power-loss
test. Directory durability, other volumes, cloud eviction, all possible
resource forks and system-managed attributes remain unverified.

## Exporting edits beyond the normal save limit

2026-12-30, Apple M4, macOS 26.5.1, Release build with networking denied.
In English, inserting `1` before the first character of the 10 MiB Python
sample triggered an export offer on Save. Cancel preserved the edit. Close
Tab → Save → Export a Copy wrote exactly 10,485,761 bytes. The result
matched `1` followed by every original byte (SHA-256
`62bb62a197ab05c49390fd4dc08d6f12a99e8436e35f5e200a6bf6fccd2b8210`).
The original hash was unchanged. The tab stayed open with its dirty marker.
Undo restored the unmodified state.

In Simplified Chinese, reopening the copy showed a partial read-only preview,
the correct first line and full size. Save, Save As and Export were disabled.
Export of the small UTF-16 BE fixture retained the BOM, CRLF and mixed
Unicode byte for byte. The suggested name used a localized suffix before
the extension. The original tab remained clean with its original URL.

The writer checks cancellation before publication. The copy always uses
exclusive creation, even if the save panel offered Replace. Completion of
an export never commits a pending reload, close or quit.

## Redirected path retest on 2026-12-30

Two regression tests reproduced a missed change notification and a write
to an unintended file. The original name became a symbolic link to another
file with identical bytes. The old digest alone accepted both. Snapshots
now include the canonical URL captured at read or panel confirmation.
Ordinary Save retains that expectation even when the path changes, and
Reload checks it before adopting a new document.

The 67 focused file, session and observation tests passed after the fix.
Opening an existing symlink explicitly still follows it. An atomic replacement
at the same path with the same bytes still permits a subsequent save. These
checks do not close the race between final validation and replacement.

## Initial save panel validation

2026-11-04, Apple M4 / macOS 26.5.1, local arm64 Release app.

## Corrected behavior

Previously, choosing any Save As location passed unconditional overwrite consent
to the file layer, even for a filename that did not exist. A separate process
could create that filename between the existence check and atomic replacement.

New destinations without overwrite consent now use an exclusive temporary file
in the same directory, complete writes and file synchronization, then an atomic
`RENAME_EXCL` publication. An occupied target produces a conflict, with no fallback
to an overwriting rename. Temporary cleanup checks descriptor identity.

The save panel captures absence or a bounded raw-byte snapshot in its confirmed
filename callback, before macOS may display Replace. It validates the final URL
against that capture and does not silently recapture after confirmation. First
Save, Save As and Reload > Save a Copy use this expectation. Same-file saves keep
their original document snapshot. A conflict on a different Save As target does
not falsely mark the open source as externally changed.

## Automated checks

New files and exports recheck that the directory at the chosen path still
matches the open parent descriptor before publishing. Moving the parent
in the checkpoint and replacing it with a fresh folder or a symlink
previously returned success and left the file in the moved directory.
Both cases now return a conflict with neither file nor staged data left
behind. A rename by another process after this check is still possible.

On 2026-12-30 the reader used by Open, Reload and destination checks was
hardened against a file being replaced between path inspection and opening.
It now opens without waiting for a FIFO writer, rejects a newly substituted
final symlink and checks the type and size of the opened descriptor. A symlink
already present when the path is resolved still works. Reads stop after at
most 10 MiB plus one detection byte, even if the file grows during reading.

Nine new tests simulate these changes, including deletion, a directory swap,
replacement after opening and growth to 100 MiB. All **286 tests** passed
both normally and with networking denied on the same Mac. The Release build
passed strict nested signature verification. This checks the file actually
opened. A regular file can still change in place or stall on a slow volume.

Earlier checks from November follow.

- Eight new core tests cover competing files, symlinks and directories at a
  deterministic pre-publication checkpoint; abort cleanup; replaced temporary
  names; empty/Unicode content in all four encodings; existing-save behavior;
  and a parent directory allowing write/search but not directory listing.
- Seven panel-choice tests cover post-confirmation creation, changed existing
  contents, binary targets without decoding, filename and symlink mismatch,
  resource/type failures, confirmation reset and retained capture errors.
- The complete **277-test** suite passes normally and with `network*` denied:
  `build/save-choice-complete-tests.log`, `build/save-choice-complete-offline.log`.

## Native checks

The Simplified Chinese app ran with networking denied and an isolated recovery
directory. A new document containing `draft 中文 🦊\r\n` saved to a fresh path;
exact UTF-8 bytes and clean status were verified.

Save As then selected an existing synthetic target. While macOS's Replace
question was visible, the target was externally changed. Clicking Replace led to
Folivyn's conflict alert. Cancel preserved the source tab, source bytes and newer
target bytes, without adding a false external-change warning to the source.

An unchanged existing target was replaced normally after native confirmation.
Finally, a local edit was saved to a fresh copy through Reload > Save a Copy;
the copy retained exact mixed CRLF/LF Unicode text, and the source reloaded its
original clean content. The application quit normally.

## Bounds and provenance

Capturing an existing replacement target uses the current 10 MiB raw read limit.
A larger target is rejected safely instead of allocating an unbounded snapshot.
Another writer can still intervene after the last check before replacement.
The [existing-file metadata checks](#existing-files-on-local-apfs-2026-12-30) apply to the tested
local volume. Directory sync, power-loss durability and cloud or network
filesystems need separate checks. An unsupported exclusive rename fails closed. Tests simulate a failed
checkpoint; they do not fill the user's disk or prove behavior under real power loss.

The implementation was written independently using the local macOS `rename(2)`,
`open(2)` and SDK contracts and Apple's
[confirmed filename delegate callback](https://developer.apple.com/documentation/appkit/nsopensavepaneldelegate/panel(_:userenteredfilename:confirmed:)).
No external implementation or fixture was copied. These checks do not establish
worldwide originality or complete the broader durability gate.
