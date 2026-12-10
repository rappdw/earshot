"""Check the Xcode project configuration, and helpers for check-apple.sh.

Run as `python3 -I apps/ci/apple_config.py` with one of:
  --check [--root DIR]                     scan the tracked configuration
  --check-manifest FILE --platform P       check a privacy manifest (iOS, iOSShare, macOS)
  --check-activation-rule FILE             check a share extension Info.plist's rule
  --signed-entitlements FILE --source FILE [--bundle-id ID]
                                           compare signed entitlements to the file
  --strip-keychain-group FILE --out FILE   write FILE without keychain-access-groups
  --pick-simulator                         simctl JSON on stdin, prints a UDID
  --debug-marker DIR --expect present|absent
                                           scan a built Mac app's binaries for the
                                           Capture Spike type name
Exit 0 when fine, 1 with one line per problem on stderr, 2 on bad usage.

--check fails on any iCloud, ubiquity or CloudKit key or API, an entitlement
outside the per-app allowlist, a Mac app without the sandbox, a wrong privacy
manifest, a bundle id or team hard-coded in project.yml, generated paths
that git does not ignore, a direct logging call (print, NSLog, os_log, Logger,
OSLog) outside Shared/Sources/OSLogSink.swift (logging goes through
AppLogger), and a synchronizable Keychain item (the Keychain item must stay
on this device). The word scan is blunt on purpose: a comment that
names those services fails too. It also fails when a Capture Spike name, the
"Debug" menu or the "capture-spike" window id appears in macOS/App or
Shared/Sources outside `#if DEBUG`, so Release builds hold no developer-only UI.
--check also requires the Mac entitlements to hold keychain-access-groups with
exactly the app's own group, $(AppIdentifierPrefix) followed by EarshotMac's
bundle id from project.yml. The iPhone app and its share extension each hold
exactly two entitlements and no other: keychain-access-groups with the iPhone
app's own group ($(AppIdentifierPrefix) followed by EarshotiOS's bundle id) and
com.apple.security.application-groups with "group." followed by that bundle id
(step 24v).
--check and --check-activation-rule pin the share extension's activation rule
exactly (step 24y): one predicate string, never TRUEPREDICATE, the only key of
NSExtensionAttributes. The second mode reads the built extension's Info.plist,
so a change Xcode makes to the string fails the build check.
--strip-keychain-group refuses a source without the sandbox and an --out inside
the repository; check-apple.sh signs its ad-hoc Release Mac build from that
copy, because Xcode 27 will not sign keychain-access-groups without a
provisioning profile.
"""
import argparse
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

FORBIDDEN_CONFIG_WORDS = re.compile(r"(?i)icloud|ubiquit|cloudkit")
FORBIDDEN_SWIFT = re.compile(
    r"\bimport\s+CloudKit\b|\bCK(Container|Database|Record)\b|NSUbiquitous"
    r"|ubiquityIdentityToken|forUbiquityContainerIdentifier"
    r"|kSecAttrSynchronizableAny"
    r"|kSecAttrSynchronizable(?:\s+as\s+String)?\s*(?:\]\s*=|:)\s*(?:true|kCFBooleanTrue)\b")
FORBIDDEN_LOGGING = re.compile(r"\b(print|debugPrint|NSLog|os_log|Logger|OSLog)\s*\(")
LOGGING_EXEMPT = frozenset({"apps/Shared/Sources/OSLogSink.swift"})   # repo-relative
FORBIDDEN_SETTINGS = re.compile(
    r"\b(ENABLE_APP_SANDBOX|ENABLE_OUTGOING_NETWORK_CONNECTIONS"
    r"|ENABLE_INCOMING_NETWORK_CONNECTIONS|ENABLE_USER_SELECTED_FILES"
    r"|ENABLE_RESOURCE_ACCESS_\w+|ENABLE_FILE_ACCESS_\w+|SystemCapabilities)\b"
    r"|^\s*(entitlements|capabilities|info)\s*:", re.M)
