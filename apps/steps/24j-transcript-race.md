# Step 24j: Transcript cleanup race

No section 2 decision changes and no operator question is open. **One
`DESIGN.md` change (4.11, already made by this plan, see Deviations). No
workflow, `apps/ci/ci.yml`, `Makefile` or script change; no host action.**
Nothing under `bin/`, `python/`, `tests/`, `etc/` or `install.sh` changes.
Step 24h (PR #44) does not touch EarshotCore; once this step is on `apps`, 24h
is rebased and its CI re-run.

## 1. Outcome

- The root cause of the CI failure is known and pinned by a deterministic
  test: on macOS, Foundation's `Data.write(to:options: .atomic)` follows a
  file that has one link to that file's *current* path and renames its new
  file onto that path. If the app renames its own `transcript.json` aside
  while such a writer is resolving the name, the writer's JSON lands on the
  app's hidden `.transcript.json.discard-<UUID>` name after the app has
  removed it. The folder is left with no `transcript.json` and a discard file
  holding the writer's JSON, exactly as CI shows.
- The fix: the temporary file that published the app's `transcript.json`
  keeps its hard link until the write ends. While the app may still rename or
  remove its json, that file has two links, so the path-following writer
  uses the path it was given (`transcript.json`) and the existing step 20/20a
  guarantees apply again.
- A new test fake, `PathFollowingAtomicWriter`, does what Foundation's Darwin
  atomic write does, step by step, so the losing interleaving runs on Linux
  and macOS without timing. It fails on today's code (listing identical to
  CI's) and passes after the fix.
- The randomized `aCLIWriterRacingTheCleanupNeverLosesItsJSON` is unchanged
  and passes; `make check` and CI pass.

## 2. Findings

### 2.1 The code as it is (read)

- `ExclusiveFile.publish` (`apps/EarshotCore/Sources/EarshotCore/ExclusiveFile.swift`)
  writes a temporary `.transcript.json.tmp-<UUID>`, fsyncs it, `link`s it to
  the target, and **unlinks the temporary in a `defer`** before returning. So
  when `publish` returns, the app's `transcript.json` has exactly one link.
- `MacTranscriber.publish` (`MacTranscriber.swift` ~608–647): json via
  `ExclusiveFile.publish`, hook `.betweenFiles`, md via `ExclusiveFile.publish`;
  if md throws, `ExclusiveFile.removeIfUnchanged(jsonURL, …) { hook(.discarding) }`.
- `removeIfUnchanged`: `rename(json → hidden)`; `afterRename()`
  (`.discarding`); if `lstat(hidden)` has our device+inode and its bytes are
  ours, `unlink(hidden)` → `.removed`; else `link(hidden, json)` then
  `unlink(hidden)` → `.restored`; else `.keptHidden`.
- The failing CI iteration: writer `atomicConcurrent` (an
  `Data.write(.atomic)` on a thread, started at `.betweenFiles` after
  `usleep(122)`), md blocked by a directory. Final folder
  `[".earmark.json", ".transcript.json.discard-<UUID>", "far_remote.flac",
  "meeting.json", "transcript.md"]`. No `.dat.nosync*` temporary is left, so
  the writer's rename succeeded; no `transcript.json` exists; one discard
  file exists.
- With a writer that renames onto the path string it was given, this state is
  unreachable (walk below), so the writer is not doing that on macOS.
  - Writer renames before our `rename`: the hidden file is the writer's,
    the check fails, it is linked back → `transcript.json` = writer's.
  - Writer renames after our `rename`: it creates `transcript.json`; we
    unlink only our hidden file → `transcript.json` = writer's.
  - `.keptHidden` needs `transcript.json` present at link-back, and an atomic
    writer never removes a name, so `transcript.json` would still exist.
  The 20a analysis is right for Linux Foundation. It is wrong for Darwin
  Foundation.

### 2.2 How Darwin Foundation's atomic write behaves (read from source)

Fetched `Sources/FoundationEssentials/Data/Data+Writing.swift` from
`swiftlang/swift-foundation` at `swift-6.0-RELEASE`, `release/6.1`,
`release/6.2`, `release/6.3`, `release/6.3.1`, `release/6.4.x` and `main`,
plus the history of that file (blobless clone, `git log -S`).

- 6.0 to 6.3.1, `writeToFileAux`, under `#if FOUNDATION_FRAMEWORK` (the
  build that ships as macOS's Foundation; Linux takes the `#else` branch):

  ```swift
  var newPath = inPath.path
  let result = getattrlist(inPath, &attrs /* OBJTYPE|ACCESSMASK|FULLPATH, LINKCOUNT */, …, FSOPT_NOFOLLOW)
  if result == 0 {
      mode = …
      if fileType == VREG && !(nlink > 1) {
          newPath = String(cString: fullPathBuf)   // the file's current path
      }
  }
  … create temporary next to the target, write, fsync …
  rename(auxPath, newPath)
  ```

  So when the target is a regular file with **one** link, the rename goes to
  whatever path the kernel reports for that file inside `getattrlist`, not to
  the path the caller passed. `getattrlist` looks the path up first and builds
  `ATTR_CMN_FULLPATH` from the vnode afterwards, inside the same call. If
  another thread renames the file in between, the reported path is the new
  name.
- Commit `19afe00` (2026-03-10, radar 158029544, "Use FSOPT_UNIQUE in
  getattrlist when writing files atomically", on `main` only, not in any
  `release/6.3*` branch) drops the `nlink > 1` test and adds `FSOPT_UNIQUE`,
  tolerating `ENOTCAPABLE`. Per its own comment, `FSOPT_UNIQUE` makes
  `getattrlist` refuse a file with more than one link. The refusal is
  tolerated and `newPath` stays the caller's path. Same rule, other wording:
  one link means follow the file, two or more means use the given path.
- Commit `67f9c74`/`a1df314` (#2161, `release/6.4.x` and `main`) removed
  `getattrlist`/`FULLPATH`. It now uses `fstatat` + `renameat(destDirfd,
  basename)`, which never follows the file. A macOS whose Foundation has this
  code would not show the bug.
- CI's `macos-26` runner uses the system Foundation of macOS 26. That is
  6.2/6.3-era, or an Apple-internal build with `19afe00`, and either one
  follows a singly-linked file. **Not checkable here:** which exact build the
  runner has. Both possible builds behave the same for this plan.

### 2.3 The losing interleaving (exact)

App thread A (cleanup after the md failure), writer thread W
(`Data.write(.atomic)` to `<folder>/transcript.json`):

1. A: `ExclusiveFile.publish(json)` links the temporary to `transcript.json`
   and unlinks the temporary. Our file now has nlink 1.
2. A: md publish fails (md is a directory). W was started at `.betweenFiles`
   and is past its `usleep`.
3. W: `getattrlist("…/transcript.json")` looks the name up and gets **our**
   file.
4. A: `rename(transcript.json → .transcript.json.discard-U)`.
5. W (same `getattrlist` call): builds FULLPATH from the file and gets
   `…/.transcript.json.discard-U`. nlink is 1, so `newPath` = the hidden
   path.
6. A: the check finds our inode and our bytes, then `unlink(hidden)` →
   `.removed`. `transcript.json` is absent; the app reports
   `failed(couldNotSave)`.
7. W: creates `.dat.nosync<pid>.XXXXXX`, writes, fsyncs, and
   `rename(temp → …/.transcript.json.discard-U)`. That creates the hidden
   name again with the writer's JSON.

Result: no `transcript.json`, one `.transcript.json.discard-U` with
`cli json`. That is exactly CI's listing and both of its failed
expectations. A variant loses silently: step 7 lands between the check and
the unlink in step 6, so the app unlinks the writer's file and leaves no
discard. The same fix closes it.

Why it started now: the window is W's lookup-to-path-build gap inside one
system call, overlapping A's `rename`. The seed is fixed, so iteration 321
always gets the same writer, delay (122 µs) and md state. Whether W lands in
the gap depends on how fast the runner is. A runner image or OS update that
shifted those microseconds explains why it hit on every attempt from then on.
That last part is inference; the mechanism itself is reproduced (2.4).

### 2.4 Probes run in this sandbox (Swift 6.0.3, Linux)

The sandbox scratch copy of `apps/EarshotCore` sat in a mirror of the repo
layout, with `tests/` and `apps/contract` symlinked so the fixtures resolve.

- **Reproduction.** A test fake that emulates 2.2 step by step: `open(json,
  O_RDONLY)` at `.betweenFiles` (the lookup, step 3). At `.discarding`
  (after our rename, step 5), it `fstat`s the fd for nlink and, if nlink ≤ 1,
  scans the folder for an entry with the same device and inode (the current
  path). After `settle`, it writes a temporary and renames it onto the
  resolved path (step 7). On **today's code** it failed with the resolved
  path `…/.transcript.json.discard-<UUID>` and listing
  `[".earmark.json", ".transcript.json.discard-<UUID>", "far_remote.flac",
  "meeting.json", "transcript.md"]`, which is CI's listing.
- **Fix prototype.** `publish(…, holding: true)` keeps the temporary's link
  and returns it. `MacTranscriber.publish` unlinks it when the write ends
  (`defer`). The same test then **passed**, with the resolved path
  `…/transcript.json` and listing `[".earmark.json", "far_remote.flac",
  "meeting.json", "transcript.json", "transcript.md"]`. All 126
  `MacTranscriber*` tests passed. The full suite passed (1861 tests).
  `MacTranscriberRaceTests` plus the probe ran **50 times in a row: 50
  passes**.
- A first prototype that passed the held path through a static variable broke
  unrelated tests that run in parallel. **Dead end:** the held link must
  travel in the return value, never through shared state.
- The randomized test cannot reproduce the bug on Linux: swift-corelibs
  Foundation on Linux takes the non-`FOUNDATION_FRAMEWORK` branch and renames
  onto the given path. Only the deterministic fake (here) and CI's macOS job
  (with the real Foundation) show it.

### 2.5 What the fix does not close (residual, documented)

A path-following writer still loses if it looks the name up before our
`rename` and is still inside that same `getattrlist` when our file drops to
one link (at the release of the held link, after the byte check). That is a
writer stuck inside one system call for the whole of our check (an `lstat`,
an open, a read and a close). Before the fix, merely overlapping our `rename`
was enough. It is the same kind of window as step 20's accepted residual (a
writer still inside `open()`), and like that one it cannot be closed without
a lock between two uncoordinated writers. Unlinking can never take a file
from two links straight to zero. The release order (held link first, hidden
name last) means a writer caught there lands on the `.discard-` name, which
the app never deletes, rather than on a `.tmp-` name that the sweep would
delete a minute later. Real-world exposure is small: the CLI writes
`transcript.json` in place with Python's `open(…, "w")`
(`python/transcribe.py:381`), not with Foundation, so it never follows the
file. The CLI retires at step 25.

### 2.6 Dead ends to avoid

- **Publishing md before json.** The md would then have to be removed when
  json fails, which moves the same race onto the user's Markdown, and a
  leftover md alone makes the next pass report `.existing` with no json.
- **Checking md before publishing json, so the cleanup is never reached in
  the test.** It would make the race tests pass without testing anything,
  which weakens them.
- **Renaming into a private subdirectory and removing it.** The writer's
  rename then fails (its JSON is lost with an error) and leftovers block
  `rmdir`.
- **`renamex_np`/`RENAME_SWAP` or other Darwin-only calls.** They cannot be
  tested here, and EarshotCore stays portable Foundation.
- **Changing the randomized test** (its seed, iteration count, writer list
  or assertions). The brief forbids it, and adding a writer case would change
  every later iteration's draw.

## 3. Files

| File | Change |
|---|---|
| `apps/EarshotCore/Sources/EarshotCore/ExclusiveFile.swift` | `publish` gains `holding:`; `Result.published` carries `held: URL?`; new `release(_:)`; `removeIfUnchanged` gains `held:` and releases it in a fixed order. Doc comments updated. |
| `apps/EarshotCore/Sources/EarshotCore/MacTranscriber.swift` | `publish(_:in:)` publishes json with `holding: true`, releases the held link when the write ends, and passes it to `removeIfUnchanged` on the md failure path. The md publish pattern-match gains the extra field. Comment on `publish` mentions the held link. |
| `apps/EarshotCore/Tests/EarshotCoreTests/Support/PathFollowingAtomicWriter.swift` (new) | The test fake of 2.2, in three explicit steps. |
| `apps/EarshotCore/Tests/EarshotCoreTests/MacTranscriberRaceTests.swift` | New deterministic tests (section 6), added **above** `// MARK: A second thread`. `aCLIWriterRacingTheCleanupNeverLosesItsJSON`, its `Writer` enum and helpers are not touched. |
| `apps/DESIGN.md` | 4.11: the held-link rule (already edited by this plan). |
| `apps/LIVE-CHECKLIST.md` | None. The behaviour is covered by tests and CI; there is nothing for the operator to see. |

`apps/PLAN.md` is not edited by the implementer beyond what the step loop
does (status row).

## 4. Interfaces

All internal to EarshotCore. `ExclusiveFile` stays `internal`, and no
public API changes. `MacTranscriptWriteStep` is unchanged: no new hook.

```swift
enum ExclusiveFile {
    enum Result {
        /// The file is now at the target, as this call wrote it. `viaRename` is
        /// true when link(2) was not supported and rename(2) was used. `held` is
        /// the temporary file's own link to the published file, kept only when
        /// `holding` was true and link(2) published it (nil otherwise). The
        /// caller must end it with `release(_:)` or hand it to `removeIfUnchanged`.
        case published(Identity, viaRename: Bool, held: URL?)
        case exists
    }

    static func publish(_ data: Data, to url: URL, holding: Bool = false,
                        linkFile: (String, String) -> Int32 = { link($0, $1) }) throws -> Result

    /// Unlinks a held link; nil and an already-missing name are fine.
    static func release(_ held: URL?)

    static func removeIfUnchanged(_ url: URL, identity: Identity, expected: Data,
                                  held: URL? = nil,
                                  afterRename: () -> Void = {}) -> Discard
}
```

`publish` details:
- The temporary is still unlinked on every path except one: link(2)
  succeeded and `holding` is true. Then the temporary is returned as `held`.
  That covers `.exists`, thrown errors and the rename fallback. After the
  rename fallback the temporary *is* the target, so there is no second link
  and `held` is nil. Implement this with a `var keep = false` read by the
  existing `defer`, not by duplicating unlinks.

`removeIfUnchanged(…, held:)`, in order:
1. `rename(url → hidden)` fails → `release(held)`, return `.absent`.
2. `afterRename()`.
3. Ours (identity and bytes): **`release(held)` first, then
   `unlink(hidden)`**, return `.removed`.
4. Not ours: `link(hidden, url)`. On success `unlink(hidden)`, then
   `release(held)`, return `.restored`. On failure `release(held)`, return
   `.keptHidden`.

`MacTranscriber.publish(_:in:)` shape:

```swift
var held: URL?
defer { ExclusiveFile.release(held) }
… case .published(let published, let viaRename, let link): identity = published; held = link
… md publish (pattern `.published(_, let viaRename, _)`)
} catch {
    let result = ExclusiveFile.removeIfUnchanged(jsonURL, identity: identity, expected: jsonData,
                                                 held: held) { hook?(.discarding) }
    held = nil   // removeIfUnchanged released it
    …
}
```

The md is published with `holding: false` (the default); it is never removed.

Test fake (`Tests/EarshotCoreTests/Support/PathFollowingAtomicWriter.swift`):

```swift
/// Does what Foundation's `Data.write(.atomic)` does on macOS (swift-foundation
/// 6.0–6.3, FOUNDATION_FRAMEWORK): look the target up, then read its link count
/// and current path; with one link, rename onto that current path.
/// Each step is a call, so a test places it exactly.
final class PathFollowingAtomicWriter: @unchecked Sendable {
    init(target: URL)
    /// getattrlist's lookup: opens the target read-only (holds the file) if it exists.
    func lookUp()
    /// getattrlist's attribute read: link count from fstat of the held fd; with
    /// one link, the current path is the folder entry with the same device and
    /// inode; otherwise (or nothing was looked up, or no entry matches) the target path.
    /// Closes the fd.
    func resolvePath()
    /// The path resolvePath chose (nil before it ran).
    var resolvedPath: String? { get }
    /// Writes `.dat.nosync<pid>.<UUID>` in the target's folder and renames it
    /// onto the resolved path (the target path if resolvePath never ran).
    func finish(_ data: Data)
}
```

State is touched from the hook (another task) and the test body one after the
other, never at the same time. Guard it with an `NSLock`, as other test
helpers do, so Swift 6 is satisfied without `nonisolated(unsafe)`. The
folder scan must use `lstat` and compare `st_dev` and `st_ino` (cast through
`UInt64(truncatingIfNeeded:)`; the field types differ between Linux and
Darwin).

## 5. Behaviour and edge cases

- **Every outcome releases the held link exactly once**: md published,
  md `.exists`, md failed (released inside `removeIfUnchanged`), and json
  `.exists` or failure (nothing held). After any write the folder has no
  `.transcript.json.tmp-*` from this write, and the app's `transcript.json`,
  when kept, has link count 1.
- **The release order on removal is fixed** (held link, then hidden), for the
  reason in 2.5. Do not "simplify" it into the outer `defer` on that path; the
  outer `defer` would run after `unlink(hidden)`.
- **The held name is the existing `.transcript.json.tmp-<UUID>`.** A crash
  while it is held leaves a second link to the app's own json. The existing
  sweep (older than a minute, at the next write) removes it, and removing it
  never touches `transcript.json`. Sweep rules are unchanged.
- **Rename-fallback volumes** (no hard links) get no held link and keep their
  documented, wider window. Unchanged and accepted.
- **In-place writers** are unaffected: they truncate the shared inode, which
  the byte check sees through either name. Step 20's `open()` residual is
  unchanged.
- **Identity** still comes from the temporary before the link. It is the
  same inode as the published file and the held link.
- No change to statuses, notices, logging lines or the `.earmark.json`
  handling.

## 6. Tests

Fakes: `PathFollowingAtomicWriter` (new, `Tests/EarshotCoreTests/Support/`).
Everything else reuses `MacTranscriberHarness` (`writeHook`,
`scriptSingleDone`, `settle`, `exists`) and `TestEnv.contents`. No sockets, no
sleeps. The md is blocked the existing way, with a directory at
`transcript.md`.

New tests in `MacTranscriberRaceTests` (names are binding):

| Test | Placement of the fake | Expect |
|---|---|---|
| `aWriterFollowingOurFileToItsHiddenNameKeepsItsJSON` | `lookUp` at `.betweenFiles`, `resolvePath` at `.discarding`, `finish("cli json")` **after** `settle` (the CI interleaving, 2.3). | `resolvedPath == json.path`; `transcript.json` holds `cli json`; no `.transcript.json.discard-*`; no `.transcript.json.tmp-*`; last status `.failed(.couldNotSave)`; no notices. **Fails on today's code** (resolved path is the hidden name; listing as CI's). |
| `aFollowingWriterFinishingBeforeOurCheckIsKept` | `lookUp` at `.betweenFiles`; `resolvePath` then `finish` both inside `.discarding`. | `transcript.json` holds `cli json`, no discard, no tmp. Passes before and after (pins that the link-back/creation paths stay right). |
| `aFollowingWriterLookingUpAfterOurRenameWritesThePublicName` | `lookUp` and `resolvePath` inside `.discarding` (name absent), `finish` after `settle`. | `resolvedPath == json.path`; `transcript.json` holds `cli json`; no discard. |
| `ourPublishedTranscriptHasOneLinkAndNoTemporary` | No writer; md free; `scriptSingleDone`. | `.done`; `lstat(transcript.json).st_nlink == 1`; no `.transcript.json.tmp-*` / `.transcript.md.tmp-*` in the folder. Proves the held link is released on success. |
| `ourTranscriptKeptWhenMarkdownExistsHasOneLink` | `writeHook` writes `cli md` at `.betweenFiles` (as `markdownThatExistsKeepsBothFiles`). | `transcript.json` contains `ours`, `st_nlink == 1`, no `.tmp-`. Release on the `.exists` path. |

Acceptance mapping:

| Brief criterion | Proof |
|---|---|
| Root cause identified with the exact interleaving | Section 2.2–2.3; reproduced in 2.4. |
| A deterministic test reproduces it, fails before, passes after | `aWriterFollowingOurFileToItsHiddenNameKeepsItsJSON`. The implementer runs it on the unfixed source first (stash the source change, or run it before editing the sources) and records the failure output in the report. |
| Randomized test kept, iteration count and assertions unchanged | `git diff` shows no change inside `aCLIWriterRacingTheCleanupNeverLosesItsJSON`, `Writer`, `Seeded`, `Finished`, `OpenFile`, `OpenBox`. |
| Existing guarantees kept (no stale JSON of ours, user's Markdown left alone) | Existing `MacTranscriberRaceTests` (all deterministic tests) and `MacTranscriberCleanupTests` unchanged and passing; plus the two link-count tests above. |
| Randomized test passes many times locally | Verifier loop of 100 runs (section 7). |
| `make check` and CI pass | Section 7. |
| (Added) The held link never outlives the write | `ourPublishedTranscriptHasOneLinkAndNoTemporary`, `ourTranscriptKeptWhenMarkdownExistsHasOneLink`, and the "no `.tmp-`" checks in the new race tests. |

Mutants the implementer runs (each must turn at least one named test red,
then be reverted):
1. `holding: false` for the json publish → `aWriterFollowingOurFile…` red.
2. Release the held link right after the md failure, before
   `removeIfUnchanged` → `aWriterFollowingOurFile…` red.
3. Never release (drop the outer `defer`) → the link-count tests red.

## 7. Verification

In the sandbox:

```sh
cd /home/sandy/dev/earshot
swift build --package-path apps/EarshotCore --build-tests
swift test --package-path apps/EarshotCore --skip-build --filter 'MacTranscriberRaceTests|MacTranscriberCleanupTests'
# 100 runs of the race suite in a row; expect "100/100"
n=0; for i in $(seq 1 100); do swift test --package-path apps/EarshotCore --skip-build --filter MacTranscriberRaceTests >/dev/null 2>&1 && n=$((n+1)); done; echo "$n/100"
git diff --stat
git diff apps/EarshotCore/Tests/EarshotCoreTests/MacTranscriberRaceTests.swift   # only additions above "MARK: A second thread"
make check
```

Plus the before/after check of the new deterministic test (section 6). One
way: `git stash push apps/EarshotCore/Sources`, run
`--filter aWriterFollowingOurFileToItsHiddenNameKeepsItsJSON` (expect a
failure naming `.transcript.json.discard-`), then `git stash pop` and run it
again (expect a pass).

CI's macOS job (`macos-26`, `swift test` and `check-apple.sh`) proves the
point that cannot be proven here: with the real Darwin Foundation,
`aCLIWriterRacingTheCleanupNeverLosesItsJSON` passes, iteration 321
included. If the job is re-run, it should stay green. Step 24h's PR is then
rebased and its CI must also go green.

Operator: nothing to check on a device. No app-layer code changes.

## 8. Deviations

- **DESIGN 4.11 edited** (by this plan): a sentence after the hidden-discard
  rule says the publishing temporary keeps its link until the write ends, why
  (path-following atomic writers), and the release order. This adds to
  4.11's write rule and does not change it. It is not a section 2 decision.
- **The step 20a analysis is corrected for macOS.** 20a assumed an atomic
  writer renames onto the path it was given. That holds on Linux, not on
  Darwin Foundation up to 6.3 (2.2). No 20a file is edited; this plan is the
  correction.
- **The brief calls this "a real, if rare, data-loss bug".** That is true for
  any macOS process that writes `transcript.json` with Foundation's atomic
  write. The earshot CLI does not (it writes in place from Python), so it was
  never exposed. The fix is kept because the guarantee in 4.11 is about any
  writer.

## 9. Out of scope

- Closing the remaining single-system-call windows (2.5 and step 20's
  `open()` one). That needs a lock between writers and goes with the CLI's
  retirement at step 25.
- Step 20's known case on volumes without hard links (a swapped file that
  cannot be linked back stays hidden).
- Step 24h (token AutoFill): rebase and re-run only.

## Orchestrator additions

Verifier finding (blocking): the `release(held)` calls in the `absent`,
`restored` and `keptHidden` branches of `removeIfUnchanged` were not pinned.
Scope added: tests pinning the release on those three outcomes. New tests in
`MacTranscriberRaceTests`, no existing test changed:
`heldLinkIsReleasedWhenOurJSONIsGoneBeforeTheCleanup` (absent),
`heldLinkIsReleasedWhenTheSwappedFileIsLinkedBack` (restored),
`heldLinkIsReleasedWhenTheSwappedFileStaysHidden` (keptHidden). Each asserts no
`.transcript.json.tmp-*` is left. Mutants that drop each release turn one of
them red.
