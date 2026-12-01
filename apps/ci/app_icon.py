"""Draw, write and check earshot's app icons.

Run as `python3 -I apps/ci/app_icon.py` with exactly one of:
  --write [--root DIR]                    write both catalogs (PNGs and Contents.json)
  --check [--root DIR]                    check both catalogs and project.yml
  --check-bundle APP --platform P         check a built .app (P: iOS or macOS)
Exit 0 when fine, 1 with one line per problem on stderr, 2 on bad usage.

The icon is a light dot and three concentric arcs opening to the right on a
dark blue-green square. It is drawn with the standard library only, from a
signed-distance formula that uses nothing but + - * / and math.sqrt, so the
pixels are identical on every platform. PNG files are compared by their
decoded pixels, because deflate output varies between zlib builds.
"""
import argparse
import functools
import json
import math
import plistlib
import re
import struct
import sys
import zlib
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

CATALOGS = {"iOS": "iOS/App/Assets.xcassets",
            "macOS": "macOS/App/Assets.xcassets"}   # relative to apps/
ICON_SET = "AppIcon.appiconset"
ICON_NAME = "AppIcon"

BG = (0x1E, 0x5B, 0x6E)
FG = (0xF4, 0xF1, 0xE8)
CX, CY = 0.32, 0.5
DOT_RADIUS = 0.08
ARC_RADII = (0.20, 0.30, 0.40)
STROKE = 0.06
_SQRT61 = math.sqrt(61.0)

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
ICON_NAME_RE = re.compile(r"^\s*ASSETCATALOG_COMPILER_APPICON_NAME:\s*AppIcon\s*$", re.M)

_MAC_SIZES = ((16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2),
              (256, 1), (256, 2), (512, 1), (512, 2))


@dataclass(frozen=True)
class IconFile:
    filename: str
    pixels: int          # width == height
    entry: dict          # the Contents.json image entry, filename included


def icon_files(platform: str) -> list[IconFile]:
    if platform == "iOS":
        entry = {"filename": "AppIcon-1024.png", "idiom": "universal",
                 "platform": "ios", "size": "1024x1024"}
        return [IconFile("AppIcon-1024.png", 1024, entry)]
    if platform == "macOS":
        out = []
        for points, scale in _MAC_SIZES:
            suffix = "" if scale == 1 else f"@{scale}x"
            name = f"icon_{points}x{points}{suffix}.png"
            entry = {"filename": name, "idiom": "mac", "scale": f"{scale}x",
                     "size": f"{points}x{points}"}
            out.append(IconFile(name, points * scale, entry))
        return out
    raise ValueError(f"unknown platform {platform}")


def _distance(x: float, y: float) -> float:
    """Signed distance from the point to the nearest shape (negative inside)."""
    dx = x - CX
    dy = y - CY
    r = math.sqrt(dx * dx + dy * dy)
    best = r - DOT_RADIUS
    in_wedge = dx > 0 and 25 * dy * dy <= 36 * dx * dx
    ady = abs(dy)
    half = STROKE / 2
    for radius in ARC_RADII:
        if in_wedge:
            d = abs(r - radius) - half
        else:
            ccx = radius * 5 / _SQRT61
            ccy = radius * 6 / _SQRT61
            ex = dx - ccx
            ey = ady - ccy
            d = math.sqrt(ex * ex + ey * ey) - half
        if d < best:
            best = d
    return best


def _channel(lo: int, hi: int, a: float) -> int:
    return int(lo + (hi - lo) * a + 0.5)


@functools.lru_cache(maxsize=None)
def render(pixels: int) -> bytes:
    """PNG scanlines for an n x n RGB image: per row a 0 filter byte, then 3n bytes."""
    n = pixels
    bg = bytes(BG)
    rows = bytearray()
    for j in range(n):
        y = (j + 0.5) / n
        rows.append(0)
        for i in range(n):
            x = (i + 0.5) / n
            a = 0.5 - _distance(x, y) * n
            if a <= 0.0:
                rows += bg
            else:
                if a > 1.0:
                    a = 1.0
                rows.append(_channel(BG[0], FG[0], a))
                rows.append(_channel(BG[1], FG[1], a))
                rows.append(_channel(BG[2], FG[2], a))
    return bytes(rows)


def _chunk(kind: bytes, data: bytes) -> bytes:
    return (struct.pack(">I", len(data)) + kind + data
            + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))


def encode_png(pixels: int, raw: bytes) -> bytes:
    ihdr = struct.pack(">IIBBBBB", pixels, pixels, 8, 2, 0, 0, 0)
    return (PNG_SIGNATURE + _chunk(b"IHDR", ihdr) + _chunk(b"sRGB", b"\x00")
            + _chunk(b"IDAT", zlib.compress(raw, 9)) + _chunk(b"IEND", b""))