ALLOWED_ENTITLEMENTS = {
    # The iPhone's two groups are checked by value, below; nothing else is allowed.
    "iOS": frozenset(),
    "iOSShare": frozenset(),
    "macOS": frozenset({
        "com.apple.security.app-sandbox",
        "com.apple.security.network.client",
        "com.apple.security.device.audio-input",
        "com.apple.security.device.microphone",
        "com.apple.security.files.user-selected.read-write",
    }),
}
SHARE_INFO_PLIST = "iOS/Support/EarshotShare-Info.plist"   # relative to apps/
# The share extension's activation rule (step 24y, DESIGN 4.18): exactly one attachment of all
# the extension items is a web link (registers public.url and nothing conforming to public.file-url).
_SHARE_WEB_LINK = ('(ANY $attachment.registeredTypeIdentifiers UTI-CONFORMS-TO "public.url") '
                   'AND NOT (ANY $attachment.registeredTypeIdentifiers UTI-CONFORMS-TO "public.file-url")')
SHARE_ACTIVATION_RULE = (
    'SUBQUERY(extensionItems, $extensionItem, SUBQUERY($extensionItem.attachments, $attachment, '
    + _SHARE_WEB_LINK + ').@count == 1).@count == 1 AND '
    'SUBQUERY(extensionItems, $extensionItem, SUBQUERY($extensionItem.attachments, $attachment, '
    + _SHARE_WEB_LINK + ').@count != 0).@count == 1')
ENTITLEMENT_FILES = {"iOS": "iOS/Support/EarshotiOS.entitlements",
                     "iOSShare": "iOS/Support/EarshotShare.entitlements",
                     "macOS": "macOS/Support/EarshotMac.entitlements"}   # relative to apps/
MANIFESTS = {"iOS": "iOS/App/PrivacyInfo.xcprivacy",
             "iOSShare": "iOS/Share/PrivacyInfo.xcprivacy",
             "macOS": "macOS/App/PrivacyInfo.xcprivacy"}
MANIFEST_REASONS = {"iOS": {"C617.1"}, "iOSShare": {"C617.1"}, "macOS": {"C617.1", "3B52.1"}}
IOS_PLATFORMS = ("iOS", "iOSShare")
IGNORED_PATHS = ["apps/local.xcconfig", "apps/Earshot.xcodeproj/project.pbxproj",
                 "apps/.tools/xcodegen", "apps/DerivedData/x"]
SIGNED_EXTRA_ALLOWED = frozenset({"com.apple.security.get-task-allow"})

DEBUG_ONLY_SYMBOLS = re.compile(
    r"\b(CaptureSpikeView|CaptureSpikeModel|CaptureSpikeScene|TestTonePlayer"
    r"|OpenCaptureSpikeButton)\b|CommandMenu\(\s*\"Debug\"|\"capture-spike\"")
DEBUG_ONLY_DIRS = ("macOS/App", "Shared/Sources")     # relative to apps/
DEBUG_ANCHOR = "macOS/App/EarshotMacApp.swift"         # relative to apps/
DEBUG_BINARY_MARKER = b"CaptureSpikeView"

SANDBOX = "com.apple.security.app-sandbox"
KEYCHAIN_GROUPS = "keychain-access-groups"
APP_GROUPS = "com.apple.security.application-groups"
APP_ID_PREFIX = "$(AppIdentifierPrefix)"
MAC_TARGET = "EarshotMac"
IOS_TARGET = "EarshotiOS"
SIGNED_TEAM_PREFIX = re.compile(r"^(?:[A-Z0-9]{10}\.)?$")   # "" or "ABCDE12345."
SIGNED_APP_ID = "com.apple.application-identifier"
SIGNED_TEAM_ID = "com.apple.developer.team-identifier"
FILE_TIMESTAMP = "NSPrivacyAccessedAPICategoryFileTimestamp"
APP_DIRS = ("iOS", "macOS", "Shared")
CONFIG_SUFFIXES = {".entitlements", ".plist", ".xcprivacy", ".xcconfig", ".yml", ".yaml"}
SIM_RUNTIME = re.compile(r"^com\.apple\.CoreSimulator\.SimRuntime\.iOS-(\d+)-(\d+)(?:-(\d+))?$")


