#!/usr/bin/env python3
"""earshot transcription - send a meeting's channels to earmark, merge the result.

earshot is a thin front end: earmark (on the DGX Spark) runs Whisper; this
script does the meeting logic around it.

  1. pick the channels: near_me (labeled YOU) and far_remote (labeled REMOTE,
     or ROOM for an in-person capture, where the one mic hears everyone);
  2. skip a channel that recorded nothing, so a misrouted call channel can't
     hallucinate text out of noise;
  3. downmix each channel to 16 kHz mono FLAC (Whisper's own rate, so no
     accuracy cost and a quarter of the upload) and submit it to earmark with
     the glossary as initial_prompt;
  4. poll, fetch each transcript, merge by time, and drop near-channel speaker
     bleed (the remote audio picked up by your mic without headphones);
  5. write transcript.json + transcript.md, then DELETE the jobs on earmark so
     the Spark keeps no copy.

Job ids are saved in <meeting>/.earmark.json as soon as each upload lands, so
Ctrl-C (or a laptop lid) is safe: rerun and it resumes polling instead of
uploading again. --force starts over.

Audio and transcripts travel only to earmark on your own hardware, normally
over an SSH tunnel that bin/earshot opens. Stdlib only.
"""

import argparse
import bisect
import datetime as dt
import difflib
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unicodedata

import earmark

# A channel whose peak is at/below this (dBFS) counts as "recorded nothing".
try:
    SILENT_PEAK_DB = float(os.environ.get("EARSHOT_SILENT_DB") or -70.0)
except ValueError:
    SILENT_PEAK_DB = -70.0

STATE_FILE = ".earmark.json"


def log(msg):
    print(f"earshot-transcribe: {msg}", file=sys.stderr, flush=True)


def fmt_ts(seconds):
    """seconds -> HH:MM:SS."""
    total = int(seconds or 0)
    h, rem = divmod(total, 3600)
    m, s = divmod(rem, 60)
    return f"{h:02d}:{m:02d}:{s:02d}"


def load_prompt(args):
    """Build the initial_prompt that biases decoding toward your jargon."""
    parts = []
    if args.prompt:
        parts.append(args.prompt.strip())
    if args.prompt_file:
        with open(args.prompt_file, "r", encoding="utf-8") as fh:
            parts.append(fh.read().strip())
    text = " ".join(" ".join(p.split()) for p in parts if p)
    return text or None


def find_audio(d, base):
    """Channel audio path: .wav, or .flac once `earshot clean` compressed it."""
    for ext in (".wav", ".flac"):
        p = os.path.join(d, base + ext)
        if os.path.isfile(p):
            return p
    return None


def meeting_mode(d):
    try:
        with open(os.path.join(d, "meeting.json"), "r", encoding="utf-8") as fh:
            return json.load(fh).get("mode") or ""
    except Exception:
        return ""


def channel_peak_db(path, sample_sec=300):
    """Peak level (dBFS) of the first sample_sec of a channel, or None if it
    can't be measured (no ffmpeg, unreadable file). Sampling keeps this cheap
    on multi-hour meetings; a dead channel is dead from the first minute."""
    try:
        p = subprocess.run(
            ["ffmpeg", "-hide_banner", "-nostats", "-t", str(sample_sec),
             "-i", path, "-af", "volumedetect", "-f", "null", "-"],
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, check=False)
    except Exception:
        return None
    m = re.search(r"max_volume:\s*(-?\d+(?:\.\d+)?)\s*dB",
                  p.stderr.decode("utf-8", "replace"))
    return float(m.group(1)) if m else None


