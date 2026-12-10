"""Tests for frozen_fixtures.py (step 25)."""
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import frozen_fixtures as ff  # noqa: E402

CORE_FIXTURES = "apps/EarshotCore/Tests/Fixtures"
MEETING = ff.FROZEN_DIRS[0]


def _copy_set(root):
    """Copy every pinned file, and the contract, into a temporary root."""
    for rel in list(ff.FROZEN) + [ff.CONTRACT]:
        dest = Path(root) / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ff.ROOT / rel, dest)


def _flip_a_byte(path):
    data = bytearray(path.read_bytes())
    data[0] ^= 0x01
    path.write_bytes(bytes(data))


class FrozenFixturesTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        _copy_set(self.root)

    def test_repository_passes(self):
        self.assertEqual(ff.problems(ff.ROOT), [])

    def test_copied_set_passes(self):
        self.assertEqual(ff.problems(self.root), [])

    def test_table_covers_the_frozen_files(self):
        self.assertEqual(len(ff.FROZEN), 27)
        for name in ("trim-prompt-cases.json", "summary-reference.json", "request-key-cases.json"):
            self.assertIn(CORE_FIXTURES + "/" + name, ff.FROZEN)
        self.assertIn(ff.HARMONIZE, ff.FROZEN)
        inside = [p for p in ff.FROZEN if p.startswith(MEETING + "/")]
        self.assertEqual(len(inside), 23)
        self.assertIn(MEETING + "/.gitattributes", ff.FROZEN)
        for value in ff.FROZEN.values():
            self.assertRegex(value, r"^[0-9a-f]{64}$")

    def test_harmonize_hash_is_the_contracts(self):
        self.assertEqual(
            ff.FROZEN[ff.HARMONIZE],
            "cb48664528fca496e508ee32fa6029d16e72a9f6c3cb10056646e5a037829eb5",
        )

    def test_changed_byte_fails(self):
        for rel in (MEETING + "/slugs.json", CORE_FIXTURES + "/trim-prompt-cases.json"):
            with self.subTest(rel=rel):
                _copy_set(self.root)
                _flip_a_byte(self.root / rel)
                found = ff.problems(self.root)
                self.assertEqual(len(found), 1, found)
                self.assertTrue(found[0].startswith(rel + ": sha256 "), found)
                _copy_set(self.root)

    def test_missing_file_fails(self):
        rel = MEETING + "/cases.json"
        (self.root / rel).unlink()
        self.assertEqual(ff.problems(self.root), [rel + ": missing"])

    def test_unpinned_file_in_frozen_dir_fails(self):
        extra = self.root / MEETING / "extra.json"
        extra.write_text("{}", encoding="utf-8")
        self.assertEqual(ff.problems(self.root), [MEETING + "/extra.json: not pinned"])

    def test_unpinned_dot_file_in_frozen_dir_fails(self):
        (self.root / MEETING / "writer" / ".hidden").write_text("x", encoding="utf-8")
        self.assertEqual(ff.problems(self.root), [MEETING + "/writer/.hidden: not pinned"])

    def test_contract_quote_mismatch_fails(self):
        path = self.root / ff.CONTRACT
        text = path.read_text(encoding="utf-8")
        pinned = ff.FROZEN[ff.HARMONIZE]
        path.write_text(text.replace(pinned, "0" * 64, 1), encoding="utf-8")
        found = ff.problems(self.root)
        self.assertEqual(len(found), 1, found)
        self.assertIn("harmonize.json hash", found[0])
        self.assertIn("0" * 64, found[0])

    def test_missing_contract_fails(self):
        (self.root / ff.CONTRACT).unlink()
        self.assertEqual(ff.problems(self.root), [ff.CONTRACT + ": missing"])

    def test_empty_table_fails(self):
        with mock.patch.object(ff, "FROZEN", {}):
            found = ff.problems(self.root)
        self.assertIn("frozen_fixtures.py: table is empty", found)
        self.assertTrue(any("nothing pinned under" in line for line in found), found)

    def test_main_exit_codes(self):
        self.assertEqual(ff.main(["--check", "--root", str(self.root)]), 0)
        (self.root / MEETING / "cases.json").unlink()
        with mock.patch("sys.stderr"):
            self.assertEqual(ff.main(["--check", "--root", str(self.root)]), 1)

    def test_bad_usage_exits_2(self):
        with mock.patch("sys.stderr"):
            self.assertEqual(ff.main([]), 2)
            self.assertEqual(ff.main(["--bogus"]), 2)
            self.assertEqual(ff.main(["--check", "--root"]), 2)

    def test_script_runs_as_a_program(self):
        done = subprocess.run(
            [sys.executable, "-I", str(Path(ff.__file__)), "--check"],
            capture_output=True, text=True,
        )
        self.assertEqual(done.returncode, 0, done.stderr)


if __name__ == "__main__":
    unittest.main()
