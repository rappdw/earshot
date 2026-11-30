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
