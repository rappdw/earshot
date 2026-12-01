"""Tests for parse_swift.sh with a fake swiftc: no Swift toolchain, no network, no sleeps."""
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPT = HERE / "parse_swift.sh"

FAKE_SWIFTC = """#!/bin/sh
if [ "$1" = "--version" ]; then
  echo "Swift version 6.0.3 (fake)"
  exit 0
fi
echo "$TMPDIR" >> "$FAKE_LOG"
mkdir -p "$TMPDIR/TemporaryDirectory.fake"
exit 0
"""


class ParseSwiftTmpdirTests(unittest.TestCase):
    def setUp(self):
        self.base = Path(tempfile.mkdtemp(prefix="parse-swift-test-"))
        self.addCleanup(shutil.rmtree, self.base, True)
        self.bin = self.base / "bin"
        self.bin.mkdir()
        fake = self.bin / "swiftc"
        fake.write_text(FAKE_SWIFTC)
        fake.chmod(fake.stat().st_mode | stat.S_IXUSR)
        self.caller_tmp = Path(tempfile.mkdtemp(prefix="parse-swift-caller-"))
        self.addCleanup(shutil.rmtree, self.caller_tmp, True)
        self.log = self.base / "log.txt"

    def run_script(self):
        env = dict(os.environ)
        env["PATH"] = str(self.bin) + os.pathsep + env.get("PATH", "")
        env["TMPDIR"] = str(self.caller_tmp)
        env["FAKE_LOG"] = str(self.log)
        return subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True,
                              text=True, timeout=300)

    def test_swiftc_gets_a_private_tmpdir(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        dirs = [line for line in self.log.read_text().splitlines() if line]
        self.assertTrue(dirs)
        for d in dirs:
            self.assertNotEqual(d, str(self.caller_tmp))
            self.assertTrue(d.startswith(str(self.caller_tmp) + os.sep), d)

    def test_temporaries_are_removed(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(self.log.exists())
        self.assertEqual(list(self.caller_tmp.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
