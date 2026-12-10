"""Tests for check-xcode.sh (driven with fake xcode-select and xcodebuild) and
for the order and arguments in check-apple.sh."""
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
BASH = shutil.which("bash")
XCODE = "/Applications/Xcode.app/Contents/Developer"
CLT = "/Library/Developer/CommandLineTools"
FIX_SELECT = "sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
FIX_ENV = "DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make check-apple"


@unittest.skipUnless(BASH and Path("/bin/sh").exists(), "needs bash and /bin/sh")
class ToolchainTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.tmp = Path(self._tmp.name)
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        self.marker = self.tmp / "xcodebuild-ran"

    def fake(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def select(self, printed):
        self.fake("xcode-select", f"echo '{printed}'\n")

    def xcodebuild(self, text="Xcode 26.0", code=0):
        self.fake("xcodebuild", f"echo ran >> '{self.marker}'\necho '{text}'\nexit {code}\n")

    def run_script(self, *args, developer_dir=None):
        env = {"PATH": str(self.bin)}
        if developer_dir is not None:
            env["DEVELOPER_DIR"] = developer_dir
        return subprocess.run([BASH, str(HERE / "check-xcode.sh"), *args], env=env,
                              capture_output=True, text=True)

    def test_xcode_selected_passes(self):
        self.select(XCODE)
        self.xcodebuild()
        r = self.run_script()
        self.assertEqual((r.returncode, r.stderr, r.stdout), (0, "", ""))
        self.assertTrue(self.marker.exists())

    def test_command_line_tools_selected_fails(self):
        self.select(CLT)
        self.xcodebuild()
        r = self.run_script()
        self.assertEqual(r.returncode, 1)
        self.assertIn("Command Line Tools", r.stderr)
        self.assertIn(FIX_SELECT, r.stderr)
        self.assertIn(FIX_ENV, r.stderr)
        self.assertFalse(self.marker.exists())

    def test_trailing_slash_is_command_line_tools(self):
        self.select(CLT + "///")
        self.xcodebuild()
        r = self.run_script()
        self.assertEqual(r.returncode, 1)
        self.assertIn("Command Line Tools", r.stderr)
        self.assertFalse(self.marker.exists())

    def test_developer_dir_wins_over_xcode_select(self):
        self.xcodebuild()
        self.select(XCODE)
        self.assertEqual(self.run_script(developer_dir=CLT).returncode, 1)
        self.select(CLT)
        self.assertEqual(self.run_script(developer_dir=XCODE).returncode, 0)

    def test_empty_developer_dir_is_unset(self):
        self.xcodebuild()
        self.select(CLT)
        self.assertEqual(self.run_script(developer_dir="").returncode, 1)
        self.select(XCODE)
        self.assertEqual(self.run_script(developer_dir="").returncode, 0)

    def test_xcodebuild_failure_fails(self):
        self.select(XCODE)
        self.xcodebuild("You have not agreed to the Xcode license agreements.", 69)
        r = self.run_script()
        self.assertEqual(r.returncode, 1)
        self.assertIn("You have not agreed to the Xcode license agreements.", r.stderr)
        self.assertIn(FIX_SELECT, r.stderr)
        self.assertIn(FIX_ENV, r.stderr)

    def test_xcodebuild_missing_fails(self):
        self.select(XCODE)
        r = self.run_script()
        self.assertEqual(r.returncode, 1)
        self.assertIn("needs Xcode", r.stderr)
        self.assertIn(FIX_SELECT, r.stderr)

    def test_xcode_select_missing_uses_xcodebuild(self):
        self.xcodebuild()
        self.assertEqual(self.run_script().returncode, 0)
        self.assertTrue(self.marker.exists())

    def test_arguments_are_refused(self):
        self.select(XCODE)
        self.xcodebuild()
        self.assertEqual(self.run_script("--x").returncode, 2)


class CheckAppleScriptTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        text = (HERE / "check-apple.sh").read_text()
        cls.text = text
        cls.lines = re.sub(r"\\\n\s*", " ", text).splitlines()

    def index(self, pattern):
        for i, line in enumerate(self.lines):
            if re.search(pattern, line) and not line.lstrip().startswith("#"):
                return i
        self.fail(f"no line matches {pattern}")

    def test_toolchain_check_runs_first(self):
        call = self.index(r"check-xcode\.sh")
        for pattern in (r"swift --version", r"swift test", r"command -v xcodegen|XCODEGEN\}\" generate",
                        r"xcodebuild "):
            self.assertLess(call, self.index(pattern), pattern)
        guard = self.lines[call - 1]
        self.assertIn("GENERATE_ONLY", guard)
        self.assertIn("Darwin", guard)
        self.assertTrue(guard.lstrip().startswith("if "))

    def test_check_copy_is_in_tmp(self):
        line = self.lines[self.index(r"^CHECK_ENTITLEMENTS=")]
        self.assertTrue(line.startswith('CHECK_ENTITLEMENTS="${TMP}/'), line)
        self.assertIn('TMP="$(mktemp -d "${TMPDIR:-/tmp}/check-apple.XXXXXX")"', self.text)
        self.assertRegex(self.text, r'rm -rf "\$\{TMP\}"')

    def test_mac_release_build_uses_check_copy(self):
        build = self.index(r"xcodebuild build -scheme EarshotMac -configuration Release")
        self.assertIn('CODE_SIGN_ENTITLEMENTS="${CHECK_ENTITLEMENTS}"', self.lines[build])
        strip = self.index(r"--strip-keychain-group")
        self.assertLess(strip, build)
        self.assertIn('--out "${CHECK_ENTITLEMENTS}"', self.lines[strip])

    def test_signed_comparison_uses_check_copy(self):
        line = self.lines[self.index(r"--signed-entitlements")]
        self.assertIn('--source "${CHECK_ENTITLEMENTS}"', line)
        uses = [l for l in self.lines
                if "EarshotMac.entitlements" in l and not l.lstrip().startswith("#")]
        self.assertEqual(len(uses), 1)
        self.assertIn("--strip-keychain-group", uses[0])

    def test_simulator_run_uses_empty_entitlements(self):
        run = self.index(r"run_tests EarshotiOS ")
        self.assertIn('CODE_SIGN_ENTITLEMENTS="${SIM_ENTITLEMENTS}"', self.lines[run])
        assign = self.index(r"^SIM_ENTITLEMENTS=")
        self.assertTrue(self.lines[assign].startswith('SIM_ENTITLEMENTS="${TMP}/'), self.lines[assign])
        self.assertLess(assign, run)
        write = self.index(r'> "\$\{SIM_ENTITLEMENTS\}"')
        self.assertLess(assign, write)
        self.assertLess(write, run)
        self.assertIn("'<dict/>'", self.lines[write])
        self.assertNotIn("<key>", self.lines[write])
        # the only entitlements file the iPhone run signs from is that copy
        for line in self.lines:
            if line.lstrip().startswith("#") or "CODE_SIGN_ENTITLEMENTS" not in line:
                continue
            self.assertTrue("SIM_ENTITLEMENTS" in line or "CHECK_ENTITLEMENTS" in line, line)

    def test_share_manifest_is_checked_in_the_build(self):
        line = self.lines[self.index(r"PlugIns/EarshotShare\.appex/PrivacyInfo\.xcprivacy")]
        self.assertIn("--check-manifest", line)
        self.assertIn("--platform iOSShare", line)
        self.assertIn("Release-iphoneos/EarshotiOS.app/PlugIns/", line)
        build = self.index(r"xcodebuild build -scheme EarshotiOS -configuration Release")
        self.assertLess(build, self.lines.index(line))

    def test_share_rule_is_checked_in_the_build(self):
        line = self.lines[self.index(r"--check-activation-rule")]
        self.assertIn("Release-iphoneos/EarshotiOS.app/PlugIns/EarshotShare.appex/Info.plist", line)
        build = self.index(r"xcodebuild build -scheme EarshotiOS -configuration Release")
        self.assertLess(build, self.lines.index(line))


if __name__ == "__main__":
    unittest.main()
