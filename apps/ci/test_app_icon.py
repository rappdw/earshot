"""Tests for app_icon.py. Synthetic trees in temporary directories: no network, no sleeps."""
import hashlib
import inspect
import json
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

import app_icon as ai

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
YML = ("targets:\n  EarshotiOS:\n    settings:\n      base:\n"
       "        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon\n"
       "  EarshotMac:\n    settings:\n      base:\n"
       "        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon\n")

_TEMPLATE = None


def template() -> Path:
    """One written tree per test process; each test copies it."""
    global _TEMPLATE
    if _TEMPLATE is None:
        tmp = tempfile.TemporaryDirectory()
        unittest.addModuleCleanup(tmp.cleanup)
        root = Path(tmp.name)
        copy_source(root)
        assert ai.write(root) == []
        (root / "apps" / "project.yml").write_text(YML, encoding="utf-8")
        _TEMPLATE = root
    return _TEMPLATE


def copy_source(root: Path) -> None:
    (root / ai.SOURCE).parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ROOT / ai.SOURCE, root / ai.SOURCE)


def set_dir(root: Path, platform: str) -> Path:
    return root / "apps" / ai.CATALOGS[platform] / ai.ICON_SET


def chunks(png: bytes):
    pos, out = 8, []
    while pos < len(png):
        n, = struct.unpack(">I", png[pos:pos + 4])
        out.append((png[pos + 4:pos + 8], png[pos + 8:pos + 8 + n]))
        pos += 12 + n
    return out


def build(chunk_list) -> bytes:
    out = ai.PNG_SIGNATURE
    for kind, body in chunk_list:
        out += ai._chunk(kind, body)
    return out


class IconFilesTests(unittest.TestCase):
    def test_icon_files_match_apple_sizes(self):
        self.assertEqual([(f.filename, f.pixels) for f in ai.icon_files("iOS")],
                         [("AppIcon-1024.png", 1024)])
        self.assertEqual(
            [(f.filename, f.entry["size"], f.entry["scale"], f.pixels) for f in ai.icon_files("macOS")],
            [("icon_16x16.png", "16x16", "1x", 16), ("icon_16x16@2x.png", "16x16", "2x", 32),
             ("icon_32x32.png", "32x32", "1x", 32), ("icon_32x32@2x.png", "32x32", "2x", 64),
             ("icon_128x128.png", "128x128", "1x", 128), ("icon_128x128@2x.png", "128x128", "2x", 256),
             ("icon_256x256.png", "256x256", "1x", 256), ("icon_256x256@2x.png", "256x256", "2x", 512),
             ("icon_512x512.png", "512x512", "1x", 512), ("icon_512x512@2x.png", "512x512", "2x", 1024)])
        for f in ai.icon_files("macOS"):
            self.assertEqual(f.entry["idiom"], "mac")
            self.assertEqual(f.entry["filename"], f.filename)
        self.assertEqual(ai.icon_files("iOS")[0].entry,
                         {"filename": "AppIcon-1024.png", "idiom": "universal",
                          "platform": "ios", "size": "1024x1024"})


