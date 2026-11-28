#!/usr/bin/env python3
"""earshot summarization - turn a transcript into structured meeting notes.

Swappable backend, local by default:
  - earmark (default): earmark's /v1/summaries on the DGX Spark, which runs a
    local model server (loopback or private network only). The transcript
    goes over the same SSH tunnel as transcription; bin/earshot opens it.
  - ollama, vllm/openai: a model server you run yourself (stays local if its
    URL is local).
  - claude (opt-in): sends the transcript to Anthropic's API. This is the ONE
    step that takes text off-box, so it is off by default and prints a loud
    warning. Use it only for non-sensitive meetings.

Reads transcript.md (preferred, has speaker labels) or transcript.json from the
meeting dir and writes notes.md.

Stdlib only. The Claude backend needs ANTHROPIC_API_KEY in the environment.
"""

import argparse
import hashlib
import json
import os
import sys
import time
import datetime as dt
import urllib.request
import urllib.error

import earmark

STATE_FILE = ".earmark-summary.json"
POLL_RETRIES = 30


SYSTEM_PROMPT = (
    "You are a meeting-notes assistant. You are given a meeting transcript with "
    "speaker labels (YOU is the person who recorded it; REMOTE is everyone else on "
    "the call; ROOM is an in-person recording where one mic heard everyone, the "
    "recorder included, so speakers are not separated). Produce concise, accurate notes in Markdown with exactly "
    "these sections, in this order:\n"
    "## Summary  (2-4 sentences)\n"
    "## Decisions  (bullet list)\n"
    "## Action Items  (each as: - [owner] task)\n"
    "## Open Questions  (bullet list)\n"
    "## Notable Details  (bullet list)\n\n"
    "Use only information present in the transcript; do not invent facts, owners, "
    "or dates. If a section has nothing, write '_None._' under it. Attribute action "
    "items to the named speaker when the transcript makes the owner clear, otherwise "
    "use the speaker label. Output only the notes, with no preamble or sign-off."
)


def length_warning(transcript_text, backend):
    """A warning string when the transcript may exceed the model's context, or
    None. ~4 chars/token; local servers (ollama default ctx 8k) truncate
    silently, which quietly drops the start of the meeting from the notes."""
    est_tokens = len(transcript_text) // 4
    limit = 8000 if backend == "ollama" else 16000
    if est_tokens > limit:
        return (f"WARNING: transcript is ~{est_tokens} tokens, which may exceed the "
                f"{backend} model's context window; the notes may silently miss "
                "early parts of the meeting. Consider a larger-context model.")
    return None


def read_transcript(meeting_dir, override):
    if override:
        with open(override, "r", encoding="utf-8") as fh:
            return fh.read()
    md = os.path.join(meeting_dir, "transcript.md")
    if os.path.isfile(md):
        with open(md, "r", encoding="utf-8") as fh:
            return fh.read()
    js = os.path.join(meeting_dir, "transcript.json")
    if os.path.isfile(js):
        with open(js, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        lines = []
        for seg in data.get("segments", []):
            text = (seg.get("text") or "").strip()
            if text:
                lines.append(f"{seg.get('speaker', '?')}: {text}")
        return "\n".join(lines)
    sys.exit(f"error: no transcript.md or transcript.json in {meeting_dir} "
             f"(run earshot transcribe first)")


def http_post_json(url, payload, headers, timeout):
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=data, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", "replace")
        sys.exit(f"error: HTTP {e.code} from {url}\n{body}")
    except urllib.error.URLError as e:
        sys.exit(f"error: could not reach {url}: {e.reason}")


def summarize_ollama(transcript, args):
    url = args.ollama_url.rstrip("/") + "/api/chat"
    payload = {
        "model": args.model,
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": transcript},
        ],
        "stream": False,
        "options": {"temperature": 0.2, "num_predict": args.max_tokens},
    }
    print(f"earshot-summarize: ollama model={args.model} url={url}", file=sys.stderr)
    out = http_post_json(url, payload, {"Content-Type": "application/json"}, timeout=600)
    msg = (out.get("message") or {}).get("content", "")
    if not msg:
        sys.exit(f"error: empty response from ollama (is model '{args.model}' pulled?)")
    return msg


