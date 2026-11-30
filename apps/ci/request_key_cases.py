"""Generate or check the request key fixture.

Run as `python3 -I apps/ci/request_key_cases.py [--write | --check]`. The
fixture (apps/EarshotCore/Tests/Fixtures/request-key-cases.json) holds SHA-256
digests from hashlib, the summary keys from summarize._summary_key and the
transcription keys from transcribe.request_key, so the Swift tests can compare
PortableSHA256 and RequestKey with what the CLI computes. --check (the default)
fails when the committed file differs from what the Python gives now.
"""
import hashlib
import json
import os
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "python"))
import summarize  # noqa: E402
import transcribe  # noqa: E402

FIXTURE = ROOT / "apps" / "EarshotCore" / "Tests" / "Fixtures" / "request-key-cases.json"


def sha256_cases():
    cases = []

    def add(name, data):
        cases.append({"name": name, "hex": data.hex(), "digest": hashlib.sha256(data).hexdigest()})

    add("empty", b"")
    add("abc", b"abc")
    add("nist-448-bit", b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
    add("nist-896-bit", b"abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu")
    add("utf8-text", "café 日本 😀 é".encode("utf-8"))
    for n in range(131):
        add(f"pattern-{n}", bytes((i * 31 + 7) % 256 for i in range(n)))
    add("ff-1000", b"\xff" * 1000)
    cases.append({"name": "million-a", "repeat_hex": "61", "count": 1000000,
                  "digest": hashlib.sha256(b"a" * 1000000).hexdigest()})
    return cases


def summary_cases():
    sp = summarize.SYSTEM_PROMPT
    cases = []

    def add(name, instructions, transcript):
        cases.append({"name": name, "instructions": instructions, "transcript": transcript,
                      "key": summarize._summary_key(transcript, instructions)})

    add("short", "i", "t")
    add("system-prompt", sp, "[00:00:01] YOU: hello\n")
    add("empty-both", "", "")
    odd = "a\x00b\r\ncé é   \U0001F600 \U0001F44D\U0001F3FD"
    add("odd-text", odd, odd)
    add("separator-first", "c", "a\x00b")
    add("separator-second", "b\x00c", "a")
    transcript = "日a " * 100000
    cases.append({"name": "long", "instructions": sp, "transcript_repeat": "日a ",
                  "transcript_count": 100000, "key": summarize._summary_key(transcript, sp)})
    return cases


def transcription_cases():
    words = " ".join(f"term{i:03d}" for i in range(200))[:1000]
    prompts = [None, "Kong Kafka", "café 日本 😀 é a|b", words]
    languages = [None, "en", "pt"]
    names = ["far_remote.flac", "near_me.wav", "café 日本.flac"]
    sizes = [1, 2048, 115000000]
    mtimes = [1795856400000000000, 1795856400750000000, 1700000000123456789]
    combos = [("far_remote.flac", 2048, 1795856400750000000, "Kong Kafka", "en")]
    for i in range(12):
        combos.append((names[i % 3], sizes[i % 3], mtimes[(i // 3) % 3], prompts[i % 4], languages[(i + 1) % 3]))
    cases = []
    with tempfile.TemporaryDirectory() as td:
        for i, (name, size, mtime_ns, prompt, language) in enumerate(combos):
            path = os.path.join(td, name)
            with open(path, "wb"):
                pass
            os.truncate(path, size)
            os.utime(path, ns=(mtime_ns, mtime_ns))
            cases.append({
                "name": f"case-{i}",
                "file_name": name,
                "size": size,
                "mtime_ns": mtime_ns,
                "modified_seconds": int(os.stat(path).st_mtime),
                "prompt": prompt,
                "language": language,
                "key": transcribe.request_key(path, prompt, language),
            })
            os.remove(path)
    return cases


def render():
    obj = {"sha256": sha256_cases(), "summary": summary_cases(), "transcription": transcription_cases()}
    return json.dumps(obj, ensure_ascii=True, indent=1, sort_keys=True) + "\n"


def main(argv):
    mode = argv[1] if len(argv) > 1 else "--check"
    if len(argv) > 2 or mode not in ("--write", "--check"):
        print("usage: request_key_cases.py [--write | --check]", file=sys.stderr)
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
        print("request-key-cases.json is out of date; run "
              "python3 -I apps/ci/request_key_cases.py --write")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
