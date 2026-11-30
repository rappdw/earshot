#!/usr/bin/env python3
"""Unit tests for earshot's Python tools (stdlib only: python3 -m unittest)."""

import contextlib
import http.server
import io
import json
import os
import re
import sys
import tempfile
import threading
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "python"))

import earmark                  # noqa: E402
import summarize                # noqa: E402
import transcribe               # noqa: E402

# ---------------------------------------------------------------------------
# summarize.py
# ---------------------------------------------------------------------------
class _StubHandler(http.server.BaseHTTPRequestHandler):
    payload = {}

    def log_message(self, *a):
        pass

    def do_POST(self):
        n = int(self.headers.get("content-length", 0))
        type(self).last_request = json.loads(self.rfile.read(n) or b"{}")
        body = json.dumps(type(self).payload).encode()
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def _stub_server(payload):
    handler = type("H", (_StubHandler,), {"payload": payload})
    srv = http.server.HTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, handler


class TestSummarize(unittest.TestCase):
    def test_read_transcript_prefers_md_falls_back_to_json(self):
        with tempfile.TemporaryDirectory() as d:
            jpath = os.path.join(d, "transcript.json")
            with open(jpath, "w") as fh:
                json.dump({"segments": [
                    {"speaker": "YOU", "text": "from json"}]}, fh)
            self.assertIn("YOU: from json", summarize.read_transcript(d, None))
            with open(os.path.join(d, "transcript.md"), "w") as fh:
                fh.write("# md wins\n")
            self.assertIn("md wins", summarize.read_transcript(d, None))

    def test_ollama_backend(self):
        srv, handler = _stub_server(
            {"message": {"content": "## Summary\nok"}})
        try:
            args = mock.Mock(backend="ollama", model="m",
                             ollama_url=f"http://127.0.0.1:{srv.server_port}",
                             max_tokens=64)
            out = summarize.summarize_ollama("transcript text", args)
            self.assertIn("## Summary", out)
            self.assertEqual(handler.last_request["model"], "m")
            self.assertFalse(handler.last_request["stream"])
        finally:
            srv.shutdown()
            srv.server_close()

    def test_openai_backend(self):
        srv, handler = _stub_server(
            {"choices": [{"message": {"content": "## Summary\nvllm"}}]})
        try:
            args = mock.Mock(backend="vllm", model="served-model",
                             openai_url=f"http://127.0.0.1:{srv.server_port}/v1",
                             max_tokens=64)
            out = summarize.summarize_openai("transcript text", args)
            self.assertIn("vllm", out)
            self.assertEqual(handler.last_request["model"], "served-model")
            self.assertEqual(handler.last_request["max_tokens"], 64)
        finally:
            srv.shutdown()
            srv.server_close()

    def test_ollama_gets_num_predict(self):
        srv, handler = _stub_server({"message": {"content": "notes"}})
        try:
            args = mock.Mock(backend="ollama", model="m",
                             ollama_url=f"http://127.0.0.1:{srv.server_port}",
                             max_tokens=77)
            summarize.summarize_ollama("t", args)
            self.assertEqual(handler.last_request["options"]["num_predict"], 77)
        finally:
            srv.shutdown()
            srv.server_close()

    def test_length_warning(self):
        self.assertIsNone(summarize.length_warning("short", "ollama"))
        long_text = "x" * (9000 * 4)
        self.assertIn("context window", summarize.length_warning(long_text, "ollama"))
        # vllm has more headroom before the warning fires
        self.assertIsNone(summarize.length_warning(long_text, "vllm"))

    def test_claude_backend_requires_key(self):
        env = {k: v for k, v in os.environ.items() if k != "ANTHROPIC_API_KEY"}
        with mock.patch.dict(os.environ, env, clear=True):
            with self.assertRaises(SystemExit):
                summarize.summarize_claude("t", mock.Mock(model="m", max_tokens=64))


