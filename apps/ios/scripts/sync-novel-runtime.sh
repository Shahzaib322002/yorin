#!/usr/bin/env bash
# Copies shared/novel-runtime/dist/{prelude,vendor,runtime}.js into NovelRuntime's resources, after checking them
# against dist/SHA256SUMS. Run after `just novel-runtime-build`, then commit the copies with the dist files.
# NovelRuntimeTests fails when the copies and dist/SHA256SUMS disagree.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
dist="$here/../../shared/novel-runtime/dist"
dest="$here/Packages/MangaKit/Sources/NovelRuntime/Resources"

(cd "$dist" && shasum -a 256 -c SHA256SUMS >/dev/null)
mkdir -p "$dest"
for name in prelude.js vendor.js runtime.js; do
    cp "$dist/$name" "$dest/$name"
done
echo "Copied novel runtime: $(grep -E ' (prelude|vendor|runtime)\.js$' "$dist/SHA256SUMS" | awk '{print substr($1,1,12)}' | tr '\n' ' ')"