def _files(base: Path, suffixes=None, name=None):
    if not base.is_dir():
        return []
    out = []
    for p in sorted(base.rglob("*")):
        if not p.is_file():
            continue
        if suffixes is not None and p.suffix not in suffixes:
            continue
        if name is not None and p.name != name:
            continue
        out.append(p)
    return out


def _read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def _rel(root: Path, path: Path) -> str:
    try:
        return str(path.relative_to(root))
    except ValueError:
        return str(path)


def _scan(root, path, regex, label, problems):
    for n, line in enumerate(_read(path).splitlines(), 1):
        if regex.search(line):
            problems.append(f"{_rel(root, path)}:{n}: {label}: {line.strip()}")


def _load_plist(path: Path, root: Path, problems):
    try:
        with path.open("rb") as f:
            data = plistlib.load(f)
    except Exception as e:  # plistlib raises several types
        problems.append(f"{_rel(root, path)}: not a readable plist ({e.__class__.__name__})")
        return None
    if not isinstance(data, dict):
        problems.append(f"{_rel(root, path)}: top level is not a dict")
        return None
    return data


def check_manifest(data: dict, platform: str) -> list[str]:
    problems = []
    if data.get("NSPrivacyTracking") is not False:
        problems.append("NSPrivacyTracking must be present and false")
    for key in ("NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes"):
        if data.get(key) != [] or not isinstance(data.get(key), list):
            problems.append(f"{key} must be present and an empty array")
    types = data.get("NSPrivacyAccessedAPITypes")
    if not isinstance(types, list):
        problems.append("NSPrivacyAccessedAPITypes must be an array")
        return problems
    stamps = []
    for entry in types:
        if not isinstance(entry, dict):
            problems.append("NSPrivacyAccessedAPITypes entry is not a dict")
            continue
        category = entry.get("NSPrivacyAccessedAPIType")
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons")
        if not isinstance(category, str):
            problems.append("NSPrivacyAccessedAPIType must be a string")
            continue
        if (not isinstance(reasons, list) or not reasons
                or not all(isinstance(r, str) for r in reasons)):
            problems.append(f"{category}: NSPrivacyAccessedAPITypeReasons must be a non-empty list of strings")
            continue
        if category == FILE_TIMESTAMP:
            stamps.append(set(reasons))
    if len(stamps) != 1:
        problems.append(f"exactly one {FILE_TIMESTAMP} entry is required, found {len(stamps)}")
    elif stamps[0] != MANIFEST_REASONS[platform]:
        problems.append(
            f"{FILE_TIMESTAMP} reasons are {sorted(stamps[0])}, expected {sorted(MANIFEST_REASONS[platform])}")
    return problems


def activation_rule_problems(info: dict) -> list[str]:
    """Problems with a share extension Info.plist's activation rule (step 24y)."""
    extension = info.get("NSExtension")
    if not isinstance(extension, dict):
        return ["no NSExtension dictionary"]
    attributes = extension.get("NSExtensionAttributes")
    if not isinstance(attributes, dict):
        return ["no NSExtensionAttributes dictionary"]
    problems = []
    if set(attributes) != {"NSExtensionActivationRule"}:
        problems.append("NSExtensionAttributes must hold only NSExtensionActivationRule")
    rule = attributes.get("NSExtensionActivationRule")
    if not isinstance(rule, str):
        problems.append("NSExtensionActivationRule is not a predicate string")
        return problems
    if "TRUEPREDICATE" in rule:
        problems.append("NSExtensionActivationRule holds TRUEPREDICATE")
    if rule != SHARE_ACTIVATION_RULE:
        problems.append("NSExtensionActivationRule is not the committed rule "
                        "(see apple_config.SHARE_ACTIVATION_RULE)")
    return problems


