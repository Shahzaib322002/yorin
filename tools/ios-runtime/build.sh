#!/bin/bash
# Builds the Java runtime for Yorin's on-device extensions on iPhone (docs/ios-on-device-extensions.md):
# OpenJDK's mobile port, Zero interpreter (iOS forbids generated code), minimal VM features, static libraries.
#
#   tools/ios-runtime/build.sh device|simulator <work dir>
#
# Output in <work dir>/out-<target>: static/ (libjvm.a, libffi.a and the JDK's native libraries), include/ (jni.h),
# and home/ (the java.home the app puts at Yorin.app/lib: conf, lib/modules - one jimage - and lib/tzdb.dat).
# The jimage needs a jlink of the same JDK, so the script also builds a small host JDK (jlink only) once.
# Needs macOS with Xcode, autoconf (brew) and about 10 GB of disk. Run it through yorin-build-slot (ios lane).
# Everything downloaded is pinned by commit or SHA-256.
set -euo pipefail

TARGET=${1:?device or simulator}
WORK=$(mkdir -p "${2:?work dir}" && cd "$2" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH=/opt/homebrew/bin:$PATH

JDK_REPO=https://github.com/openjdk/mobile.git
JDK_COMMIT=c13417aa36f8f44755d0984b58aa735d0b41f233            # openjdk/mobile master, 2026-11; JDK 28
BOOT_URL=https://api.adoptium.net/v3/binary/latest/27/ga/mac/aarch64/jdk/hotspot/normal/eclipse
BOOT_VERSION=27.0.1.1    # checked after download; a newer 27 update is fine to pin here
LIBFFI_URL=https://github.com/libffi/libffi/releases/download/v3.5.2/libffi-3.5.2.tar.gz
LIBFFI_SHA256=f3a3082a23b37c293a4fcd1053147b371f2ff91fa7ea1b2a52e335676bac82dc
# Only its CUPS headers are used (the JDK's configure asks for them even though nothing prints).
SUPPORT_URL=https://download2.gluonhq.com/mobile/mobile-support-20250106.zip
SUPPORT_SHA256=5793dd8700612fe0c5a1cbbfb280464167aea5944b3c01f32b340542976e9440
# What extensions need: java.logging (OkHttp), jdk.unsupported (Unsafe for Kotlin and OkHttp), jdk.charsets (sites in
# Shift_JIS, EUC-KR, GBK...), jdk.localedata (non-English dates). Not java.xml, java.management or jdk.zipfs.
MODULES="java.base java.logging jdk.unsupported jdk.charsets jdk.localedata"
# Date and number formats for these languages; the rest of jdk.localedata is left out.
LOCALES=en,ja,ko,zh,es,fr,de,pt,it,ru,id,vi,th,ar,tr,pl
FEATURES=opt-size,-vm-structs,-jvmti,-jfr,-management,-services,-cds,-dtrace,-g1gc,-parallelgc,-zgc,-shenandoahgc,-epsilongc

case $TARGET in
  device)    SDK=iphoneos;        TRIPLE=arm64-apple-ios17.0;           CONF=ios-device ;;
  simulator) SDK=iphonesimulator; TRIPLE=arm64-apple-ios17.0-simulator; CONF=ios-simulator ;;
  *) echo "target is device or simulator" >&2; exit 2 ;;
esac
SYSROOT=$(xcrun --sdk $SDK --show-sdk-path)

fetch() { # url sha256 file
  [ -f "$3" ] || curl -fsSL -o "$3" "$1"
  local got; got=$(shasum -a 256 "$3" | cut -d' ' -f1)
  [ "$got" = "$2" ] || { echo "$3: SHA-256 $got, expected $2" >&2; rm -f "$3"; exit 1; }
}

cd "$WORK"
command -v autoconf >/dev/null || { echo "needs autoconf: brew install autoconf" >&2; exit 1; }

if [ ! -x boot/Contents/Home/bin/java ]; then
  mkdir -p boot && curl -fsSL "$BOOT_URL" | tar -xz -C boot --strip-components=1
fi
BOOT=$WORK/boot/Contents/Home
"$BOOT/bin/java" -version 2>&1 | grep -q "\"$BOOT_VERSION\"" || echo "note: boot JDK is $("$BOOT/bin/java" -version 2>&1 | head -1), not $BOOT_VERSION"

if [ ! -d support ]; then fetch "$SUPPORT_URL" "$SUPPORT_SHA256" support.zip; mkdir support && unzip -q support.zip -d support; fi
CUPS=$(find "$WORK/support" -maxdepth 2 -type d -name 'cups*' | head -1)

FFI=$WORK/ffi-$TARGET
if [ ! -f "$FFI/lib/libffi.a" ]; then
  fetch "$LIBFFI_URL" "$LIBFFI_SHA256" libffi.tgz
  rm -rf libffi-src && mkdir libffi-src && tar -xzf libffi.tgz -C libffi-src --strip-components=1
  (cd libffi-src && ./configure -q --host=aarch64-apple-darwin --prefix="$FFI" --disable-shared --enable-static --disable-docs \
     CC="xcrun --sdk $SDK clang" CFLAGS="-target $TRIPLE -isysroot $SYSROOT -Os" LDFLAGS="-target $TRIPLE -isysroot $SYSROOT" \
   && make -s -j6 && make -s install) > "$WORK/libffi-$TARGET.log" 2>&1
