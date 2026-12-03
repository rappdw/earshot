"""Every mktemp call in apps/ci and the Makefile must pass a template under TMPDIR.

On macOS 27 a bare mktemp ignores TMPDIR, so the check scripts name a template.
"""
import re
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
CALL = re.compile(r"\bmktemp\b")
GOOD = re.compile(
    r'\bmktemp(?: -d)? "\$\{TMPDIR:-/tmp\}/[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*\.XXXXXX"')


def scanned_files() -> list[Path]:
    found = []
    for pattern in ("*.sh", "*.py", "*.yml"):
        found += [p for p in HERE.glob(pattern) if not p.name.startswith("test_")]
    return sorted(found) + [ROOT / "Makefile"]


def bare_calls(text: str) -> list[tuple[int, str]]:
    hits = []
    for number, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith("#"):
            continue
        if len(CALL.findall(line)) != len(GOOD.findall(line)):
            hits.append((number, line.strip()))
    return hits


class MktempTemplateTests(unittest.TestCase):
    def test_scanned_files_include_the_scripts(self):
        names = [p.name for p in scanned_files()]
        for name in ("parse_swift.sh", "check-core.sh", "check-apple.sh", "ci.yml", "Makefile"):
            self.assertIn(name, names)
        for p in scanned_files():
            self.assertTrue(p.exists(), p)

    def test_every_mktemp_has_a_template(self):
        problems = []
        for p in scanned_files():
            for number, line in bare_calls(p.read_text()):
                problems.append(f"{p.name}:{number}: {line}")
        self.assertEqual(problems, [])

    def test_scripts_still_use_mktemp(self):
        expected = {"parse_swift.sh": 1, "check-core.sh": 1, "check-apple.sh": 2}
        for name, count in expected.items():
            code = [ln for ln in (HERE / name).read_text().splitlines()
                    if not ln.lstrip().startswith("#")]
            self.assertEqual(len(CALL.findall("\n".join(code))), count, name)

    def test_old_forms_are_caught(self):
        for line in (
            'work=$(mktemp -d)',
            'SCALE_LOG="$(mktemp)"',
            'TMP="$(mktemp -d)"',
            'x=$(mktemp -t earshot)',
            'x=$(mktemp -d /tmp/x.XXXXXX)',
            'x=$(mktemp "$TMPDIR/x.XXXXXX")',
            'x=$(mktemp -u "${TMPDIR:-/tmp}/x.XXXXXX")',
            'x=$(mktemp -d "${TMPDIR:-/tmp}/x.XX")',
        ):
            self.assertEqual(len(bare_calls(line)), 1, line)

    def test_new_forms_pass(self):
        for line in (
            'work=$(mktemp -d "${TMPDIR:-/tmp}/parse-swift.XXXXXX")',
            'SCALE_LOG="$(mktemp "${TMPDIR:-/tmp}/check-core-scale.XXXXXX")"',
            'SCALE_LOG="$(mktemp "${TMPDIR:-/tmp}/check-apple-scale.XXXXXX")"',
            'TMP="$(mktemp -d "${TMPDIR:-/tmp}/check-apple.XXXXXX")"',
            '# a bare mktemp -d is wrong',
        ):
            self.assertEqual(bare_calls(line), [], line)


if __name__ == "__main__":
    unittest.main()
