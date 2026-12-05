"""Builds repo/dist/<packageName>.sky from repo/plugins/<name>/ (plugin.json and plugin.js), the way SkyStream's
CLI packs plugins: a ZIP with those two files. Fixed timestamps, so the output only changes with the sources.
Run from anywhere: python3 -I contracts/fixtures/skystream/pack.py"""

import json
import os
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
PLUGINS = os.path.join(HERE, "repo", "plugins")
DIST = os.path.join(HERE, "repo", "dist")

for name in sorted(os.listdir(PLUGINS)):
    folder = os.path.join(PLUGINS, name)
    with open(os.path.join(folder, "plugin.json"), "rb") as f:
        manifest_bytes = f.read()
    with open(os.path.join(folder, "plugin.js"), "rb") as f:
        script = f.read()
    package = json.loads(manifest_bytes)["packageName"]
    out = os.path.join(DIST, package + ".sky")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for entry, data in (("plugin.json", manifest_bytes), ("plugin.js", script)):
            info = zipfile.ZipInfo(entry, date_time=(2026, 12, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, data)
    print("packed", os.path.relpath(out, HERE))
