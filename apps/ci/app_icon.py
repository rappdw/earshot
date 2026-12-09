"""Make, write and check SoundMargin's app icons.

Run as `python3 -I apps/ci/app_icon.py` with exactly one of:
  --write [--root DIR]                    write both catalogs (PNGs and Contents.json)
  --check [--root DIR]                    check both catalogs and project.yml
  --check-bundle APP --platform P         check a built .app (P: iOS or macOS)
Exit 0 when fine, 1 with one line per problem on stderr, 2 on bad usage.

The icons are made from apps/art/SoundMargin.png, which must not be edited. It
is a copy of the operator's picture with the same pixels and without its
metadata record (only IHDR, IDAT and IEND). The
script decodes it with the standard library (zlib and all five PNG filters)
and makes every size by exact area averaging in integer arithmetic, so the
pixels are identical on every platform. The source file is pinned by its
sha256, and so is each size's result. Catalog PNGs are compared by their
decoded pixels, because deflate output varies between zlib builds.
"""
import argparse
import functools
import hashlib
import json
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

SOURCE = "apps/art/SoundMargin.png"          # relative to the repository root
SOURCE_SHA256 = "e01987593ce682d524a140934a1aaae1a3fc6687d3ac32569965b2f3166e1850"
SOURCE_PIXELS_SHA256 = "95fdb4b3fd104d026f673c636e90174ccd0d7a41350f04b9fd983bef94f74e9c"
RENDER_SHA256 = {
    16: "bfd778d83301ae5cb2bb0547f4482e89bca763c48223ff496e5af56233ff8756",
    32: "874904491cd40a6eda1a3b23fe027270b114cbd3077b5d28fa434098e1132c27",
    64: "0bacd30cf7e06dd7aecaecd6c578684bec0db3d760b411b5630b467b0661f6d6",
    128: "ce451cad12da90d823c6d56886a54189be63e8b6eb6b34bb4a733d52df250b64",
    256: "4b460ecc1c30394d38afec9bfed7c91cae5cf548722cc4e76c327cedfee380b3",
    512: "fda56c68eac2ce7f0c94791b9e80fb38922da839cf43bf9941feef361b530168",
    1024: "939362fb29d68ba264020f1564b09b66e73037eb4910e598f78db759e7f9601f",
}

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


@dataclass(frozen=True)
class Source:
    size: int        # width == height
    rgb: bytes       # size*size*3 bytes, row-major, no filter bytes


def decode_source_png(data: bytes) -> Source:
    """Any valid 8-bit RGB (colour type 2), non-interlaced, square PNG.
    Checks the signature and every chunk's CRC; IHDR first, IDAT chunks
    consecutive, IEND last; ancillary chunks (first letter lowercase, such
    as caBX) and PLTE are skipped; any other critical chunk, any other
    depth, colour type or interlace, a non-square image, or inflated data
    of the wrong length raises ValueError. Undoes filters 0 to 4 per the
    PNG specification with 3 bytes per pixel."""
    if data[:8] != PNG_SIGNATURE:
        raise ValueError("bad PNG signature")
    pos = 8
    kinds: list[bytes] = []
    ihdr = None
    idat: list[bytes] = []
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
        pos = end + 4
        kinds.append(kind)
        if kind == b"IHDR":
            if len(kinds) != 1 or len(body) != 13:
                raise ValueError("bad IHDR")
            ihdr = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            if idat and kinds[-2] != b"IDAT":
                raise ValueError("IDAT chunks are not consecutive")
            idat.append(body)
        elif kind == b"IEND":
            break
        elif kind == b"PLTE" or kind[0:1].islower():
            continue
        else:
            raise ValueError(f"unsupported critical chunk {kind.decode('latin-1')}")
    if pos != len(data):
        raise ValueError("data after IEND")
    if not kinds or kinds[0] != b"IHDR" or kinds[-1] != b"IEND" or not idat:
        raise ValueError("IHDR must come first, then IDAT, and IEND last")
    w, h, depth, color, comp, filt, interlace = ihdr
    if (depth, color, comp, filt, interlace) != (8, 2, 0, 0, 0):
        raise ValueError("not an 8-bit RGB, non-interlaced PNG")
    if w != h or w == 0:
        raise ValueError("not square")
    try:
        raw = zlib.decompress(b"".join(idat))
    except zlib.error as e:
        raise ValueError(f"zlib error: {e}") from None
    stride = w * 3
    if len(raw) != h * (stride + 1):
        raise ValueError("inflated data has the wrong length")
    out = bytearray(h * stride)
    prev = bytearray(stride)
    for y in range(h):
        ft = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        if ft == 0:
            pass
        elif ft == 1:
            for x in range(3, stride):
                line[x] = (line[x] + line[x - 3]) & 255
        elif ft == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif ft == 3:
            for x in range(stride):
                left = line[x - 3] if x >= 3 else 0
                line[x] = (line[x] + ((left + prev[x]) >> 1)) & 255
        elif ft == 4:
            for x in range(stride):
                a = line[x - 3] if x >= 3 else 0
                b = prev[x]
                c = prev[x - 3] if x >= 3 else 0
                pa = abs(b - c)
                pb = abs(a - c)
                pc = abs(a + b - 2 * c)
                if pa <= pb and pa <= pc:
                    pred = a
                elif pb <= pc:
                    pred = b
                else:
                    pred = c
                line[x] = (line[x] + pred) & 255
        else:
            raise ValueError(f"bad filter byte {ft}")
        out[y * stride:(y + 1) * stride] = line
        prev = line
    return Source(w, bytes(out))