# ---------------------------------------------------------------------------
# transcribe.py (channel logic)
# ---------------------------------------------------------------------------
class TestTranscribe(unittest.TestCase):
    def test_resolve_inputs_flac_fallback_and_my_name(self):
        with tempfile.TemporaryDirectory() as d:
            open(os.path.join(d, "far_remote.flac"), "w").close()
            open(os.path.join(d, "near_me.wav"), "w").close()
            args = mock.Mock(file=None, meeting_dir=d, speaker=None, channels="both")
            with mock.patch.dict(os.environ, {"EARSHOT_MY_NAME": "Dan"}), \
                 mock.patch.object(transcribe, "channel_peak_db", return_value=-12.0):
                jobs, skipped = transcribe.resolve_inputs(args)
            chans = {c: (os.path.basename(p), s) for p, s, c in jobs}
            self.assertEqual(chans["near"], ("near_me.wav", "Dan"))
            self.assertEqual(chans["far"], ("far_remote.flac", "REMOTE"))
            self.assertEqual(skipped, {})

    def test_resolve_inputs_far_only_in_person(self):
        # in-person captures have no near channel; far alone must transcribe
        with tempfile.TemporaryDirectory() as d:
            open(os.path.join(d, "far_remote.wav"), "w").close()
            args = mock.Mock(file=None, meeting_dir=d, speaker=None, channels="both")
            jobs, _ = transcribe.resolve_inputs(args)
            self.assertEqual(
                jobs, [(os.path.join(d, "far_remote.wav"), "REMOTE", "far")])

    def test_resolve_inputs_skips_a_silent_channel(self):
        # a misrouted call channel recorded nothing: skip it, keep the mic
        with tempfile.TemporaryDirectory() as d:
            open(os.path.join(d, "far_remote.wav"), "w").close()
            open(os.path.join(d, "near_me.wav"), "w").close()
            args = mock.Mock(file=None, meeting_dir=d, speaker=None, channels="both")
            peaks = {"far_remote.wav": -91.0, "near_me.wav": -9.0}
            with mock.patch.object(transcribe, "channel_peak_db",
                                   side_effect=lambda p, **k: peaks[os.path.basename(p)]):
                jobs, skipped = transcribe.resolve_inputs(args)
            self.assertEqual([c for _, _, c in jobs], ["near"])
            self.assertIn("far", skipped)

    def test_resolve_inputs_keeps_a_lone_quiet_channel(self):
        # only one channel exists: transcribe it even if quiet, never nothing
        with tempfile.TemporaryDirectory() as d:
            open(os.path.join(d, "far_remote.wav"), "w").close()
            args = mock.Mock(file=None, meeting_dir=d, speaker=None, channels="both")
            with mock.patch.object(transcribe, "channel_peak_db", return_value=-99.0):
                jobs, skipped = transcribe.resolve_inputs(args)
            self.assertEqual([c for _, _, c in jobs], ["far"])
            self.assertEqual(skipped, {})

    def test_resolve_inputs_channels_override(self):
        with tempfile.TemporaryDirectory() as d:
            open(os.path.join(d, "far_remote.wav"), "w").close()
            open(os.path.join(d, "near_me.wav"), "w").close()
            args = mock.Mock(file=None, meeting_dir=d, speaker=None, channels="far")
            jobs, _ = transcribe.resolve_inputs(args)
            self.assertEqual([c for _, _, c in jobs], ["far"])

    def test_harmonize_drops_speaker_bleed(self):
        segs = [
            {"channel": "far", "speaker": "REMOTE", "start": 10.0, "end": 14.0,
             "text": "so the migration lands on Friday"},
            # same words, same time, on the mic: the speakers bleeding in
            {"channel": "near", "speaker": "Dan", "start": 10.1, "end": 13.9,
             "text": "So the migration lands on Friday."},
        ]
        kept, dropped = transcribe.harmonize_channels(segs)
        self.assertEqual(dropped, 1)
        self.assertEqual([s["channel"] for s in kept], ["far"])

    def test_harmonize_keeps_genuine_simultaneous_speech(self):
        segs = [
            {"channel": "far", "speaker": "REMOTE", "start": 10.0, "end": 14.0,
             "text": "so the migration lands on Friday"},
            {"channel": "near", "speaker": "Dan", "start": 10.5, "end": 12.0,
             "text": "wait, that clashes with the audit"},
        ]
        kept, dropped = transcribe.harmonize_channels(segs)
        self.assertEqual(dropped, 0)
        self.assertEqual(len(kept), 2)

    def test_harmonize_fixture_cases(self):
        # shared with earmark (/v1/calls): tests/fixtures/harmonize.json
        path = os.path.join(os.path.dirname(__file__), "fixtures", "harmonize.json")
        with open(path, encoding="utf-8") as fh:
            fx = json.load(fh)
        for case in fx["cases"]:
            with self.subTest(case["name"]):
                segs = [dict(s, _i=i) for i, s in enumerate(case["segments"])]
                kept, dropped = transcribe.harmonize_channels(
                    segs, ratio=fx["rule"]["ratio"], min_overlap=fx["rule"]["min_overlap"])
                gone = sorted(set(range(len(segs))) - {s["_i"] for s in kept})
                self.assertEqual(gone, case["dropped"])
                self.assertEqual(dropped, len(case["dropped"]))

    def test_harmonize_noop_without_far(self):
        segs = [{"channel": "near", "speaker": "Dan", "start": 1.0, "end": 2.0,
                 "text": "hello"}]
        kept, dropped = transcribe.harmonize_channels(segs)
        self.assertEqual((len(kept), dropped), (1, 0))

    def test_resolve_inputs_in_person_labels_room(self):
        with tempfile.TemporaryDirectory() as d:
            open(os.path.join(d, "far_remote.wav"), "w").close()
            with open(os.path.join(d, "meeting.json"), "w") as fh:
                json.dump({"mode": "in-person"}, fh)
            args = mock.Mock(file=None, meeting_dir=d, speaker=None, channels="both")
            jobs, _ = transcribe.resolve_inputs(args)
            self.assertEqual([s for _, s, _ in jobs], ["ROOM"])

    def test_write_outputs_schema_and_languages(self):
        with tempfile.TemporaryDirectory() as d:
            args = mock.Mock(meeting_dir=d, file=None)
            meta = {"language": "en", "languages": {"near": "en", "far": "en"},
                    "generated_at": "2026-07-02T00:00:00"}
            segs = [{"speaker": "Dan", "channel": "near", "start": 0,
                     "end": 1, "text": "hi", "words": None}]
            jpath, mpath = transcribe.write_outputs(args, segs, meta)
            with open(jpath) as fh:
                js = json.load(fh)
            self.assertEqual(js["schema"], 1)
            self.assertEqual(js["backend"], "earmark")
            self.assertEqual(js["languages"]["far"], "en")
            with open(mpath) as fh:
                self.assertIn("**[00:00:00] Dan:** hi", fh.read())

    def test_request_key_tracks_prompt_and_language(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "far_remote.wav")
            open(p, "w").close()
            k = transcribe.request_key(p, "Kong", "en")
            self.assertEqual(k, transcribe.request_key(p, "Kong", "en"))
            self.assertNotEqual(k, transcribe.request_key(p, "Kafka", "en"))
            self.assertNotEqual(k, transcribe.request_key(p, "Kong", None))