def target_bundle_id(project_yml: str, target: str) -> str | None:
    """PRODUCT_BUNDLE_IDENTIFIER inside the `  <target>:` block of project.yml
    (2-space indent; the block ends at the next non-blank line indented 2 or
    less). None when the block or the key is missing."""
    inside = False
    for line in project_yml.splitlines():
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip(" "))
        if not inside:
            if indent == 2 and line.strip() == f"{target}:":
                inside = True
            continue
        if indent <= 2:
            return None
        m = re.match(r"^\s*PRODUCT_BUNDLE_IDENTIFIER:\s*(\S+)\s*$", line)
        if m:
            return m.group(1)
    return None


def mac_keychain_group(project_yml: str) -> str | None:
    """APP_ID_PREFIX + target_bundle_id(project_yml, MAC_TARGET), or None."""
    bundle_id = target_bundle_id(project_yml, MAC_TARGET)
    return None if bundle_id is None else APP_ID_PREFIX + bundle_id


def ios_groups(project_yml: str) -> tuple[str, str] | None:
    """(keychain group, app group) of the iPhone app: APP_ID_PREFIX + the bundle id
    of IOS_TARGET, and "group." + the bundle id. None when the bundle id is missing."""
    bundle_id = target_bundle_id(project_yml, IOS_TARGET)
    return None if bundle_id is None else (APP_ID_PREFIX + bundle_id, "group." + bundle_id)


def without_keychain_group(source: dict) -> tuple[dict, list[str]]:
    """A new dict holding every key of `source` except KEYCHAIN_GROUPS, with the
    same values, and the problems that forbid using it: one problem when
    source[SANDBOX] is not True. `source` is not modified."""
    problems = []
    if source.get(SANDBOX) is not True:
        problems.append(f"entitlements do not set {SANDBOX} to true; "
                        "refusing to write a check copy")
    return {k: v for k, v in source.items() if k != KEYCHAIN_GROUPS}, problems


def compare_signed(signed: dict, source: dict, bundle_id: str | None = None) -> list[str]:
    problems = []
    special = {KEYCHAIN_GROUPS, SIGNED_APP_ID, SIGNED_TEAM_ID}
    trimmed = {k: v for k, v in signed.items() if k not in SIGNED_EXTRA_ALLOWED}
    for key in sorted(source):
        if key in special:
            continue
        if key not in trimmed:
            problems.append(f"signed entitlements lack {key}")
        elif trimmed[key] != source[key]:
            problems.append(f"signed entitlement {key} is {trimmed[key]!r}, file has {source[key]!r}")
    for key in sorted(trimmed):
        if key not in source and key not in special:
            problems.append(f"signed entitlements have extra key {key}")

    team_prefix = ""
    if KEYCHAIN_GROUPS in source:
        src = source[KEYCHAIN_GROUPS]
        if bundle_id is None:
            problems.append(f"{KEYCHAIN_GROUPS} needs --bundle-id to be checked")
        elif not bundle_id.strip():
            problems.append(f"{KEYCHAIN_GROUPS} needs a non-empty bundle id to be checked")
        elif (not isinstance(src, list) or len(src) != 1 or not isinstance(src[0], str)
              or not src[0].startswith(APP_ID_PREFIX)):
            problems.append(f"source {KEYCHAIN_GROUPS} is not one {APP_ID_PREFIX} group")
        elif KEYCHAIN_GROUPS not in signed:
            problems.append(f"signed entitlements lack {KEYCHAIN_GROUPS}")
        else:
            got = signed[KEYCHAIN_GROUPS]
            ok = (isinstance(got, list) and len(got) == 1 and isinstance(got[0], str)
                  and got[0].endswith(bundle_id)
                  and SIGNED_TEAM_PREFIX.match(got[0][:-len(bundle_id)]) is not None)
            if ok:
                team_prefix = got[0][:-len(bundle_id)]
            else:
                problems.append(f"signed {KEYCHAIN_GROUPS} is {got!r}, expected [<team>.]{bundle_id}")
    elif KEYCHAIN_GROUPS in signed:
        problems.append(f"signed entitlements have extra key {KEYCHAIN_GROUPS}")

    group = signed[KEYCHAIN_GROUPS][0] if team_prefix else None
    for key, want in ((SIGNED_APP_ID, group),
                      (SIGNED_TEAM_ID, team_prefix[:-1] if team_prefix else None)):
        if key not in signed:
            continue
        if want is None:
            problems.append(f"signed entitlements have extra key {key}")
        elif signed[key] != want:
            problems.append(f"signed entitlement {key} is {signed[key]!r}, expected {want}")
    if signed.get(SANDBOX) is not True:
        problems.append(f"signed entitlements do not set {SANDBOX} to true (app is not sandboxed)")
    return problems


