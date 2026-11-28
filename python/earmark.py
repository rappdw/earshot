#!/usr/bin/env python3
"""earshot's client for earmark's /v1 API (transcription on the DGX Spark).

earmark runs every model; earshot only captures audio and handles meeting
logic. This module is the whole wire protocol, stdlib only:

  POST   /v1/transcriptions          multipart: file, initial_prompt?, language?
                                      -> 202 {"job_id", "status"}
  GET    /v1/jobs/{id}                -> {id, status, stage, error, ...}
  GET    /v1/jobs/{id}/transcript     -> {job_id, language, duration_s,
                                          segments: [{start, end, text}], warnings}
                                         404 unknown, 409 not ready, 410 deleted
  POST   /v1/summaries               JSON {transcript, instructions}
                                      -> 202 {"job_id", "status"}   (contract 1.1)
  GET    /v1/jobs/{id}/summary        -> {job_id, model, text, warnings}
  DELETE /v1/jobs/{id}                purge the cached transcript and inputs

The base URL is normally a loopback port that `earshot` forwards to the Spark
over SSH (bin/earshot opens the tunnel), so nothing listens on the LAN. The
bearer token comes from the environment, never argv, so it can't show in ps.

Jobs created through /v1 have no delivery stage on earmark's side: no email,
no push notification. Audio and transcripts stay on the operator's hardware;
summaries run on a model server earmark only accepts on loopback or a private
network.
"""

import http.client
import json
import os
import time
import urllib.parse
import uuid

# earmark contract/api-v1.md section 2: at most 1000 characters after
# surrounding whitespace is stripped (longer is a 422).
PROMPT_MAX_CHARS = 1000

# contract section 3: instructions are capped; the transcript cap is the
# server's EARMARK_LLM_MAX_TRANSCRIPT_CHARS (400000 by default), named in its 422.
INSTRUCTIONS_MAX_CHARS = 20000

TERMINAL = ("done", "failed", "skipped")


class EarmarkError(Exception):
    """An earmark call failed. status is the HTTP status (None = no response)."""

    def __init__(self, message, status=None):
        super().__init__(message)
        self.status = status


def prompt_cap():
    try:
        return int(os.environ.get("EARSHOT_EARMARK_PROMPT_MAX") or PROMPT_MAX_CHARS)
    except ValueError:
        return PROMPT_MAX_CHARS


def trim_prompt(text, cap=None):
    """Fit the prompt under earmark's cap, cutting at a word boundary.
    Returns (text, trimmed?). The TAIL is kept: Whisper conditions on the last
    ~223 tokens of the prompt (contract section 3), so the glossary convention
    is most important terms last, and earmark rejects (422) anything longer."""
    if text:
        text = text.strip()
    if not text:
        return (text or None), False
    cap = prompt_cap() if cap is None else cap
    if len(text) <= cap:
        return text, False
    cut = text[-cap:]
    sp = cut.find(" ")
    if 0 <= sp < cap // 2:
        cut = cut[sp + 1:]
    return cut.lstrip(" ,;"), True


