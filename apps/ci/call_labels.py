"""Generate or check the call label fixture (step 24o).

Run as `python3 -I apps/ci/call_labels.py [--write | --check]`. This file is the
committed form of the text rule that decides, for a call sent as the mix of its
two channels, which words are the user's and which the other side's. The Swift
code (EarshotCore's CallLabels) follows the same operations in the same order.
The fixture (apps/EarshotCore/Tests/Fixtures/call-labels.json) holds what this
rule gives for invented sentences, so the Swift tests can compare their own
result with it. --check (the default) fails when the committed file differs from
what this code gives now.
"""
import json
import re
import sys
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "apps" / "EarshotCore" / "Tests" / "Fixtures" / "call-labels.json"

# ---------------------------------------------------------------- the text rule
WINDOW_S = 10.0          # far lines within this of a mix line supply its far words
MIN_RUN = 3              # an anchor is at least this many consecutive equal words
MIN_YOU_WORDS = 3        # an unmatched run shorter than this is never YOU (when the line has anchors)
MIN_LOCAL_S = 0.5        # least local-evidence seconds for a YOU run
LOCAL_S_PER_WORD = 0.12  # and at least this many seconds per word of the run
SHORT_ANCHOR = 5         # a matched run shorter than this between two YOU runs is YOU
PAD_S = 2.0              # the run's estimated time span is widened by this on both sides
WHOLE_LINE_S_PER_WORD = 0.1
TEXT_ONLY_MIN_WORDS = 8  # without audio, an unmatched run is YOU from this many words

SR = 16000
HOP = 256
FRAME_S = HOP / SR       # 0.016


def normalize(text):
    """Contract section 14 normalization: NFKC, casefold, non-alphanumerics to spaces."""
    t = unicodedata.normalize("NFKC", text).casefold()
    return re.sub(r"\s+", " ", "".join(c if c.isalnum() else " " for c in t)).strip()


def norm_tokens(text):
    """Tokens are text.split(). Returns (tokens, [(normalized word, token index)])."""
    toks = text.split()
    out = []
    for i, t in enumerate(toks):
        for w in normalize(t).split():
            out.append((w, i))
    return toks, out


def anchors(a, b):
    """In-order, non-overlapping common runs of at least MIN_RUN equal words between
    word lists a and b, chosen to maximise the number of matched words.

    run[i][j]  = length of the common run ending at a[i-1], b[j-1].
    best[i][j] = most matched words using a[:i] and b[:j].
    best[i][j] = max(best[i-1][j], best[i][j-1],
                     best[i-L][j-L] + L for L in MIN_RUN..run[i][j])
    A run is taken only when it is strictly better than both skips, and among
    lengths the smallest L that reaches the maximum is taken (L ascending,
    replace only on strictly greater).
    Traceback from (n, m): if a run was recorded at (i, j) and it is still
    strictly better than both skips, take it; otherwise step i-1 when
    best[i-1][j] >= best[i][j-1], else j-1.
    Returns [(i, j, L)] ascending: a[i:i+L] == b[j:j+L].
    """
    n, m = len(a), len(b)
    run = [[0] * (m + 1) for _ in range(n + 1)]
    best = [[0] * (m + 1) for _ in range(n + 1)]
    choice = {}
    for i in range(1, n + 1):
        ai = a[i - 1]
        for j in range(1, m + 1):
            if ai == b[j - 1]:
                run[i][j] = run[i - 1][j - 1] + 1
            v = max(best[i - 1][j], best[i][j - 1])
            c = None
            r = run[i][j]
            if r >= MIN_RUN:
                for L in range(MIN_RUN, r + 1):
                    w = best[i - L][j - L] + L
                    if w > v:
                        v, c = w, L
            best[i][j] = v
            if c:
                choice[(i, j)] = c
    out = []
    i, j = n, m
    while i > 0 and j > 0:
        c = choice.get((i, j))
        if c and best[i][j] == best[i - c][j - c] + c and best[i][j] > max(best[i - 1][j], best[i][j - 1]):
            out.append((i - c, j - c, c))
            i -= c
            j -= c
        elif best[i - 1][j] >= best[i][j - 1]:
            i -= 1
        else:
            j -= 1
    return out[::-1]


class LocalEvidence:
    """A boolean per 16 ms frame: the microphone heard sound the call audio does not explain."""

    def __init__(self, frames):
        self.frames = list(frames)

    def index(self, t):
        return int(min(max(t, 0.0) * SR / HOP, len(self.frames) - 1))

    def seconds(self, t0, t1):
        if not self.frames:
            return 0.0
        return sum(self.frames[self.index(t0):self.index(t1) + 1]) * FRAME_S