def resolve_inputs(args):
    """Return (jobs, skipped): jobs is a list of (path, speaker, channel) to
    transcribe, skipped maps channel -> why it was left out."""
    jobs = []
    skipped = {}
    if args.file:
        speaker = args.speaker or "SPEAKER"
        jobs.append((args.file, speaker, "single"))
        return jobs, skipped
    d = args.meeting_dir
    if not d or not os.path.isdir(d):
        sys.exit("error: pass a meeting directory or --file PATH")
    near = find_audio(d, "near_me")
    far = find_audio(d, "far_remote")
    me = os.environ.get("EARSHOT_MY_NAME", "").strip() or "YOU"
    # in-person: the single mic is in the far slot and hears the whole room
    far_label = "ROOM" if meeting_mode(d) == "in-person" else "REMOTE"
    want = getattr(args, "channels", None) or "both"

    cands = []
    if near and want in ("both", "near"):
        cands.append((near, me, "near"))
    if far and want in ("both", "far"):
        cands.append((far, far_label, "far"))
    if not cands:
        sys.exit(f"error: no {want} audio (.wav/.flac) found in {d}")

    # Only auto-skip when something else would still be transcribed: a single
    # quiet channel is all we have, so transcribe it rather than return nothing.
    for path, speaker, channel in cands:
        peak = channel_peak_db(path) if len(cands) > 1 else None
        if peak is not None and peak <= SILENT_PEAK_DB:
            skipped[channel] = "silent (peak %.1f dB)" % peak
            log(f"skipping {channel} channel, it recorded nothing (peak {peak:.1f} dB)")
            continue
        jobs.append((path, speaker, channel))
    if not jobs:  # every channel looked silent; transcribe anyway
        log("every channel looks silent; transcribing all of them anyway")
        skipped = {}
        jobs = list(cands)
    return jobs, skipped


def _norm_text(t):
    """Compare-form of a segment's text: NFKC, casefold, every run of
    characters that aren't letters or digits (any script) becomes one space,
    stripped. Unicode-aware so non-English bleed is caught too."""
    t = unicodedata.normalize("NFKC", t or "").casefold()
    return " ".join("".join(c if c.isalnum() else " " for c in t).split())


def harmonize_channels(segments, ratio=0.8, min_overlap=0.5):
    """Drop near-channel segments that duplicate overlapping far-channel text.

    Without headphones the mic picks up the call audio from the speakers, so the
    remote participants' words are transcribed twice: once cleanly on far, once
    on near where they are wrongly attributed to you. Same time window plus the
    same words means bleed, so the near copy goes and the far copy (the digital
    tap, always the better audio) stays.

    Conservative by construction: a near segment must overlap far speech for at
    least min_overlap of its length AND match the text, so genuine simultaneous
    speech (you talking over someone) survives. Returns (segments, dropped)."""
    far = sorted((s for s in segments
                  if s.get("channel") == "far" and s.get("start") is not None),
                 key=lambda s: (float(s["start"]), float(s.get("end") or s["start"])))
    if not far:
        return segments, 0
    starts = [float(s["start"]) for s in far]
    # look back exactly as far as the longest far segment: every far segment
    # that can overlap is visited, and the scan stays linear in practice
    longest = max(float(f.get("end") or f["start"]) - float(f["start"]) for f in far)
    kept, dropped = [], 0
    for s in segments:
        if s.get("channel") != "near" or not (s.get("text") or "").strip():
            kept.append(s)
            continue
        ns = float(s.get("start") or 0.0)
        ne = float(s.get("end") or ns)
        dur = ne - ns
        if dur <= 0:            # no duration, no overlap fraction: keep it
            kept.append(s)
            continue
        i = bisect.bisect_left(starts, ne) - 1
        texts, ov_total = [], 0.0
        while i >= 0 and starts[i] >= ns - longest:
            f = far[i]
            fs = float(f["start"])
            fe = float(f.get("end") or fs)
            ov = min(ne, fe) - max(ns, fs)
            if ov > 0:
                ov_total += ov
                texts.append(f.get("text") or "")
            i -= 1
        if min(ov_total / dur, 1.0) < min_overlap:
            kept.append(s)
            continue
        a = _norm_text(s.get("text"))
        b = " ".join(t for t in (_norm_text(x) for x in reversed(texts)) if t)
        if a and b and (a in b or difflib.SequenceMatcher(None, a, b).ratio() >= ratio):
            dropped += 1
            continue
        kept.append(s)
    return kept, dropped


# ---------------------------------------------------------------------------
# earmark round trip
# ---------------------------------------------------------------------------
def outdir_for(args):
    return args.meeting_dir or os.path.dirname(os.path.abspath(args.file))


def load_state(outdir):
    p = os.path.join(outdir, STATE_FILE)
    try:
        with open(p, "r", encoding="utf-8") as fh:
            js = json.load(fh)
        return js if isinstance(js, dict) and isinstance(js.get("jobs"), dict) else {"jobs": {}}
    except Exception:
        return {"jobs": {}}


