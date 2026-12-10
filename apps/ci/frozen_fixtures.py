"""Pin the frozen fixtures by SHA-256 (step 25).

Run as `python3 -I apps/ci/frozen_fixtures.py --check [--root DIR]`.

DESIGN section 6, "Frozen references": until step 25 the command-line tool's
Python regenerated some fixtures and `make lint` compared them with the
committed copies. That tool is gone. The committed files are now the source of
truth, and this check fails when one of them changes. A frozen file changes
only together with its pinned hash here, on purpose, said in a step plan.
`harmonize.json` is shared with earmark and changes only in agreement with it;
its hash is also quoted in the contract (apps/contract/api-v1.md, section 14),
and the two must agree.

Exit 0: fine. Exit 1: one line per problem on stderr (paths and hashes, never
file contents). Exit 2: bad usage.
"""
import hashlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

HARMONIZE = "apps/contract/fixtures/harmonize.json"
CONTRACT = "apps/contract/api-v1.md"

# Repo-relative POSIX path -> lowercase sha256 hex. Written as literals, never
# computed from git at run time.
FROZEN = {
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/.gitattributes": (
        "705fd4d6451a31d36b3df7de96f83f30ac976c9b4a6d1e51671d8e2f33e2d0da"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/cases.json": (
        "1162616721122ebd209ac333bc6fd4eb184c0ea0b58857239778358338b9b1f8"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/cli/call/meeting.json": (
        "a547a6f39797f921217d54f1b9cefeadd3b71b4c724c801469af0154a7c5e88f"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/cli/in-person/meeting.json": (
        "fdfa64bb1da7d3dddfb0d8029050711be72ed27d95e1ca69a415516dc6218b2b"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/notes/no-model.md": (
        "7072e5fea5b04654eb080522e934ce041f34320c7b5d8ce9ead0f97563aa60d6"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/notes/qwen.md": (
        "7867bb7e78a959440710572d683ecfc516ce37821d32170b69ea7a1760cf14e2"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/call/summary-input-json.txt": (
        "d4ff79dd8d811ee85d9efcdb216ac25bb3cb71c1b6293c2ed3bfb3e4f62f830e"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/call/summary-input-md.txt": (
        "38f3e72615694c45a40ceeab330c69779fbf7e52baa886c9f374132dc76d81a2"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/call/transcript.json": (
        "c6b2ebb70e9b62cfde54b3068ead264e6f713cba8354349fa00933ed3cd5b9f5"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/call/transcript.md": (
        "064416caf9598d9684165752eed2c5cca4e999fc79fb3a35a63827ca6f1fcf45"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/far-skipped/summary-input-json.txt": (
        "6874ec44ab098aef2f22c36e9f7cc4292bcf4087c240f71a54225e0c046c3f99"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/far-skipped/summary-input-md.txt": (
        "db058fdf572bc841f3c962479ab20425311c0c329c8653659a27abcc8aee04db"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/far-skipped/transcript.json": (
        "cf1e0e6e8acc12647b465f4ecb5a7b015123188325e789213e2285ad776c81f4"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/far-skipped/transcript.md": (
        "db058fdf572bc841f3c962479ab20425311c0c329c8653659a27abcc8aee04db"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/in-person/summary-input-json.txt": (
        "133af4ab93f4b871d0e73db160d118f0a043bfd7fb10f9c32def8300245befb8"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/in-person/summary-input-md.txt": (
        "e8cdc2382e3186389abd97046c91760f579eaaca45e846674b73bd01a2215847"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/in-person/transcript.json": (
        "cca8b55af5a60960695412c97fb24ade01c116151aa1d4536da306926b7b6699"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/pipeline/in-person/transcript.md": (
        "e8cdc2382e3186389abd97046c91760f579eaaca45e846674b73bd01a2215847"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/slugs.json": (
        "0240e4efdfaf3d2b385697ca218d47171f443887819a3e2b62cf8fff49c30de8"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/writer/odd-values/transcript.json": (
        "0238ba7928ad01d50fdeb967921a12bd0934417f2899e291ca1ed76f257439c6"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/writer/odd-values/transcript.md": (
        "9e0338405f222ca2487dcd2581a9a809b6599073557a239e032deb4e561524e2"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/writer/titled/transcript.json": (
        "59a3716ab8788e9bf4bc733f0c4d31264f6eb3314c081b71ed819015a2098277"
    ),
    "apps/EarshotCore/Tests/Fixtures/meeting-folder/writer/titled/transcript.md": (
        "b04495c4c55111b78ebd29a6063dbc823343d9050c7efd38d13b4e2ad3c473f4"
    ),
    "apps/EarshotCore/Tests/Fixtures/trim-prompt-cases.json": (
        "6564034b64eae26b6ad322337da817f023e6132c99a6e96a2d4769f39e81528a"
    ),
    "apps/EarshotCore/Tests/Fixtures/summary-reference.json": (
        "eafefe52a6029119bb6f2d6e4286b25bb95efe6b1986456bdea391656b0f0761"
    ),
    "apps/EarshotCore/Tests/Fixtures/request-key-cases.json": (
        "19e7f2e1f72d19c94df0a2ca9bf9bb70834fecd3dc5f2b867cb84c0407f7c2a2"
    ),
    HARMONIZE: (
        "cb48664528fca496e508ee32fa6029d16e72a9f6c3cb10056646e5a037829eb5"
    ),
}