# ---------------------------------------------------------------------------
# earmark client + the transcribe round trip, against a fake earmark /v1
# ---------------------------------------------------------------------------
class FakeEarmark:
    """In-process stand-in for earmark's /v1 API (step 36 brief)."""

    TOKEN = "tok-test"

    def __init__(self, transcripts=None, fail=None, lose_once=None,
                 gone_once=None, flaky_polls=0, summary_error=None,
                 summaries_off=False):
        self.transcripts = transcripts or {}   # upload filename -> segments
        self.fail = fail or set()              # filenames whose job fails
        self.lose_once = set(lose_once or ())  # filenames 404'd on first poll
        self.gone_once = set(gone_once or ())  # filenames whose transcript 410s once
        self.flaky_polls = flaky_polls         # leading polls answered 503
        self.summary_error = summary_error     # a summary job fails with this
        self.summaries_off = summaries_off     # POST /v1/summaries -> 503
        self.summary_requests = []
        self.jobs = {}
        self.uploads = []
        self.deleted = []
        self.polls = 0
        fake = self

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def _send(self, code, obj=None):
                body = json.dumps(obj).encode() if obj is not None else b""
                self.send_response(code)
                self.send_header("content-type", "application/json")
                self.send_header("content-length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def _authed(self):
                if self.headers.get("Authorization") != f"Bearer {fake.TOKEN}":
                    self._send(401, {"detail": "bad token"})
                    return False
                return True

            def do_GET(self):
                if self.path == "/healthz":
                    return self._send(200, {"ok": True})
                if not self._authed():
                    return
                m = re.match(r"^/v1/jobs/(\w+)(/transcript|/summary)?$", self.path)
                job = fake.jobs.get(m.group(1)) if m else None
                if job is None:
                    return self._send(404, {"detail": "unknown job"})
                if job.get("deleted"):
                    return self._send(410, {"detail": "deleted"})
                if not m.group(2):
                    fake.polls += 1
                    if fake.flaky_polls > 0:
                        fake.flaky_polls -= 1
                        return self._send(503, {"detail": "the job store is unavailable; try again shortly"})
                    if job["name"] in fake.lose_once:
                        fake.lose_once.discard(job["name"])
                        del fake.jobs[m.group(1)]
                        return self._send(404, {"detail": "unknown job"})
                    job["polls"] += 1
                    if job["polls"] == 1:
                        return self._send(200, {"id": m.group(1), "status": "running",
                                                "stage": "transcribe"})
                    if job.get("kind") == "summary":
                        err = fake.summary_error
                    else:
                        err = "boom" if job["name"] in fake.fail else None
                    return self._send(200, {"job_id": m.group(1), "kind": job.get("kind", "transcription"),
                                            "status": "failed" if err else "done",
                                            "error": err})
                if m.group(2) == "/summary":
                    if job.get("kind") != "summary":
                        return self._send(409, {"detail": "this job is a transcription"})
                    return self._send(200, {"job_id": m.group(1), "model": "fake-llm",
                                            "text": "## Summary\n\nIt went fine.\n",
                                            "warnings": []})
                if job["name"] in fake.gone_once:
                    fake.gone_once.discard(job["name"])
                    return self._send(410, {"detail": "the transcript of this job is gone; send the audio again"})
                return self._send(200, {
                    "job_id": m.group(1), "language": "en", "duration_s": 60.0,
                    "segments": fake.transcripts.get(job["name"], []), "warnings": []})

            def do_POST(self):
                if not self._authed():
                    return
                n = int(self.headers.get("content-length", 0))
                raw = self.rfile.read(n)
                if self.path == "/v1/summaries":
                    if fake.summaries_off:
                        return self._send(503, {"detail": "summaries are not configured on this server (EARMARK_LLM_BACKEND)"})
                    if self.headers.get("content-type") != "application/json":
                        return self._send(415, {"detail": "send JSON"})
                    body = json.loads(raw)
                    fake.summary_requests.append(body)
                    job_id = "s%02d" % (len(fake.jobs) + 1)
                    fake.jobs[job_id] = {"name": "summary", "kind": "summary", "polls": 0}
                    return self._send(202, {"job_id": job_id, "status": "queued"})
                fields = dict(re.findall(
                    rb'name="(\w+)"\r\n\r\n(.*?)\r\n--', raw, re.S))
                name = re.search(rb'filename="([^"]+)"', raw).group(1).decode()
                job_id = "j%02d" % (len(fake.jobs) + len(fake.uploads) + 1)
                fake.uploads.append({"name": name,
                                     "fields": {k.decode(): v.decode() for k, v in fields.items()}})
                fake.jobs[job_id] = {"name": name, "polls": 0}
                self._send(202, {"job_id": job_id, "status": "queued"})

            def do_DELETE(self):
                if not self._authed():
                    return
                job_id = self.path.rsplit("/", 1)[-1]
                if job_id not in fake.jobs:
                    return self._send(404, {"detail": "job not found"})
                fake.jobs[job_id]["deleted"] = True
                fake.deleted.append(job_id)
                self._send(200, {"job_id": job_id, "status": "done",
                                 "purged_at": "2026-11-28T09:11:05Z"})

        self.srv = http.server.HTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.srv.server_port}"

    def close(self):
        self.srv.shutdown()
        self.srv.server_close()


def _fake_convert(src, dst):
    with open(dst, "wb") as fh:
        fh.write(b"fLaC" + b"\0" * 64)