def pick_simulator(simctl: dict) -> str:
    best = None
    for runtime, devices in (simctl.get("devices") or {}).items():
        m = SIM_RUNTIME.match(runtime)
        if not m:
            continue
        version = (int(m.group(1)), int(m.group(2)), int(m.group(3) or 0))
        if version[0] < 26:
            continue
        phones = sorted(
            (d for d in devices
             if d.get("isAvailable") is True and str(d.get("name", "")).startswith("iPhone")),
            key=lambda d: d["name"])
        if phones and (best is None or version > best[0]):
            best = (version, phones[0]["udid"])
    if best is None:
        raise ValueError("no available iPhone simulator with iOS 26 or later")
    return best[1]


def _debug_condition(condition: str) -> bool:
    """True when `#if condition` holds only in Debug builds."""
    if "||" in condition:
        return False
    return any(term.strip() == "DEBUG" for term in condition.split("&&"))


def check_debug_only(root: Path) -> list[str]:
    problems: list[str] = []
    apps = root / "apps"
    matched = False
    for d in DEBUG_ONLY_DIRS:
        for path in _files(apps / d, {".swift"}):
            stack: list[bool] = []   # True for a Debug-only frame
            for n, line in enumerate(_read(path).splitlines(), 1):
                text = line.strip()
                if text.startswith("#if "):
                    stack.append(_debug_condition(text[4:].split("//")[0]))
                elif text.startswith("#elseif") or text.startswith("#else"):
                    if stack:
                        stack[-1] = False
                elif text.startswith("#endif"):
                    if stack:
                        stack.pop()
                if DEBUG_ONLY_SYMBOLS.search(line):
                    matched = True
                    if not any(stack):
                        problems.append(f"{_rel(root, path)}:{n}: "
                                        f"debug-only symbol outside #if DEBUG: {text}")
    if (apps / DEBUG_ANCHOR).is_file() and not matched:
        problems.append("apps/macOS/App: no debug-only symbol found; update DEBUG_ONLY_SYMBOLS")
    return problems


def debug_marker_problems(directory: Path, expect: str) -> list[str]:
    files = [p for p in sorted(directory.rglob("*")) if p.is_file()] if directory.is_dir() else []
    if not files:
        return [f"{directory}: missing or holds no files"]
    found = any(DEBUG_BINARY_MARKER in p.read_bytes() for p in files)
    name = DEBUG_BINARY_MARKER.decode()
    if expect == "present" and not found:
        return [f"{directory}: {name} not found (expected in a Debug build)"]
    if expect == "absent" and found:
        return [f"{directory}: {name} found (Release builds must not contain the Capture Spike)"]
    return []


