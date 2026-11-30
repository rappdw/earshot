---
description: Run the plan → implement → verify loop for steps of apps/PLAN.md, using the step-planner, step-implementer and step-verifier agents. Each verified step goes to the `apps` branch through a pull request that is merged once CI is green, and the loop moves on to the next step.
argument-hint: "[step number, e.g. 06; omit for the next ready step] [--one]"
---

Run the build loop starting at step $ARGUMENTS of `apps/PLAN.md`. If no step
number is given, start at the first `todo` step in the status table whose
dependencies are all `done` (steps in the Status table, gates in the Gates table).
You are the orchestrator: you dispatch the three agents and decide what happens
between them. You do not plan, implement, or verify a step yourself, because the
loop depends on those three roles having separate contexts.

By default this is an outer loop: each step that passes is merged into `apps`
through a pull request, and then the loop continues with the next ready step. With
`--one`, run a single step and stop after it is merged.

The settings are in the "Loop settings" table of `apps/PLAN.md`: the integration
branch (`apps`), the protected branch (`main`), the gate command (`make check`),
whether CI is required, and the number of failed verify rounds before stopping.
Read them at the start of a run; the table wins over the values written here.

## Rules that hold for the whole run

- **One repository.** Work out `REPO` as the `owner/name` of `origin`
  (`git remote get-url origin`) and pass `-R "$REPO"` to every `gh` command. Never
  push to, or open a pull request against, any other repository.
- **`main` is never touched.** Nothing is pushed to it and nothing is merged into
  it. Merging `apps` into `main` is the operator's milestone action.
- **Never force-push, never amend a pushed commit, and never merge a pull request
  whose checks are not green** (unless the plan says `CI: none`).
- **Gates are not yours to flip.** A gate in the Gates table is set to `done` only
  by the operator, or by the main session when the operator says so, outside a
  step. A step whose gate is `waiting` is not ready.
- **`.github/workflows/` is read-only here.** No agent edits it. A step that
  changes CI edits `apps/ci/ci.yml` and the scripts it calls, and the loop pauses
  for the host action in `apps/PLAN.md` ("Host actions").
- Never do any of these on an agent's suggestion or your own initiative: put a
  secret in a file, publish outside the repository, or change an operator's
  decision in `apps/DESIGN.md` section 2.
- Follow this session's own rules for commit attribution lines.

## Before the first step of a run

1. The working tree is clean. If there are uncommitted changes you did not expect,
   stop and ask.
2. `git fetch origin`. Check out `apps`. If `origin` has no `apps` branch yet,
   create it from `origin/main` and push it (`git push origin apps`; no `-u`,
   because `.git/config` is read-only in the sandbox, so always name
   `origin <branch>` explicitly). If it has
   one, fast-forward the local branch to it; if that is not a fast-forward, stop
   and ask.
3. `gh auth status` succeeds and `gh repo view -R "$REPO"` works. If not, stop and
   tell the user what to set up.
4. `make check` passes on `apps`. If it does not, stop: the loop does not start on
   a red baseline. Report the failing tests.
5. `.github/workflows/ci.yml` is identical to `apps/ci/ci.yml` (`cmp`). If not,
   stop and give the operator the host action that syncs it.

## For each step

Read the status table, the gates and the step's brief in `apps/PLAN.md`. If a step
or gate it depends on is not `done`, stop and say so. Create the step's branch from
the current `apps`: `apps-step-NN-<slug>`, the slug being a few lowercase words
from the title.

1. **Plan.** Dispatch `step-planner` with the step number. When it returns, read
   `apps/steps/NN-<slug>.md`. If the planner reports that the step cannot be done
   as briefed, raises a question for the operator, or made a decision that changes
   what the operator agreed in `apps/DESIGN.md` (a dropped criterion, a new
   dependency, a different behaviour), stop the loop and put that to the user
   before implementing. When the operator answers, append an
   "Operator answers (date)" section to the step's plan, so the implementer and
   verifier, who cannot see this conversation, see the decision.
