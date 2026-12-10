"""Check that the apps are called SoundMargin wherever a person sees a name.

Run as `python3 -I apps/ci/app_name.py --check [--root DIR]`.
Exit 0 when fine, 1 with one line per problem on stderr, 2 on bad usage.

It lexes every Swift string literal in the app sources and every string in
the three Info.plists. A literal that says "earshot" in any case fails unless
it is on an exact allowlist of identifiers (a file name on disk, a preference
key, a notification identifier, a log subsystem and the like), each with a
reason. A stale allowlist entry fails too. The name itself is written once in
Swift, in AppName.swift. Comments and interpolations are not scanned.
"""
import argparse
import plistlib
import re
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

NAME = "SoundMargin"
OLD = re.compile(r"earshot", re.IGNORECASE)
SWIFT_ROOTS = ["EarshotCore/Sources", "Shared/Sources", "iOS/App", "iOS/Share",
               "iOS/Common", "macOS/App"]                       # relative to apps/
PLISTS = ["iOS/Support/Info.plist", "macOS/Support/Info.plist",
          "iOS/Support/EarshotShare-Info.plist"]
NAME_FILE = "EarshotCore/Sources/EarshotCore/AppName.swift"
DOCS = ["RELEASE.md", "APPLE-SETUP.md", "FAMILY-SETUP.md", "LIVE-CHECKLIST.md", "README.md"]
RESOURCE_SUFFIXES = (".strings", ".stringsdict", ".xcstrings", ".storyboard", ".xib")
CHECK_APPLE = "ci/check-apple.sh"
OLD_DOC_PATTERNS = ("EarshotMac.app", "-p EarshotMac", 'startswith("EarshotMac.")')


@dataclass(frozen=True)
class Allowed:
    path: str      # relative to apps/
    literal: str   # exactly as swift_literals() reports it
    reason: str    # non-empty


@dataclass(frozen=True)
class Literal:
    line: int
    text: str
    start: int     # offsets of the text between the delimiters
    end: int


def lex_swift(source: str) -> list[Literal]:
    """Every string literal, outer ones before the literals inside their
    interpolations are reported (in source order of their opening quote)."""
    found: list[Literal] = []
    n = len(source)

    def line_of(i: int) -> int:
        return source.count("\n", 0, i) + 1

    def string(i: int, hashes: int, multi: bool) -> int:
        """i is just after the opening delimiter. Returns the index after the
        closing delimiter; appends this literal and any nested ones."""
        start = i
        open_line = line_of(i - (3 if multi else 1) - hashes)
        close = ('"""' if multi else '"') + "#" * hashes
        esc = "\\" + "#" * hashes
        text: list[str] = []
        slot = len(found)
        found.append(None)  # type: ignore[arg-type]  # reserve the outer's place
        while i < n:
            if source.startswith(close, i):
                found[slot] = Literal(open_line, "".join(text), start, i)
                return i + len(close)
            if source.startswith(esc, i):
                after = i + len(esc)
                if source.startswith("(", after):
                    i = interpolation(after + 1)
                    text.append("\\(\u2026)")
                    continue
                text.append(source[i:after + 1])
                i = after + 1
                continue
            if not multi and source[i] == "\n":
                break
            text.append(source[i])
            i += 1
        found[slot] = Literal(open_line, "".join(text), start, i)
        return i

    def interpolation(i: int) -> int:
        """i is just after the opening parenthesis; returns just after the
        matching one."""
        return code(i, True)

    def code(i: int, nested: bool) -> int:
        depth = 0
        while i < n:
            c = source[i]
            if source.startswith("//", i):
                nl = source.find("\n", i)
                i = n if nl < 0 else nl
                continue
            if source.startswith("/*", i):
                level = 1
                i += 2
                while i < n and level:
                    if source.startswith("/*", i):
                        level += 1
                        i += 2
                    elif source.startswith("*/", i):
                        level -= 1
                        i += 2
                    else:
                        i += 1
                continue
            if c == "#" or c == '"':
                j = i
                while j < n and source[j] == "#":
                    j += 1
                if j < n and source[j] == '"':
                    hashes = j - i
                    if source.startswith('"""', j):
                        i = string(j + 3, hashes, True)
                    else:
                        i = string(j + 1, hashes, False)
                    continue
                i = j if j > i else i + 1
                continue
            if c == "(":
                depth += 1
            elif c == ")":
                if nested and depth == 0:
                    return i + 1
                depth -= 1
            i += 1
        return i

    code(0, False)
    return [lit for lit in found if lit is not None]