def summarize_openai(transcript, args):
    """OpenAI-compatible /v1/chat/completions backend. Works with vLLM (reuse an
    existing server) and anything else speaking that API. Stays local if the URL
    is local."""
    base = args.openai_url.rstrip("/")
    url = base + "/chat/completions"
    headers = {"Content-Type": "application/json"}
    key = os.environ.get("EARSHOT_OPENAI_API_KEY") or os.environ.get("OPENAI_API_KEY")
    if key:
        headers["Authorization"] = "Bearer " + key
    payload = {
        "model": args.model,
        "max_tokens": args.max_tokens,
        "temperature": 0.2,
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": transcript},
        ],
    }
    print(f"earshot-summarize: {args.backend} model={args.model} url={url}", file=sys.stderr)
    out = http_post_json(url, payload, headers, timeout=600)
    choices = out.get("choices") or []
    if not choices:
        sys.exit(f"error: empty response from {url} (is model '{args.model}' served there?)")
    text = ((choices[0].get("message") or {}).get("content") or "").strip()
    if not text:
        sys.exit(f"error: empty content from {url}")
    return text


def _log(msg):
    print(f"earshot-summarize: {msg}", file=sys.stderr, flush=True)


def _summary_key(transcript, instructions):
    h = hashlib.sha256()
    h.update(instructions.encode("utf-8"))
    h.update(b"\0")
    h.update(transcript.encode("utf-8"))
    return h.hexdigest()[:16]


def _load_state(outdir):
    try:
        with open(os.path.join(outdir, STATE_FILE), "r", encoding="utf-8") as fh:
            st = json.load(fh)
        return st if isinstance(st, dict) else {}
    except (OSError, ValueError):
        return {}


def _save_state(outdir, state):
    path = os.path.join(outdir, STATE_FILE)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(state, fh)
    os.replace(tmp, path)


def _clear_state(outdir):
    try:
        os.remove(os.path.join(outdir, STATE_FILE))
    except FileNotFoundError:
        pass


# earmark contract section 8: failure texts a client may act on
_FAIL_HINTS = (
    ("the transcript and instructions do not fit the model's context",
     "the meeting is too long for the model's context on the Spark; raise the "
     "model server's context size (earmark docs/deploy.md section 21) or use a "
     "larger-context model"),
    ("the summary was cut off",
     "the model hit earmark's output-token limit; raise it on the Spark"),
    ("summaries are not configured",
     "set EARMARK_LLM_BACKEND, EARMARK_LLM_BASE_URL and EARMARK_LLM_MODEL in "
     "earmark's .env on the Spark"),
)


def _fail_hint(error):
    for prefix, hint in _FAIL_HINTS:
        if prefix in (error or ""):
            return hint
    return ""


def _wait_job(client, job_id, poll):
    """Poll until terminal. None means earmark no longer knows the job."""
    last, misses, t0 = None, 0, time.monotonic()
    while True:
        try:
            v = client.job(job_id)
            misses = 0
        except earmark.EarmarkError as e:
            if e.status in (404, 410):
                return None
            if e.status in (None, 502, 503, 504) and misses < POLL_RETRIES:
                misses += 1
                if misses == 1:
                    _log(f"earmark not answering ({e}); retrying")
                time.sleep(poll)
                continue
            raise
        status = v.get("status") or "?"
        if status != last:
            el = int(time.monotonic() - t0)
            _log(f"summary {status}  [{el // 60:02d}:{el % 60:02d}]")
            last = status
        if status in earmark.TERMINAL:
            return v
        time.sleep(poll)


