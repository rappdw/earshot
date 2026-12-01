"""Tests for app_icon.py. Synthetic trees in temporary directories: no network, no sleeps."""
import json
import plistlib
import re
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
        ai.write(root)
        (root / "apps" / "project.yml").write_text(YML, encoding="utf-8")
        _TEMPLATE = root
    return _TEMPLATE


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


class RenderTests(unittest.TestCase):
    def test_render_is_deterministic(self):
        ai.render.cache_clear()
        first = ai.render(32)
        ai.render.cache_clear()
        self.assertEqual(ai.render(32), first)
        self.assertEqual(len(first), 32 * (1 + 3 * 32))

    def test_render_uses_two_colours_only_at_full_coverage(self):
        n = 128
        raw = ai.render(n)
        stride = 1 + 3 * n

        def px(i, j):
            o = j * stride + 1 + 3 * i
            return tuple(raw[o:o + 3])

        self.assertEqual(px(0, 0), ai.BG)
        self.assertEqual(px(n - 1, n - 1), ai.BG)
        self.assertEqual(px(int(ai.CX * n), int(ai.CY * n)), ai.FG)
        self.assertEqual(raw[0], 0)

    def test_renderer_uses_only_sqrt(self):
        source = (HERE / "app_icon.py").read_text(encoding="utf-8")
        names = set(re.findall(r"\bmath\.(\w+)", source))
        self.assertEqual(names, {"sqrt"})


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
        self.expect("icon_16x16.png: differs from what apps/ci/app_icon.py draws")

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
            (Path(tmp) / "apps" / "project.yml").write_text(YML, encoding="utf-8")
            self.assertEqual(self.run_cli("--write", "--root", tmp).returncode, 0)
            self.assertEqual(self.run_cli("--check", "--root", tmp).returncode, 0)


if __name__ == "__main__":
    unittest.main()