# Every file under these directories must be in FROZEN.
FROZEN_DIRS = ("apps/EarshotCore/Tests/Fixtures/meeting-folder",)

_HEX64 = re.compile(r"(?<![0-9A-Za-z])[0-9a-fA-F]{64}(?![0-9A-Za-z])")


def _sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def problems(root):
    root = Path(root)
    out = []
    if not FROZEN:
        out.append("frozen_fixtures.py: table is empty")
    for d in FROZEN_DIRS:
        if not any(p.startswith(d + "/") for p in FROZEN):
            out.append("frozen_fixtures.py: nothing pinned under " + d)
    for rel, pinned in sorted(FROZEN.items()):
        path = root / rel
        if not path.is_file():
            out.append(rel + ": missing")
            continue
        actual = _sha256(path)
        if actual != pinned:
            out.append("%s: sha256 %s, pinned %s" % (rel, actual, pinned))
    for d in FROZEN_DIRS:
        base = root / d
        if not base.is_dir():
            continue
        for path in sorted(p for p in base.rglob("*") if p.is_file()):
            rel = path.relative_to(root).as_posix()
            if rel not in FROZEN:
                out.append(rel + ": not pinned")
    out.extend(_contract_problems(root))
    return out


def _contract_problems(root):
    pinned = FROZEN.get(HARMONIZE, "none")
    path = root / CONTRACT
    prefix = CONTRACT + ": harmonize.json hash "
    if not path.is_file():
        return [CONTRACT + ": missing"]
    text = path.read_text(encoding="utf-8", errors="replace")
    i = text.find("harmonize.json")
    if i < 0:
        return [prefix + "none differs from the pinned " + pinned]
    found = [m.lower() for m in _HEX64.findall(text[i:i + 400])]
    if found != [pinned]:
        shown = ",".join(found) if found else "none"
        return [prefix + shown + " differs from the pinned " + pinned]
    return []


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    root = ROOT
    check = False
    while args:
        a = args.pop(0)
        if a == "--check":
            check = True
        elif a == "--root" and args:
            root = Path(args.pop(0))
        else:
            print("usage: frozen_fixtures.py --check [--root DIR]", file=sys.stderr)
            return 2
    if not check:
        print("usage: frozen_fixtures.py --check [--root DIR]", file=sys.stderr)
        return 2
    found = problems(root)
    for line in found:
        print(line, file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
