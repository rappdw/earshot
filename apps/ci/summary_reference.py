"""Generate or check the summary reference fixture.

Run as `python3 -I apps/ci/summary_reference.py [--write | --check]`. The
fixture (apps/EarshotCore/Tests/Fixtures/summary-reference.json) holds
SYSTEM_PROMPT and the failure prefixes from python/summarize.py and the
instructions cap from python/earmark.py; the Swift tests compare
SummaryInstructions and SummaryFailureReason against it. --check (the default)
fails when the committed file differs from what the Python gives now.
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "python"))
import earmark  # noqa: E402
import summarize  # noqa: E402

FIXTURE = ROOT / "apps" / "EarshotCore" / "Tests" / "Fixtures" / "summary-reference.json"


def render():
    obj = {
        "fail_prefixes": [p for p, _ in summarize._FAIL_HINTS],
        "instructions_max_chars": earmark.INSTRUCTIONS_MAX_CHARS,
        "system_prompt": summarize.SYSTEM_PROMPT,
    }
    return json.dumps(obj, ensure_ascii=True, indent=1, sort_keys=True) + "\n"


def main(argv):
    mode = argv[1] if len(argv) > 1 else "--check"
    if len(argv) > 2 or mode not in ("--write", "--check"):
        print("usage: summary_reference.py [--write | --check]", file=sys.stderr)
        return 2
    if mode == "--write":
        FIXTURE.parent.mkdir(parents=True, exist_ok=True)
        FIXTURE.write_text(render(), encoding="utf-8")
        return 0
    try:
        current = FIXTURE.read_text(encoding="utf-8")
    except FileNotFoundError:
        current = None
    if current != render():
        print("summary-reference.json is out of date; run "
              "python3 -I apps/ci/summary_reference.py --write")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