class TestEarmarkClient(unittest.TestCase):
    def test_trim_prompt_keeps_the_tail_at_a_word_boundary(self):
        # Whisper conditions on the END of the prompt: key terms go last
        self.assertEqual(earmark.trim_prompt("  short ", cap=100), ("short", False))
        text, cut = earmark.trim_prompt("alpha beta gamma delta", cap=13)
        self.assertTrue(cut)
        self.assertEqual(text, "gamma delta")
        self.assertEqual(earmark.trim_prompt(None), (None, False))
        self.assertEqual(earmark.trim_prompt("   "), (None, False))

    def test_bad_token_explains(self):
        fake = FakeEarmark()
        try:
            c = earmark.Client(fake.url, "wrong")
            with self.assertRaises(earmark.EarmarkError) as cm:
                c.job("x")
            self.assertEqual(cm.exception.status, 401)
            self.assertIn("EARSHOT_EARMARK_TOKEN", str(cm.exception))
        finally:
            fake.close()

    def test_unreachable_is_a_clean_error(self):
        c = earmark.Client("http://127.0.0.1:9", "t", timeout=2)
        self.assertFalse(c.healthy())
        with self.assertRaises(earmark.EarmarkError):
            c.job("x")

    def test_rejects_non_http_url(self):
        with self.assertRaises(earmark.EarmarkError):
            earmark.Client("ftp://spark", "t")


class TestTranscribeRoundTrip(unittest.TestCase):
    FAR = [{"start": 10.0, "end": 14.0, "text": " so the migration lands on Friday"}]
    NEAR = [{"start": 10.1, "end": 13.9, "text": "So the migration lands on Friday."},
            {"start": 20.0, "end": 22.0, "text": " sounds good to me"}]

    def _meeting(self, d):
        for f in ("far_remote.wav", "near_me.wav"):
            with open(os.path.join(d, f), "wb") as fh:
                fh.write(b"\0" * 2048)
        with open(os.path.join(d, "meeting.json"), "w") as fh:
            json.dump({"title": "Sync", "mode": "call"}, fh)

    def _run(self, fake, d, *extra, env=None):
        e = {"EARSHOT_EARMARK_TOKEN": FakeEarmark.TOKEN, "EARSHOT_MY_NAME": "Dan"}
        e.update(env or {})
        with mock.patch.dict(os.environ, e), \
             mock.patch.object(transcribe, "convert_for_upload", side_effect=_fake_convert), \
             mock.patch.object(transcribe, "channel_peak_db", return_value=-10.0):
            transcribe.main([d, "--url", fake.url, "--poll", "0.01", "--wait", "2", *extra])

    def test_submits_both_channels_merges_harmonizes_and_deletes(self):
        fake = FakeEarmark({"far.flac": self.FAR, "near.flac": self.NEAR})
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                self._run(fake, d, "--prompt", "Kong Kafka", "--language", "en")
                self.assertEqual(sorted(u["name"] for u in fake.uploads),
                                 ["far.flac", "near.flac"])
                self.assertEqual(fake.uploads[0]["fields"],
                                 {"initial_prompt": "Kong Kafka", "language": "en"})
                with open(os.path.join(d, "transcript.json")) as fh:
                    js = json.load(fh)
                texts = [(s["speaker"], s["text"]) for s in js["segments"]]
                # the bled copy of the far line is gone from near; your own line stays
                self.assertEqual(texts, [("REMOTE", "so the migration lands on Friday"),
                                         ("Dan", "sounds good to me")])
                self.assertEqual(js["channels"]["harmonized_drops"], 1)
                self.assertEqual(js["title"], "Sync")
                # earmark's copies purged, local state cleared
                self.assertEqual(sorted(fake.deleted), sorted(fake.jobs))
                self.assertFalse(os.path.exists(os.path.join(d, ".earmark.json")))
        finally:
            fake.close()

    def test_keep_remote_skips_delete(self):
        fake = FakeEarmark({"far.flac": self.FAR})
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                self._run(fake, d, "--keep-remote", "--channels", "far")
                self.assertEqual(fake.deleted, [])
        finally:
            fake.close()

    def test_resumes_saved_jobs_instead_of_uploading_again(self):
        fake = FakeEarmark({"far.flac": self.FAR})
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                # an earlier run uploaded, then was interrupted before collecting
                far = os.path.join(d, "far_remote.wav")
                fake.jobs["j99"] = {"name": "far.flac", "polls": 0}
                transcribe.save_state(d, {"jobs": {"far": {
                    "job_id": "j99", "key": transcribe.request_key(far, None, None)}}})
                self._run(fake, d, "--channels", "far")
                self.assertEqual(fake.uploads, [])
                self.assertEqual(fake.deleted, ["j99"])
        finally:
            fake.close()

    def test_changed_glossary_resubmits(self):
        fake = FakeEarmark({"far.flac": self.FAR})
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                far = os.path.join(d, "far_remote.wav")
                fake.jobs["j99"] = {"name": "far.flac", "polls": 0}
                transcribe.save_state(d, {"jobs": {"far": {
                    "job_id": "j99", "key": transcribe.request_key(far, None, None)}}})
                self._run(fake, d, "--channels", "far", "--prompt", "new terms")
                self.assertEqual(len(fake.uploads), 1)
        finally:
            fake.close()

    def test_lost_job_is_resubmitted(self):
        fake = FakeEarmark({"far.flac": self.FAR}, lose_once={"far.flac"})
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                self._run(fake, d, "--channels", "far")
                self.assertEqual(len(fake.uploads), 2)
                self.assertTrue(os.path.isfile(os.path.join(d, "transcript.json")))
        finally:
            fake.close()

    def test_gone_transcript_is_resubmitted(self):
        fake = FakeEarmark({"far.flac": self.FAR}, gone_once={"far.flac"})
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                self._run(fake, d, "--channels", "far")
                self.assertEqual(len(fake.uploads), 2)
                self.assertTrue(os.path.isfile(os.path.join(d, "transcript.json")))
        finally:
            fake.close()

    def test_transient_503_while_polling_is_ridden_out(self):
        fake = FakeEarmark({"far.flac": self.FAR}, flaky_polls=3)
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                self._run(fake, d, "--channels", "far")
                self.assertEqual(len(fake.uploads), 1)
                self.assertTrue(os.path.isfile(os.path.join(d, "transcript.json")))
        finally:
            fake.close()

    def test_failed_job_exits_and_forgets_only_that_job(self):
        fake = FakeEarmark({"far.flac": self.FAR}, fail={"near.flac"})
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                with self.assertRaises(SystemExit):
                    self._run(fake, d)
                self.assertFalse(os.path.exists(os.path.join(d, "transcript.json")))
                state = transcribe.load_state(d)
                # far finished and is kept for the rerun; near will be resubmitted
                self.assertEqual(list(state["jobs"]), ["far"])
        finally:
            fake.close()

    def test_long_glossary_is_trimmed_to_the_cap(self):
        fake = FakeEarmark({"far.flac": self.FAR})
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                self._run(fake, d, "--channels", "far", "--prompt", "term " * 500,
                          env={"EARSHOT_EARMARK_PROMPT_MAX": "50"})
                self.assertLessEqual(len(fake.uploads[0]["fields"]["initial_prompt"]), 50)
        finally:
            fake.close()