def decode_png(data: bytes) -> tuple[dict, bytes]:
    """(IHDR fields, decompressed IDAT data). ValueError on any damage."""
    if data[:8] != PNG_SIGNATURE:
        raise ValueError("bad PNG signature")
    pos = 8
    kinds = []
    ihdr = None
    idat = []
    while pos < len(data):
        if pos + 8 > len(data):
            raise ValueError("truncated chunk header")
        length, = struct.unpack(">I", data[pos:pos + 4])
        kind = data[pos + 4:pos + 8]
        end = pos + 8 + length
        if end + 4 > len(data):
            raise ValueError("truncated chunk")
        body = data[pos + 8:end]
        crc, = struct.unpack(">I", data[end:end + 4])
        if crc != zlib.crc32(kind + body) & 0xFFFFFFFF:
            raise ValueError(f"bad CRC in {kind.decode('latin-1')}")
        kinds.append(kind)
        if kind == b"IHDR":
            if len(body) != 13:
                raise ValueError("bad IHDR")
            w, h, depth, color, comp, filt, interlace = struct.unpack(">IIBBBBB", body)
            ihdr = {"width": w, "height": h, "bit_depth": depth, "color_type": color,
                    "compression": comp, "filter": filt, "interlace": interlace}
        elif kind == b"IDAT":
            idat.append(body)
        pos = end + 4
        if kind == b"IEND":
            break
    if pos != len(data):
        raise ValueError("data after IEND")
    if not kinds or kinds[0] != b"IHDR" or kinds[-1] != b"IEND":
        raise ValueError("IHDR must come first and IEND last")
    if kinds[1:2] != [b"sRGB"]:
        raise ValueError("chunk after IHDR must be sRGB")
    middle = kinds[2:-1]
    if not middle or any(k != b"IDAT" for k in middle):
        unexpected = [k.decode("latin-1") for k in middle if k != b"IDAT"]
        raise ValueError("unexpected chunk " + ",".join(unexpected) if unexpected else "no IDAT")
    try:
        raw = zlib.decompress(b"".join(idat))
    except zlib.error as e:
        raise ValueError(f"zlib error: {e}") from None
    return ihdr, raw


def _json(obj) -> str:
    return json.dumps(obj, indent=2, sort_keys=True) + "\n"


