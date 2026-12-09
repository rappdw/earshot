"""Tests for app_name.py. Synthetic trees in temporary directories: no network, no sleeps."""
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import app_name as an

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]

CHECK_APPLE = ('MAC_APP="${DERIVED}/Build/Products/Release/SoundMargin.app"\n'
               '--debug-marker "${DERIVED}/Build/Products/Debug/SoundMargin.app/Contents/MacOS"\n')


def lits(source):
    return [t for _, t in an.swift_literals(source)]


class LexerTests(unittest.TestCase):
    def test_plain_literal(self):
        self.assertEqual(lits('let a = "hello"'), ["hello"])

    def test_escaped_quote(self):
        self.assertEqual(lits(r'let a = "say \"hi\" now"'), [r'say \"hi\" now'])

    def test_interpolation_and_nested_literal(self):
        self.assertEqual(lits('let a = "a \\(f("x")) b"'), ["a \\(\u2026) b", "x"])

    def test_multiline_with_apostrophe_and_slashes(self):
        src = 'let a = """\n  it\'s // not a comment\n  done\n  """\nlet b = "z"'
        found = an.swift_literals(src)
        self.assertEqual([t for _, t in found], ["\n  it's // not a comment\n  done\n  ", "z"])
        self.assertEqual(found[1][0], 5)

    def test_raw_strings(self):
        self.assertEqual(lits('let a = #"a "b" c"#'), ['a "b" c'])
        self.assertEqual(lits('let a = #"x \\#(y) z"#'), ["x \\(\u2026) z"])
        self.assertEqual(lits('let a = ##"a "# b"##'), ['a "# b'])

    def test_comments_are_skipped(self):
        self.assertEqual(lits('// "not a literal"\nlet a = 1'), [])
        self.assertEqual(lits('/* /* "no" */ "no" */ let a = "yes"'), ["yes"])

    def test_url_in_string_is_not_a_comment(self):
        self.assertEqual(lits('let a = "http://x" ; let b = "y"'), ["http://x", "y"])

    def test_line_is_the_opening_quote(self):
        self.assertEqual([n for n, _ in an.swift_literals('\n\nlet a = "x"\nlet b = "y"')], [3, 4])

    def test_hash_directive_is_code(self):
        self.assertEqual(lits('#if DEBUG\nlet a = "d"\n#endif\nlet b = #file'), ["d"])

    def test_plist_strings(self):
        found = an.plist_strings({"A": "x", "B": [{"C": "y"}, 3], "D": 1})
        self.assertEqual(found, [("A", "x"), ("B/0/C", "y")])


class TreeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        self.apps = self.root / "apps"
        self.put(an.NAME_FILE, f'public enum AppName {{ public static let display = "{an.NAME}" }}\n')
        self.put("EarshotCore/Sources/EarshotCore/Text.swift", 'let a = "Hello"\n')
        for rel in an.PLISTS:
            self.plist(rel, {"CFBundleName": "x"})
        self.put(an.CHECK_APPLE, CHECK_APPLE)
        for rel in an.DOCS:
            self.put(rel, "plain\n")

    def put(self, rel, text):
        path = self.apps / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def plist(self, rel, data):
        path = self.apps / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(plistlib.dumps(data))

    def run_check(self, swift=(), plist=()):
        return an.check(self.root, list(swift), list(plist))

    def expect(self, found, text):
        self.assertTrue(any(text in p for p in found), f"{text!r} not in {found}")

    def test_clean_tree_passes(self):
        self.assertEqual(self.run_check(), [])

    def test_visible_earshot_fails(self):
        self.put("iOS/App/View.swift", 'import SwiftUI\nlet a = Text("Open earshot")\n')
        found = self.run_check()
        self.assertEqual(len(found), 1)
        self.assertIn("apps/iOS/App/View.swift:2:", found[0])
        self.assertIn("Open earshot", found[0])

    def test_allowlisted_identifier_passes(self):
        self.put("iOS/App/Keys.swift", 'let k = "earshot.settings"\n')
        self.assertEqual(self.run_check([an.Allowed("iOS/App/Keys.swift", "earshot.settings", "key")]), [])

    def test_same_literal_in_another_file_fails(self):
        self.put("iOS/App/Keys.swift", 'let k = "earshot.settings"\n')
        self.put("iOS/App/Other.swift", 'let k = "earshot.settings"\n')
        found = self.run_check([an.Allowed("iOS/App/Keys.swift", "earshot.settings", "key")])
        self.assertEqual(len(found), 1)
        self.assertIn("iOS/App/Other.swift:1", found[0])

    def test_changed_allowlisted_literal_fails(self):
        self.put("iOS/App/Keys.swift", 'let k = "earshot.settings2"\n')
        found = self.run_check([an.Allowed("iOS/App/Keys.swift", "earshot.settings", "key")])
        self.expect(found, "earshot.settings2")
        self.expect(found, "matches nothing")

    def test_stale_allowlist_entry_fails(self):
        found = self.run_check([an.Allowed("iOS/App/Gone.swift", "earshot.x", "key")])
        self.expect(found, 'ALLOWED_SWIFT entry iOS/App/Gone.swift "earshot.x" matches nothing; remove it')

    def test_comment_and_interpolation_are_not_scanned(self):
        self.put("iOS/App/Fine.swift",
                 '// earshot is mentioned here\n/* earshot */\nlet a = "\\(SetupLink.scheme)"\n')
        self.assertEqual(self.run_check(), [])

    def test_capitalised_earshot_fails(self):
        self.put("iOS/App/View.swift", 'let a = "Earshot is ready"\n')
        self.expect(self.run_check(), "Earshot is ready")

    def test_plist_value_fails(self):
        self.plist("iOS/Support/Info.plist", {"NSMicrophoneUsageDescription": "earshot records"})
        self.expect(self.run_check(), "NSMicrophoneUsageDescription")

    def test_plist_identifier_passes(self):
        self.plist("iOS/Support/Info.plist", {"EarshotAppGroup": "group.x.earshot.ios"})
        row = ("iOS/Support/Info.plist", "EarshotAppGroup", "group.x.earshot.ios", "App Group")
        self.assertEqual(self.run_check(plist=[row]), [])

    def test_stale_plist_entry_fails(self):
        row = ("iOS/Support/Info.plist", "EarshotAppGroup", "group.x", "App Group")
        self.expect(self.run_check(plist=[row]), "ALLOWED_PLIST entry")

    def test_name_literal_outside_name_file_fails(self):
        self.put("iOS/App/View.swift", 'let a = "SoundMargin could not"\n')
        self.expect(self.run_check(), "writes the app name")

    def test_name_file_must_hold_the_name(self):
        self.put(an.NAME_FILE, 'public enum AppName { public static let display = "Other" }\n')
        self.expect(self.run_check(), "must hold exactly one string literal")

    def test_strings_file_fails(self):
        self.put("iOS/App/Localizable.xcstrings", "{}")
        self.expect(self.run_check(), "Localizable.xcstrings")

    def test_check_apple_old_path_fails(self):
        self.put(an.CHECK_APPLE, CHECK_APPLE + 'old=".../Debug/EarshotMac.app/Contents/MacOS"\n')
        self.expect(self.run_check(), "still names EarshotMac.app")
        self.put(an.CHECK_APPLE, "nothing\n")
        self.expect(self.run_check(), "must contain")

    def test_doc_old_process_name_fails(self):
        for text in ("nettop -p EarshotMac", 'startswith("EarshotMac.")', "open EarshotMac.app"):
            self.put("LIVE-CHECKLIST.md", text + "\n")
            self.expect(self.run_check(), "apps/LIVE-CHECKLIST.md: still contains")

    def test_empty_reason_fails(self):
        self.put("iOS/App/Keys.swift", 'let k = "earshot.settings"\n')
        found = self.run_check([an.Allowed("iOS/App/Keys.swift", "earshot.settings", " ")])
        self.expect(found, "has no reason")


class RealTreeTests(unittest.TestCase):
    def test_real_tree_passes(self):
        self.assertEqual(an.check(ROOT), [])

    def test_allowlists_are_identifiers(self):
        self.assertEqual(len(an.ALLOWED_SWIFT), 50)
        self.assertEqual(len(an.ALLOWED_PLIST), 11)
        for a in an.ALLOWED_SWIFT:
            self.assertTrue(a.reason.strip(), a)
            for word in ("could", "cannot", "Open ", " is ", ". "):
                self.assertNotIn(word, a.literal, a)
        for row in an.ALLOWED_PLIST:
            self.assertTrue(row[3].strip(), row)

    def test_cli_exit_codes(self):
        def run(*args):
            return subprocess.run([sys.executable, "-I", str(HERE / "app_name.py"), *args],
                                  capture_output=True, text=True)
        self.assertEqual(run("--check").returncode, 0)
        with tempfile.TemporaryDirectory() as tmp:
            r = run("--check", "--root", tmp)
            self.assertEqual(r.returncode, 1)
            self.assertTrue(r.stderr.strip())
        self.assertEqual(run().returncode, 2)


if __name__ == "__main__":
    unittest.main()
