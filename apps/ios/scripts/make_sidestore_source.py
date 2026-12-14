#!/usr/bin/env python3
"""Writes the SideStore/AltStore source files for an iOS release (docs/RELEASING-IOS.md).

One source per variant, so someone can add only the build they use:

    sidestore/yorin.json           app.yorin.ios           Yorin.ipa
    sidestore/yorin-friends.json   app.yorin.ios.friends   Yorin-Friends.ipa
    sidestore/yorin-icon.png       the Crescent O icon

The app's Settings > About > "Add Yorin to SideStore" opens
https://raw.githubusercontent.com/yorinapp/yorin-ios/main/sidestore/<asset name, lowercased>.json,
so commit the output to `sidestore/` in a clone of yorinapp/yorin-ios.

Usage:
    scripts/make_sidestore_source.py --out ../yorin-ios/sidestore v0.21.3-54

Each tag is read with `gh release view <tag> --repo yorinapp/yorin-ios --json ...`, or from a file
saved from that command with `--release-json FILE` (repeatable). A variant whose asset is in none of
the releases keeps its existing source file.
"""

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

REPO = "yorinapp/yorin-ios"
RAW_BASE = f"https://raw.githubusercontent.com/{REPO}/main/sidestore/"
ICON_NAME = "yorin-icon.png"
ICON_SOURCE = Path(__file__).resolve().parent.parent / "App/Assets.xcassets/YorinIcon.appiconset/AppIcon.png"
TAG_PATTERN = re.compile(r"^v(.+?)-(\d+)$")
GH_FIELDS = "tagName,name,body,publishedAt,isDraft,isPrerelease,assets"

# (source file slug, release asset, bundle ID, app name, source name)
VARIANTS = [
    ("yorin", "Yorin.ipa", "app.yorin.ios", "Yorin", "Yorin"),
    ("yorin-friends", "Yorin-Friends.ipa", "app.yorin.ios.friends", "Yorin Friends", "Yorin Friends"),
]

DESCRIPTION = "Your nights, in one ring. Manga, anime and more, read and watched in one app."


def parse_tag(tag):
    """('0.21.3', '53') from 'v0.21.3-53'."""
    match = TAG_PATTERN.match(tag.strip())
    if not match:
        raise ValueError(f"tag {tag!r} isn't v<version>-<build>")
    return match.group(1), match.group(2)


def find_asset(release, name):
    return next((asset for asset in release.get("assets", []) if asset.get("name") == name), None)


def build_source(variant, releases):
    """The source dict for one variant, from the newest release carrying its asset, or None."""
    slug, asset_name, bundle_id, app_name, source_name = variant
    found = []
    for release in releases:
        if release.get("isDraft") or release.get("isPrerelease"):
            continue
        asset = find_asset(release, asset_name)
        if asset:
            version, build = parse_tag(release["tagName"])
            found.append((int(build), version, release, asset))
    if not found:
        return None
    build, version, release, asset = max(found, key=lambda item: item[0])
    icon_url = RAW_BASE + ICON_NAME
    return {
        "name": source_name,
        "identifier": f"app.yorin.source.{slug}",
        "subtitle": DESCRIPTION,
        "description": DESCRIPTION,
        "iconURL": icon_url,
        "website": f"https://github.com/{REPO}",
        "tintColor": "#6E56CF",
        "apps": [
            {
                "name": app_name,
                "bundleIdentifier": bundle_id,
                "developerName": "Yorin",
                "subtitle": DESCRIPTION,
                "localizedDescription": DESCRIPTION,
                "iconURL": icon_url,
                "tintColor": "#6E56CF",
                "versions": [
                    {
                        # SideStore checks these against the IPA's CFBundleShortVersionString,
                        # CFBundleVersion and file size.
                        "version": version,
                        "buildVersion": str(build),
                        "date": release.get("publishedAt") or "",
                        "localizedDescription": release.get("body") or "",
                        "downloadURL": asset["url"],
                        "size": int(asset["size"]),
                        "minOSVersion": "17.0",
                    }
                ],
            }
        ],
        "news": [],
    }


def keep_other_apps(source, path):
    """Keeps the apps of an existing source file whose bundle ID this generator doesn't write (Yorin Nightly is
    listed in yorin.json by tools/nightly/publish.sh), after the ones it writes."""
    if not path.exists():
        return
    try:
        existing = json.loads(path.read_text(encoding="utf-8")).get("apps", [])
    except (ValueError, AttributeError):
        return
    written = {app["bundleIdentifier"] for app in source["apps"]}
    source["apps"] += [app for app in existing if app.get("bundleIdentifier") not in written]


def fetch_release(tag):
    result = subprocess.run(
        ["gh", "release", "view", tag, "--repo", REPO, "--json", GH_FIELDS],
        check=True,
        capture_output=True,
        text=True,
    )
    return json.loads(result.stdout)


def write_sources(releases, out_dir, icon_source=ICON_SOURCE):
    """Writes every variant found in `releases` to `out_dir`; returns the written file names."""
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    written = []
    for variant in VARIANTS:
        source = build_source(variant, releases)
        if source is None:
            continue
        path = out_dir / f"{variant[0]}.json"
        keep_other_apps(source, path)
        path.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        written.append(path.name)
    if icon_source and Path(icon_source).exists():
        shutil.copyfile(icon_source, out_dir / ICON_NAME)
        written.append(ICON_NAME)
    return written


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("tags", nargs="*", help="release tags in yorinapp/yorin-ios")
    parser.add_argument("--release-json", action="append", default=[], help="saved `gh release view --json` output")
    parser.add_argument("--out", required=True, help="the sidestore/ folder of a yorinapp/yorin-ios clone")
    args = parser.parse_args(argv)
    releases = [fetch_release(tag) for tag in args.tags]
    releases += [json.loads(Path(path).read_text(encoding="utf-8")) for path in args.release_json]
    if not releases:
        parser.error("give at least one tag or --release-json")
    for name in write_sources(releases, args.out):
        print(Path(args.out) / name)


if __name__ == "__main__":
    main(sys.argv[1:])