def check_tree(root: Path, use_git: bool = True) -> list[str]:
    problems: list[str] = []
    apps = root / "apps"
    top_configs = [apps / "project.yml", apps / "local.xcconfig.example"]
    top_configs += sorted(apps.glob("*.xcconfig"))
    top_configs = [p for p in top_configs if p.is_file()]
    app_configs = []
    for d in APP_DIRS:
        app_configs += _files(apps / d, CONFIG_SUFFIXES)

    # 1. forbidden words
    for p in top_configs + app_configs:
        _scan(root, p, FORBIDDEN_CONFIG_WORDS, "forbidden service name", problems)
    # 2. forbidden Swift APIs
    swift = []
    for d in APP_DIRS:
        swift += _files(apps / d, {".swift"})
    swift += _files(apps / "EarshotCore" / "Sources", {".swift"})
    for p in swift:
        _scan(root, p, FORBIDDEN_SWIFT, "forbidden API", problems)
        if _rel(root, p) not in LOGGING_EXEMPT:
            _scan(root, p, FORBIDDEN_LOGGING, "direct logging (use AppLogger)", problems)
    # 3. forbidden settings
    for p in top_configs:
        _scan(root, p, FORBIDDEN_SETTINGS, "entitlement-generating setting or key", problems)

    # 4. entitlements
    found = set()
    for d in APP_DIRS:
        found |= {_rel(apps, p) for p in _files(apps / d, {".entitlements"})}
    expected = set(ENTITLEMENT_FILES.values())
    for extra in sorted(found - expected):
        problems.append(f"apps/{extra}: unexpected entitlements file")
    project_yml = _read(apps / "project.yml") if (apps / "project.yml").is_file() else ""
    if not project_yml:
        problems.append("apps/project.yml: missing")
    ios = ios_groups(project_yml)
    if ios is None:
        problems.append(f"apps/project.yml: cannot find {IOS_TARGET}'s PRODUCT_BUNDLE_IDENTIFIER")
    for platform, rel in ENTITLEMENT_FILES.items():
        path = apps / rel
        if not path.is_file():
            problems.append(f"apps/{rel}: missing")
            continue
        data = _load_plist(path, root, problems)
        if data is not None:
            for key, value in data.items():
                if key == KEYCHAIN_GROUPS and platform == "macOS":
                    want = mac_keychain_group(project_yml)
                    if want is None:
                        problems.append("apps/project.yml: cannot find EarshotMac's PRODUCT_BUNDLE_IDENTIFIER")
                    elif not (isinstance(value, list) and len(value) == 1
                              and isinstance(value[0], str) and value[0] == want):
                        problems.append(f"apps/{rel}: {KEYCHAIN_GROUPS} must be exactly "
                                        f"['{want}'] (the app's own group)")
                elif platform in IOS_PLATFORMS and key in (KEYCHAIN_GROUPS, APP_GROUPS):
                    if ios is None:
                        continue
                    want = ios[0] if key == KEYCHAIN_GROUPS else ios[1]
                    if not (isinstance(value, list) and len(value) == 1
                            and isinstance(value[0], str) and value[0] == want):
                        problems.append(f"apps/{rel}: {key} must be exactly "
                                        f"['{want}'] (the iPhone app's group)")
                elif key not in ALLOWED_ENTITLEMENTS[platform]:
                    problems.append(f"apps/{rel}: entitlement {key} is not allowed for {platform}")
                elif value is not True:
                    problems.append(f"apps/{rel}: entitlement {key} must be true")
            if platform == "macOS" and KEYCHAIN_GROUPS not in data:
                problems.append(f"apps/{rel}: {KEYCHAIN_GROUPS} is missing (the Mac app needs its own "
                                "group so Xcode embeds a provisioning profile)")
            if platform in IOS_PLATFORMS:
                for key in (KEYCHAIN_GROUPS, APP_GROUPS):
                    if key not in data:
                        problems.append(f"apps/{rel}: {key} is missing (the iPhone app and its "
                                        "share extension each need the iPhone app's group)")
            if platform == "macOS" and data.get(SANDBOX) is not True:
                problems.append(f"apps/{rel}: {SANDBOX} must be true (the Mac app must be sandboxed)")
        if not re.search(r"^\s*CODE_SIGN_ENTITLEMENTS:\s*" + re.escape(rel) + r"\s*$", project_yml, re.M):
            problems.append(f"apps/project.yml: CODE_SIGN_ENTITLEMENTS does not point at {rel}")

    # 5. privacy manifests
    found = set()
    for d in APP_DIRS:
        found |= {_rel(apps, p) for p in _files(apps / d, name="PrivacyInfo.xcprivacy")}
    for extra in sorted(found - set(MANIFESTS.values())):
        problems.append(f"apps/{extra}: unexpected privacy manifest")
    for platform, rel in MANIFESTS.items():
        path = apps / rel
        if not path.is_file():
            problems.append(f"apps/{rel}: missing privacy manifest")
            continue
        data = _load_plist(path, root, problems)
        if data is not None:
            problems += [f"apps/{rel}: {m}" for m in check_manifest(data, platform)]

    # 5b. the share extension's activation rule
    share_path = apps / SHARE_INFO_PLIST
    if not share_path.is_file():
        problems.append(f"apps/{SHARE_INFO_PLIST}: missing")
    else:
        data = _load_plist(share_path, root, problems)
        if data is not None:
            problems += [f"apps/{SHARE_INFO_PLIST}: {m}" for m in activation_rule_problems(data)]

    # 6. local config
    xc = apps / "Earshot.xcconfig"
    if not xc.is_file():
        problems.append("apps/Earshot.xcconfig: missing")
    else:
        lines = [l.strip() for l in _read(xc).splitlines()
                 if l.strip() and not l.strip().startswith("//")]
        if not lines or lines[-1] != '#include? "local.xcconfig"':
            problems.append('apps/Earshot.xcconfig: last line must be #include? "local.xcconfig"')
        else:
            before = "\n".join(lines[:-1])
            for key in ("EARSHOT_BUNDLE_ID_PREFIX", "DEVELOPMENT_TEAM"):
                if not re.search(r"^" + key + r"\s*=", before, re.M):
                    problems.append(f"apps/Earshot.xcconfig: {key} must be set before the include")
    ex = apps / "local.xcconfig.example"
    if not ex.is_file():
        problems.append("apps/local.xcconfig.example: missing")
    else:
        text = _read(ex)
        for key in ("EARSHOT_BUNDLE_ID_PREFIX", "DEVELOPMENT_TEAM"):
            if not re.search(r"^" + key + r"\s*=", text, re.M):
                problems.append(f"apps/local.xcconfig.example: {key} is not assigned")
    for n, line in enumerate(project_yml.splitlines(), 1):
        if "DEVELOPMENT_TEAM" in line or "bundleIdPrefix" in line:
            problems.append(f"apps/project.yml:{n}: team and bundle prefix belong in the xcconfig files")
        m = re.match(r"^\s*PRODUCT_BUNDLE_IDENTIFIER:\s*(\S+)", line)
        if m and not m.group(1).startswith("$(EARSHOT_BUNDLE_ID_PREFIX)."):
            problems.append(f"apps/project.yml:{n}: bundle id must start with $(EARSHOT_BUNDLE_ID_PREFIX).")

    # 7. developer-only UI only under #if DEBUG
    problems += check_debug_only(root)

    # 8. ignored paths
    if use_git and (root / ".git").exists():
        for path in IGNORED_PATHS:
            try:
                r = subprocess.run(["git", "-C", str(root), "check-ignore", "-q", path],
                                   capture_output=True)
            except FileNotFoundError:
                problems.append("git not found, cannot check ignored paths")
                break
            if r.returncode != 0:
                problems.append(f"{path}: git does not ignore it")
    return problems


