"""The Claude Code plugin's manifests (step 25)."""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load(name):
    return json.loads((ROOT / ".claude-plugin" / name).read_text(encoding="utf-8"))


class PluginManifestTests(unittest.TestCase):
    def test_plugin_name_and_version(self):
        plugin = load("plugin.json")
        self.assertEqual(plugin["name"], "earshot")
        self.assertEqual(plugin["version"], "0.5.0")

    def test_descriptions_agree(self):
        plugin = load("plugin.json")
        market = load("marketplace.json")
        self.assertEqual(plugin["description"], market["plugins"][0]["description"])

    def test_descriptions_do_not_promise_diarization(self):
        for text in (load("plugin.json")["description"],
                     load("marketplace.json")["plugins"][0]["description"]):
            self.assertNotIn("diarized", text)

    def test_marketplace_lists_the_plugin(self):
        self.assertEqual(load("marketplace.json")["plugins"][0]["name"], "earshot")


if __name__ == "__main__":
    unittest.main()