def swift_literals(source: str) -> list[tuple[int, str]]:
    """(line, text) per string literal. Text is the literal's source text
    between the delimiters, escapes left as written, and each interpolation
    replaced by the four characters \\(\u2026). Literals inside an
    interpolation are reported on their own. Comments (// to end of line,
    nested /* */) are skipped; a // or /* inside a string is not a comment;
    # directives are code. Handles "...", multi-line triple-quoted, and raw
    #"..."#, ##"..."## (escape and interpolation are then \\# and \\#( )."""
    return [(lit.line, lit.text) for lit in lex_swift(source)]


def plist_strings(obj, path: str = "") -> list[tuple[str, str]]:
    """(key path, value) for every string value; key path joins dict keys
    and list indexes with '/'."""
    out: list[tuple[str, str]] = []
    if isinstance(obj, str):
        out.append((path, obj))
    elif isinstance(obj, dict):
        for k, v in obj.items():
            out += plist_strings(v, f"{path}/{k}" if path else str(k))
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            out += plist_strings(v, f"{path}/{i}" if path else str(i))
    return out


C = "EarshotCore/Sources/EarshotCore/"


def _a(path: str, literal: str, reason: str) -> Allowed:
    return Allowed(path, literal, reason)


_FOOTER = "\\(\u2026)\\n\\n---\\n_generated by earshot (\\(\u2026)/\\(\u2026)) \\(\u2026)_\\n"

ALLOWED_SWIFT: list[Allowed] = [
    _a(C + "CallEndWatch.swift", "earshot-call-ended",
       "notification and category identifier; delivered notifications and the registered category keep it"),
    _a(C + "CallEndWatch.swift", "earshot-call-end-stop", "notification action identifier"),
    _a(C + "CallEndWatch.swift", "earshot-call-end-keep", "notification action identifier"),
    _a(C + "CaptureDevices.swift", "earshot-capture-",
       "UID prefix of the app's own private aggregate device; recognises ones left by older builds"),
    _a(C + "EarshotSettings.swift", "earshot.server-url", "preference key (DESIGN 4.5); renaming loses settings"),
    _a(C + "EarshotSettings.swift", "earshot.settings", "preference key"),
    _a(C + "EarshotSettings.swift", "earshot.meetings-folder-bookmark", "preference key"),
    _a(C + "EarshotSettings.swift", "earshot.microphone", "preference key"),
    _a(C + "EarshotSettings.swift", "earshot.context-folders", "preference key"),
    _a(C + "LibrarySearch.swift", "_generated by earshot (",
       "notes footer of the archive (written by the command-line tool) and of NotesFile; search skips it"),
    _a(C + "LinkTranscriber.swift", "earshot.link.", "notification identifier prefix"),
    _a(C + "MeetingBundle.swift", "earshotmeeting", "file extension of meeting bundles"),
    _a(C + "MeetingFolder.swift", ".earshot-ignore", "marker file name on disk"),
    _a(C + "MicrophoneChoice.swift", "earshot-automatic", "stored microphone choice value"),
    _a(C + "MultipartForm.swift", "earshot-", "multipart boundary prefix, sent to earmark, never shown"),
    _a(C + "NotesFile.swift", _FOOTER, "notes footer format the archive carries, pinned by the frozen meeting-folder fixtures"),
    _a(C + "PhoneTranscriber.swift", "earshot.transcript.", "notification identifier prefix"),
    _a(C + "RecordingDelivery.swift", ".earshot-incoming-", "folder name prefix on disk"),
    _a(C + "RecordingDelivery.swift", ".earshot-delivering", "marker file name on disk"),
    _a(C + "RecordingDelivery.swift", "..earshot-delivering.tmp-", "temporary file prefix on disk"),
    _a(C + "RecordingFinisher.swift", ".earshot-recording", "marker file name on disk"),
    _a(C + "RecordingTypes.swift", ".earshot-upload-sent.json", "file name on disk"),
    _a(C + "RecordingTypes.swift", ".earshot-links.json", "file name on disk"),
    _a(C + "RecordingTypes.swift", ".earshot-summary-warm.json", "file name on disk"),
    _a(C + "SetupLink.swift", "earshot", "URL scheme of setup links (earshot://setup)"),
    _a(C + "TranscribeAgainFiles.swift", ".earshot-transcribe-again", "marker file name on disk"),
    _a(C + "TranscribeAgainFiles.swift", ".earshot-earlier-notes", "file name on disk"),
    _a(C + "UploadTicket.swift", "earshot-upload/1 ",
       "background upload taskDescription format, read back after relaunch"),
    _a("Shared/Sources/BackgroundUploader.swift", "earshot.uploads",
       "background URLSession identifier; in-flight uploads are found by it"),
    _a("Shared/Sources/KeychainItem.swift", "earshot.earmark", "Keychain service of the stored token"),
    _a("Shared/Sources/OSLogSink.swift", "earshot", "log subsystem"),
    _a("iOS/App/Library/LibraryModel.swift", "earshot summary", "background task name, seen only in debugging tools"),
    _a("iOS/App/Links/LinkModel.swift", "earshot links", "background task name"),
    _a("iOS/App/Recording/AudioEngineInput.swift", "earshot.recording.append", "dispatch queue label"),
    _a("iOS/App/Recording/RecorderModel.swift", "earshot.debug.free-bytes", "Debug preference key"),
    _a("iOS/App/Recording/RecorderModel.swift", "earshot.debug.free-bytes-after-start", "Debug preference key"),
    _a("iOS/App/Recording/RecorderModel.swift", "earshot recover recordings", "background task name"),
    _a("iOS/App/Recording/RecorderModel.swift", "earshot finish recording", "background task name"),
    _a("iOS/App/Transcription/DebugExitSwitch.swift", "earshot.debug.exit-after-next-upload",
       "Debug preference key"),
    _a("iOS/App/Transcription/DebugExitSwitch.swift", "earshot debug exit", "background task name"),
    _a("iOS/App/Transcription/TranscriptionModel.swift", "earshot transcription", "background task name"),
    _a("iOS/Common/SharedContainer.swift", "EarshotAppGroup", "Info.plist key name"),
    _a("iOS/Common/SharedContainer.swift", "earshot.earmark", "Keychain service of the share setup item"),
    _a("macOS/App/Capture/AudioCapture.swift", "earshot.capture.writer", "dispatch queue label"),
    _a("macOS/App/Capture/DeviceIO.swift", "earshot.capture.overload", "dispatch queue label"),
    _a("macOS/App/Capture/InputLossWatch.swift", "earshot.capture.loss", "dispatch queue label"),
    _a("macOS/App/Capture/SystemAudioTap.swift", "earshot",
       "name of a private process tap; private taps are not listed anywhere"),
    _a("macOS/App/Capture/SystemAudioTap.swift", "earshot capture",
       "name of a private aggregate device; not listed in Audio MIDI Setup or other apps"),
    _a("macOS/App/Library/FolderWatcher.swift", "earshot.folder-watcher", "dispatch queue label"),
    _a("macOS/App/Transcription/MacNotifications.swift", "earshot-silent-microphone",
       "notification identifier"),
]