def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def forward_filter(ft: int, line: bytes, prev: bytes) -> bytes:
    """The PNG specification's filters, written here independently of the script."""
    out = bytearray()
    for x, v in enumerate(line):
        a = line[x - 3] if x >= 3 else 0
        b = prev[x]
        c = prev[x - 3] if x >= 3 else 0
        pred = (0, a, b, (a + b) // 2, paeth(a, b, c))[ft]
        out.append((v - pred) & 255)
    return bytes([ft]) + bytes(out)


def synthetic_png(width, height, filters, *, color=2, depth=8, interlace=0, pixels=None):
    stride = width * 3
    pixels = pixels or bytes((x * 37 + 11) % 256 for x in range(stride * height))
    raw, prev = b"", bytes(stride)
    for y in range(height):
        line = pixels[y * stride:(y + 1) * stride]
        raw += forward_filter(filters[y % len(filters)], line, prev)
        prev = line
    ihdr = struct.pack(">IIBBBBB", width, height, depth, color, 0, 0, interlace)
    return pixels, [(b"IHDR", ihdr), (b"IDAT", zlib.compress(raw)), (b"IEND", b"")]


class SourceTests(unittest.TestCase):
    def test_real_source_is_pinned(self):
        data = (ROOT / ai.SOURCE).read_bytes()
        self.assertEqual(hashlib.sha256(data).hexdigest(), ai.SOURCE_SHA256)
        source = ai.decode_source_png(data)
        self.assertEqual(source.size, 1254)
        self.assertEqual(hashlib.sha256(source.rgb).hexdigest(), ai.SOURCE_PIXELS_SHA256)

    def test_committed_source_holds_only_pixel_chunks(self):
        data = (ROOT / ai.SOURCE).read_bytes()
        kinds = ai.chunk_kinds(data)
        self.assertEqual([k for k in kinds if k != "IDAT"], ["IHDR", "IEND"])
        for word in (b"caBX", b"c2pa", b"jumb"):
            self.assertNotIn(word, data)

    def test_source_with_a_metadata_chunk_is_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            data = (ROOT / ai.SOURCE).read_bytes()
            pos = 8 + 12 + 13
            with_record = data[:pos] + ai._chunk(b"caBX", b"record") + data[pos:]
            path = root / ai.SOURCE
            path.parent.mkdir(parents=True)
            path.write_bytes(with_record)
            old = ai.SOURCE_SHA256
            ai.SOURCE_SHA256 = hashlib.sha256(with_record).hexdigest()
            try:
                problems = ai._check_source(root)
            finally:
                ai.SOURCE_SHA256 = old
            self.assertEqual(len(problems), 1)
            self.assertIn("only IHDR, IDAT and IEND", problems[0])

    def test_each_filter_decodes(self):
        for ft in range(5):
            pixels, parts = synthetic_png(5, 5, [ft])
            self.assertEqual(ai.decode_source_png(build(parts)).rgb, pixels, ft)
        pixels, parts = synthetic_png(5, 5, [0, 1, 2, 3, 4])
        self.assertEqual(ai.decode_source_png(build(parts)).rgb, pixels)

    def test_ancillary_chunk_is_skipped(self):
        pixels, parts = synthetic_png(4, 4, [4])
        parts.insert(1, (b"caBX", b"manifest"))
        source = ai.decode_source_png(build(parts))
        self.assertEqual((source.size, source.rgb), (4, pixels))

    def test_bad_inputs_raise(self):
        cases = {
            "rgba": synthetic_png(4, 4, [0], color=6)[1],
            "16-bit": synthetic_png(4, 4, [0], depth=16)[1],
            "interlaced": synthetic_png(4, 4, [0], interlace=1)[1],
            "non-square": synthetic_png(4, 3, [0])[1],
            "unknown critical chunk": [synthetic_png(4, 4, [0])[1][0], (b"ABCD", b""),
                                       *synthetic_png(4, 4, [0])[1][1:]],
        }
        for name, parts in cases.items():
            with self.assertRaises(ValueError, msg=name):
                ai.decode_source_png(build(parts))
        good = bytearray(build(synthetic_png(4, 4, [0])[1]))
        good[20] ^= 0xFF
        with self.assertRaises(ValueError):
            ai.decode_source_png(bytes(good))
        _, parts = synthetic_png(4, 4, [0])
        raw = zlib.decompress(parts[1][1])
        bad_filter = bytearray(raw)
        bad_filter[0] = 5
        with self.assertRaises(ValueError):
            ai.decode_source_png(build([parts[0], (b"IDAT", zlib.compress(bytes(bad_filter))),
                                        parts[2]]))
        with self.assertRaises(ValueError):
            ai.decode_source_png(build([parts[0], (b"IDAT", zlib.compress(raw[:-5])), parts[2]]))


class ResampleTests(unittest.TestCase):
    @staticmethod
    def gray(rows):
        size = len(rows)
        return ai.Source(size, b"".join(bytes([v] * 3) for row in rows for v in row))

    @staticmethod
    def channel(raw, n):
        stride = 1 + 3 * n
        return [[raw[j * stride + 1 + 3 * i] for i in range(n)] for j in range(n)]

    def test_identity(self):
        rows = [[1, 2, 3], [4, 5, 6], [7, 8, 9]]
        self.assertEqual(self.channel(ai.resample(self.gray(rows), 3), 3), rows)

    def test_uniform(self):
        source = ai.Source(5, bytes([10, 20, 30]) * 25)
        for n in (1, 2, 7):
            raw = ai.resample(source, n)
            self.assertEqual(len(raw), n * (1 + 3 * n))
            for j in range(n):
                row = raw[j * (1 + 3 * n):(j + 1) * (1 + 3 * n)]
                self.assertEqual(row[0], 0)
                self.assertEqual(row[1:], bytes([10, 20, 30]) * n)

    def test_halving_rounds_half_up(self):
        quarter = self.gray([[0, 0, 0, 0], [0, 1, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0]])
        self.assertEqual(self.channel(ai.resample(quarter, 2), 2)[0][0], 0)
        half = self.gray([[0, 0, 0, 0], [1, 1, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0]])
        self.assertEqual(self.channel(ai.resample(half, 2), 2)[0][0], 1)

    def test_fractional_footprint(self):
        values = [10, 20, 30, 40, 50]
        out = self.channel(ai.resample(self.gray([values] * 5), 2), 2)
        self.assertEqual(out[0], [18, 42])
        self.assertEqual(out[1], [18, 42])
        # column 0 covers source 0, 1 and half of 2: (10*2 + 20*2 + 30*1) / 5 = 18
        self.assertEqual((2 * (2 * 10 + 2 * 20 + 30) * 5 + 25) // 50, 18)

    def test_resampler_uses_integers_only(self):
        source = (HERE / "app_icon.py").read_text(encoding="utf-8")
        self.assertNotIn("import math", source)
        self.assertNotIn("float(", source)
        body = inspect.getsource(ai.resample).replace("//", "")
        self.assertNotIn("/", body.split('"""')[2])

    def test_render_matches_pinned_digests(self):
        source, problems = ai.read_source(ROOT)
        self.assertEqual(problems, [])
        for n, digest in ai.RENDER_SHA256.items():
            self.assertEqual(hashlib.sha256(ai.resample(source, n)).hexdigest(), digest, n)
        self.assertEqual(hashlib.sha256(ai.render(32)).hexdigest(), ai.RENDER_SHA256[32])


class PngTests(unittest.TestCase):
    def test_encode_decode_round_trip(self):
        raw = ai.render(16)
        ihdr, back = ai.decode_png(ai.encode_png(16, raw))
        self.assertEqual(back, raw)
        self.assertEqual(ihdr, {"width": 16, "height": 16, "bit_depth": 8, "color_type": 2,
                                "compression": 0, "filter": 0, "interlace": 0})
        self.assertEqual([k for k, _ in chunks(ai.encode_png(16, raw))],
                         [b"IHDR", b"sRGB", b"IDAT", b"IEND"])

    def test_bad_signature_raises(self):
        with self.assertRaises(ValueError):
            ai.decode_png(b"nope" * 10)

    def test_bad_crc_raises(self):
        png = bytearray(ai.encode_png(16, ai.render(16)))
        png[20] ^= 0xFF   # inside IHDR data
        with self.assertRaises(ValueError):
            ai.decode_png(bytes(png))

    def test_trns_chunk_raises(self):
        parts = chunks(ai.encode_png(16, ai.render(16)))
        parts.insert(2, (b"tRNS", b"\x00"))
        with self.assertRaises(ValueError):
            ai.decode_png(build(parts))

    def test_truncated_raises(self):
        with self.assertRaises(ValueError):
            ai.decode_png(ai.encode_png(16, ai.render(16))[:-6])


class CheckTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name) / "r"
        shutil.copytree(template(), self.root)

    def expect(self, text):
        found = ai.check(self.root)
        self.assertTrue(any(text in p for p in found), f"{text!r} not in {found}")

    def test_written_tree_passes(self):
        self.assertEqual(ai.check(self.root), [])

    def test_write_twice_gives_same_files(self):
        before = {p.name: p.read_bytes() for p in set_dir(self.root, "macOS").iterdir()}
        ai.write(self.root)
        after = {p.name: p.read_bytes() for p in set_dir(self.root, "macOS").iterdir()}
        self.assertEqual(before, after)

    def test_missing_source_fails(self):
        (self.root / ai.SOURCE).unlink()
        found = ai.check(self.root)
        self.assertEqual(found, [f"{ai.SOURCE}: missing; the app icons are made from it"])

    def test_changed_source_fails(self):
        path = self.root / ai.SOURCE
        data = bytearray(path.read_bytes())
        data[-20] ^= 0x01
        path.write_bytes(bytes(data))
        self.expect("sha256 is")
        self.expect("expected e0198759")

    def test_write_refuses_changed_source(self):
        path = self.root / ai.SOURCE
        data = bytearray(path.read_bytes())
        data[-20] ^= 0x01
        path.write_bytes(bytes(data))
        files = [p for p in (self.root / "apps").rglob("*") if p.is_file()]
        before = {p: (p.read_bytes(), p.stat().st_mtime_ns) for p in files}
        problems = ai.write(self.root)
        self.assertTrue(any("sha256 is" in p for p in problems), problems)
        self.assertEqual(before, {p: (p.read_bytes(), p.stat().st_mtime_ns) for p in files})

    def test_written_png_has_four_chunks(self):
        for platform in ai.CATALOGS:
            for p in set_dir(self.root, platform).glob("*.png"):
                self.assertEqual([k for k, _ in chunks(p.read_bytes())],
                                 [b"IHDR", b"sRGB", b"IDAT", b"IEND"], p.name)

    def test_ios_and_mac_1024_match(self):
        ios = ai.decode_png((set_dir(self.root, "iOS") / "AppIcon-1024.png").read_bytes())
        mac = ai.decode_png((set_dir(self.root, "macOS") / "icon_512x512@2x.png").read_bytes())
        self.assertEqual(ios[1], mac[1])

    def test_missing_catalog_fails(self):
        shutil.rmtree(self.root / "apps" / ai.CATALOGS["macOS"])
        self.expect("macOS/App/Assets.xcassets: missing")

    def test_missing_apps_tree_fails(self):
        with tempfile.TemporaryDirectory() as empty:
            self.assertNotEqual(ai.check(Path(empty)), [])

    def test_missing_size_fails(self):
        (set_dir(self.root, "macOS") / "icon_512x512@2x.png").unlink()
        self.expect("icon_512x512@2x.png: missing")

    def test_missing_entry_fails(self):
        path = set_dir(self.root, "macOS") / "Contents.json"
        data = json.loads(path.read_text())
        data["images"] = [e for e in data["images"] if e["filename"] != "icon_16x16.png"]
        path.write_text(json.dumps(data))
        self.expect("missing entry for icon_16x16.png")

    def test_unexpected_entry_fails(self):
        path = set_dir(self.root, "iOS") / "Contents.json"
        data = json.loads(path.read_text())
        data["images"].append({"filename": "extra.png", "idiom": "universal", "size": "1x1"})
        path.write_text(json.dumps(data))
        self.expect("unexpected entry extra.png")

    def test_wrong_dimensions_fails(self):
        png = set_dir(self.root, "macOS") / "icon_32x32.png"
        png.write_bytes(ai.encode_png(16, ai.render(16)))
        self.expect("is 16x16, expected 32x32")

    def test_alpha_png_fails(self):
        n = 16
        rgb = ai.render(n)
        rgba = bytearray()
        for j in range(n):
            rgba.append(0)
            row = rgb[j * (1 + 3 * n) + 1:(j + 1) * (1 + 3 * n)]
            for i in range(n):
                rgba += row[3 * i:3 * i + 3] + b"\xff"
        ihdr = struct.pack(">IIBBBBB", n, n, 8, 6, 0, 0, 0)
        png = build([(b"IHDR", ihdr), (b"sRGB", b"\x00"),
                     (b"IDAT", zlib.compress(bytes(rgba), 9)), (b"IEND", b"")])
        (set_dir(self.root, "macOS") / "icon_16x16.png").write_bytes(png)
        self.expect("has an alpha channel or is not 8-bit RGB")

    def test_trns_chunk_fails(self):
        path = set_dir(self.root, "macOS") / "icon_16x16.png"
        parts = chunks(path.read_bytes())
        parts.insert(2, (b"tRNS", b"\x00"))
        path.write_bytes(build(parts))
        self.expect("icon_16x16.png: damaged PNG")

    def test_bad_crc_fails(self):
        path = set_dir(self.root, "macOS") / "icon_16x16.png"
        data = bytearray(path.read_bytes())
        data[-1] ^= 0xFF
        path.write_bytes(bytes(data))
        self.expect("icon_16x16.png: damaged PNG")

    def test_changed_pixel_fails(self):
        path = set_dir(self.root, "macOS") / "icon_16x16.png"
        raw = bytearray(ai.render(16))
        raw[1] ^= 0x10   # first pixel, red channel
        path.write_bytes(ai.encode_png(16, bytes(raw)))
        self.expect("icon_16x16.png: differs from what apps/ci/app_icon.py makes from "
                    "apps/art/SoundMargin.png")

    def test_other_deflate_bytes_still_pass(self):
        path = set_dir(self.root, "macOS") / "icon_16x16.png"
        parts = chunks(path.read_bytes())
        parts[2] = (b"IDAT", zlib.compress(ai.render(16), 1))
        path.write_bytes(build(parts))
        self.assertEqual(ai.check(self.root), [])

    def test_extra_file_fails(self):
        (set_dir(self.root, "iOS") / "stray.png").write_bytes(b"x")
        self.expect("stray.png: unexpected file")

    def test_dot_files_are_skipped(self):
        (set_dir(self.root, "iOS") / ".DS_Store").write_bytes(b"x")
        self.assertEqual(ai.check(self.root), [])

    def test_reformatted_contents_json_passes(self):
        for platform in ai.CATALOGS:
            path = set_dir(self.root, platform) / "Contents.json"
            data = json.loads(path.read_text())
            data["images"] = list(reversed(data["images"]))
            path.write_text(json.dumps(data, indent=4))
        self.assertEqual(ai.check(self.root), [])

    def test_project_yml_without_icon_name_fails(self):
        yml = self.root / "apps" / "project.yml"
        yml.write_text(YML.replace("AppIcon", "Other", 1), encoding="utf-8")
        self.expect("ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon must be set")


class BundleTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.tmp = Path(self._tmp.name)

    def plist(self, path, data):
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("wb") as f:
            plistlib.dump(data, f, fmt=plistlib.FMT_BINARY)

    def ios(self, name="AppIcon", car=True):
        app = self.tmp / "E.app"
        self.plist(app / "Info.plist",
                   {"CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconName": name}}})
        if car:
            (app / "Assets.car").write_bytes(b"car")
        return app

    def mac(self, info=None, car=True, icns=False):
        app = self.tmp / "M.app"
        self.plist(app / "Contents/Info.plist", info or {"CFBundleIconName": "AppIcon"})
        res = app / "Contents/Resources"
        res.mkdir(parents=True, exist_ok=True)
        if car:
            (res / "Assets.car").write_bytes(b"car")
        if icns:
            (res / "AppIcon.icns").write_bytes(b"icns")
        return app

    def test_ios_bundle_passes(self):
        self.assertEqual(ai.check_bundle(self.ios(), "iOS"), [])

    def test_mac_bundle_passes(self):
        self.assertEqual(ai.check_bundle(self.mac(), "macOS"), [])

    def test_mac_bundle_with_icns_passes(self):
        app = self.mac({"CFBundleIconName": "AppIcon", "CFBundleIconFile": "AppIcon"}, icns=True)
        self.assertEqual(ai.check_bundle(app, "macOS"), [])

    def test_missing_assets_car_fails(self):
        self.assertNotEqual(ai.check_bundle(self.ios(car=False), "iOS"), [])
        self.assertNotEqual(ai.check_bundle(self.mac(car=False), "macOS"), [])

    def test_wrong_icon_name_fails(self):
        self.assertNotEqual(ai.check_bundle(self.ios(name="Other"), "iOS"), [])
        self.assertNotEqual(ai.check_bundle(self.mac({"CFBundleIconName": "Other"}), "macOS"), [])

    def test_mac_icns_named_but_missing_fails(self):
        app = self.mac({"CFBundleIconName": "AppIcon", "CFBundleIconFile": "AppIcon"})
        found = ai.check_bundle(app, "macOS")
        self.assertTrue(any("AppIcon.icns" in p for p in found), found)

    def test_missing_info_plist_fails(self):
        app = self.tmp / "N.app"
        app.mkdir()
        self.assertNotEqual(ai.check_bundle(app, "iOS"), [])
        self.assertNotEqual(ai.check_bundle(self.tmp / "absent.app", "macOS"), [])