def label_line(seg, far_segs, local):
    """One mix line -> [(is_you, token_start, token_end)] covering its tokens in order.
    `local` is a LocalEvidence, or None when the audio could not be analysed."""
    start = seg["start"]
    end = seg["end"] if seg.get("end") is not None else start
    toks, nw = norm_tokens(seg["text"])
    if not toks:
        return toks, []
    a = [w for w, _ in nw]
    b = []
    for f in far_segs:  # far_segs sorted by start, then end
        f_end = f["end"] if f.get("end") is not None else f["start"]
        if f_end >= start - WINDOW_S and f["start"] <= end + WINDOW_S:
            b.extend(normalize(f["text"]).split())
    an = anchors(a, b) if a and b else []
    runs = []
    p = 0
    for (i, j, L) in an:
        if i > p:
            runs.append(("U", p, i - p))
        runs.append(("M", i, L))
        p = i + L
    if p < len(a):
        runs.append(("U", p, len(a) - p))

    def tpos(idx):
        return start + (end - start) * idx / max(len(a), 1)

    you = []
    for kind, pos, L in runs:
        if kind == "M":
            you.append(False)
        elif local is None:
            you.append(L >= TEXT_ONLY_MIN_WORDS)
        else:
            ls = local.seconds(tpos(pos) - PAD_S, tpos(pos + L) + PAD_S)
            you.append(L >= MIN_YOU_WORDS and ls >= max(MIN_LOCAL_S, LOCAL_S_PER_WORD * L))
    if not an and a:
        # No far words matched anywhere in the line.
        if local is None:
            you = [len(a) >= TEXT_ONLY_MIN_WORDS or not b]
        else:
            you = [local.seconds(start, end) >= min(MIN_LOCAL_S, WHOLE_LINE_S_PER_WORD * len(a))]
    for r, (kind, pos, L) in enumerate(runs):
        if kind == "M" and L < SHORT_ANCHOR:
            left = you[r - 1] if r > 0 else False
            right = you[r + 1] if r + 1 < len(runs) else False
            if left and right:
                you[r] = True
    word_you = [False] * len(a)
    for (kind, pos, L), y in zip(runs, you):
        for x in range(pos, pos + L):
            word_you[x] = y
    yes = [0] * len(toks)
    cnt = [0] * len(toks)
    for (w, ti), y in zip(nw, word_you):
        yes[ti] += 1 if y else 0
        cnt[ti] += 1
    lab = []
    for ti in range(len(toks)):
        if cnt[ti]:
            lab.append(yes[ti] * 2 > cnt[ti])
        else:  # a token with no letters or digits follows the token before it
            lab.append(lab[ti - 1] if ti > 0 else False)
    out = []
    ti = 0
    while ti < len(toks):
        tj = ti
        while tj < len(toks) and lab[tj] == lab[ti]:
            tj += 1
        out.append((lab[ti], ti, tj))
        ti = tj
    return toks, out


def label_call(segments, local):
    """segments: the call answer's segments (channel "near" is the mix, "far" the call audio).
    Returns [{"speaker": "you"|"remote", "start", "end", "text"}] in mix order."""
    far = sorted([s for s in segments if s.get("channel") == "far" and s.get("start") is not None],
                 key=lambda s: (s["start"], s["end"] if s.get("end") is not None else s["start"]))
    mix = [s for s in segments if s.get("channel") == "near" and s.get("start") is not None]
    mix = [s for _, s in sorted(enumerate(mix), key=lambda p: (p[1]["start"], p[0]))]
    out = []
    for s in mix:
        start = s["start"]
        end = s["end"] if s.get("end") is not None else start
        toks, runs = label_line(s, far, local)
        n = len(toks)
        for is_you, ti, tj in runs:
            out.append({"speaker": "you" if is_you else "remote",
                        "start": start + (end - start) * ti / n,
                        "end": start + (end - start) * tj / n,
                        "text": " ".join(toks[ti:tj])})
    return out


# ------------------------------------------------------------------- the cases
def near(start, end, text):
    return {"channel": "near", "start": float(start), "end": float(end), "text": text}


def far(start, end, text):
    return {"channel": "far", "start": float(start), "end": float(end), "text": text}


def evidence(frames, *ranges):
    """Local evidence of `frames` frames, true in each half-open [a, b)."""
    return {"frames": frames, "on": [list(r) for r in ranges]}


NORMALIZE = [
    "Café", "STRASSE straße", "ΣΑΣ ς", "ﬁne", "Ⅻ", "½", "naïve", "don't", "3.5", "1,000",
    "e-mail", "under_score", "²", "", "!!!", "  spaced   out  ",
]

