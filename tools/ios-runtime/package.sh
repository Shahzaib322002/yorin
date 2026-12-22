#!/usr/bin/env bash
# Packages the extension runtime as the signed download the app fetches (docs/ios-on-device-extensions.md):
# one zip per target with home/ (java.home), jars/ (the extension host) and, from runtime 8, wasm/ (the WebAssembly converter: converter.wasm, converter.wasm-runtime.js, host-table.txt), a manifest with each zip's size and
# SHA-256, and runtime.json, that manifest signed with Ed25519 (sign-manifest.swift).
#
#   package.sh <version> <output folder> [key file]
#
# Reads $YORIN_IOS_RUNTIME_DIR/<target>/{home,jars} (dev-build-settings.sh lists them). The key file defaults to
# $YORIN_IOS_RUNTIME_DIR/dev-signing.key, made on first use: a development key, whose public half
# dev-build-settings.sh passes to Simulator and Yorin Dev builds. A release signs with the release key instead:
#   YORIN_RUNTIME_TARGETS=device package.sh 1 <out> ~/.yorin/ios-runtime-release.key
# (made on first use, chmod 600; its public half, ~/.yorin/ios-runtime-release.pub, goes into project.yml).
# The archives are named yorin-ios-runtime-<target>-<version>.zip; runtime.json names them relative to its own URL.
# Serve the output folder (or point the app at file://<output>/runtime.json in the Simulator) and set
# YORIN_RUNTIME_MANIFEST_URL, or the manga.localExtensions.runtimeURL default, to runtime.json.
set -euo pipefail
version="${1:?version}"; out="${2:?output folder}"
root="${YORIN_IOS_RUNTIME_DIR:-$HOME/Library/Caches/yorin-ios-runtime}"
key="${3:-$root/dev-signing.key}"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$out"; out="$(cd "$out" && pwd)"
if [ ! -f "$key" ]; then
  mkdir -p "$(dirname "$key")"
  # The public half goes next to the key (<key without .key>.pub); the dev key's is the one dev-build-settings.sh reads.
  swift "$here/sign-manifest.swift" --new-key "$key" > "${key%.key}.pub"
  chmod 600 "$key"
fi
entries=""
for target in ${YORIN_RUNTIME_TARGETS:-device simulator}; do
  [ -d "$root/$target/home" ] && [ -d "$root/$target/jars" ] || continue
  zip="yorin-ios-runtime-$target-$version.zip"
  rm -f "$out/$zip"
  # Deflated, no extra attributes; the app's unzip (SourceRuntime ZipArchive) reads stored and deflated entries.
  parts=(home jars)
  [ -f "$root/$target/wasm/converter.wasm" ] && parts+=(wasm)
  (cd "$root/$target" && zip -q -r -X -9 "$out/$zip" "${parts[@]}")
  size=$(stat -f %z "$out/$zip")
  sha=$(shasum -a 256 "$out/$zip" | cut -d' ' -f1)
  installed=$(( $(du -sk "$root/$target/home" "$root/$target/jars" $([ -d "$root/$target/wasm" ] && echo "$root/$target/wasm") | awk '{s+=$1} END {print s}') * 1024 ))
  entries="$entries${entries:+,}\"$target\":{\"url\":\"$zip\",\"size\":$size,\"sha256\":\"$sha\",\"installedSize\":$installed}"
  echo "$target: $zip $(( size / 1000000 )) MB"
done
[ -n "$entries" ] || { echo "No runtime in $root" >&2; exit 1; }
printf '{"format":1,"version":"%s","archives":{%s}}' "$version" "$entries" > "$out/manifest.json"
swift "$here/sign-manifest.swift" "$key" "$out/manifest.json" "$out/runtime.json"
echo "Signed: $out/runtime.json"