def _report(problems) -> int:
    for p in problems:
        print(p, file=sys.stderr)
    return 1 if problems else 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--root", type=Path, default=ROOT)
    ap.add_argument("--check-manifest", metavar="FILE", type=Path)
    ap.add_argument("--check-activation-rule", metavar="FILE", type=Path)
    ap.add_argument("--platform", choices=["iOS", "iOSShare", "macOS"])
    ap.add_argument("--signed-entitlements", metavar="FILE", type=Path)
    ap.add_argument("--strip-keychain-group", metavar="FILE", type=Path)
    ap.add_argument("--out", metavar="FILE", type=Path)
    ap.add_argument("--source", type=Path)
    ap.add_argument("--bundle-id", metavar="ID")
    ap.add_argument("--pick-simulator", action="store_true")
    ap.add_argument("--debug-marker", metavar="DIR", type=Path)
    ap.add_argument("--expect", choices=["present", "absent"])
    try:
        args = ap.parse_args(argv)
    except SystemExit as e:
        return 2 if e.code else 0
    modes = [args.check, args.check_manifest is not None,
             args.signed_entitlements is not None,
             args.strip_keychain_group is not None, args.pick_simulator,
             args.debug_marker is not None, args.check_activation_rule is not None]
    if sum(modes) != 1:
        print("usage: give exactly one of --check, --check-manifest, --signed-entitlements, "
              "--strip-keychain-group, --pick-simulator, --debug-marker, --check-activation-rule",
              file=sys.stderr)
        return 2
    if args.bundle_id is not None and not args.bundle_id.strip():
        print("--bundle-id must not be empty", file=sys.stderr)
        return 2
    if args.bundle_id is not None and args.signed_entitlements is None:
        print("--bundle-id is used only with --signed-entitlements", file=sys.stderr)
        return 2
    if args.out is not None and args.strip_keychain_group is None:
        print("--out is used only with --strip-keychain-group", file=sys.stderr)
        return 2
    if args.check:
        return _report(check_tree(args.root))
    if args.check_manifest is not None:
        if args.platform is None:
            print("--check-manifest needs --platform", file=sys.stderr)
            return 2
        problems: list[str] = []
        data = _load_plist(args.check_manifest, args.check_manifest.parent, problems)
        if data is not None:
            problems += check_manifest(data, args.platform)
        return _report(problems)
    if args.check_activation_rule is not None:
        problems = []
        data = _load_plist(args.check_activation_rule, args.check_activation_rule.parent, problems)
        if data is not None:
            problems += [f"{args.check_activation_rule}: {m}" for m in activation_rule_problems(data)]
        return _report(problems)
    if args.debug_marker is not None:
        if args.expect is None:
            print("--debug-marker needs --expect", file=sys.stderr)
            return 2
        return _report(debug_marker_problems(args.debug_marker, args.expect))
    if args.strip_keychain_group is not None:
        if args.out is None:
            print("--strip-keychain-group needs --out", file=sys.stderr)
            return 2
        out = args.out.resolve()
        if out == ROOT or ROOT in out.parents:
            print("--out must be outside the repository", file=sys.stderr)
            return 2
        problems = []
        source = _load_plist(args.strip_keychain_group, Path("."), problems)
        if source is not None:
            copy, more = without_keychain_group(source)
            problems += more
            if not problems:
                with out.open("wb") as f:
                    plistlib.dump(copy, f)
        return _report(problems)
    if args.signed_entitlements is not None:
        if args.source is None:
            print("--signed-entitlements needs --source", file=sys.stderr)
            return 2
        problems = []
        signed = _load_plist(args.signed_entitlements, Path("."), problems)
        source = _load_plist(args.source, Path("."), problems)
        if signed is not None and source is not None:
            problems += compare_signed(signed, source, args.bundle_id)
        return _report(problems)
    try:
        print(pick_simulator(json.load(sys.stdin)))
    except (ValueError, json.JSONDecodeError) as e:
        print(f"pick-simulator: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
