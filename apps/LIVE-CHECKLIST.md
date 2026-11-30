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