def save_state(outdir, state):
    p = os.path.join(outdir, STATE_FILE)
    tmp = p + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(state, fh, indent=2)
    os.replace(tmp, p)


def clear_state(outdir):
    try:
        os.remove(os.path.join(outdir, STATE_FILE))
    except FileNotFoundError:
        pass


def request_key(path, prompt, language):
    """Identify what a saved job was asked to do, so a changed glossary or
    language (or a replaced audio file) resubmits instead of reusing it."""
    st = os.stat(path)
    h = hashlib.sha256()
    h.update(f"{os.path.basename(path)}|{st.st_size}|{int(st.st_mtime)}|".encode())
    h.update((prompt or "").encode("utf-8"))
    h.update(b"|" + (language or "").encode())
    return h.hexdigest()[:16]


def convert_for_upload(src, dst):
    """Downmix to 16 kHz mono FLAC: what Whisper decodes at anyway."""
    if not shutil.which("ffmpeg"):
        sys.exit("error: ffmpeg not found (brew install ffmpeg)")
    p = subprocess.run(
        ["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
         "-i", src, "-ac", "1", "-ar", "16000", "-c:a", "flac", dst],
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, check=False)
    if p.returncode != 0 or not os.path.isfile(dst):
        sys.exit(f"error: could not convert {src} for upload: "
                 f"{p.stderr.decode('utf-8', 'replace').strip()[:300]}")


def submit_jobs(client, jobs, state, outdir, prompt, language, force):
    """Ensure each channel has an earmark job; returns {channel: job_id}."""
    ids = {}
    for path, _speaker, channel in jobs:
        key = request_key(path, prompt, language)
        saved = state["jobs"].get(channel) or {}
        if not force and saved.get("job_id") and saved.get("key") == key:
            log(f"{channel}: resuming earmark job {saved['job_id']}")
            ids[channel] = saved["job_id"]
            continue
        with tempfile.TemporaryDirectory(prefix="earshot-up-") as td:
            up = os.path.join(td, f"{channel}.flac")
            log(f"{channel}: converting {os.path.basename(path)} to 16 kHz mono FLAC")
            convert_for_upload(path, up)
            mb = os.path.getsize(up) / 1e6
            log(f"{channel}: uploading {mb:.0f} MB to earmark")
            job_id = client.submit_transcription(
                up, initial_prompt=prompt, language=language,
                filename=f"{channel}.flac")
        log(f"{channel}: queued as earmark job {job_id}")
        state["jobs"][channel] = {"job_id": job_id, "key": key,
                                  "submitted_at": dt.datetime.now().astimezone()
                                  .isoformat(timespec="seconds")}
        save_state(outdir, state)
        ids[channel] = job_id
    return ids


# Polling rides out short outages (earmark restarting, a 503 from its job
# store, the tunnel blinking) for about this many consecutive failed polls.
POLL_RETRIES = 30


def wait_jobs(client, ids, poll):
    """Poll until every job is terminal. Returns {channel: job_view}.
    A job earmark doesn't know (404: never created through /v1, or its store
    was reset) comes back as None, to be resubmitted."""
    views, last, t0 = {}, {}, time.monotonic()
    pending = dict(ids)
    misses = 0
    while pending:
        for channel, job_id in list(pending.items()):
            try:
                v = client.job(job_id)
                misses = 0
            except earmark.EarmarkError as e:
                if e.status in (404, 410):
                    views[channel] = None
                    del pending[channel]
                    continue
                if e.status in (None, 502, 503, 504) and misses < POLL_RETRIES:
                    misses += 1
                    if misses == 1:
                        log(f"earmark not answering ({e}); retrying")
                    continue
                raise
            status = v.get("status") or "?"
            note = f"{status}" + (f" ({v['stage']})" if v.get("stage") and status == "running" else "")
            if last.get(channel) != note:
                log(f"{channel}: {note}  [{fmt_ts(time.monotonic() - t0)}]")
                last[channel] = note
            if status in earmark.TERMINAL:
                views[channel] = v
                del pending[channel]
        if pending:
            time.sleep(poll)
    return views


def fetch_segments(client, job_id, speaker, channel):
    t = client.transcript(job_id)
    out = []
    for seg in t.get("segments") or []:
        text = (seg.get("text") or "").strip()
        out.append({
            "speaker": speaker,
            "channel": channel,
            "start": seg.get("start"),
            "end": seg.get("end"),
            "text": text,
            "words": None,   # earmark /v1 returns segment-level timing only
        })
    return out, t