class Client:
    def __init__(self, base_url, token, timeout=60):
        if not base_url:
            raise EarmarkError("no earmark URL (EARSHOT_EARMARK_URL)")
        u = urllib.parse.urlsplit(base_url)
        if u.scheme not in ("http", "https") or not u.hostname:
            raise EarmarkError(f"bad earmark URL: {base_url}")
        self.scheme = u.scheme
        self.host = u.hostname
        self.port = u.port
        self.prefix = u.path.rstrip("/")
        self.token = token or ""
        self.timeout = timeout

    # --- plumbing ----------------------------------------------------------
    def _conn(self, timeout=None):
        cls = http.client.HTTPSConnection if self.scheme == "https" else http.client.HTTPConnection
        return cls(self.host, self.port, timeout=timeout or self.timeout)

    def _headers(self, extra=None):
        h = {"Accept": "application/json"}
        if self.token:
            h["Authorization"] = f"Bearer {self.token}"
        h.update(extra or {})
        return h

    @staticmethod
    def _explain(status, body):
        detail = ""
        try:
            js = json.loads(body or b"{}")
            detail = js.get("detail") or js.get("error") or ""
            if not isinstance(detail, str):
                detail = json.dumps(detail)
        except Exception:
            detail = (body or b"")[:200].decode("utf-8", "replace")
        hint = {
            401: "token rejected; check EARSHOT_EARMARK_TOKEN against EARMARK_API_TOKEN",
            413: "upload too large for earmark's EARMARK_MAX_UPLOAD_MB",
        }.get(status, "")
        return "; ".join(x for x in (f"HTTP {status}", detail, hint) if x)

    def _request(self, method, path, body=None, headers=None, ok=(200,)):
        conn = self._conn()
        try:
            conn.request(method, self.prefix + path, body=body,
                         headers=self._headers(headers))
            resp = conn.getresponse()
            data = resp.read()
        except (OSError, http.client.HTTPException) as e:
            raise EarmarkError(f"cannot reach earmark at {self.scheme}://{self.host}"
                               f":{self.port}: {e}") from e
        finally:
            conn.close()
        if resp.status not in ok:
            raise EarmarkError(self._explain(resp.status, data), resp.status)
        if not data:
            return {}
        try:
            return json.loads(data)
        except ValueError as e:
            raise EarmarkError(f"earmark returned non-JSON for {method} {path}") from e

    # --- API -------------------------------------------------------------
    def healthy(self):
        try:
            self._request("GET", "/healthz")
            return True
        except EarmarkError:
            return False

    def wait_healthy(self, seconds):
        """Poll /healthz; the SSH tunnel may need a moment to come up."""
        deadline = time.monotonic() + max(seconds, 0)
        while True:
            if self.healthy():
                return True
            if time.monotonic() >= deadline:
                return False
            time.sleep(0.5)

    def submit_transcription(self, path, initial_prompt=None, language=None,
                             filename=None):
        """Stream an audio file up as multipart; return the job id."""
        boundary = "earshot-" + uuid.uuid4().hex
        fields = []
        if initial_prompt:
            fields.append(("initial_prompt", initial_prompt))
        if language:
            fields.append(("language", language))
        head = b""
        for name, value in fields:
            head += (f"--{boundary}\r\nContent-Disposition: form-data; "
                     f"name=\"{name}\"\r\n\r\n").encode() + value.encode("utf-8") + b"\r\n"
        fname = filename or os.path.basename(path)
        head += (f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; "
                 f"filename=\"{fname}\"\r\nContent-Type: audio/flac\r\n\r\n").encode()
        tail = f"\r\n--{boundary}--\r\n".encode()
        size = len(head) + os.path.getsize(path) + len(tail)

        # uploads of a few hundred MB: stream from disk, generous timeout
        conn = self._conn(timeout=max(self.timeout, 600))
        try:
            conn.putrequest("POST", self.prefix + "/v1/transcriptions")
            for k, v in self._headers({
                    "Content-Type": f"multipart/form-data; boundary={boundary}",
                    "Content-Length": str(size)}).items():
                conn.putheader(k, v)
            conn.endheaders()
            conn.send(head)
            with open(path, "rb") as fh:
                while True:
                    chunk = fh.read(1 << 20)
                    if not chunk:
                        break
                    conn.send(chunk)
            conn.send(tail)
            resp = conn.getresponse()
            data = resp.read()
        except (OSError, http.client.HTTPException) as e:
            raise EarmarkError(f"upload to earmark failed: {e}") from e
        finally:
            conn.close()
        if resp.status not in (200, 201, 202):
            raise EarmarkError(self._explain(resp.status, data), resp.status)
        try:
            js = json.loads(data)
            return js["job_id"]
        except (ValueError, KeyError, TypeError) as e:
            raise EarmarkError("earmark accepted the upload but returned no job_id") from e

    def submit_summary(self, transcript, instructions):
        """Queue a summary on earmark's local model; return the job id."""
        body = json.dumps({"transcript": transcript,
                           "instructions": instructions}).encode("utf-8")
        js = self._request("POST", "/v1/summaries", body=body,
                           headers={"Content-Type": "application/json"},
                           ok=(200, 201, 202))
        if not isinstance(js, dict) or not js.get("job_id"):
            raise EarmarkError("earmark accepted the summary but returned no job_id")
        return js["job_id"]

    def summary(self, job_id):
        return self._request("GET", f"/v1/jobs/{job_id}/summary")

    def job(self, job_id):
        return self._request("GET", f"/v1/jobs/{job_id}")

    def transcript(self, job_id):
        return self._request("GET", f"/v1/jobs/{job_id}/transcript")

    def delete(self, job_id):
        """Idempotent: a repeated DELETE answers 200 with the same job."""
        return self._request("DELETE", f"/v1/jobs/{job_id}", ok=(200, 202, 204))