class CliTests(unittest.TestCase):
    def run_cli(self, *args):
        return subprocess.run([sys.executable, "-I", str(HERE / "app_icon.py"), *args],
                              capture_output=True, text=True)

    def test_cli_exit_codes(self):
        root = template()
        self.assertEqual(self.run_cli("--check", "--root", str(root)).returncode, 0)
        with tempfile.TemporaryDirectory() as tmp:
            r = self.run_cli("--check", "--root", tmp)
            self.assertEqual(r.returncode, 1)
            self.assertTrue(r.stderr.strip())
        self.assertEqual(self.run_cli().returncode, 2)
        self.assertEqual(self.run_cli("--check-bundle", "x.app").returncode, 2)
        self.assertEqual(self.run_cli("--write", "--check").returncode, 2)

    def test_cli_write_then_check(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "apps").mkdir()
            copy_source(Path(tmp))
            (Path(tmp) / "apps" / "project.yml").write_text(YML, encoding="utf-8")
            self.assertEqual(self.run_cli("--write", "--root", tmp).returncode, 0)
            self.assertEqual(self.run_cli("--check", "--root", tmp).returncode, 0)


class CommittedTests(unittest.TestCase):
    def test_committed_catalogs_pass(self):
        self.assertEqual(ai.check(ROOT), [])


if __name__ == "__main__":
    unittest.main()