_PREFIX = "$(EARSHOT_BUNDLE_ID_PREFIX)"
_TYPE = _PREFIX + ".earshot.meeting-bundle"
_URL_NAME = _PREFIX + ".earshot.setup-link"
_GROUP = "group." + _PREFIX + ".earshot.ios"
_EXT = "UTExportedTypeDeclarations/0/UTTypeTagSpecification/public.filename-extension/0"

ALLOWED_PLIST: list[tuple[str, str, str, str]] = [
    ("iOS/Support/Info.plist", "EarshotAppGroup", _GROUP, "App Group identifier"),
    ("iOS/Support/Info.plist", "UTExportedTypeDeclarations/0/UTTypeIdentifier", _TYPE, "type identifier"),
    ("iOS/Support/Info.plist", _EXT, "earshotmeeting", "file extension"),
    ("iOS/Support/Info.plist", "CFBundleURLTypes/0/CFBundleURLName", _URL_NAME, "URL type identifier"),
    ("iOS/Support/Info.plist", "CFBundleURLTypes/0/CFBundleURLSchemes/0", "earshot", "URL scheme"),
    ("macOS/Support/Info.plist", "UTExportedTypeDeclarations/0/UTTypeIdentifier", _TYPE, "type identifier"),
    ("macOS/Support/Info.plist", _EXT, "earshotmeeting", "file extension"),
    ("macOS/Support/Info.plist", "CFBundleDocumentTypes/0/LSItemContentTypes/0", _TYPE, "type identifier"),
    ("macOS/Support/Info.plist", "CFBundleURLTypes/0/CFBundleURLName", _URL_NAME, "URL type identifier"),
    ("macOS/Support/Info.plist", "CFBundleURLTypes/0/CFBundleURLSchemes/0", "earshot", "URL scheme"),
    ("iOS/Support/EarshotShare-Info.plist", "EarshotAppGroup", _GROUP, "App Group identifier"),
]


def _swift_files(apps: Path) -> list[tuple[str, Path]]:
    out = []
    for rel in SWIFT_ROOTS:
        base = apps / rel
        if base.is_dir():
            for p in sorted(base.rglob("*.swift")):
                out.append((str(p.relative_to(apps)), p))
    return out