def summarize_earmark(transcript, args, outdir):
    """earmark /v1/summaries. Returns (text, model). The job id is saved in
    outdir/.earmark-summary.json so an interrupted run resumes; the job is
    deleted on earmark once notes.md is written (unless --keep-remote)."""
    url = args.url or os.environ.get("EARSHOT_EARMARK_URL")
    client = earmark.Client(url, os.environ.get("EARSHOT_EARMARK_TOKEN"))
    if not client.wait_healthy(args.wait):
        sys.exit(f"error: earmark is not answering at {url} (is it running on the Spark?)")
    if len(SYSTEM_PROMPT) > earmark.INSTRUCTIONS_MAX_CHARS:
        sys.exit("error: summary instructions exceed earmark's 20000-character cap")
    if args.model:
        _log("note: --model is ignored with the earmark backend (the Spark's "
             "EARMARK_LLM_MODEL picks the model)")
    key = _summary_key(transcript, SYSTEM_PROMPT)

    for _attempt in range(3):
        st = _load_state(outdir)
        job_id = st.get("job_id") if st.get("key") == key else None
        if job_id:
            _log(f"resuming earmark job {job_id}")
        else:
            try:
                job_id = client.submit_summary(transcript, SYSTEM_PROMPT)
            except earmark.EarmarkError as e:
                hint = _fail_hint(str(e))
                sys.exit(f"error: earmark refused the summary: {e}"
                         + (f"\n  {hint}" if hint else ""))
            _save_state(outdir, {"key": key, "job_id": job_id})
            _log(f"submitted to earmark as job {job_id} ({len(transcript)} chars)")
        try:
            view = _wait_job(client, job_id, args.poll)
        except KeyboardInterrupt:
            _log(f"interrupted; job {job_id} keeps running on earmark. Rerun to collect.")
            sys.exit(130)
        if view is None:
            _log(f"earmark lost job {job_id}; submitting again")
            _clear_state(outdir)
            continue
        if view.get("status") != "done":
            _clear_state(outdir)
            err = view.get("error") or view.get("status")
            hint = _fail_hint(err)
            sys.exit(f"error: earmark summary {view.get('status')}: {err}"
                     + (f"\n  {hint}" if hint else ""))
        try:
            out = client.summary(job_id)
        except earmark.EarmarkError as e:
            if e.status in (404, 410):
                _log(f"earmark no longer has job {job_id}'s summary; submitting again")
                _clear_state(outdir)
                continue
            raise
        for w in out.get("warnings") or []:
            _log(f"earmark warning: {w}")
        text = (out.get("text") or "").strip()
        if not text:
            sys.exit("error: earmark returned an empty summary")
        return text, out.get("model") or "earmark", job_id
    sys.exit("error: earmark kept losing the summary job; giving up")


def summarize_claude(transcript, args):
    api_key = os.environ.get("ANTHROPIC_API_KEY")
    if not api_key:
        sys.exit("error: claude backend needs ANTHROPIC_API_KEY in the environment")
    print("=" * 70, file=sys.stderr)
    print("earshot-summarize: WARNING - the claude backend sends this transcript",
          file=sys.stderr)
    print("  to Anthropic. Text LEAVES this machine. Use the default 'earmark'",
          file=sys.stderr)
    print("  backend to keep everything on your hardware.", file=sys.stderr)
    print("=" * 70, file=sys.stderr)
    print(f"earshot-summarize: claude model={args.model}", file=sys.stderr)
    payload = {
        "model": args.model,
        "max_tokens": args.max_tokens,
        "system": SYSTEM_PROMPT,
        "messages": [{"role": "user", "content": transcript}],
    }
    headers = {
        "Content-Type": "application/json",
        "x-api-key": api_key,
        "anthropic-version": "2023-06-01",
    }
    out = http_post_json("https://api.anthropic.com/v1/messages", payload, headers, timeout=300)
    if out.get("stop_reason") == "refusal":
        sys.exit("error: the model refused to produce a summary for this transcript")
    parts = [b.get("text", "") for b in out.get("content", []) if b.get("type") == "text"]
    text = "".join(parts).strip()
    if not text:
        sys.exit("error: empty response from claude")
    return text


