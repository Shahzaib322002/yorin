#!/usr/bin/env bash
# Fetches the pinned LGPL libmpv for a release build into src-tauri/libmpv/ (gitignored), checksum-verified.
#
#   scripts/fetch-libmpv.sh arm64|amd64     macOS: the dylibs, made to load from Contents/Frameworks;
#                                           `tauri build --config src-tauri/tauri.libmpv.conf.json` bundles them.
#   scripts/fetch-libmpv.sh windows-x64     Windows: libmpv-2.dll (one DLL, FFmpeg and the rest linked in statically);
#                                           `--config src-tauri/tauri.libmpv-windows.conf.json` puts it next to Yorin.exe.
#
# macOS source: media-kit/libmpv-darwin-build (the libmpv builds media_kit ships), "video-full" flavor: mpv 0.36.0
# built with -Dgpl=false (LGPL-2.1+) and FFmpeg 6.0 without --enable-gpl/--enable-nonfree (LGPL-3.0+,
# --enable-version3 for mbedtls).
# Windows source: media-kit/libmpv-win32-video-build release 2023-09-24 (mpv git 652a1dd, -Dgpl=false; FFmpeg 6.0 with
# --disable-gpl --disable-nonfree --enable-version3), the DLL media_kit ships on Windows.
# Versions, licences and the source offer: apps/desktop/licenses/NOTICE.md. Never replace these with a GPL build
# (Homebrew, IINA, shinchiro's mpv-dev builds, ~/.yorin/dev-libmpv): see docs/DESKTOP_PLAN.md §7.4.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
out="$here/src-tauri/libmpv"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
verify() {
  local got
  got="$(sha256 "$1")"
  [[ "$got" == "$2" ]] || { echo "checksum mismatch for $1: $got (expected $2)" >&2; exit 1; }
}

if [[ "${1:-}" == windows-x64 ]]; then
  url="https://github.com/media-kit/libmpv-win32-video-build/releases/download/2023-09-24/mpv-dev-x86_64-20230924-git-652a1dd.7z"
  curl --proto '=https' --tlsv1.2 -fsSL --retry 5 -o "$work/mpv-dev.7z" "$url"
  verify "$work/mpv-dev.7z" dce982222d7a23e4a1c6f0fb6cc39f6e899a6714624b95ea49cff6558ee97572
  mkdir "$work/x"
  if command -v 7z >/dev/null; then
    7z x -y -o"$work/x" "$work/mpv-dev.7z" libmpv-2.dll >/dev/null
  else
    # bsdtar (macOS, Windows' tar.exe) reads 7z too.
    tar -xf "$work/mpv-dev.7z" -C "$work/x" libmpv-2.dll
  fi
  rm -rf "$out"
  mkdir -p "$out"
  cp "$work/x/libmpv-2.dll" "$out/"
  echo "libmpv (Windows x64, media-kit 2023-09-24) ready in $out"
  exit 0
fi

RELEASE=v0.7.3
BASE="https://github.com/media-kit/libmpv-darwin-build/releases/download/$RELEASE"

case "${1:-}" in
  arm64) sha=9bb168ec908b4801f4231f411e3278a0aea644a2b03ce375c880d2813ab7f949 ;;
  amd64) sha=a80df4079e8a15db2237993bd4787fdd87ecb1e3c36de5dd832f4e4385f77704 ;;
  *) echo "usage: $0 arm64|amd64|windows-x64" >&2; exit 2 ;;
esac
[[ "$(uname -s)" == Darwin ]] || { echo "the macOS libraries need macOS (install_name_tool, codesign)" >&2; exit 2; }

name="libmpv-libs_${RELEASE}_macos-$1-video-full"

curl --proto '=https' --tlsv1.2 -fsSL --retry 5 -o "$work/libmpv.tar.gz" "$BASE/$name.tar.gz"
verify "$work/libmpv.tar.gz" "$sha"
mkdir "$work/x"
tar -xzf "$work/libmpv.tar.gz" -C "$work/x"

rm -rf "$out"
mkdir -p "$out"
cp "$work/x/$name"/*.dylib "$out/"

# The dylibs name each other as @rpath/…; their own rpaths point into the builder's /nix/store. Replace those with
# @loader_path so the copies in Contents/Frameworks find each other, then re-sign ad hoc (the edit breaks the old
# signature; a Developer ID build signs them again when the app is signed).
for lib in "$out"/*.dylib; do
  while read -r rp; do
    install_name_tool -delete_rpath "$rp" "$lib" 2>/dev/null || true
  done < <(otool -l "$lib" | awk '/LC_RPATH/ {getline; getline; print $2}' | sort -u)
  install_name_tool -add_rpath @loader_path "$lib"
  codesign --force --sign - "$lib" >/dev/null 2>&1
done

# What the overlay config lists must be exactly what we fetched.
expected=$(sed -n 's/.*"libmpv\/\([^"]*\.dylib\)".*/\1/p' "$here/src-tauri/tauri.libmpv.conf.json" | sort)
actual=$(cd "$out" && ls ./*.dylib | sed 's|^\./||' | sort)
if [[ "$expected" != "$actual" ]]; then
  echo "src-tauri/tauri.libmpv.conf.json lists different dylibs than $name ships:" >&2
  diff <(echo "$expected") <(echo "$actual") >&2 || true
  exit 1
fi
echo "libmpv ($name) ready in $out"
