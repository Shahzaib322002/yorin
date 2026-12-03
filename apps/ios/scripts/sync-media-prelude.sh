#!/usr/bin/env bash
# Copies the media prelude (and its SHA-256 pin) from the extensions repo into MediaRuntime's resources.
# Run after the extensions repo changes sdk/media/media-prelude.js, then commit both files together.
#
#   scripts/sync-media-prelude.sh [path/to/tachiyomi-ios-extensions]
#
# Default: the extensions repo checked out next to this monorepo.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
repo="${1:-${MEDIA_EXTENSIONS_REPO:-$here/../../../tachiyomi-ios-extensions}}"
src="$repo/sdk/media"
dest="$here/Packages/MangaKit/Sources/MediaRuntime/Resources"

if [[ ! -f "$src/media-prelude.js" || ! -f "$src/media-prelude.sha256" ]]; then
    echo "No media prelude in $src (pass the extensions repo path)" >&2
    exit 1
fi

pinned="$(awk '{print $1}' "$src/media-prelude.sha256")"
actual="$(shasum -a 256 "$src/media-prelude.js" | awk '{print $1}')"
if [[ "$pinned" != "$actual" ]]; then
    echo "media-prelude.js ($actual) does not match its pin ($pinned) in $src" >&2
    exit 1
fi

mkdir -p "$dest"
cp "$src/media-prelude.js" "$src/media-prelude.sha256" "$dest/"
echo "Copied media prelude $pinned"
