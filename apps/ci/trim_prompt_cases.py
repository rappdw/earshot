"""Generate or check the trim_prompt parity table.

Run as `python3 -I apps/ci/trim_prompt_cases.py [--write | --check]`. The
table (apps/EarshotCore/Tests/Fixtures/trim-prompt-cases.json) holds inputs and
the outputs of `trim_prompt` in python/earmark.py; the Swift tests compare
InitialPrompt.trim against it. --check (the default) fails when the committed
file differs from what python/earmark.py gives now.
"""
import json
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "python"))
import earmark  # noqa: E402

TABLE = ROOT / "apps" / "EarshotCore" / "Tests" / "Fixtures" / "trim-prompt-cases.json"

PIECES = ["a", "b", "Z", "0", " ", ",", ";", "\t", "\n", "\r\n", " ",
          "　", " ", "\x1c", "\x1f", "\x85", " ", "​",
          "é", "é", "日", "\U0001F600", "\U0001F44D\U0001F3FD", "-", "."]
WORDS = ("alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi "
         "omicron pi rho sigma tau upsilon phi chi psi omega roadmap sprint backlog "
         "Kubernetes Postgres Alex standup retro").split()


def build_cases():
    cases = []

    def add(name, text, cap):
        cases.append((name, text, cap))

    # The reference table.
    add("ref-short", "  short ", 100)
    add("ref-word-boundary", "alpha beta gamma delta", 13)
    add("ref-none", None, 1000)
    add("ref-empty", "", 1000)
    add("ref-blank", "   ", 1000)
    add("ref-separators-only", "a" + ";" * 20, 10)
    add("ref-no-space", "x" * 20, 10)
    add("ref-early-space", "ab cdefghij", 10)
    add("ref-control-ws", "\x1c hello \x1f", 100)
    add("ref-zero-width", "​ hi ​", 100)
    add("ref-nbsp-ideographic", "\xa0word　", 100)
    add("ref-separators", "one,two;three four", 12)
    add("ref-crlf", "a\r\nb c d e f", 9)
    # Edges.
    add("edge-exact-cap", "abcd efgh", 9)
    add("edge-cap-plus-one", "abcd efghi", 9)
    add("edge-space-before-half", "abcdefghij klmnopqrstuvwxyz", 16)
    add("edge-space-at-half", "abcdefghij klmnopqrstuvwxyz", 14)
    add("edge-space-just-before-half", "abcdefghij klmnopqrstuvwxyz", 15)
    add("edge-leading-seps", "zz , ; , abcdefgh", 14)
    add("edge-newline-glossary", "alpha\nbeta\ngamma\ndelta\nepsilon", 15)
    add("edge-tabs", "\talpha\tbeta\tgamma\t", 8)
    for label, ch in (("nel", "\x85"), ("ls", " "), ("nbsp", "\xa0"), ("ideographic", "　"),
                      ("ogham", " "), ("fs", "\x1c"), ("us", "\x1f"), ("zwsp", "​")):
        add("edge-ws-" + label, ch + "term" + ch, 50)
    add("edge-skin-tone", "\U0001F44D\U0001F3FD" * 6, 7)
    add("edge-combining", "é" * 8, 5)
    add("edge-combining-straddle", "xx ééé yy", 9)
    add("edge-cjk", "日本語 のテスト です" * 3, 10)
    add("edge-crlf-long", "one\r\ntwo\r\nthree\r\nfour", 12)

    rng = random.Random(20261129)
    for i in range(150):
        text = "".join(rng.choice(PIECES) for _ in range(rng.randint(0, 60)))
        add("random-%03d" % i, text, rng.choice([1, 2, 3, 5, 8, 13, 21, 40]))
    for i in range(20):
        sep = rng.choice([" ", ", ", "\n"])
        text = ""
        target = rng.randint(900, 1300)
        parts = []
        while len(sep.join(parts)) < target:
            parts.append(rng.choice(WORDS))
        text = sep.join(parts)[:target]
        add("long-%03d" % i, text, 1000)

    out = []
    names = set()
    for name, text, cap in cases:
        assert name not in names, name
        names.add(name)
        result, trimmed = earmark.trim_prompt(text, cap=cap)
        out.append({"cap": cap, "input": text, "name": name,
                    "text": result, "trimmed": bool(trimmed)})
    return out


def render():
    return json.dumps(build_cases(), ensure_ascii=True, indent=1, sort_keys=True) + "\n"


def main(argv):
    mode = argv[1] if len(argv) > 1 else "--check"
    if mode == "--write":
        TABLE.parent.mkdir(parents=True, exist_ok=True)
        TABLE.write_text(render(), encoding="utf-8")
        return 0
    if mode == "--check":
        try:
            current = TABLE.read_text(encoding="utf-8")
        except FileNotFoundError:
            current = None
        if current != render():
            print("trim-prompt-cases.json is out of date; run "
                  "python3 -I apps/ci/trim_prompt_cases.py --write")
            return 1
        return 0
    print("usage: trim_prompt_cases.py [--write | --check]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
