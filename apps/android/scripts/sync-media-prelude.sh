#!/usr/bin/env bash
# Copies the media prelude and its pin from the extension repo (tachiyomi-ios-extensions) into this app:
#   - sdk/media/media-prelude.js + .sha256  -> app/src/main/assets/media/
# The media runtime tests use the synthetic source in app/src/test/resources/mediasources, not real sources.
#
# Usage: scripts/sync-media-prelude.sh [path/to/tachiyomi-ios-extensions]
set -euo pipefail

app="$(cd "$(dirname "$0")/.." && pwd)"
ext="${1:-$app/../tachiyomi-ios-extensions}"
ext="$(cd "$ext" && pwd)"

assets="$app/app/src/main/assets/media"
mkdir -p "$assets"

cp "$ext/sdk/media/media-prelude.js" "$assets/media-prelude.js"
cp "$ext/sdk/media/media-prelude.sha256" "$assets/media-prelude.sha256"
actual="$(shasum -a 256 "$assets/media-prelude.js" | cut -d' ' -f1)"
pinned="$(cut -d' ' -f1 < "$assets/media-prelude.sha256")"
if [ "$actual" != "$pinned" ]; then
  echo "media-prelude.js does not match its pin ($actual vs $pinned)" >&2
  exit 1
fi

echo "Synced the media prelude ($actual) from $ext"
echo "Update MediaPrelude.SHA256 if the prelude changed."