def write_outputs(args, all_segments, meta):
    """Write transcript.json and transcript.md next to the audio."""
    outdir = outdir_for(args)
    title = ""
    mj = os.path.join(outdir, "meeting.json")
    if os.path.isfile(mj):
        try:
            with open(mj, "r", encoding="utf-8") as fh:
                title = (json.load(fh).get("title") or "").strip()
        except Exception:
            pass

    js = {
        "schema": 1,
        "title": title,
        "backend": "earmark",
        "model": meta.get("model"),
        "language": meta["language"],
        "languages": meta.get("languages", {}),
        "channels": meta.get("channels", {}),
        "warnings": meta.get("warnings", []),
        "generated_at": meta["generated_at"],
        "segments": all_segments,
    }
    jpath = os.path.join(outdir, "transcript.json")
    with open(jpath, "w", encoding="utf-8") as fh:
        json.dump(js, fh, ensure_ascii=False, indent=2)

    mpath = os.path.join(outdir, "transcript.md")
    with open(mpath, "w", encoding="utf-8") as fh:
        head = title if title else os.path.basename(os.path.normpath(outdir))
        fh.write(f"# Transcript - {head}\n\n")
        fh.write(f"_earmark - lang {meta['language'] or '?'} - "
                 f"generated {meta['generated_at']}_\n\n")
        for seg in all_segments:
            if not seg["text"]:
                continue
            fh.write(f"**[{fmt_ts(seg['start'])}] {seg['speaker']}:** {seg['text']}\n\n")

    return jpath, mpath


def run(args):
    url = args.url or os.environ.get("EARSHOT_EARMARK_URL", "")
    token = os.environ.get("EARSHOT_EARMARK_TOKEN", "")
    if not url:
        sys.exit("error: no earmark URL. Run through `earshot transcribe` (it opens the "
                 "SSH tunnel), or set EARSHOT_EARMARK_URL.")
    if not token:
        log("WARNING: EARSHOT_EARMARK_TOKEN is not set; earmark will likely answer 401")
    client = earmark.Client(url, token)

    jobs, skipped = resolve_inputs(args)
    outdir = outdir_for(args)

    prompt = load_prompt(args)
    prompt, trimmed = earmark.trim_prompt(prompt)
    if trimmed:
        log(f"glossary trimmed to earmark's {earmark.prompt_cap()}-character "
            f"initial_prompt limit, keeping the end (put the most important terms last)")
    language = args.language or None

    if not client.wait_healthy(args.wait):
        sys.exit(f"error: earmark is not answering at {url} (is it running on the "
                 f"Spark, and did the SSH tunnel come up?)")

    state = {"jobs": {}} if args.force else load_state(outdir)
    force = args.force
    try:
        for attempt in (1, 2, 3):
            ids = submit_jobs(client, jobs, state, outdir, prompt, language, force)
            force = False   # only the first pass ignores saved jobs
            views = wait_jobs(client, ids, args.poll)
            gone = [c for c, v in views.items() if v is None]

            failed = {c: v for c, v in views.items()
                      if (v or {}).get("status") == "failed"}
            if failed and not gone:
                for c, v in failed.items():
                    log(f"{c}: earmark job {ids[c]} FAILED: {v.get('error') or 'no detail'}")
                    state["jobs"].pop(c, None)
                save_state(outdir, state)
                sys.exit("error: transcription failed on earmark (rerun to resubmit)")

            fetched = {}
            for path, speaker, channel in jobs:
                v = views.get(channel)
                if v is None or v.get("status") != "done":
                    continue
                try:
                    fetched[channel] = fetch_segments(client, ids[channel], speaker, channel)
                except earmark.EarmarkError as e:
                    if e.status not in (404, 410):
                        raise
                    gone.append(channel)   # the transcript files are gone: send again
            if not gone:
                break
            log(f"earmark no longer has the job for {', '.join(gone)}; resubmitting")
            for c in gone:
                state["jobs"].pop(c, None)
            save_state(outdir, state)
        else:
            sys.exit("error: earmark keeps losing jobs; check its logs")
    except KeyboardInterrupt:
        log("interrupted. The jobs keep running on earmark; rerun the same command "
            "to collect them (--force starts over).")
        sys.exit(130)

    all_segments, languages, warnings, durations = [], {}, [], {}
    for path, speaker, channel in jobs:
        v = views[channel]
        if v.get("status") == "skipped":
            why = v.get("error") or "no reason given"
            warnings.append(f"{channel}: earmark skipped the job ({why})")
            log(f"{channel}: earmark skipped the job ({why}); no text for this channel")
            continue
        segs, t = fetched[channel]
        languages[channel] = t.get("language") or v.get("language") or ""
        if t.get("duration_s") is not None:
            durations[channel] = t["duration_s"]
        warnings.extend(f"{channel}: {w}" for w in (t.get("warnings") or []))
        all_segments.extend(segs)
        log(f"{channel} -> {speaker}: {len(segs)} segments (lang={languages[channel] or '?'})")

    detected_lang = language or languages.get("far") or next(iter(languages.values()), "")
    all_segments.sort(key=lambda s: (s["start"] if s["start"] is not None else 0.0))

    done = [c for _, _, c in jobs]
    drops = 0
    if not args.no_harmonize and "near" in done and "far" in done:
        all_segments, drops = harmonize_channels(all_segments)
        if drops:
            log(f"harmonized {drops} near-channel segment(s) duplicating the call "
                f"audio (speaker bleed)")

    meta = {
        "language": detected_lang,
        "languages": languages,
        "channels": {"transcribed": done, "skipped": skipped,
                     "harmonized_drops": drops, "duration_s": durations},
        "warnings": warnings,
        "generated_at": dt.datetime.now().astimezone().isoformat(timespec="seconds"),
    }
    jpath, mpath = write_outputs(args, all_segments, meta)
    log(f"wrote\n  {jpath}\n  {mpath}")

    # the transcript is safely on disk: purge earmark's copy unless asked not to
    if args.keep_remote:
        log("kept the jobs on earmark (--keep-remote)")
    else:
        for c, job_id in ids.items():
            try:
                client.delete(job_id)
            except earmark.EarmarkError as e:
                log(f"WARNING: could not delete earmark job {job_id} ({c}): {e}")
    clear_state(outdir)