TOKENS = [
    "a\tb\nc", "a b", "a b", "a　b", " lead trail ", "",
]

ANCHORS = [
    (["we", "can", "do", "it", "we", "can", "do", "it"], ["we", "can", "do", "it"]),
    (["a", "b", "c", "d", "e"], ["a", "b", "c", "x", "d", "e"]),
    (["a", "b", "c", "d", "e", "f"], ["d", "e", "f", "a", "b", "c"]),
    ([], ["a"]),
    (["a", "b", "c", "d"], ["a", "b", "c", "d"]),
    (["a", "b", "x", "y"], ["a", "b", "y", "x"]),
    (["p", "q", "r", "m", "n", "o", "s", "t", "u"], ["p", "q", "r", "s", "t", "u", "m", "n", "o"]),
    (["k", "l", "m", "z", "k", "l", "m"], ["k", "l", "m", "y", "k", "l", "m"]),
    (["same"] * 10, ["same"] * 10),
]

LONG_MIX = "the quarterly numbers look strong honestly I would pause hiring entirely across every region this year"
LONG_FAR = "the quarterly numbers look strong across every region this year"

CALLS = [
    {"name": "all-remote",
     "segments": [far(0, 6, "the budget review is scheduled for next thursday afternoon"),
                  far(6, 10, "please send the revised numbers before then"),
                  near(0, 6, "the budget review is scheduled for next thursday afternoon"),
                  near(6, 10, "please send the revised numbers before then")],
     "local": evidence(600)},
    {"name": "all-operator",
     "segments": [far(0, 4, "the vendor contract renews in march"),
                  near(0, 4, "I will draft the plan tonight")],
     "local": evidence(600, (0, 250))},
    {"name": "all-operator-no-evidence",
     "segments": [far(0, 4, "the vendor contract renews in march"),
                  near(0, 4, "I will draft the plan tonight")],
     "local": evidence(600)},
    {"name": "both-in-one-line",
     "segments": [far(0, 5, "So the migration lands on Friday, right?"),
                  near(0, 8, "So the migration lands on Friday, right? Yes I think we are ready to go.")],
     "local": evidence(600, (250, 500))},
    {"name": "both-in-one-line-text-only",
     "segments": [far(0, 5, "So the migration lands on Friday, right?"),
                  near(0, 8, "So the migration lands on Friday, right? Yes I think we are ready to go.")],
     "local": None},
    {"name": "one-word-difference",
     "segments": [far(0, 5, "we moved the launch to the second week of June"),
                  near(0, 5, "we moved the launch to a second week of June")],
     "local": evidence(600, (0, 300))},
    {"name": "two-word-difference",
     "segments": [far(0, 5, "we moved the launch to the second week of June"),
                  near(0, 5, "we moved the launch to a different week of June")],
     "local": evidence(600, (0, 300))},
    {"name": "long-unmatched-with-evidence",
     "segments": [far(0, 8, LONG_FAR), near(0, 8, LONG_MIX)],
     "local": evidence(600, (187, 312))},
    {"name": "long-unmatched-without-evidence",
     "segments": [far(20, 28, LONG_FAR), near(20, 28, LONG_MIX)],
     "local": evidence(2000, (0, 300))},
    {"name": "evidence-threshold-edge",
     "segments": [far(0, 9, "one two three seven eight nine"),
                  near(0, 9, "one two three alpha bravo charlie seven eight nine"),
                  far(30, 39, "one two three seven eight nine"),
                  near(30, 39, "one two three alpha bravo charlie seven eight nine")],
     "local": evidence(2500, (100, 131), (2000, 2032))},
    {"name": "per-word-threshold-edge",
     "segments": [far(0, 11, "one two three seven eight nine"),
                  near(0, 11, "one two three alpha bravo charlie delta echo seven eight nine"),
                  far(30, 41, "one two three seven eight nine"),
                  near(30, 41, "one two three alpha bravo charlie delta echo seven eight nine")],
     "local": evidence(2600, (100, 137), (2000, 2038))},
    {"name": "short-anchor-inside-operator-turn",
     "segments": [far(0, 4, "the budget review thursday"),
                  near(0, 11, "I think maybe the budget review thursday works for me fine"),
                  far(30, 34, "the budget review is thursday"),
                  near(30, 42, "I think maybe the budget review is thursday works for me fine")],
     "local": evidence(2700, (0, 2700))},
    {"name": "adjacent-anchors",
     "segments": [far(0, 10, "one two three four sierra tango uniform five six seven"),
                  near(0, 6, "one two three five six seven"),
                  far(30, 40, "one two three four sierra tango uniform five six seven"),
                  near(30, 39, "alpha bravo charlie one two three five six seven delta echo foxtrot")],
     "local": evidence(2600, (0, 2600))},
    {"name": "number-written-differently",
     "segments": [far(0, 6, "i think it costs three point five million dollars total"),
                  near(0, 6, "i think it costs 3.5 million dollars total")],
     "local": evidence(600, (0, 600))},
    {"name": "token-majority-tie",
     "segments": [far(0, 5, "we expect the number 3"),
                  near(0, 7, "we expect the number 3.5 million roughly")],
     "local": evidence(600, (0, 600))},
    {"name": "punctuation-only-tokens",
     "segments": [far(0, 4, "we ship on friday"),
                  near(0, 10, "-- honestly I think so ... we ship on friday")],
     "local": evidence(600, (0, 600))},
    {"name": "punctuation-only-line",
     "segments": [far(0, 4, "we ship on friday"), near(0, 3, "-- ... !!")],
     "local": evidence(600, (0, 600))},
    {"name": "far-outside-window",
     "segments": [far(5.5, 9.5, "the shipment arrives on monday morning"),
                  near(20, 24, "the shipment arrives on monday morning")],
     "local": evidence(1600, (1250, 1500))},
    {"name": "far-at-window-edge",
     "segments": [far(6, 10, "the shipment arrives on monday morning"),
                  near(20, 24, "the shipment arrives on monday morning")],
     "local": evidence(1600, (1250, 1500))},
    {"name": "no-far-words-nearby",
     "segments": [far(100, 104, "completely unrelated words elsewhere"),
                  near(10, 14, "I will send the notes by noon")],
     "local": evidence(7000)},
    {"name": "no-far-words-nearby-text-only",
     "segments": [far(100, 104, "completely unrelated words elsewhere"),
                  near(10, 14, "I will send the notes by noon")],
     "local": None},
    {"name": "far-lines-only-punctuation",
     "segments": [far(0, 3, "-- ..."), far(3, 5, "!!"),
                  near(0, 5, "I will send the notes")],
     "local": None},
    {"name": "empty-text",
     "segments": [near(0, 2, ""), near(2, 4, "   ")],
     "local": evidence(600, (0, 600))},
    {"name": "text-only-branch",
     "segments": [far(0, 3, "one two three"),
                  near(0, 12, "one two three alpha bravo charlie delta echo foxtrot golf hotel india"),
                  far(30, 33, "one two three"),
                  near(30, 40, "one two three alpha bravo charlie delta echo foxtrot golf"),
                  far(60, 65, "something else entirely different here"),
                  near(60, 70, "we should look at this again after lunch"),
                  far(90, 95, "something else entirely different here"),
                  near(90, 100, "we should look at this again later")],
     "local": None},
    {"name": "repeated-phrase-tie",
     "segments": [far(0, 4, "we can do it"), near(0, 8, "we can do it we can do it")],
     "local": evidence(600, (250, 500))},
    {"name": "unsorted-input",
     "segments": [near(10, 14, "later words that follow here"),
                  far(5, 9, "another thing entirely"),
                  near(5, 9, "first of the equal start lines"),
                  far(5, 9, "first of the equal start lines"),
                  near(5, 8, "second equal start line comes after")],
     "local": None},
    {"name": "unicode-words",
     "segments": [far(0, 3, "café straße naïve"), near(0, 3, "Café STRASSE naïve")],
     "local": evidence(300, (0, 150))},
]


def render():
    calls = []
    for case in CALLS:
        spec = case["local"]
        local = None
        if spec is not None:
            frames = [False] * spec["frames"]
            for a, b in spec["on"]:
                for i in range(a, b):
                    frames[i] = True
            local = LocalEvidence(frames)
        calls.append({"name": case["name"], "segments": case["segments"], "local": spec,
                      "expected": label_call(case["segments"], local)})
    obj = {
        "anchors": [{"a": a, "b": b, "anchors": [list(x) for x in anchors(a, b)]} for a, b in ANCHORS],
        "calls": calls,
        "normalize": [{"text": t, "words": normalize(t).split()} for t in NORMALIZE],
        "tokens": [{"text": t, "tokens": t.split()} for t in TOKENS],
    }
    return json.dumps(obj, ensure_ascii=True, indent=1, sort_keys=True) + "\n"


def main(argv):
    mode = argv[1] if len(argv) > 1 else "--check"
    if len(argv) > 2 or mode not in ("--write", "--check"):
        print("usage: call_labels.py [--write | --check]", file=sys.stderr)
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
        print("call-labels.json is out of date; run python3 -I apps/ci/call_labels.py --write")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