def read_source(root: Path) -> tuple[Source | None, list[str]]:
    """(Source, []) when root/SOURCE exists, its sha256 is SOURCE_SHA256 and
    it decodes; otherwise (None, [one problem line])."""
    problems = _check_source(root)
    if problems:
        return None, problems
    data = (root / SOURCE).read_bytes()
    try:
        return decode_source_png(data), []
    except ValueError as e:
        return None, [f"{SOURCE}: cannot be decoded ({e})"]


def _weights(width: int, n: int) -> list[list[tuple[int, int]]]:
    """For each output index i, the (source index, integer weight) pairs. The
    weights for one i sum to width."""
    out = []
    for i in range(n):
        lo, hi = i * width, (i + 1) * width
        pairs = []
        for s in range(lo // n, (hi - 1) // n + 1):
            w = min(hi, (s + 1) * n) - max(lo, s * n)
            if w > 0:
                pairs.append((s, w))
        out.append(pairs)
    return out


def resample(source: Source, n: int) -> bytes:
    """n rows, each b'\x00' then 3n bytes: exact area averaging, integers only."""
    width = source.size
    total = width * width
    weights = _weights(width, n)
    stride = width * 3
    rgb = source.rgb
    # horizontal sums, one row of 3n integers per source row
    horizontal = []
    for y in range(width):
        row = rgb[y * stride:(y + 1) * stride]
        sums = []
        for pairs in weights:
            r = g = b = 0
            for s, w in pairs:
                r += w * row[3 * s]
                g += w * row[3 * s + 1]
                b += w * row[3 * s + 2]
            sums += (r, g, b)
        horizontal.append(sums)
    out = bytearray()
    for pairs in weights:
        acc = [0] * (3 * n)
        for y, w in pairs:
            row = horizontal[y]
            for k in range(3 * n):
                acc[k] += w * row[k]
        out.append(0)
        out += bytes((2 * v + total) // (2 * total) for v in acc)
    return bytes(out)


@functools.lru_cache(maxsize=None)
def render(pixels: int) -> bytes:
    """resample() of the repository's own source; raises ValueError with
    read_source's problem when it is missing or changed."""
    source, problems = read_source(ROOT)
    if source is None:
        raise ValueError(problems[0])
    return resample(source, pixels)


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


def write(root: Path) -> list[str]:
    """Reads root/SOURCE. On a source problem, or when any size's resample
    sha256 differs from RENDER_SHA256, returns the problems and writes
    nothing. Otherwise writes both catalogs and returns []."""
    source, problems = read_source(root)
    if source is None:
        return problems
    sizes = sorted({f.pixels for p in CATALOGS for f in icon_files(p)})
    rendered = {n: resample(source, n) for n in sizes}
    for n in sizes:
        if hashlib.sha256(rendered[n]).hexdigest() != RENDER_SHA256.get(n):
            problems.append(f"apps/ci/app_icon.py: the {n} px icon does not match "
                            "RENDER_SHA256; nothing was written")
    if problems:
        return problems
    info = {"info": {"author": "xcode", "version": 1}}
    for platform, rel in CATALOGS.items():
        catalog = root / "apps" / rel
        icon_set = catalog / ICON_SET
        _put(catalog / "Contents.json", _json(info))
        files = icon_files(platform)
        _put(icon_set / "Contents.json",
             _json({"images": [f.entry for f in files], "info": info["info"]}))
        for f in files:
            _put(icon_set / f.filename, encode_png(f.pixels, rendered[f.pixels]))
    return []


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
    if hashlib.sha256(raw).hexdigest() != RENDER_SHA256[pixels]:
        problems.append(f"{name}: differs from what apps/ci/app_icon.py makes from "
                        f"{SOURCE}; run it with --write")


def chunk_kinds(data: bytes) -> list[str]:
    """The chunk types of a PNG in file order (no validation)."""
    kinds, pos = [], 8
    while pos + 8 <= len(data):
        length, = struct.unpack(">I", data[pos:pos + 4])
        kinds.append(data[pos + 4:pos + 8].decode("latin-1"))
        pos += 12 + length
    return kinds


def _check_source(root: Path) -> list[str]:
    path = root / SOURCE
    if not path.is_file():
        return [f"{SOURCE}: missing; the app icons are made from it"]
    actual = hashlib.sha256(path.read_bytes()).hexdigest()
    if actual != SOURCE_SHA256:
        return [f"{SOURCE}: sha256 is {actual}, expected {SOURCE_SHA256}; the icon "
                "source must not change (for a new picture, update SOURCE_SHA256 and "
                "RENDER_SHA256 in apps/ci/app_icon.py, then run it with --write)"]
    kinds = chunk_kinds(path.read_bytes())
    if any(k not in ("IHDR", "IDAT", "IEND") for k in kinds):
        return [f"{SOURCE}: holds chunks {', '.join(kinds)}; only IHDR, IDAT and IEND are "
                "allowed (no metadata record)"]
    return []


def check(root: Path) -> list[str]:
    problems: list[str] = []
    apps = root / "apps"
    if not apps.is_dir():
        return [f"{_rel(root, apps)}: missing"]
    problems += _check_source(root)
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
        return _report(write(args.root))
    if args.check:
        return _report(check(args.root))
    if args.platform is None:
        print("--check-bundle needs --platform", file=sys.stderr)
        return 2
    return _report(check_bundle(args.check_bundle, args.platform))


if __name__ == "__main__":
    sys.exit(main())
