"""Tests for parse_swift.sh with a fake swiftc: no Swift toolchain, no network, no sleeps."""
import os
import shlex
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


REAL_MKTEMP = shutil.which("mktemp")

FAKE_MKTEMP = """#!/bin/sh
# Emulates macOS 27: a mktemp with no template ignores TMPDIR.
# A bare call goes to the elsewhere folder through an explicit template, so
# this fake does not itself rely on TMPDIR.
for a in "$@"; do
  case "$a" in
    -*) ;;
    *) exec @REAL@ "$@" ;;
  esac
done
echo "bare $*" >> @LOG@
exec @REAL@ "$@" @BARE_TEMPLATE@
"""

MACOS27_MKTEMP = """#!/bin/sh
# Stands in for macOS 27's mktemp: a bare call ignores TMPDIR.
for a in "$@"; do
  case "$a" in
    -*) ;;
    *) exec @REAL@ "$@" ;;
  esac
done
exec @REAL@ "$@" @SYSTEM_TEMPLATE@
"""


def write_fake_mktemp(path: Path, real: str, log: Path, elsewhere: Path) -> None:
    text = (FAKE_MKTEMP.replace("@REAL@", shlex.quote(real))
            .replace("@LOG@", shlex.quote(str(log)))
            .replace("@BARE_TEMPLATE@", shlex.quote(str(elsewhere) + "/tmp.XXXXXXXXXX")))
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(0o755)


@unittest.skipUnless(REAL_MKTEMP, "needs mktemp")
class ParseSwiftWithMacOS27MktempTests(ParseSwiftTmpdirTests):
    def setUp(self):
        super().setUp()
        self.elsewhere = Path(tempfile.mkdtemp(prefix="parse-swift-elsewhere-"))
        self.addCleanup(shutil.rmtree, self.elsewhere, True)
        self.bare_log = self.base / "bare-mktemp.txt"
        write_fake_mktemp(self.bin / "mktemp", REAL_MKTEMP, self.bare_log, self.elsewhere)

    def test_mktemp_is_given_a_template(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        shown = self.bare_log.read_text() if self.bare_log.exists() else ""
        self.assertFalse(self.bare_log.exists(), shown)

    def test_elsewhere_is_untouched(self):
        self.run_script()
        self.assertEqual(list(self.elsewhere.iterdir()), [])

    def test_fake_ignores_tmpdir_without_a_template(self):
        env = dict(os.environ)
        env["TMPDIR"] = str(self.caller_tmp)
        fake = str(self.bin / "mktemp")
        bare = subprocess.run([fake, "-d"], env=env, capture_output=True,
                              text=True, timeout=300).stdout.strip()
        self.addCleanup(shutil.rmtree, bare, True)
        self.assertTrue(bare.startswith(str(self.elsewhere) + os.sep), bare)
        self.assertTrue(self.bare_log.exists())
        named = subprocess.run([fake, "-d", f"{self.caller_tmp}/probe.XXXXXX"], env=env,
                               capture_output=True, text=True, timeout=300).stdout.strip()
        self.addCleanup(shutil.rmtree, named, True)
        self.assertTrue(named.startswith(str(self.caller_tmp) + os.sep), named)

    def test_fake_places_bare_call_without_tmpdir(self):
        system = Path(tempfile.mkdtemp(prefix="parse-swift-system-"))
        self.addCleanup(shutil.rmtree, system, True)
        stub = self.base / "macos27" / "mktemp"
        stub.parent.mkdir()
        stub.write_text(MACOS27_MKTEMP.replace("@REAL@", shlex.quote(REAL_MKTEMP))
                        .replace("@SYSTEM_TEMPLATE@",
                                 shlex.quote(str(system) + "/tmp.XXXXXXXXXX")))
        stub.chmod(0o755)
        fake = self.base / "fake-over-macos27" / "mktemp"
        write_fake_mktemp(fake, str(stub), self.bare_log, self.elsewhere)
        env = dict(os.environ)
        env["TMPDIR"] = str(self.caller_tmp)
        for args, check in (([], Path.is_file), (["-d"], Path.is_dir)):
            result = subprocess.run([str(fake), *args], env=env, capture_output=True,
                                    text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stderr)
            made = result.stdout.strip()
            self.addCleanup(shutil.rmtree, made, True)
            self.assertTrue(made.startswith(str(self.elsewhere) + os.sep), made)
            self.assertTrue(check(Path(made)), made)
            self.assertEqual(list(system.iterdir()), [])
            self.assertEqual(list(self.caller_tmp.iterdir()), [])
        self.assertTrue(self.bare_log.exists())


if __name__ == "__main__":
    unittest.main()
