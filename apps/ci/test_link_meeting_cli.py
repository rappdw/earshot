"""The CLI's scan copes with a link item (step 24u, mode "link", no audio).

A copy of apps/EarshotCore/Tests/Fixtures/link-meeting is put under a temporary
root, and the CLI's own functions run over it: nothing under python/, bin/ or
tests/ is touched. Python is run with -I, so the modules are imported by path.
"""
import argparse
import contextlib
import io
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "python"))
import meetings  # noqa: E402
import summarize  # noqa: E402
import transcribe  # noqa: E402

FIXTURE = ROOT / "apps" / "EarshotCore" / "Tests" / "Fixtures" / "link-meeting"
NAME = "2026-12-08_100000_the-roadmap-explained"


class LinkMeetingCLITests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="earshot-link-cli.", dir=os.environ.get("TMPDIR") or None)
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.root = Path(self.tmp) / "meetings"
        self.root.mkdir()
        shutil.copytree(FIXTURE / NAME, self.root / NAME)
        self.folder = self.root / NAME
        patcher = mock.patch.dict(os.environ, {"EARSHOT_ROOTS": str(self.root)})
        patcher.start()
        self.addCleanup(patcher.stop)

    def snapshot(self):
        return {str(p.relative_to(self.root)): p.read_bytes() for p in sorted(self.root.rglob("*")) if p.is_file()}

    def run_command(self, command, **kwargs):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            command(argparse.Namespace(**kwargs))
        return out.getvalue()

    def test_meetings_lists_it(self):
        self.assertEqual([d for _, d in meetings.meetings()], [str(self.folder)])

    def test_it_is_never_pending(self):
        self.assertEqual(meetings.pending_meetings(include_ignored=True), [])
        self.assertEqual(meetings.pending_meetings(now=4_000_000_000), [])

    def test_list_shows_no_audio_and_a_transcript(self):
        text = self.run_command(meetings.cmd_list, all=True, limit=20)
        line = next(l for l in text.splitlines() if l.startswith(NAME))
        columns = line.split()
        self.assertEqual(columns[0], NAME)
        self.assertEqual(columns[2:5], ["-", "x", "-"])   # audio, transcript, notes

    def test_grep_finds_a_word(self):
        text = self.run_command(meetings.cmd_grep, pattern="roadmap", all=True)
        self.assertIn(f"{NAME} [00:00:00] SPEAKER: Here is the roadmap.", text)

    def test_clean_purge_does_nothing(self):
        before = self.snapshot()
        text = self.run_command(meetings.cmd_clean, purge_audio=True, apply=True, days=0)
        self.assertIn("0 action(s)", text)
        self.assertEqual(self.snapshot(), before)

    def test_transcribe_reads_the_mode(self):
        self.assertEqual(transcribe.meeting_mode(str(self.folder)), "link")

    def test_summarize_reads_the_markdown_transcript(self):
        text = summarize.read_transcript(str(self.folder), None)
        self.assertEqual(text, (self.folder / "transcript.md").read_text(encoding="utf-8"))
        self.assertIn("SPEAKER:** Here is the roadmap.", text)


if __name__ == "__main__":
    unittest.main()