class TestSummarizeEarmark(unittest.TestCase):
    def _meeting(self, d):
        with open(os.path.join(d, "transcript.md"), "w") as fh:
            fh.write("[00:00:01] **Dan:** we ship on Friday\n")

    def _run(self, fake, d, *extra):
        env = {"EARSHOT_EARMARK_TOKEN": FakeEarmark.TOKEN, "EARSHOT_SUMMARY_BACKEND": ""}
        with mock.patch.dict(os.environ, env):
            summarize.main([d, "--url", fake.url, "--poll", "0.01", "--wait", "2", *extra])

    def test_default_backend_summarizes_on_earmark_and_deletes(self):
        fake = FakeEarmark()
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                self._run(fake, d)
                notes = open(os.path.join(d, "notes.md")).read()
                self.assertIn("It went fine.", notes)
                self.assertIn("earmark/fake-llm", notes)
                req = fake.summary_requests[0]
                self.assertEqual(set(req), {"transcript", "instructions"})
                self.assertIn("ship on Friday", req["transcript"])
                self.assertEqual(req["instructions"], summarize.SYSTEM_PROMPT)
                self.assertEqual(fake.deleted, ["s01"])
                self.assertFalse(os.path.exists(os.path.join(d, summarize.STATE_FILE)))
        finally:
            fake.close()

    def test_keep_remote_and_resume(self):
        fake = FakeEarmark()
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                job = fake.jobs["s09"] = {"name": "summary", "kind": "summary", "polls": 0}
                transcript = summarize.read_transcript(d, None)
                summarize._save_state(d, {"key": summarize._summary_key(
                    transcript, summarize.SYSTEM_PROMPT), "job_id": "s09"})
                self._run(fake, d, "--keep-remote")
                self.assertEqual(fake.summary_requests, [])   # resumed, not resubmitted
                self.assertGreater(job["polls"], 0)
                self.assertEqual(fake.deleted, [])
        finally:
            fake.close()

    def test_context_overflow_fails_loudly_with_a_hint(self):
        fake = FakeEarmark(summary_error="the transcript and instructions do not fit "
                                         "the model's context (12000 tokens)")
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                with self.assertRaises(SystemExit) as cm, \
                     contextlib.redirect_stderr(io.StringIO()):
                    self._run(fake, d)
                self.assertIn("context", str(cm.exception.code))
                self.assertIn("deploy.md", str(cm.exception.code))
                self.assertFalse(os.path.exists(os.path.join(d, "notes.md")))
                self.assertFalse(os.path.exists(os.path.join(d, summarize.STATE_FILE)))
        finally:
            fake.close()

    def test_not_configured_names_the_setting(self):
        fake = FakeEarmark(summaries_off=True)
        try:
            with tempfile.TemporaryDirectory() as d:
                self._meeting(d)
                with self.assertRaises(SystemExit) as cm, \
                     contextlib.redirect_stderr(io.StringIO()):
                    self._run(fake, d)
                self.assertIn("EARMARK_LLM_BACKEND", str(cm.exception.code))
        finally:
            fake.close()


# ---------------------------------------------------------------------------
# meetings.py (list / grep / clean)
# ---------------------------------------------------------------------------
import contextlib
import io

import meetings                 # noqa: E402


def _fixture_tree(d):
    """Two meetings: one transcribed+diarized with old wav audio, one bare."""
    m1 = os.path.join(d, "2026-06-01_100000_alpha")
    m2 = os.path.join(d, "2026-07-01_100000_beta")
    os.makedirs(m1)
    os.makedirs(m2)
    for base in ("far_remote", "near_me"):
        p = os.path.join(m1, base + ".wav")
        with open(p, "wb") as fh:
            fh.write(b"\0" * 10000)
        os.utime(p, (0, 0))  # ancient
    with open(os.path.join(m1, "monitor_stereo.wav"), "wb") as fh:
        fh.write(b"\0" * 5000)
    with open(os.path.join(m1, "transcript.json"), "w") as fh:
        json.dump({"schema": 1, "diarization": {"labels": ["Dan"]},
                   "segments": [{"channel": "far", "speaker": "Dan",
                                 "start": 12, "end": 15,
                                 "text": "the Kong migration plan"}]}, fh)
    with open(os.path.join(m2, "far_remote.wav"), "wb") as fh:
        fh.write(b"\0" * 800)
    return m1, m2


