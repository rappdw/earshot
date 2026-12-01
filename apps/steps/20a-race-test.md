# Step 20a: Make the transcript race test match the guarantee

No operator decision is needed. No source file changes. `.github/` and
`apps/ci/ci.yml` do not change. Written directly from the brief in
`apps/PLAN.md` (no separate planning pass).

## Goal

`MacTranscriberRaceTests.aCLIWriterRacingTheCleanupNeverLosesItsJSON` asserts
only what DESIGN 4.11 and the step 20 plan guarantee, so it is reliable on
Linux and macOS, and a failure says enough to be diagnosed from the log.

## Diagnosis

Facts checked (swift-foundation `Data+Writing.swift`, Apple's `Data.write`
and `WritingOptions.atomic` documentation):

- `Data.write(to:)` without `.atomic` writes in place: `open(path,
  O_WRONLY|O_CREAT|O_TRUNC)`, then writes. It never creates a temporary file
  or renames. `.withoutOverwriting` adds `O_EXCL`.
- `.atomic` writes `.dat.nosync<pid>.XXXXXX` in the same folder and
  `renameat`s it over the target. The target is never absent, except in the
  EINVAL fallback (DOS file systems, not APFS).

Code under test: after our json is published and our md write fails,
`removeIfUnchanged` renames the json to a hidden name, compares device, inode
and bytes, then `unlink`s it (ours) or `link`s it back (not ours). Walking
every writer interleaving against that sequence:

- Atomic writer: never opens our inode. It either replaces our json before we
  rename (we find a foreign inode and link it back) or creates the name after
  we renamed ours aside (we unlink only our hidden file). No loss.
- In-place writer whose `open()` has returned before our rename: `O_TRUNC`
  has already truncated our inode, so our byte compare fails, the file is
  linked back, and the writer's later writes land in it safely. Guaranteed,
  however late its `write` comes (before or after our compare).
- In-place writer that finishes before the rename: foreign bytes, linked back.
  No loss.
- In-place writer that opens after the rename: creates a new file at the name;
  we unlink only the hidden file. No loss.
- In-place writer still inside `open()`: it resolved the path to our inode
  before our rename, and its truncation applies after our compare (we saw our
  bytes, then unlink the inode it truncates and writes into). Loss. This is the
  step 20 accepted residual, and this is its exact window: a writer still
  inside `open()`, not a writer that merely holds a handle. Two writers
  without a lock cannot close it.

I found no other loss: `unlink` is only reached for a hidden file that has our
inode and our exact bytes, and every other branch leaves a file at the name
or, when the name is taken, one there already.

The old test chose atomic or in-place at random with a delay of 0 to 400
microseconds, so in-place iterations could land a writer inside `open()` at
our rename and asserted the residual. The window is very narrow (a few
syscall-internal steps), so why CI's macOS job hit it twice in a row is not
proven. Possibilities are slower thread scheduling or a slower `open` on
Darwin, but nothing here shows either. Confidence that the failure is the
residual and not a new loss: moderate, from the code walk only. If CI still
fails with the new test, its message lists the writer, delay, md state and
folder (hidden files included), which will separate the two.

## Changes

Test only: `apps/EarshotCore/Tests/EarshotCoreTests/MacTranscriberRaceTests.swift`,
`aCLIWriterRacingTheCleanupNeverLosesItsJSON` and its private helpers. The
deterministic tests and all other tests are untouched. No source change, so
there is no new source test.

## Tests

500 seeded iterations, a quarter with md free. With md blocked each iteration
picks one of six writers, all guaranteed:

- `atomicConcurrent`: atomic write on a thread from the between-files hook.
- `inPlaceBefore`: in-place write finished in the between-files hook.
- `inPlaceAfter`: in-place write on a thread started in `.discarding`.
- `inPlaceInDiscarding`: in-place write done synchronously in `.discarding`
  (the name is absent, so the write creates a new file; unlinking the public
  name instead of the hidden one would delete it).
- `openedThenWrittenFromThread`: `open(O_TRUNC)` synchronously in the
  between-files hook, written later from a thread with a random delay.
- `openedThenWrittenInDiscarding`: opened and truncated in the between-files
  hook, written in `.discarding`, after the rename and before our compare.

With md free the writer is atomic or in place and nothing of ours is removed.

Asserted: `transcript.json` exists; with md blocked it holds the CLI's bytes
and no `.transcript.json.discard-*` file is left. A failure message gives the
iteration, writer, delay, whether md was blocked and the sorted folder listing
(hidden files included). The residual is not produced and not asserted.

Mutants run in a scratch copy, each turning the race suite red: check and
unlink at the public name with no rename aside (red through the deterministic
`fileSwappedAfterTheRenameEndsAtThePublicName` and
`swappedFileStaysHiddenWhenTheNameIsTaken`), `unlink(url.path)` in place of
`unlink(hidden.path)` (red through the concurrent test), the byte check
dropped (concurrent and deterministic), the link-back dropped (concurrent and
deterministic).

## Verification

- `swift test --filter MacTranscriberRaceTests` 30 times in a row on Linux:
  30 passes.
- `make check`: see the final report.
- Only CI's macOS job can show that the failure is gone there.
