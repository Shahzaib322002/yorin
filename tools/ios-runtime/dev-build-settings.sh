#!/usr/bin/env bash
# xcodebuild settings that link the extension runtime into Yorin Dev (docs/ios-on-device-extensions.md), one per
# line, for `tools/ios-dev-device.sh` and Simulator builds: `dev-build-settings.sh device|simulator`. Prints nothing
# when the runtime isn't prepared, so the build goes on without it.
#
# The runtime lives outside the repo (it is ~50 MB of build output), in $YORIN_IOS_RUNTIME_DIR (default
# ~/Library/Caches/yorin-ios-runtime), one folder per target:
#   <target>/static   the VM's static libraries and libffi.a   (tools/ios-runtime/build.sh, out-<target>/static)
#   <target>/include  jni.h, jni_md.h                           (out-<target>/include)
#   <target>/home     java.home, bundled as Yorin.app/lib       (out-<target>/home)
#   <target>/jars     the extension host and its dependencies   (yorin-server: ./gradlew :extension-host:iosClasspath)
#   <target>/wasm     optional: converter.wasm, converter.wasm-runtime.js, host-table.txt (the WebAssembly converter),
#                     bundled as Yorin.app/wasm and zipped by package.sh as wasm/
#
# `dev-build-settings.sh <target> --release` is --download without the development key.
# `dev-build-settings.sh <target> --download` links the VM but doesn't bundle its files, so the app downloads them
# (package.sh). Either way the development signing key's public half, when package.sh has made one, is built in.
set -euo pipefail
target="${1:?device or simulator}"
root="${YORIN_IOS_RUNTIME_DIR:-$HOME/Library/Caches/yorin-ios-runtime}"
dir="$root/$target"
# --release: what the public IPAs link (build-ipas.sh): the VM only (as --download), and not the development key; the
# public key is in project.yml. Needs just static and include (tools/ios-runtime/fetch.sh).
release=0; download=0
for arg in "${@:2}"; do
  case "$arg" in --release) release=1; download=1 ;; --download) download=1 ;; esac
done
parts="static include"
[ "$download" = 1 ] || parts="static include home jars"
for part in $parts; do
  [ -d "$dir/$part" ] || exit 0
done
flags=""
for lib in jvm java zip nio net jimage verify prefs fallbackLinker; do
  flags="$flags -Wl,-force_load,$dir/static/lib$lib.a"
done
flags="$flags $dir/static/libjli.a $dir/static/libffi.a -lc++ -lz -framework Security -Wl,-export_dynamic"
echo "YORIN_JVM_LDFLAGS=$flags"
echo "YORIN_JVM_HEADERS=$dir/include"
echo "YORIN_JVM_DEFINES=YORIN_JVM=1"
[ "$download" = 1 ] || echo "YORIN_JVM_RUNTIME=$dir"
{ [ "$release" = 1 ] || [ ! -f "$root/dev-signing.pub" ]; } || echo "YORIN_RUNTIME_PUBLIC_KEY=$(cat "$root/dev-signing.pub")"
# The bundle step reads the runtime from outside the project.
echo "ENABLE_USER_SCRIPT_SANDBOXING=NO"
# The VM finds its own natives (ZIP_InflateFully, the JNI functions of java.base) with dlsym on the main
# executable; Debug builds otherwise put the app's code in Yorin.debug.dylib, which that lookup doesn't search.
echo "ENABLE_DEBUG_DYLIB=NO"
