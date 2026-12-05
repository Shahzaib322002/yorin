#!/bin/bash
# Builds the torrent streaming library (apps/ios/TorrentCore, Rust) into TorrentCore/build/YorinTorrent.xcframework,
# which project.yml links into both app targets. Run it before xcodegen/xcodebuild on a fresh checkout:
#
#   apps/ios/scripts/build-torrent-core.sh            # device and simulator slices (development, tests)
#   apps/ios/scripts/build-torrent-core.sh ios        # device only (release IPAs: build-ipas.sh)
#   apps/ios/scripts/build-torrent-core.sh sim        # simulator only
#
# Needs a Rust toolchain with the targets: rustup target add aarch64-apple-ios aarch64-apple-ios-sim
# Cargo runs with CARGO_BUILD_JOBS (default 4: the shared 16 GB Mac). An unchanged library rebuilds in seconds.
set -euo pipefail

ios="$(cd "$(dirname "$0")/.." && pwd)"
core="$ios/TorrentCore"
out="$core/build"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}"
export PATH="$HOME/.cargo/bin:$PATH"
# The deployment target the app has (project.yml), so the objects match the app's link.
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-17.0}"

slices=("$@")
[ ${#slices[@]} -gt 0 ] || slices=(ios sim)

command -v cargo >/dev/null || { echo "cargo not found: install Rust (rustup.rs)" >&2; exit 1; }
target_dir="${CARGO_TARGET_DIR:-$core/target}"

args=()
for slice in "${slices[@]}"; do
  case "$slice" in
    ios) triple=aarch64-apple-ios ;;
    sim) triple=aarch64-apple-ios-sim ;;
    *) echo "unknown slice $slice (ios | sim)" >&2; exit 2 ;;
  esac
  if command -v rustup >/dev/null && ! rustup target list --installed | grep -qx "$triple"; then
    echo "Rust target $triple missing: rustup target add $triple" >&2
    exit 1
  fi
  echo "== TorrentCore $triple"
  (cd "$core" && cargo build --locked --release --lib --target "$triple")
  lib="$target_dir/$triple/release/libyorin_torrent_core.a"
  [ -s "$lib" ] || { echo "missing $lib" >&2; exit 1; }
  args+=(-library "$lib" -headers "$core/include")
done

rm -rf "$out/YorinTorrent.xcframework"
mkdir -p "$out"
xcodebuild -create-xcframework "${args[@]}" -output "$out/YorinTorrent.xcframework" >/dev/null
for lib in "${args[@]}"; do
  case "$lib" in *.a) ls -l "$lib" | awk '{printf "%s %.1f MB\n", $9, $5 / 1048576}' ;; esac
done
echo "$out/YorinTorrent.xcframework"