class TestMeetings(unittest.TestCase):
    def _env(self, d):
        return mock.patch.dict(os.environ, {"EARSHOT_ROOTS": d})

    def test_pending_length_falls_back_to_audio(self):
        # recordings older than duration_sec in meeting.json: ask ffprobe
        with tempfile.TemporaryDirectory() as root:
            d = os.path.join(root, "2026-07-01_090000_old")
            os.makedirs(d)
            with open(os.path.join(d, "far_remote.wav"), "wb") as fh:
                fh.write(b"\0" * 4096)
            with open(os.path.join(d, "meeting.json"), "w") as fh:
                fh.write("{}")
            with mock.patch.dict(os.environ, {"EARSHOT_ROOTS": root}), \
                 mock.patch.object(meetings, "audio_seconds", return_value=1845.0):
                rows = meetings.pending_meetings()
            self.assertEqual(rows[0][2]["duration_sec"], 1845.0)

    def test_list_shows_status(self):
        with tempfile.TemporaryDirectory() as d:
            _fixture_tree(d)
            with self._env(d):
                out = io.StringIO()
                with contextlib.redirect_stdout(out):
                    meetings.cmd_list(mock.Mock(all=True, limit=15))
            text = out.getvalue()
            self.assertIn("alpha", text)
            self.assertIn("beta", text)
            # alpha: transcribed, no notes yet
            alpha = [l for l in text.splitlines() if "alpha" in l][0]
            self.assertRegex(alpha, r"wav\s+x\s+-")
            self.assertNotIn(" dz ", text)

    def test_grep_finds_with_context(self):
        with tempfile.TemporaryDirectory() as d:
            _fixture_tree(d)
            with self._env(d):
                out = io.StringIO()
                with contextlib.redirect_stdout(out):
                    meetings.cmd_grep(mock.Mock(pattern="kong", all=False))
            self.assertIn("[00:00:12] Dan: the Kong migration plan", out.getvalue())

    def test_clean_dry_run_touches_nothing(self):
        with tempfile.TemporaryDirectory() as d:
            m1, _ = _fixture_tree(d)
            with self._env(d):
                out = io.StringIO()
                with contextlib.redirect_stdout(out):
                    meetings.cmd_clean(mock.Mock(days=14, apply=False,
                                                 purge_audio=True))
            self.assertIn("would rm", out.getvalue())
            self.assertTrue(os.path.exists(os.path.join(m1, "far_remote.wav")))

    def test_clean_compress_via_stub_ffmpeg(self):
        with tempfile.TemporaryDirectory() as d, \
             tempfile.TemporaryDirectory() as stub:
            m1, _ = _fixture_tree(d)
            ff = os.path.join(stub, "ffmpeg")
            with open(ff, "w") as fh:
                fh.write("#!/bin/sh\n"
                         'out=""; for a in "$@"; do out="$a"; done\n'
                         'printf x > "$out"\n')
            os.chmod(ff, 0o755)
            env = {"EARSHOT_ROOTS": d, "PATH": stub + os.pathsep + os.environ["PATH"]}
            with mock.patch.dict(os.environ, env):
                out = io.StringIO()
                with contextlib.redirect_stdout(out):
                    meetings.cmd_clean(mock.Mock(days=14, apply=True,
                                                 purge_audio=False))
            # wavs compressed away, flacs exist, monitor removed
            self.assertFalse(os.path.exists(os.path.join(m1, "far_remote.wav")))
            self.assertTrue(os.path.exists(os.path.join(m1, "far_remote.flac")))
            self.assertFalse(os.path.exists(os.path.join(m1, "monitor_stereo.wav")))

    def test_clean_purge_requires_transcript(self):
        with tempfile.TemporaryDirectory() as d:
            m1, m2 = _fixture_tree(d)
            old = os.path.join(m2, "far_remote.wav")
            os.utime(old, (0, 0))  # old but NO transcript in m2
            with self._env(d):
                out = io.StringIO()
                with contextlib.redirect_stdout(out):
                    meetings.cmd_clean(mock.Mock(days=14, apply=True,
                                                 purge_audio=True))
            self.assertTrue(os.path.exists(old))      # protected
            self.assertFalse(os.path.exists(os.path.join(m1, "far_remote.wav")))


# ---------------------------------------------------------------------------
# meeting folder fixtures (tests/fixtures/meeting-folder/)
#
# Every file in that directory except cases.json and .gitattributes is made
# here by the real Python code (write_outputs, transcribe.main, summarize.main,
# and the slug pipeline and meeting.json heredoc cut out of bin/earshot). The
# Swift tests in apps/EarshotCore read the same files, so neither side can
# drift alone. Regenerate with:
#   python3 -c 'import sys; sys.path.insert(0, "tests"); import test_python; test_python.write_meeting_folder_fixtures()'
# ---------------------------------------------------------------------------
import subprocess  # noqa: E402
import types       # noqa: E402

_REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
_FIXTURE_DIR = os.path.join(_REPO, "tests", "fixtures", "meeting-folder")
_EARSHOT_CLI = os.path.join(_REPO, "bin", "earshot")
_FIXTURE_HAND_WRITTEN = {"cases.json", ".gitattributes"}


def _fixture_cases():
    with open(os.path.join(_FIXTURE_DIR, "cases.json"), encoding="utf-8") as fh:
        return json.load(fh)


def _cli_source():
    with open(_EARSHOT_CLI, encoding="utf-8") as fh:
        return fh.read()


def _bash(script, env=None):
    e = dict(os.environ)
    e.update(env or {})
    p = subprocess.run(["bash", "-c", script], env=e, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, check=False)
    if p.returncode != 0:
        raise AssertionError("bash failed: " + p.stderr.decode("utf-8", "replace"))
    return p.stdout


def _slug_pipeline():
    m = re.search(r'SLUG="\$\(printf \'%s\' "\$\{TITLE\}".*?\)"', _cli_source(), re.S)
    if not m:
        raise AssertionError("slug pipeline not found in bin/earshot")
    return m.group(0)


def _cli_slug(title):
    out = _bash('TITLE="$EARSHOT_FIXTURE_TITLE"\n' + _slug_pipeline() +
                '\nprintf "%s" "${SLUG}"', {"EARSHOT_FIXTURE_TITLE": title})
    return out.decode("utf-8")