def _put(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if isinstance(data, str):
        path.write_text(data, encoding="utf-8")
    else:
        path.write_bytes(data)


def write(root: Path) -> None:
    info = {"info": {"author": "xcode", "version": 1}}
    for platform, rel in CATALOGS.items():
        catalog = root / "apps" / rel
        icon_set = catalog / ICON_SET
        _put(catalog / "Contents.json", _json(info))
        files = icon_files(platform)
        _put(icon_set / "Contents.json",
             _json({"images": [f.entry for f in files], "info": info["info"]}))
        for f in files:
            _put(icon_set / f.filename, encode_png(f.pixels, render(f.pixels)))


def _rel(root: Path, path: Path) -> str:
    try:
        return str(path.relative_to(root))
    except ValueError:
        return str(path)


def _canon(entry) -> str:
    return json.dumps(entry, sort_keys=True)


def _load_json(path: Path, root: Path, problems: list[str]):
    if not path.is_file():
        problems.append(f"{_rel(root, path)}: missing")
        return None
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except ValueError:
        problems.append(f"{_rel(root, path)}: not valid JSON")
        return None


def _check_png(root: Path, path: Path, pixels: int, problems: list[str]) -> None:
    name = _rel(root, path)
    if not path.is_file():
        problems.append(f"{name}: missing")
        return
    try:
        ihdr, raw = decode_png(path.read_bytes())
    except ValueError as e:
        problems.append(f"{name}: damaged PNG ({e})")
        return
    if (ihdr["width"], ihdr["height"]) != (pixels, pixels):
        problems.append(f"{name}: is {ihdr['width']}x{ihdr['height']}, expected {pixels}x{pixels}")
        return
    if ihdr["bit_depth"] != 8 or ihdr["color_type"] != 2:
        problems.append(f"{name}: has an alpha channel or is not 8-bit RGB")
        return
    if ihdr["compression"] or ihdr["filter"] or ihdr["interlace"]:
        problems.append(f"{name}: uses an unsupported compression, filter or interlace method")
        return
    if raw != render(pixels):
        problems.append(f"{name}: differs from what apps/ci/app_icon.py draws; run it with --write")


def check(root: Path) -> list[str]:
    problems: list[str] = []
    apps = root / "apps"
    if not apps.is_dir():
        return [f"{_rel(root, apps)}: missing"]
    for platform, rel in CATALOGS.items():
        catalog = apps / rel
        if not catalog.is_dir():
            problems.append(f"{_rel(root, catalog)}: missing")
            continue
        _load_json(catalog / "Contents.json", root, problems)
        icon_set = catalog / ICON_SET
        if not icon_set.is_dir():
            problems.append(f"{_rel(root, icon_set)}: missing")
            continue
        files = icon_files(platform)
        set_json = icon_set / "Contents.json"
        data = _load_json(set_json, root, problems)
        if data is not None:
            images = data.get("images") if isinstance(data, dict) else None
            if not isinstance(images, list):
                problems.append(f"{_rel(root, set_json)}: images is not a list")
            else:
                have = [_canon(e) for e in images]
                want = {_canon(f.entry): f for f in files}
                for key, f in want.items():
                    if key not in have:
                        problems.append(f"{_rel(root, set_json)}: missing entry for {f.filename}")
                for entry, key in zip(images, have):
                    if key not in want:
                        label = entry.get("filename") if isinstance(entry, dict) else None
                        problems.append(f"{_rel(root, set_json)}: unexpected entry {label or key}")
        expected = {f.filename for f in files} | {"Contents.json"}
        for p in sorted(icon_set.iterdir()):
            if p.name.startswith(".") or p.name in expected:
                continue
            problems.append(f"{_rel(root, p)}: unexpected file")
        for f in files:
            _check_png(root, icon_set / f.filename, f.pixels, problems)
    yml = apps / "project.yml"
    text = yml.read_text(encoding="utf-8", errors="replace") if yml.is_file() else ""
    if len(ICON_NAME_RE.findall(text)) != 2:
        problems.append("apps/project.yml: ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon "
                        "must be set for EarshotiOS and EarshotMac")
    return problems


def _load_plist(path: Path, problems: list[str]):
    if not path.is_file():
        problems.append(f"{path}: missing")
        return None
    try:
        with path.open("rb") as f:
            data = plistlib.load(f)
    except Exception as e:  # plistlib raises several types
        problems.append(f"{path}: not a readable plist ({e.__class__.__name__})")
        return None
    if not isinstance(data, dict):
        problems.append(f"{path}: top level is not a dict")
        return None
    return data


def _nonempty(path: Path, problems: list[str]) -> None:
    if not path.is_file() or path.stat().st_size == 0:
        problems.append(f"{path}: missing or empty")


def check_bundle(app: Path, platform: str) -> list[str]:
    problems: list[str] = []
    if not app.is_dir():
        return [f"{app}: missing"]
    if platform == "iOS":
        info = _load_plist(app / "Info.plist", problems)
        if info is not None:
            icons = info.get("CFBundleIcons")
            primary = icons.get("CFBundlePrimaryIcon") if isinstance(icons, dict) else None
            name = primary.get("CFBundleIconName") if isinstance(primary, dict) else None
            if name != ICON_NAME:
                problems.append(f"{app / 'Info.plist'}: CFBundleIcons.CFBundlePrimaryIcon."
                                f"CFBundleIconName is {name!r}, expected {ICON_NAME!r}")
        _nonempty(app / "Assets.car", problems)
    elif platform == "macOS":
        contents = app / "Contents"
        info = _load_plist(contents / "Info.plist", problems)
        resources = contents / "Resources"
        if info is not None:
            if info.get("CFBundleIconName") != ICON_NAME:
                problems.append(f"{contents / 'Info.plist'}: CFBundleIconName is "
                                f"{info.get('CFBundleIconName')!r}, expected {ICON_NAME!r}")
            icon_file = info.get("CFBundleIconFile")
            if isinstance(icon_file, str) and icon_file:
                if "." not in Path(icon_file).name:
                    icon_file += ".icns"
                if not (resources / icon_file).is_file():
                    problems.append(f"{resources / icon_file}: named by CFBundleIconFile but missing")
        _nonempty(resources / "Assets.car", problems)
    else:
        problems.append(f"unknown platform {platform}")
    return problems


def _report(problems) -> int:
    for p in problems:
        print(p, file=sys.stderr)
    return 1 if problems else 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--check-bundle", metavar="APP", type=Path)
    ap.add_argument("--platform", choices=["iOS", "macOS"])
    ap.add_argument("--root", type=Path, default=ROOT)
    try:
        args = ap.parse_args(argv)
    except SystemExit as e:
        return 2 if e.code else 0
    modes = [args.write, args.check, args.check_bundle is not None]
    if sum(modes) != 1:
        print("usage: give exactly one of --write, --check, --check-bundle", file=sys.stderr)
        return 2
    if args.write:
        write(args.root)
        return 0
    if args.check:
        return _report(check(args.root))
    if args.platform is None:
        print("--check-bundle needs --platform", file=sys.stderr)
        return 2
    return _report(check_bundle(args.check_bundle, args.platform))


if __name__ == "__main__":
    sys.exit(main())
