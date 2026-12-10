"""Tests for retired_cli.py (step 25). Temporary roots; the sample hits live here."""
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import retired_cli as rc  # noqa: E402

REAL_ALLOWED = list(rc.ALLOWED)

# One sample line per pattern, name -> line.
SAMPLES = {
    "bin": "run bin/earshot now",
    "python": "see python/earmark.py",
    "etc": "copy etc/earshot.conf over",
    "tests": "read tests/fixtures/x",
    "install": "then run install.sh please",
    "home": "it lives in ~/.config/earshot",
    "command": "type earshot pending to list",
    "env": "set EARSHOT_ROOTS to a folder",
    "check-cli": "make check-cli",
}
EXTRA_SAMPLES = ["the `tests/` folder", "the `bin/` folder", "the `etc/` folder"]

NEAR_MISSES = [
    "#!/bin/bash",
    "/usr/bin/python3",
    "apps/ci/x.py",
    "Tests/Fixtures",
    "EARSHOT_BUNDLE_ID_PREFIX",
    "EARSHOT_SKIP_SCALE_TESTS",
    "earshot records",
    "/usr/local/etc/earshot.conf",
]


def _write(root, rel, text):
    p = Path(root) / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text, encoding="utf-8")
    return p


class RetiredCliTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        # Temporary roots have none of the allowlisted lines.
        patcher = mock.patch.object(rc, "ALLOWED", [])
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_repository_passes(self):
        with mock.patch.object(rc, "ALLOWED", REAL_ALLOWED):
            self.assertEqual(rc.problems(rc.ROOT), [])

    def test_each_pattern_is_caught(self):
        names = [n for n, _ in rc.PATTERNS]
        self.assertEqual(sorted(names), sorted(SAMPLES))
        _write(self.root, "doc.md", "\n".join(SAMPLES.values()) + "\n")
        expected = ["doc.md:%d: %s" % (i, n) for i, n in enumerate(SAMPLES, 1)]
        self.assertEqual(rc.problems(self.root), expected)

    def test_backtick_directory_forms_are_caught(self):
        _write(self.root, "doc.md", "\n".join(EXTRA_SAMPLES) + "\n")
        self.assertEqual(rc.problems(self.root),
                         ["doc.md:1: tests", "doc.md:2: bin", "doc.md:3: etc"])

    def test_near_misses_pass(self):
        _write(self.root, "doc.md", "\n".join(NEAR_MISSES) + "\n")
        self.assertEqual(rc.problems(self.root), [])

    def test_problem_never_prints_the_line(self):
        _write(self.root, "doc.md", "secret words bin/earshot more\n")
        found = rc.problems(self.root)
        self.assertEqual(found, ["doc.md:1: bin"])
        self.assertNotIn("secret", found[0])

    def test_exempt_paths_are_skipped(self):
        _write(self.root, "apps/steps/01-x.md", "bin/earshot\n")
        _write(self.root, "apps/contract/api-v1.md", "tests/fixtures/calls\n")
        _write(self.root, "apps/PLAN.md", "install.sh\n")
        _write(self.root, "README.md", "fine\n")
        self.assertEqual(rc.problems(self.root), [])

    def test_allowlisted_line_passes_and_stale_entry_fails(self):
        entry = rc.Allowed("README.md", "rm -f ~/.local/bin/earshot", "removal by hand")
        with mock.patch.object(rc, "ALLOWED", [entry]):
            _write(self.root, "README.md", "rm -f ~/.local/bin/earshot\n")
            self.assertEqual(rc.problems(self.root), [])
            _write(self.root, "README.md", "nothing here\n")
            self.assertEqual(rc.problems(self.root),
                             ["README.md: stale allowlist entry: rm -f ~/.local/bin/earshot"])
            # The same text in another file is not excused.
            _write(self.root, "README.md", "rm -f ~/.local/bin/earshot\n")
            _write(self.root, "other.md", "rm -f ~/.local/bin/earshot\n")
            self.assertEqual(rc.problems(self.root), ["other.md:1: home"])

    def test_allowlist_entry_without_a_reason_fails(self):
        entry = rc.Allowed("README.md", "rm -f ~/.local/bin/earshot", " ")
        with mock.patch.object(rc, "ALLOWED", [entry]):
            _write(self.root, "README.md", "rm -f ~/.local/bin/earshot\n")
            found = rc.problems(self.root)
        self.assertEqual(len(found), 1, found)
        self.assertIn("no reason", found[0])

    def test_shipped_allowlist_is_the_four_entries(self):
        self.assertEqual(len(REAL_ALLOWED), 4)
        for a in REAL_ALLOWED:
            self.assertTrue(a.reason.strip())

    def test_no_files_is_a_problem(self):
        self.assertIn("retired_cli.py: no files scanned", rc.problems(self.root))
        _write(self.root, "apps/steps/x.md", "bin/earshot\n")
        self.assertIn("retired_cli.py: no files scanned", rc.problems(self.root))

    @unittest.skipUnless(shutil.which("git"), "git not installed")
    def test_git_root_reads_only_tracked_files(self):
        def git(*args):
            subprocess.run(["git", "-C", str(self.root), *args], check=True,
                           capture_output=True)
        git("init", "-q")
        _write(self.root, "ok.md", "fine\n")
        git("add", "ok.md")
        _write(self.root, "untracked.md", "bin/earshot\n")
        self.assertEqual(rc.problems(self.root), [])
        git("add", "untracked.md")
        self.assertEqual(rc.problems(self.root), ["untracked.md:1: bin"])

    def test_undecodable_file_is_skipped(self):
        (self.root / "icon.png").write_bytes(b"\xff\xfe bin/earshot \x80")
        _write(self.root, "ok.md", "fine\n")
        self.assertEqual(rc.problems(self.root), [])

    def test_main_exit_codes(self):
        _write(self.root, "ok.md", "fine\n")
        self.assertEqual(rc.main(["--check", "--root", str(self.root)]), 0)
        _write(self.root, "bad.md", "bin/earshot\n")
        with mock.patch("sys.stderr"):
            self.assertEqual(rc.main(["--check", "--root", str(self.root)]), 1)

    def test_bad_usage_exits_2(self):
        with mock.patch("sys.stderr"):
            self.assertEqual(rc.main([]), 2)
            self.assertEqual(rc.main(["--bogus"]), 2)
            self.assertEqual(rc.main(["--check", "--root"]), 2)


if __name__ == "__main__":
    unittest.main()