def main(argv=None):
    ap = argparse.ArgumentParser(description="Summarize a meeting transcript into notes.md.")
    ap.add_argument("meeting_dir", nargs="?", help="meeting folder with transcript.md/json")
    ap.add_argument("--transcript", help="override path to the transcript file")
    ap.add_argument("--backend", default=os.environ.get("EARSHOT_SUMMARY_BACKEND") or "earmark",
                    choices=["earmark", "ollama", "vllm", "openai", "claude"],
                    help="earmark (default, model on the Spark) | ollama | "
                         "vllm/openai (OpenAI-compatible server) | claude (opt-in, leaves your hardware)")
    ap.add_argument("--model", help="override the model for the chosen backend")
    ap.add_argument("--ollama-url", dest="ollama_url",
                    default=os.environ.get("EARSHOT_OLLAMA_URL", "http://localhost:11434"))
    ap.add_argument("--openai-url", dest="openai_url",
                    default=os.environ.get("EARSHOT_OPENAI_URL", "http://localhost:8000/v1"),
                    help="OpenAI-compatible base URL (vllm/openai backends), incl. /v1")
    ap.add_argument("--max-tokens", dest="max_tokens", type=int,
                    default=int(os.environ.get("EARSHOT_SUMMARY_MAX_TOKENS", "4096")))
    ap.add_argument("--url", help="earmark base URL (default EARSHOT_EARMARK_URL; "
                                  "`earshot summarize` opens an SSH tunnel)")
    ap.add_argument("--keep-remote", dest="keep_remote", action="store_true",
                    help="earmark: leave the job on earmark after fetching")
    ap.add_argument("--poll", type=float,
                    default=float(os.environ.get("EARSHOT_POLL_SECS") or 10),
                    help="earmark: seconds between status checks")
    ap.add_argument("--wait", type=float, default=20,
                    help="earmark: seconds to wait for the tunnel to answer")
    args = ap.parse_args(argv)

    if not args.meeting_dir and not args.transcript:
        sys.exit("error: pass a meeting directory or --transcript PATH")

    # resolve default model per backend if not overridden (earmark: the Spark picks)
    if not args.model and args.backend != "earmark":
        if args.backend == "claude":
            args.model = os.environ.get("EARSHOT_CLAUDE_MODEL", "claude-opus-4-8")
        elif args.backend in ("vllm", "openai"):
            args.model = os.environ.get("EARSHOT_OPENAI_MODEL", "")
            if not args.model:
                sys.exit("error: set the model your server serves via --model or EARSHOT_OPENAI_MODEL")
        else:
            args.model = os.environ.get("EARSHOT_OLLAMA_MODEL", "llama3.1")

    transcript = read_transcript(args.meeting_dir, args.transcript)
    outdir = args.meeting_dir or os.path.dirname(os.path.abspath(args.transcript))
    if args.backend != "earmark":   # earmark fails loudly instead of truncating
        warn = length_warning(transcript, args.backend)
        if warn:
            print(f"earshot-summarize: {warn}", file=sys.stderr)

    job_id = None
    if args.backend == "earmark":
        notes, args.model, job_id = summarize_earmark(transcript, args, outdir)
    elif args.backend == "claude":
        notes = summarize_claude(transcript, args)
    elif args.backend in ("vllm", "openai"):
        notes = summarize_openai(transcript, args)
    else:
        notes = summarize_ollama(transcript, args)

    npath = os.path.join(outdir, "notes.md")
    stamp = dt.datetime.now().astimezone().isoformat(timespec="seconds")
    with open(npath, "w", encoding="utf-8") as fh:
        fh.write(notes.rstrip() + "\n\n")
        fh.write(f"---\n_generated by earshot ({args.backend}/{args.model}) {stamp}_\n")
    print(f"earshot-summarize: wrote {npath}", file=sys.stderr)
    if job_id:
        _clear_state(outdir)
        if not args.keep_remote:
            try:
                earmark.Client(args.url or os.environ.get("EARSHOT_EARMARK_URL"),
                               os.environ.get("EARSHOT_EARMARK_TOKEN")).delete(job_id)
            except earmark.EarmarkError as e:
                _log(f"note: could not delete job {job_id} on earmark: {e}")


if __name__ == "__main__":
    main()
