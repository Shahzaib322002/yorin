#!/usr/bin/env bash
# Downloads the pinned link part (static libraries, headers) of the extension runtime for release builds (build-ipas.sh, release-ios.yml):
#
#   fetch.sh <device|simulator>
#
# runtime.lock lists "<target> <url> <sha256>" per line. The download is verified against the sha256 before it is
# extracted to $YORIN_IOS_RUNTIME_DIR/<target> (default ~/Library/Caches/yorin-ios-runtime). A stamp file with the
# sha256 makes a repeat call a no-op. Packed by pack.sh; the maintainer publishes the tarball.
set -euo pipefail
target="${1:?device or simulator}"
here="$(cd "$(dirname "$0")" && pwd)"
root="${YORIN_IOS_RUNTIME_DIR:-$HOME/Library/Caches/yorin-ios-runtime}"
dir="$root/$target"
read -r _ url sha < <(grep -E "^${target}[[:space:]]" "${YORIN_RUNTIME_LOCK:-$here/runtime.lock}" || true) || true
[ -n "${url:-}" ] && [ -n "${sha:-}" ] || { echo "no $target entry in runtime.lock" >&2; exit 1; }
if [ "$(cat "$dir/.runtime-sha256" 2>/dev/null)" = "$sha" ]; then
  echo "runtime $target already at $sha"; exit 0
fi
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 3 -o "$work/runtime.tar.gz" "$url"
got=$(shasum -a 256 "$work/runtime.tar.gz" | cut -d' ' -f1)
[ "$got" = "$sha" ] || { echo "runtime $target: sha256 $got, expected $sha" >&2; exit 1; }
mkdir "$work/x"
tar -xzf "$work/runtime.tar.gz" -C "$work/x"
for part in static include; do
  [ -d "$work/x/$part" ] || { echo "runtime $target: $part missing in the tarball" >&2; exit 1; }
done
mkdir -p "$root"
rm -rf "$dir"
mv "$work/x" "$dir"
echo "$sha" > "$dir/.runtime-sha256"
echo "runtime $target ready in $dir"
