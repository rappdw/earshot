# earmark contract (reference copy)

`api-v1.md` is a copy of earmark's `/v1` API contract, as published in
earmark's repo at `contract/api-v1.md`. earmark's repo holds the authoritative
text, pins it by hash, and changes it only additively.

| Copied | Contract version | earmark step and commit | sha256 of this copy |
|---|---|---|---|
| 2026-11-28 | 1.1 | step 37 (`6ae932b`, `cc84d32`) | `0df0bbd3e5dea9b762bbb595e71ce70006cf528ba4744dddb570e8187fb22d45` |
| 2026-11-30 | 1.3 (replaces 1.1; 1.2 was never copied) | steps 39 (`b3f3beb`) and 40 (`d999fe0`) | `9a9caddb99b2b629d3f8cdaee3a1e6b7abc1be28f12f0abfdc15965d69e4aa74` |
| 2026-12-06 | 1.4 (replaces 1.3) | step 42 (`e0ca8be`) | `d8833edc575437e7b4274785336450193370b836e7b89c668dcbf141a163fa55` |
| 2026-12-09 | 1.5 (replaces 1.4) | step 43 (`ef8aecd`) | `1a41fa230f685677dd2929adc8738d96c1fba5cbd380ac7c3246c4bb03fcd92e` |

This copy is here so that planners and verifiers can read the exact
routes, fields and error messages without access to earmark's repo.

Replace it with the new text when earmark ships a new version, and add a row
above. 1.2 added `POST /v1/calls` and `GET /v1/whoami` (earmark step 39);
1.3 added per-person tokens (earmark step 40); 1.4 added
`POST /v1/summaries/warm` (earmark step 42); 1.5 added `POST /v1/links` and
`source` and `title` on every job (earmark step 43). Do not edit the copy by
hand.
