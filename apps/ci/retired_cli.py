"""Fail when a tracked file names the retired command-line tool (step 25).

Run as `python3 -I apps/ci/retired_cli.py --check [--root DIR]`.

The earshot command-line tool is gone. This scan fails when a tracked file
names a path it lived at, a file it installed, an environment variable it
read, an `earshot` subcommand, or its old make target, outside EXEMPT and
the few lines in ALLOWED. Only tracked and staged files are read when ROOT is
a git checkout, so untracked files in someone's working copy are never read.
A line's text is never printed: a problem is `path:line: pattern`.

Exit 0: fine. Exit 1: one line per problem on stderr. Exit 2: bad usage.
"""
import os
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# (name, regex), case-sensitive.
PATTERNS = [
    ("bin", re.compile(r"(?<![\w./-])bin/earshot\b|`bin/`")),
    ("python", re.compile(r"(?<![\w./-])python/")),
    ("etc", re.compile(r"(?<![\w./-])etc/earshot|`etc/`")),
    ("tests", re.compile(r"(?<![\w./-])tests/(fixtures|run\.sh|test_)|`tests/`")),
    ("install", re.compile(r"\binstall\.sh\b")),
    ("home", re.compile(r"\.local/(bin|share)/earshot|\.config/earshot")),
    ("command", re.compile(
        r"\bearshot (rec|record|devices|transcribe|tx|summarize|sum|list|ls|grep|search"
        r"|clean|pending|offload|process|diarize)\b")),
    # Every variable the tool, its config and its tests read. The apps' own
    # (EARSHOT_BUNDLE_ID_PREFIX, EARSHOT_SKIP_SCALE_TESTS, EARSHOT_DERIVED_DATA,
    # EARSHOT_LABEL_SAMPLES) do not match.
    ("env", re.compile(
        r"\bEARSHOT_(AFTER_REC|AUTOSTOP_SILENCE|BLACKHOLE_NAME|CLAUDE_MODEL|CLEAN_DAYS|CLI"
        r"|CONF|DEFAULT_CONTEXT|DEFAULT_PROFILE|EARMARK_HOST|EARMARK_PORT|EARMARK_PROMPT_MAX"
        r"|EARMARK_TOKEN|EARMARK_URL|FIXTURE_TITLE|LANGUAGE|MAX_MINUTES|MONITOR|MY_NAME"
        r"|OLLAMA_MODEL|OLLAMA_URL|OPENAI_API_KEY|OPENAI_MODEL|OPENAI_URL|OUT_ROOT"
        r"|OUT_ROOT_BUSINESS|OUT_ROOT_PERSONAL|POLL_SECS|PROMPT_FILE|PYTHON|ROOTS|SAMPLE_RATE"
        r"|SILENCE_DB|SILENT_DB|SPARK_HOST|SSH_OPTS|SUMMARY_BACKEND|SUMMARY_MAX_TOKENS|TTY)\b")),
    ("check-cli", re.compile(r"\bcheck-cli\b")),
]

# Path prefixes, matched with str.startswith.
EXEMPT = (
    "apps/steps/",                 # step plans are history
    "apps/PLAN.md",                # step briefs are history
    "apps/contract/",              # earmark's text, vendored verbatim; its paths are earmark's
    ".claude/",                    # the build loop's own agents; changed by the main session
    ".github/",                    # read-only in the sandbox; synced from apps/ci by the operator
    "apps/ci/retired_cli.py",      # holds the patterns
    "apps/ci/test_retired_cli.py", # holds sample hits
)


@dataclass(frozen=True)
class Allowed:
    path: str    # repo-relative
    text: str    # an exact substring of the line
    reason: str  # non-empty


ALLOWED = [
    Allowed("apps/DESIGN.md", "audio cleanup (`earshot clean`)",
            "decision 11 in section 2, the operator's words; agents do not change section 2"),
    Allowed("README.md", "rm -f ~/.local/bin/earshot", "how to remove an installed copy by hand"),
    Allowed("README.md", "rm -rf ~/.local/share/earshot", "how to remove an installed copy by hand"),
    Allowed("README.md", "rm -rf ~/.config/earshot", "how to remove an installed copy by hand"),
]


def listed_files(root):
    """Repo-relative POSIX paths. Raises RuntimeError when git is needed and fails."""
    root = Path(root)
    if (root / ".git").exists():
        try:
            done = subprocess.run(["git", "-C", str(root), "ls-files", "-z"],
                                  capture_output=True, check=False)
        except OSError as e:
            raise RuntimeError("git ls-files could not run: %s" % e.__class__.__name__)
        if done.returncode != 0:
            raise RuntimeError("git ls-files failed")
        return sorted(p for p in done.stdout.decode("utf-8", "replace").split("\0") if p)
    found = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d != ".git"]
        for name in filenames:
            p = Path(dirpath) / name
            if p.is_file():
                found.append(p.relative_to(root).as_posix())
    return sorted(found)


def _exempt(rel):
    return any(rel.startswith(prefix) for prefix in EXEMPT)


def problems(root):
    root = Path(root)
    out = []
    for a in ALLOWED:
        if not a.reason.strip():
            out.append("%s: allowlist entry has no reason: %s" % (a.path, a.text))
    try:
        files = [f for f in listed_files(root) if not _exempt(f)]
    except RuntimeError as e:
        return out + ["retired_cli.py: " + str(e)]
    if not files:
        return out + ["retired_cli.py: no files scanned"]
    used = set()
    for rel in files:
        path = root / rel
        try:
            text = path.read_bytes().decode("utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        for number, line in enumerate(text.split("\n"), 1):
            for name, pattern in PATTERNS:
                if not pattern.search(line):
                    continue
                excused = [a for a in ALLOWED if a.path == rel and a.text in line]
                if excused:
                    used.update(excused)
                    continue
                out.append("%s:%d: %s" % (rel, number, name))
    for a in ALLOWED:
        if a not in used:
            out.append("%s: stale allowlist entry: %s" % (a.path, a.text))
    return out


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
            check = False
            break
    if not check:
        print("usage: retired_cli.py --check [--root DIR]", file=sys.stderr)
        return 2
    found = problems(root)
    for line in found:
        print(line, file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
