# Live checklist

Checks that need a real device, Xcode, or the real earmark, collected from the
verifiers' UNVERIFIED lists as each step merges. The operator runs them at the
milestone gates (G3, G4, G5 in `apps/PLAN.md`). Steps 17 and 23 reorganize
this list into one runnable sitting per app.

Each item is an action and the expected result.

## Step 02: earmark client: transcriptions

- [ ] Submit a short real audio file through `EarmarkClient` to your earmark
      (for example from the first app build that uploads). → earmark answers
      202 with a `job_id`; the job view, the JSON transcript and `DELETE` all
      succeed, and the transcript text matches the audio.

## Step 03: earmark client: summaries

- [ ] Ask for a summary of a real transcript through the client. → earmark
      answers 202 with a `job_id`, then the summary fetch returns 200 with
      `model`, `text` and `warnings`; `text` reads as meeting notes.
- [ ] With summaries switched off on the Spark (`EARMARK_LLM_BACKEND=none`),
      ask for a summary. → the app says summaries are not set up on earmark
      (a 503 mapped to `.summariesNotConfigured`), with no retry loop.

## Step 05: Meeting folder format

- [ ] On an iPhone build (steps 11 and 13), write a meeting file through
      `AtomicFile` into a meeting folder. → the renamed file is still excluded
      from backup and has the folder's data protection class.

## Step 10: Xcode project skeleton

- [ ] Copy `apps/local.xcconfig.example` to `apps/local.xcconfig`, set your
      bundle id prefix and team, run `make apple-project` and open the
      project. → EarshotMac's Signing & Capabilities shows your team, App
      Sandbox with Outgoing Connections, Audio Input and User Selected File
      read/write, and no iCloud capability.
- [ ] Run EarshotMac on My Mac. → a window titled "earshot" shows
      "Version 0.1.0 (1)", "Not set up yet." and "Contexts: business,
      personal"; Activity Monitor's Sandbox column reads "Yes".
- [ ] Run EarshotiOS on the iPhone. → it installs under your team, shows the
      same screen, and is labelled "earshot" under the icon.
- [ ] On the Mac, run `make check-apple`. → it ends with `check-apple: OK`.

## Gates G1 and G2: earmark 1.2 and 1.3 on the Spark

- [ ] Rebuild earmark on the Spark (schema 8). → `GET /healthz` answers
      `{"status": "ok"}` without a token, and `GET /v1/whoami` with the
      operator token answers `{"label": "operator", "api_version": "1.3"}`.
- [ ] Send a real two-channel call to `POST /v1/calls`. → the job finishes,
      the transcript has `channel` on each segment, and `harmonize.dropped`
      is plausible for a call without headphones.
- [ ] `earmark token add <label>` on the Spark, then `whoami` with that
      token. → it answers the label; a `GET /jobs` with it is 403, and the
      operator token gets 404 on that person's job ids.
- [ ] `earmark token revoke <label>`. → the token gets 401 everywhere.