fi

if [ ! -d jdk ]; then
  git init -q jdk && git -C jdk fetch -q --depth 1 "$JDK_REPO" "$JDK_COMMIT" && git -C jdk checkout -q FETCH_HEAD
  git -C jdk apply "$HERE/openjdk-ios-zero.patch"
fi

cd jdk
# Without these, OpenJDK names the build "adhoc.<user name>.<folder>", which would put the builder's user name into
# every published runtime (the version string sits in libjvm.a and lib/modules).
VERSION_FLAGS="--with-vendor-name=Yorin --with-version-opt=yorin --with-version-build=1 --with-hotspot-build-time=2026-01-01T00:00:00Z"
sh configure --with-conf-name=$CONF --openjdk-target=aarch64-macos-ios --disable-warnings-as-errors $VERSION_FLAGS \
  --with-boot-jdk="$BOOT" --with-sysroot="$SYSROOT" \
  --with-libffi-include="$FFI/include" --with-libffi-lib="$FFI/lib" --with-cups-include="$CUPS" \
  --with-debug-level=release --with-native-debug-symbols=none --disable-precompiled-headers \
  --with-jvm-features=$FEATURES \
  --with-extra-cflags="-target $TRIPLE -Os" --with-extra-cxxflags="-target $TRIPLE -Os" --with-extra-ldflags="-target $TRIPLE" \
  > "$WORK/configure-$TARGET.log" 2>&1 || { tail -30 "$WORK/configure-$TARGET.log"; exit 1; }
# Not jdk-image: on iOS it wants shared libraries and a build JDK. The classes, java.base's data (tzdb, cacerts) and
# conf files (java.security, logging.properties) are enough to make jmods by hand below.
targets="static-libs-image java.base-copy java.base-gendata java.logging-copy"; for m in $MODULES; do targets="$targets $m-java"; done
make CONF=$CONF JOBS=6 $targets > "$WORK/make-$TARGET.log" 2>&1 || { grep -E "error" "$WORK/make-$TARGET.log" | head -30; exit 1; }

# Host jlink from the same commit (only java.base and jdk.jlink; METAL is set because java.desktop is never built).
HOSTJ=build/host/jdk/bin/java
# Rebuilt when its version doesn't match the target's (jlink refuses a different build), e.g. after VERSION_FLAGS change.
if [ ! -x $HOSTJ ] || ! $HOSTJ -version 2>&1 | grep -q -- "-yorin"; then
  sh configure --with-conf-name=host --with-boot-jdk="$BOOT" --disable-warnings-as-errors $VERSION_FLAGS --with-debug-level=release \
    --with-native-debug-symbols=none --with-jvm-variants=server METAL=/usr/bin/true METALLIB=/usr/bin/true \
    > "$WORK/configure-host.log" 2>&1 || { tail -30 "$WORK/configure-host.log"; exit 1; }
  make CONF=host JOBS=6 hotspot java.base jdk.internal.opt jdk.jlink > "$WORK/make-host.log" 2>&1 \
    || { grep -E "error" "$WORK/make-host.log" | head -30; exit 1; }
fi

B=build/$CONF; O=$WORK/out-$TARGET; JM=$WORK/jmods-$TARGET
rm -rf "$O" "$JM" && mkdir -p "$O/static" "$O/include" "$JM"
# Native libraries the app links (the rest - jdwp, instrument, management, attach, pkcs11, gss, rmi - stay out).
cp "$B/images/static-libs/lib/zero/libjvm.a" "$O/static/"
for l in java zip nio net jimage verify jli prefs fallbackLinker; do cp "$B/images/static-libs/lib/lib$l.a" "$O/static/"; done
cp "$FFI/lib/libffi.a" "$O/static/"
cp "$(find $B -name jni.h | head -1)" "$(find $B -name jni_md.h | head -1)" "$O/include/"
for m in $MODULES; do
  a=(create --module-version "$(sed -n 's/^VERSION_SHORT := //p' $B/spec.gmk)" --target-platform ios-aarch64 \
     --module-path "$JM" --compress zip-0 --exclude '**{_the.*,_*.marker*}' --class-path "$B/jdk/modules/$m")
  [ -d "$B/support/modules_libs/$m" ] && a+=(--libs "$B/support/modules_libs/$m")
  [ -d "$B/support/modules_conf/$m" ] && a+=(--config "$B/support/modules_conf/$m")
  [ -d "$B/support/modules_legal/$m" ] && a+=(--legal-notices "$B/support/modules_legal/$m")
  $HOSTJ -m jdk.jlink/jdk.tools.jmod.Main "${a[@]}" "$JM/$m.jmod"
done
# Uncompressed on purpose: the Zero interpreter inflating every class cost 5-10x the start time (README). The
# download is compressed instead (about 11 MB gzip).
$HOSTJ -m jdk.jlink/jdk.tools.jlink.internal.Main --module-path "$JM" --add-modules "$(echo $MODULES | tr ' ' ,)" \
  --include-locales=$LOCALES --strip-debug --no-header-files --no-man-pages --compress=zip-0 --output "$O/home"
du -sh "$O/static" "$O/home" "$O/home/lib/modules" | sed "s#$WORK/##"
