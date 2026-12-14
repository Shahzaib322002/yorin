#!/usr/bin/env python3
"""Tests for make_sidestore_source.py: `python3 scripts/test_make_sidestore_source.py`."""

import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import make_sidestore_source as m  # noqa: E402

DL = "https://github.com/yorinapp/yorin-ios/releases/download"


def release(tag, *assets, draft=False, body="Notes"):
    return {
        "tagName": tag,
        "body": body,
        "publishedAt": "2026-11-29T10:00:00Z",
        "isDraft": draft,
        "isPrerelease": False,
        "assets": [{"name": name, "size": size, "url": f"{DL}/{tag}/{name}"} for name, size in assets],
    }


RELEASE = release(
    "v0.21.3-54",
    ("Yorin.ipa", 300),
    ("app.yorin.ios.ipa", 300),
    ("Yorin-Friends.ipa", 100),
    ("app.yorin.ios.friends.ipa", 100),
)


class SourceTests(unittest.TestCase):
    def test_parses_tags(self):
        self.assertEqual(m.parse_tag("v0.21.3-54"), ("0.21.3", "54"))
        with self.assertRaises(ValueError):
            m.parse_tag("0.21.3")
        with self.assertRaises(ValueError):
            m.parse_tag("v0.21.3-53-plain")

    def test_each_variant_gets_its_own_source_and_bundle_id(self):
        sources = {v[0]: m.build_source(v, [RELEASE]) for v in m.VARIANTS}
        self.assertEqual(set(sources), {"yorin", "yorin-friends"})
        friends = sources["yorin-friends"]["apps"][0]
        self.assertEqual(friends["bundleIdentifier"], "app.yorin.ios.friends")
        self.assertEqual(friends["name"], "Yorin Friends")
        version = friends["versions"][0]
        self.assertEqual(version["version"], "0.21.3")
        self.assertEqual(version["buildVersion"], "54")
        self.assertEqual(version["size"], 100)
        self.assertEqual(version["downloadURL"], f"{DL}/v0.21.3-54/Yorin-Friends.ipa")
        self.assertEqual(version["date"], "2026-11-29T10:00:00Z")
        plain = sources["yorin"]["apps"][0]
        self.assertEqual(plain["bundleIdentifier"], "app.yorin.ios")
        self.assertEqual(plain["name"], "Yorin")
        self.assertEqual(plain["versions"][0]["downloadURL"], f"{DL}/v0.21.3-54/Yorin.ipa")
        self.assertEqual(plain["versions"][0]["size"], 300)
        identifiers = {s["identifier"] for s in sources.values()}
        self.assertEqual(len(identifiers), 2)
        for source in sources.values():
            self.assertNotIn("version", source)  # a v1 source: no permission review
            self.assertTrue(source["iconURL"].endswith("/sidestore/yorin-icon.png"))
            self.assertTrue(source["apps"][0]["localizedDescription"])

    def test_takes_the_newest_published_build_and_skips_missing_variants(self):
        older = release("v0.21.3-53", ("Yorin.ipa", 1))
        draft = release("v0.21.3-55", ("Yorin.ipa", 2), draft=True)
        plain, friends = m.VARIANTS
        self.assertEqual(m.build_source(plain, [older, RELEASE, draft])["apps"][0]["versions"][0]["buildVersion"], "54")
        self.assertIsNone(m.build_source(friends, [older]))

    def test_writes_files_named_after_the_asset(self):
        with tempfile.TemporaryDirectory() as tmp:
            icon = Path(tmp) / "icon.png"
            icon.write_bytes(b"png")
            out = Path(tmp) / "sidestore"
            written = m.write_sources([RELEASE], out, icon_source=icon)
            self.assertEqual(written, ["yorin.json", "yorin-friends.json", "yorin-icon.png"])
            data = json.loads((out / "yorin-friends.json").read_text())
            self.assertEqual(data["apps"][0]["versions"][0]["size"], 100)
            self.assertEqual((out / "yorin-icon.png").read_bytes(), b"png")

    def test_keeps_apps_it_does_not_write_such_as_the_nightly(self):
        nightly = {"name": "Yorin Nightly", "bundleIdentifier": "app.yorin.ios.nightly", "versions": []}
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            (out / "yorin.json").write_text(json.dumps({"apps": [{"bundleIdentifier": "app.yorin.ios"}, nightly]}))
            m.write_sources([RELEASE], out, icon_source=None)
            apps = json.loads((out / "yorin.json").read_text())["apps"]
            self.assertEqual([a["bundleIdentifier"] for a in apps], ["app.yorin.ios", "app.yorin.ios.nightly"])
            self.assertEqual(apps[1], nightly)
            self.assertEqual(len(apps[0]["versions"]), 1)


if __name__ == "__main__":
    unittest.main()
