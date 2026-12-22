#!/usr/bin/env bash
# Packs the link part of one target of the extension runtime (static libraries and headers) into the tarball release builds fetch (fetch.sh, runtime.lock):
#
#   pack.sh <device|simulator> <out.tar.gz>
#
# Contents: static/, include/ (what dev-build-settings.sh --download needs) and LICENSE-NOTICE.txt. java.home and the
# host jars are not in it: the app downloads them (package.sh). Reproducible:
# sorted entries, fixed mtime, owner 0, gzip without a name. Reads $YORIN_IOS_RUNTIME_DIR/<target> (default
# ~/Library/Caches/yorin-ios-runtime). Only those two folders go in; nothing else in the cache (never the signing key).
set -euo pipefail
target="${1:?device or simulator}"; out="${2:?output .tar.gz}"
root="${YORIN_IOS_RUNTIME_DIR:-$HOME/Library/Caches/yorin-ios-runtime}"
here="$(cd "$(dirname "$0")" && pwd)"
src="$root/$target"
for part in static include; do
  [ -d "$src/$part" ] || { echo "missing $src/$part" >&2; exit 1; }
done
commit=$(sed -n 's/^JDK_COMMIT=\([0-9a-f]*\).*/\1/p' "$here/build.sh")
[ -n "$commit" ] || { echo "no JDK_COMMIT in build.sh" >&2; exit 1; }
stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
mkdir "$stage/pkg"
for part in static include; do cp -R "$src/$part" "$stage/pkg/$part"; done
cat > "$stage/pkg/LICENSE-NOTICE.txt" <<NOTICE
Yorin iOS extension runtime ($target)

OpenJDK mobile port (Zero interpreter): GNU General Public License version 2 with the Classpath Exception.
  Source: https://github.com/openjdk/mobile at commit $commit, plus tools/ios-runtime/openjdk-ios-zero.patch
  (and build.sh) in https://github.com/yorinapp/yorin.
libffi 3.5.2: MIT licence, https://github.com/libffi/libffi (statically linked in static/libffi.a).
java.home (home/) and the extension host jars (yorin-server, GPL-3.0, with their dependencies) are not in this
  archive; the app downloads them as the signed runtime (tools/ios-runtime/package.sh), with their licence files.
NOTICE
(cd "$stage/pkg" && find . -exec touch -h -t 202001010000 {} + && LC_ALL=C find . -mindepth 1 | LC_ALL=C sort | sed 's#^\./##' > "$stage/list")
mkdir -p "$(dirname "$out")"
(cd "$stage/pkg" && COPYFILE_DISABLE=1 tar -n --uid 0 --gid 0 --uname root --gname wheel -cf - -T "$stage/list") | gzip -9n > "$out"
echo "sha256 $(shasum -a 256 "$out" | cut -d' ' -f1)"
echo "size   $(stat -f %z "$out")"