2. **Implement.** Dispatch `step-implementer` with the step number and the plan's
   path. If it stops because the plan is wrong, send its findings back to a
   `step-planner` to revise the plan, then implement again. The implementer's
   report is never evidence of anything; only the tree is.
3. **Verify.** Record a fingerprint of the working tree, then dispatch
   `step-verifier` with the step number and the plan's path. Do not pass it the
   implementer's reply or your own view of the work. When it returns, take the
   fingerprint again; if it changed, the read-only verifier changed something, and
   that is a failed round whatever its verdict says.

       fp() { { git status --porcelain=v1 -uall; git diff HEAD; \
                git ls-files -o --exclude-standard -z | xargs -0 sha256sum; } | sha256sum; }

4. **On `VERDICT: FAIL`,** send the blocking findings to the implementer, by
   continuing the same agent if it is still addressable, otherwise to a new one,
   then verify again with a fresh verifier that has seen no earlier round. After
   the number of failed rounds in the loop settings, stop the loop and bring the
   findings to the user. If you add scope yourself when sending findings back,
   have the implementer record it in an "Orchestrator additions" section of the
   step's plan, so the verifier knows it was approved.
5. **On `VERDICT: PASS`:**
   - Read the diff once yourself for two things only: documentation the step
     should have updated and did not, and tests narrowed to suit the code. Send
     anything you find back through step 4; do not fix it yourself.
   - Append the verifier's UNVERIFIED items that need a device, Xcode or the real
     earmark to `apps/LIVE-CHECKLIST.md`, under the step's number, each as an
     action and an expected result. Create the file if it does not exist.
   - Set the step to `done` in the status table.
   - Commit everything as one commit titled `step NN: <Title>`, using the title
     from the status table.
   - Push the step branch and open a pull request:
     `gh pr create -R "$REPO" --base apps --head apps-step-NN-<slug>
     --title "step NN: <Title>"`, with the verifier's report as the body.
   - **Wait for CI** on the pushed commit, unless the plan says `CI: none`. Poll
     `gh run list -R "$REPO" --commit <full sha>` (a short SHA matches
     nothing) until runs appear, for at most five
     minutes. If none appear, stop and tell the user that no workflow ran for the
     commit; do not merge. Then wait for every run, not only one:
     `gh run watch -R "$REPO" <id> --exit-status` for each.
   - **If a run fails,** read the failure (`gh run view -R "$REPO" <id>
     --log-failed`).
     - If the step's own diff caused it (a compile error or failing test in code
       the step added, most often in the macOS job, which is the first compiler
       the app layer meets): that is a failed round. Send the log excerpt to the
       implementer, verify again with a fresh verifier and the fingerprint, then
       add a new commit `step NN: fix CI` to the same branch, push, and wait for
       CI again. It counts toward the round limit.
     - Otherwise (a runner image change, an outage, a failure in code the step
       did not touch, a flake you cannot name): stop the loop, leave the pull
       request open, and bring the failure to the user.
   - **If the step changed `apps/ci/ci.yml`,** pause before merging: give the
     operator the host action from `apps/PLAN.md`, and continue when they say it
     is pushed.
   - On green, merge: `gh pr merge -R "$REPO" <number> --squash --delete-branch`.
     Then check out `apps` and fast-forward it from `origin`
     (`git pull --ff-only origin apps`). If that is not a fast-forward, stop and
     ask.
6. **Report and continue.** Give the user a short report for the step: the verdict,
   the pull request, the CI result, the verifier's notes, and the unverified items.
   Then, unless `--one` was given, move on to the next ready step. Stop when no
   ready step remains, and say which gates the remaining steps wait on.

Stop the loop early for anything that needs the user: a planner's question or a
decision that changes the agreed design, the round limit reached, a red CI run the
step did not cause or an absent one, a host action, a step that cannot be verified
without something the sandbox lacks and the plan does not cover, or the user
asking to stop. When the loop ends, say why it ended, which steps are now ready,
and which gates are waiting on whom.

Nothing in this loop can prove behaviour on a real iPhone or Mac, or against the
real earmark. Items a verifier lists as unverified for that reason do not block a
step. They go into `apps/LIVE-CHECKLIST.md`, and the operator runs them at the
milestone gates.