def check(root: Path, allowed_swift=ALLOWED_SWIFT, allowed_plist=ALLOWED_PLIST) -> list[str]:
    problems: list[str] = []
    apps = root / "apps"
    if not apps.is_dir():
        return ["apps: missing"]

    # 1, 2, 4. Swift literals.
    allowed = {(a.path, a.literal) for a in allowed_swift}
    seen: set[tuple[str, str]] = set()
    for rel, path in _swift_files(apps):
        literals = swift_literals(path.read_text(encoding="utf-8", errors="replace"))
        for line, text in literals:
            seen.add((rel, text))
            if OLD.search(text) and (rel, text) not in allowed:
                problems.append(f'apps/{rel}:{line}: "{text}" says earshot; use AppName.display '
                                "(or AppInfo.displayName in the apps), or add an identifier to "
                                "ALLOWED_SWIFT with a reason")
            if rel != NAME_FILE and "soundmargin" in text.lower():
                problems.append(f'apps/{rel}:{line}: "{text}" writes the app name; use '
                                "AppName.display (or AppInfo.displayName in the apps)")
    for a in allowed_swift:
        if (a.path, a.literal) not in seen:
            problems.append(f'apps/ci/app_name.py: ALLOWED_SWIFT entry {a.path} "{a.literal}" '
                            "matches nothing; remove it")
        if not a.reason.strip():
            problems.append(f'apps/ci/app_name.py: ALLOWED_SWIFT entry {a.path} "{a.literal}" '
                            "has no reason")
    name_file = apps / NAME_FILE
    if not name_file.is_file():
        problems.append(f"apps/{NAME_FILE}: missing")
    else:
        lits = swift_literals(name_file.read_text(encoding="utf-8"))
        if [t for _, t in lits] != [NAME]:
            problems.append(f'apps/{NAME_FILE}: must hold exactly one string literal, "{NAME}"')

    # 3. Plists.
    allowed_p = {(p, k, v) for p, k, v, _ in allowed_plist}
    seen_p: set[tuple[str, str, str]] = set()
    for rel in PLISTS:
        path = apps / rel
        if not path.is_file():
            problems.append(f"apps/{rel}: missing")
            continue
        try:
            with path.open("rb") as f:
                data = plistlib.load(f)
        except Exception as e:  # plistlib raises several types
            problems.append(f"apps/{rel}: not a readable plist ({e.__class__.__name__})")
            continue
        for key, value in plist_strings(data):
            seen_p.add((rel, key, value))
            if OLD.search(value) and (rel, key, value) not in allowed_p:
                problems.append(f'apps/{rel}: {key} "{value}" says earshot; use {NAME}, or add an '
                                "identifier to ALLOWED_PLIST with a reason")
    for p, k, v, reason in allowed_plist:
        if (p, k, v) not in seen_p:
            problems.append(f'apps/ci/app_name.py: ALLOWED_PLIST entry {p} {k} "{v}" '
                            "matches nothing; remove it")
        if not reason.strip():
            problems.append(f'apps/ci/app_name.py: ALLOWED_PLIST entry {p} {k} has no reason')

    # 5. Text resources.
    for rel in dict.fromkeys(SWIFT_ROOTS + ["iOS", "macOS"]):
        base = apps / rel
        if base.is_dir():
            for p in sorted(base.rglob("*")):
                if p.is_file() and p.name.endswith(RESOURCE_SUFFIXES):
                    problems.append(f"apps/{p.relative_to(apps)}: text resources are not scanned; "
                                    "write the text in Swift")

    # 6. Product paths.
    script = apps / CHECK_APPLE
    text = script.read_text(encoding="utf-8") if script.is_file() else ""
    for needed in ('Build/Products/Release/SoundMargin.app"',
                   'Build/Products/Debug/SoundMargin.app/Contents/MacOS"'):
        if needed not in text:
            problems.append(f"apps/{CHECK_APPLE}: must contain {needed}")
    if "EarshotMac.app" in text:
        problems.append(f"apps/{CHECK_APPLE}: still names EarshotMac.app")

    # 7. Docs.
    for rel in DOCS:
        path = apps / rel
        if path.is_file():
            body = path.read_text(encoding="utf-8")
            for pattern in OLD_DOC_PATTERNS:
                if pattern in body:
                    problems.append(f"apps/{rel}: still contains {pattern}")
    return problems


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--root", type=Path, default=ROOT)
    try:
        args = ap.parse_args(argv)
    except SystemExit as e:
        return 2 if e.code else 0
    if not args.check:
        print("usage: app_name.py --check [--root DIR]", file=sys.stderr)
        return 2
    problems = check(args.root)
    for p in problems:
        print(p, file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
