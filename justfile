# Yorin monorepo tasks. `just` lists them. See CLAUDE.md and docs/RELEASING.md.
set shell := ["bash", "-euo", "pipefail", "-c"]

ios := "apps/ios"
android := "apps/android"
desktop := "apps/desktop"
web := "apps/web"

default:
    @just --list

# Generate the Xcode project (apps/ios/Tachiyomi.xcodeproj).
gen-ios:
    cd {{ios}} && "$(command -v xcodegen || echo /opt/homebrew/bin/xcodegen)" generate --quiet

# The iOS torrent library (apps/ios/TorrentCore, Rust) as TorrentCore/build/YorinTorrent.xcframework: slices ios, sim
# (default both). Needed before any iOS build; build-ios and test-ios run it.
torrent-core-ios *slices:
    {{ios}}/scripts/build-torrent-core.sh {{slices}}

# TorrentCore's Rust tests on the Mac (the live Sintel check: add `--test live -- --ignored`).
test-torrent-core-ios *args:
    cd {{ios}}/TorrentCore && CARGO_BUILD_JOBS=4 cargo test --locked {{args}}

# Release IPAs into build-out/ios: both targets, or the schemes named (YorinFriends Yorin).
build-ios *schemes:
    {{ios}}/scripts/build-ipas.sh {{schemes}}

# Release APKs (arm64 + armeabi-v7a) into build-out/android: flavor all | friends | plain.
# = apps/android/scripts/build-shiori.sh; one Gradle run at a time, never stops the Gradle daemon.
build-android flavor="all":
    {{android}}/scripts/build-shiori.sh {{flavor}}

# All four release APKs for a GitHub release into build-out/android (Shiori[-Friends]-{arm64,armeabi-v7a}.apk),
# with their SHA-256. Publishing is user-run: docs/RELEASING.md, section 3.
release-android-apks:
    rm -f build-out/android/*.apk
    {{android}}/scripts/build-shiori.sh all
    cd build-out/android && shasum -a 256 Yorin-Friends-arm64.apk Yorin-Friends-armeabi-v7a.apk Yorin-arm64.apk Yorin-armeabi-v7a.apk

# iOS unit tests (YorinFriends scheme) on a simulator: just test-ios <simulator UDID>
test-ios sim:
    {{ios}}/scripts/build-torrent-core.sh
    cd {{ios}} && xcodebuild test -project Tachiyomi.xcodeproj -scheme YorinFriends \
      -destination 'platform=iOS Simulator,id={{sim}}' \
      -only-testing:TachiyomiTests -skip-testing:TachiyomiTests/WebViewBrowserTransportTests \
      -parallel-testing-enabled YES

# Fail if the plain Yorin build carries social code: just leak-guard build-out/ios/Yorin.ipa
leak-guard app="build-out/ios/Yorin.ipa":
    {{ios}}/scripts/leak-guard.sh {{app}}


# Desktop UI in the browser with Tauri mocked (http://localhost:5174).
desktop-web:
    cd {{desktop}} && corepack pnpm install --frozen-lockfile && corepack pnpm dev

# Desktop app with Rust and the webview (Tauri dev). Cargo limited to 4 jobs for the shared Mac.
desktop-dev:
    cd {{desktop}} && corepack pnpm install --frozen-lockfile && CARGO_BUILD_JOBS=4 corepack pnpm tauri dev --config src-tauri/tauri.dev.conf.json

# Debug desktop bundle (.app on macOS; all formats on CI later). Debug builds are "Yorin Dev" (app.yorin.desktop.dev):
# their own data folder and keychain items, never the release app's.
# Signs the updater bundle with ~/.yorin/desktop-updater.key when it exists; otherwise skips updater artifacts.
desktop-build:
    #!/usr/bin/env bash
    set -euo pipefail
    cd {{desktop}}
    corepack pnpm install --frozen-lockfile
    key="$HOME/.yorin/desktop-updater.key"
    if [ -f "$key" ]; then
      export TAURI_SIGNING_PRIVATE_KEY="$key" TAURI_SIGNING_PRIVATE_KEY_PASSWORD="${TAURI_SIGNING_PRIVATE_KEY_PASSWORD:-}"
      CARGO_BUILD_JOBS=4 corepack pnpm tauri build --debug --bundles app --config src-tauri/tauri.dev.conf.json
    else
      CARGO_BUILD_JOBS=4 corepack pnpm tauri build --debug --bundles app --config src-tauri/tauri.dev.conf.json --config '{"bundle":{"createUpdaterArtifacts":false}}'
    fi

# Desktop: the player spike's test stream server (http://127.0.0.1:8765), for /dev/player.
desktop-streams:
    python3 {{desktop}}/scripts/dev-stream-server.py

# Desktop typecheck, lint, unit tests and production build of the UI.
desktop-check:
    cd {{desktop}} && corepack pnpm check && corepack pnpm lint && corepack pnpm test && corepack pnpm build

# Desktop Rust: fmt check, clippy -D warnings and tests (tests regenerate src/lib/ipc/bindings.ts).
desktop-test-rust:
    cd {{desktop}} && cargo fmt --all --check && cargo clippy -j 4 --workspace --all-targets -- -D warnings && cargo test -j 4 --workspace

# Screenshots of every desktop screen in light and dark into a folder (desktop-web must be running).
desktop-shots out="build-out/desktop-shots":
    cd {{desktop}} && node scripts/screenshots.mjs "{{justfile_directory()}}/{{out}}"

# Re-export the iOS GRDB migrations into apps/desktop/crates/yorin-db/migrations (macOS, Xcode Swift).
desktop-export-schema:
    cd {{desktop}}/crates/yorin-db/tools/export-schema && swift run -j 4 export-schema ../../migrations

# Website (yorin.app) dev server on http://localhost:5180.
web-dev:
    cd {{web}} && corepack pnpm install --frozen-lockfile && corepack pnpm dev

# Website production build into apps/web/build (fetches release data; YORIN_OFFLINE=1 skips it).
web-build:
    cd {{web}} && corepack pnpm install --frozen-lockfile && corepack pnpm build

# Website typecheck, lint, unit tests and production build.
web-check:
    cd {{web}} && corepack pnpm install --frozen-lockfile && corepack pnpm check && corepack pnpm lint && corepack pnpm test && corepack pnpm build