def _cli_meeting_json(rec):
    src = _cli_source()
    h = re.search(r'cat > "\$\{MEET_DIR\}/meeting\.json" <<EOF\n(.*?)\nEOF\n', src, re.S)
    f = re.search(r'\njson_escape\(\) \{.*?\n\}\n', src, re.S)
    if not h or not f:
        raise AssertionError("meeting.json heredoc or json_escape not found in bin/earshot")
    near_dev = "null" if rec["near_device"] is None else '"%s"' % rec["near_device"]
    near_ch = "null" if rec["near_channels"] is None else '"%s"' % rec["near_channels"]
    near_file = "null" if rec["files"]["near_me"] is None else '"%s"' % rec["files"]["near_me"]
    assert rec["files"]["far_remote"] == "far_remote.wav"
    assert rec["files"]["monitor_stereo"] is None
    env = {
        "TITLE": rec["title"], "PROFILE": rec["profile"], "MODE": rec["mode"],
        "FAR_DEV": rec["far_device"], "RATE": str(rec["sample_rate"]),
        "FAR_CH": str(rec["far_channels"]), "START_TS": rec["started_at"],
        "END_TS": rec["ended_at"], "DURATION_SEC": str(rec["duration_sec"]),
        "stop_reason": rec["stop_reason"], "NEAR_DEV": near_dev,
        "NEAR_CHJ": near_ch, "NEAR_FILE": near_file,
        "MON": "/nonexistent/earshot-fixture/monitor_stereo.wav",
    }
    script = f.group(0) + "\ncat <<EOF\n" + h.group(1) + "\nEOF\n"
    return _bash(script, env)


def _read_bytes(path):
    with open(path, "rb") as fh:
        return fh.read()


def _write_meeting_json(folder, meeting):
    if meeting is not None:
        with open(os.path.join(folder, "meeting.json"), "w", encoding="utf-8") as fh:
            json.dump(meeting, fh)


def _writer_fixture(case):
    with tempfile.TemporaryDirectory() as root:
        folder = os.path.join(root, case["folder_name"])
        os.mkdir(folder)
        _write_meeting_json(folder, case["meeting"])
        args = types.SimpleNamespace(meeting_dir=folder, file=None)
        transcribe.write_outputs(args, case["segments"], case["meta"])
        return {"transcript.json": _read_bytes(os.path.join(folder, "transcript.json")),
                "transcript.md": _read_bytes(os.path.join(folder, "transcript.md"))}


class _FixtureClient:
    """Stands in for earmark.Client; answers come from a pipeline case."""
    case = None

    def __init__(self, *a, **k):
        pass

    def wait_healthy(self, wait):
        return True

    def submit_transcription(self, path, initial_prompt=None, language=None, filename=None):
        return "j-near" if filename.startswith("near") else "j-far"

    def _channel(self, job_id):
        return type(self).case["channels"]["near" if job_id == "j-near" else "far"]

    def job(self, job_id):
        ch = self._channel(job_id)
        return {"job_id": job_id, "status": ch["status"], "error": ch.get("error"),
                "language": ch.get("job_language")}

    def transcript(self, job_id):
        return self._channel(job_id)["transcript"]

    def delete(self, job_id):
        return {}


def _dt_mock(stamp):
    m = mock.Mock()
    m.datetime.now.return_value.astimezone.return_value.isoformat.return_value = stamp
    return m


def _pipeline_fixture(case):
    files = {}
    client = type("Client", (_FixtureClient,), {"case": case})
    env = {"EARSHOT_MY_NAME": case["my_name"] or "",
           "EARSHOT_EARMARK_TOKEN": "test-token-not-real", "EARSHOT_LANGUAGE": "",
           "EARSHOT_PROMPT_FILE": "", "EARSHOT_SUMMARY_BACKEND": ""}

    def fake_convert(src, dst):
        with open(dst, "wb") as fh:
            fh.write(b"\0" * 64)

    with tempfile.TemporaryDirectory() as root:
        folder = os.path.join(root, case["folder_name"])
        os.mkdir(folder)
        _write_meeting_json(folder, case["meeting"])
        for name in case["audio"].values():
            with open(os.path.join(folder, name), "wb") as fh:
                fh.write(b"\0" * 2048)
        argv = [folder, "--url", "https://earmark.example.invalid", "--no-harmonize"]
        if case["language"]:
            argv += ["--language", case["language"]]
        with mock.patch.dict(os.environ, env), \
             mock.patch.object(transcribe.earmark, "Client", client), \
             mock.patch.object(transcribe, "convert_for_upload", side_effect=fake_convert), \
             mock.patch.object(transcribe, "channel_peak_db", return_value=-10.0), \
             mock.patch.object(transcribe, "dt", _dt_mock(case["generated_at"])), \
             contextlib.redirect_stderr(io.StringIO()):
            transcribe.main(argv)
        if os.path.exists(os.path.join(folder, ".earmark.json")):
            raise AssertionError(".earmark.json left behind")
        files["transcript.json"] = _read_bytes(os.path.join(folder, "transcript.json"))
        files["transcript.md"] = _read_bytes(os.path.join(folder, "transcript.md"))
        files["summary-input-md.txt"] = summarize.read_transcript(folder, None).encode("utf-8")
        os.remove(os.path.join(folder, "transcript.md"))
        files["summary-input-json.txt"] = summarize.read_transcript(folder, None).encode("utf-8")
    return files


