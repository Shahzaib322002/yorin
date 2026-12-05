#!/usr/bin/env bash
# Builds libyorin_torrent_jni.so for the given ABIs into <out>/<abi>/ (the layout of a jniLibs folder).
#   torrent-core/build-android.sh <out dir> arm64-v8a armeabi-v7a [x86_64 x86]
# Needs the Rust targets (rustup target add aarch64-linux-android armv7-linux-androideabi …) and an NDK:
# $ANDROID_NDK_HOME, else the newest under $ANDROID_HOME/ndk. CARGO_BUILD_JOBS defaults to 4 (a 16 GB Mac).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$1
shift
min_sdk=26

sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
ndk=${ANDROID_NDK_HOME:-}
if [[ -z $ndk || ! -d $ndk/toolchains ]]; then
  ndk=""
  for d in $(ls -d "$sdk"/ndk/*/ 2>/dev/null | sort -V); do
    [[ -d $d/toolchains/llvm ]] && ndk=${d%/}
  done
fi
[[ -n $ndk ]] || { echo "No Android NDK found (set ANDROID_NDK_HOME)" >&2; exit 1; }
case $(uname -s) in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) echo "Unsupported build host" >&2; exit 1 ;;
esac
bin=$ndk/toolchains/llvm/prebuilt/$host/bin
export CARGO_BUILD_JOBS=${CARGO_BUILD_JOBS:-4}
export PATH=$HOME/.cargo/bin:$PATH

for abi in "$@"; do
  case $abi in
    arm64-v8a) target=aarch64-linux-android clang=aarch64-linux-android ;;
    armeabi-v7a) target=armv7-linux-androideabi clang=armv7a-linux-androideabi ;;
    x86_64) target=x86_64-linux-android clang=x86_64-linux-android ;;
    x86) target=i686-linux-android clang=i686-linux-android ;;
    *) echo "Unknown ABI $abi" >&2; exit 1 ;;
  esac
  env_target=$(echo "$target" | tr 'a-z-' 'A-Z_')
  export "CARGO_TARGET_${env_target}_LINKER=$bin/${clang}${min_sdk}-clang"
  export "CC_${target//-/_}=$bin/${clang}${min_sdk}-clang"
  export "CXX_${target//-/_}=$bin/${clang}${min_sdk}-clang++"
  export "AR_${target//-/_}=$bin/llvm-ar"
  export ANDROID_NDK_HOME=$ndk ANDROID_NDK_ROOT=$ndk
  cargo build --manifest-path "$here/Cargo.toml" --release --locked --target "$target" --lib
  mkdir -p "$out/$abi"
  cp "$here/target/$target/release/libyorin_torrent_jni.so" "$out/$abi/"
done
