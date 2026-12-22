# iOS extension runtime

The Java runtime behind Extensions on iPhone (beta), `docs/ios-on-device-extensions.md`: OpenJDK's mobile port
with the Zero interpreter (iOS allows no generated code), as static libraries the app links, plus the java.home
the app ships or downloads. Licence: GPLv2 with the Classpath Exception.

```
tools/ios-runtime/build.sh simulator <work dir>   # or device; through yorin-build-slot, ios lane; about an hour
```

- Sources are pinned: openjdk/mobile at `JDK_COMMIT`, libffi 3.5.2 and Gluon's support zip (CUPS headers only)
  by SHA-256. `openjdk-ios-zero.patch` makes two fixes the port needs on iOS: executable memory is never asked
  for, and the Apple-AArch64 W^X hooks the shared code calls exist (as no-ops) for Zero.
- `home/lib/modules` is a jimage made with a jlink from the same commit: the script builds a small host JDK (only
  java.base and jdk.jlink) once, packs the iOS classes into jmods for `ios-aarch64`, and jlinks them with 16
  locales. The jimage is left uncompressed: compressed, the interpreter spends 5-10x longer starting and loading
  classes; the download is gzip-compressed instead.
- The VM is built without JVMTI, JFR, management, services, CDS, DTrace, vm-structs and every collector but
  Serial, with `opt-size`.
- On iOS the VM takes `<executable dir>/lib` as java.home, so the app puts the `home/` output at `Yorin.app/lib`
  (or points it at the downloaded copy; see the plan).

## Measured on the Simulator (M-series Mac)

| | |
| --- | --- |
| Linked into an app, every JDK native kept, stripped | 3.2 MB (about 1.2 MB compressed) |
| java.home from `build.sh` (`lib/modules` + tzdb, cacerts, conf) | 33 MB; 10.7 MB gzip-compressed (the download) |
| Start, files cached (JNI_CreateJavaVM) | 0.1–0.45 s (was 1.2–1.5 s with loose class files) |
| First start, 20 s after the Simulator boots | 0.26–0.85 s VM, 1.1–2.0 s to the end of the test (was 6–18 s) |
| Same, with a zip-compressed jimage (15 MB) | 0.45–1.2 s VM, but parsing 1–1.5 s instead of 0.15 s |
| Parse 2,000 HTML items with regex | 140–190 ms |

`Check.java` confirms what extensions lean on: MD5/SHA-256, time zones, Japanese dates, Shift_JIS, EUC-KR, GBK,
java.util.logging and `sun.misc.Unsafe`. CDS is still off: the VM starts in a few hundred ms without it, and the
archive would add megabytes. Next: a real iPhone (cold start, memory under load) via `tools/ios-dev-device.sh`.

`probe-launch.c`, `Hello.java` and `Check.java` are the spike's test: link `probe-launch.c` against `out-<target>/static`, put
it next to `lib/` (= `home/`) and run it with `xcrun simctl spawn <udid> <dir>/launcher <dir>/app [Check]` (`SIMCTL_CHILD_LANG=en_US.UTF-8` for
readable non-ASCII output).

## The extension host on the runtime (Yorin Dev)

The Mihon extension host (yorin-server `extension-host`, `app.yorin.extensionhost.ios.IosHost`) runs on this
runtime in-process. `apps/ios/App/LocalExtensions/JVM/YorinJVM.m` starts the VM, registers
`NativeHostHttp.execute0`, which sends each request with URLSession (no Java TLS or sockets), and runs each call on a
thread with a 16 MB stack. Only Yorin Dev links it: put the runtime in `~/Library/Caches/yorin-ios-runtime/<device|simulator>/`
(`static`, `include`, `home` from `build.sh`; `jars` from `./gradlew :extension-host:iosClasspath`), and
`tools/ios-dev-device.sh` adds the settings `dev-build-settings.sh` prints. Every other build compiles the bridge
empty. Simulator check, `IosSelfTest` against the demo site (`./gradlew :extension-host:demoSite`, then
`build/demo/run-demo-site.sh 0.0.0.0 127.0.0.1`): JNI_CreateJavaVM 32–87 ms, host start 0.4 s, install
(signature check and dex2jar) 0.5 s, first popular 0.2 s, later calls 7–18 ms, footprint 46 MB.

## The runtime as a signed download

The app links the VM's code but can take its files (java.home and the host's jars) from a download, kept in
Application Support/ExtensionRuntime (excluded from backups):

- `package.sh <version> <folder>` zips `<target>/home` and `<target>/jars` per target (about 20 MB each), writes
  `manifest.json` (each zip's size, SHA-256 and unpacked size) and `runtime.json`, the manifest signed with Ed25519
  by `sign-manifest.swift`. The key defaults to a development key in the runtime cache (`dev-signing.key`, made on
  first use, never printed); a release signs with the release key instead.
- The app reads `YORIN_RUNTIME_MANIFEST_URL` and `YORIN_RUNTIME_PUBLIC_KEY` (Info.plist `YorinRuntimeManifestURL`,
  `YorinRuntimePublicKey`); the `manga.localExtensions.runtimeURL` default (or the launch argument
  `-manga.localExtensions.runtimeURL <url>`) overrides the address, e.g. `file://…/runtime.json` in the Simulator or
  a LAN http address. The signature is checked against the built-in key, then the zip's size and SHA-256, before
  anything is unpacked; a zip entry outside its folder is refused.
- java.home can't be moved with `-Djava.home`: HotSpot sets it (and the boot class path) from the executable's
  folder before it reads options. `openjdk-ios-zero.patch` adds `JAVA_HOME_IOS`, read in that spot on iOS only;
  YorinJVM.m sets it when the runtime isn't the bundled one.
- `dev-build-settings.sh <target> --download` links the VM without bundling the files, to test the download.

## Release builds

Every public IPA (Yorin, Yorin Friends, Yorin Nightly) links the VM and downloads java.home and the host jars in the
app (the section above); nothing of `home/` is in the IPA.

- `pack.sh <target> <out.tar.gz>` packs `static` and `include` into a reproducible tarball with a licence notice;
  `runtime.lock` pins its URL and SHA-256 and `fetch.sh <target>` downloads, verifies and extracts it into
  `$YORIN_IOS_RUNTIME_DIR/<target>` (release-ios.yml runs it, `apps/ios/scripts/build-ipas.sh` fails without it unless
  `YORIN_IOS_RUNTIME=off`). `dev-build-settings.sh <target> --release` prints the settings for it.
- The download is `YORIN_RUNTIME_TARGETS=device package.sh 1 <out> ~/.yorin/ios-runtime-release.key`: the zip,
  `manifest.json` and the signed `runtime.json`, published with the tarball as assets of the `ios-runtime-1` release of
  yorinapp/yorin. The release key is made on first use (chmod 600, never in the repo); its public half is
  `YORIN_RUNTIME_PUBLIC_KEY` in `apps/ios/project.yml`. The development key is never in a release build.
- Release builds dead-strip: `yorin_jvm_*` in YorinJVM.m are marked `used` + default visibility so Swift's dlsym finds
  them; the JNI natives survive through `-force_load` and `-export_dynamic`.