def _notes_fixture(case):
    class Client(_FixtureClient):
        def submit_summary(self, transcript, instructions):
            return "s-1"

        def job(self, job_id):
            return {"job_id": job_id, "status": "done", "error": None}

        def summary(self, job_id):
            return case["summary"]

    env = {"EARSHOT_EARMARK_TOKEN": "test-token-not-real", "EARSHOT_SUMMARY_BACKEND": ""}
    with tempfile.TemporaryDirectory() as folder:
        with open(os.path.join(folder, "transcript.md"), "w", encoding="utf-8") as fh:
            fh.write("**[00:00:01] Alex:** we ship on Friday\n\n")
        with mock.patch.dict(os.environ, env), \
             mock.patch.object(summarize.earmark, "Client", Client), \
             mock.patch.object(summarize, "dt", _dt_mock(case["generated_at"])), \
             contextlib.redirect_stderr(io.StringIO()):
            summarize.main([folder, "--url", "https://earmark.example.invalid"])
        return _read_bytes(os.path.join(folder, "notes.md"))


def _json_file(value):
    return (json.dumps(value, indent=2, ensure_ascii=False) + "\n").encode("utf-8")


def render_meeting_folder_fixtures():
    """{path relative to the fixture directory: bytes} for every generated file."""
    cases = _fixture_cases()
    out = {"slugs.json": _json_file(
        [{"title": t, "slug": _cli_slug(t)} for t in cases["slugs"]])}
    for c in cases["cli_meeting"]:
        out[f"cli/{c['name']}/meeting.json"] = _cli_meeting_json(c["record"])
    for c in cases["writer"]:
        for name, data in _writer_fixture(c).items():
            out[f"writer/{c['name']}/{name}"] = data
    for c in cases["pipeline"]:
        for name, data in _pipeline_fixture(c).items():
            out[f"pipeline/{c['name']}/{name}"] = data
    for c in cases["notes"]:
        out[f"notes/{c['name']}.md"] = _notes_fixture(c)
    return out


def write_meeting_folder_fixtures():
    for rel, data in render_meeting_folder_fixtures().items():
        path = os.path.join(_FIXTURE_DIR, *rel.split("/"))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as fh:
            fh.write(data)


class TestMeetingFolderFixtures(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rendered = render_meeting_folder_fixtures()

    def _check(self, prefix):
        got = {k: v for k, v in self.rendered.items() if k.startswith(prefix)}
        self.assertTrue(got, f"nothing rendered for {prefix}")
        for rel, data in got.items():
            self.assertEqual(_read_bytes(os.path.join(_FIXTURE_DIR, *rel.split("/"))),
                             data, rel)

    def test_slug_table_matches_cli_pipeline(self):
        self.assertIn("tr -cd", _slug_pipeline())
        self._check("slugs.json")
        slugs = {e["title"]: e["slug"] for e in json.loads(self.rendered["slugs.json"])}
        self.assertEqual(slugs["Weekly Sync"], "weekly-sync")
        self.assertEqual(slugs["a_b-c/d\\e"], "a_b-cde")
        self.assertEqual(slugs["!!!"], "")

    def test_cli_meeting_json_matches_fixtures(self):
        self._check("cli/")
        for rel, data in self.rendered.items():
            if rel.startswith("cli/"):
                self.assertTrue(data.endswith(b"}\n"))
                json.loads(data)

    def test_transcript_writer_cases_match_fixtures(self):
        self._check("writer/")

    def test_transcribe_pipeline_cases_match_fixtures(self):
        self._check("pipeline/")
        for rel in self.rendered:
            if rel.startswith("pipeline/") and rel.endswith("transcript.json"):
                self.assertEqual(json.loads(self.rendered[rel])["model"], None)

    def test_summary_input_matches_fixtures(self):
        for rel in self.rendered:
            if rel.startswith("pipeline/") and "summary-input" in rel:
                self.assertEqual(
                    _read_bytes(os.path.join(_FIXTURE_DIR, *rel.split("/"))),
                    self.rendered[rel], rel)
        self.assertTrue(any("summary-input-md" in r for r in self.rendered))

    def test_notes_match_fixtures(self):
        self._check("notes/")
        self.assertIn(b"(earmark/earmark) ", self.rendered["notes/no-model.md"])

    def test_fixture_inputs_are_well_formed(self):
        cases = _fixture_cases()

        def floats(obj, where):
            if isinstance(obj, dict):
                for k, v in obj.items():
                    if k in ("start", "end") and v is not None:
                        self.assertIsInstance(v, float, f"{where}.{k}")
                    if k == "duration_s" and isinstance(v, dict):
                        for ch, d in v.items():
                            self.assertIsInstance(d, float, f"{where}.duration_s.{ch}")
                    elif k == "duration_s":
                        self.assertIsInstance(v, float, f"{where}.{k}")
                    floats(v, f"{where}.{k}")
            elif isinstance(obj, list):
                for i, v in enumerate(obj):
                    floats(v, f"{where}[{i}]")

        floats(cases["writer"], "writer")
        floats(cases["pipeline"], "pipeline")
        for c in cases["writer"]:
            self.assertEqual(list(c["meta"]["channels"]),
                             ["transcribed", "skipped", "harmonized_drops", "duration_s"])
            for seg in c["segments"]:
                self.assertEqual(list(seg),
                                 ["speaker", "channel", "start", "end", "text", "words"])
        for c in cases["pipeline"]:
            for ch in c["channels"].values():
                if ch["status"] == "done":
                    self.assertIn("segments", ch["transcript"])

    def test_fixture_dir_has_no_stray_files(self):
        on_disk = set()
        for base, _dirs, names in os.walk(_FIXTURE_DIR):
            for n in names:
                on_disk.add(os.path.relpath(os.path.join(base, n), _FIXTURE_DIR)
                            .replace(os.sep, "/"))
        self.assertEqual(on_disk, set(self.rendered) | _FIXTURE_HAND_WRITTEN)


if __name__ == "__main__":
    unittest.main()