def main(argv=None):
    ap = argparse.ArgumentParser(
        description="Transcribe a meeting on earmark (DGX Spark) and merge the channels.")
    ap.add_argument("meeting_dir", nargs="?", help="meeting folder with near_me / far_remote audio")
    ap.add_argument("--file", help="transcribe a single arbitrary audio file instead")
    ap.add_argument("--speaker", help="speaker label for --file mode (default SPEAKER)")
    ap.add_argument("--url", help="earmark base URL (default $EARSHOT_EARMARK_URL, which "
                                  "`earshot transcribe` points at its SSH tunnel)")
    ap.add_argument("--channels", choices=("both", "far", "near"), default="both",
                    help="which capture channels to transcribe (default both; a "
                         "channel that recorded nothing is skipped automatically)")
    ap.add_argument("--no-harmonize", dest="no_harmonize", action="store_true",
                    help="keep near-channel segments that duplicate the call audio "
                         "(speaker bleed); harmonization is on by default")
    ap.add_argument("--language", default=os.environ.get("EARSHOT_LANGUAGE") or None,
                    help="force a language code, e.g. en (default $EARSHOT_LANGUAGE, "
                         "else earmark autodetects)")
    ap.add_argument("--prompt", help="initial prompt to bias jargon/acronyms/names")
    ap.add_argument("--prompt-file", dest="prompt_file",
                    default=os.environ.get("EARSHOT_PROMPT_FILE") or None,
                    help="glossary file to bias decoding (default: $EARSHOT_PROMPT_FILE)")
    ap.add_argument("--force", action="store_true",
                    help="ignore saved job ids and upload again")
    ap.add_argument("--keep-remote", dest="keep_remote", action="store_true",
                    help="don't DELETE the jobs on earmark after fetching")
    ap.add_argument("--poll", type=float, default=float(os.environ.get("EARSHOT_POLL_SECS") or 10),
                    help="seconds between status checks (default 10)")
    ap.add_argument("--wait", type=float, default=20.0,
                    help="seconds to wait for earmark to answer at startup (default 20)")
    args = ap.parse_args(argv)
    try:
        run(args)
    except earmark.EarmarkError as e:
        sys.exit(f"error: {e}")


if __name__ == "__main__":
    main()
