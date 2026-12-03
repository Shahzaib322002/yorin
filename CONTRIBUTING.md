# Contributing to Yorin

Thanks for helping. Yorin (夜輪) is a manga, anime, movie and TV reader for iOS, Android and desktop, plus the
yorin.app website. This page says how to build each app from a clean clone, what the project will and won't accept,
and how pull requests are checked.

By taking part you agree to the [Code of Conduct](CODE_OF_CONDUCT.md). Security problems go through
[SECURITY.md](SECURITY.md), never a public issue.

## Content policy: no sources, no default repos

The apps ship with **no sources and no default source or extension repositories**. They are readers: what they read
comes from extension repositories that the user adds themselves, and those repositories live outside this repo.

- Don't add built-in sources, scrapers for specific sites, preinstalled or suggested repository URLs, or one-tap
  "add repo" buttons for a particular repo.
- Don't commit content captured from third-party sites (pages, images, API responses). Test fixtures must be
  synthetic or minimal and hand-written.
- Issues and PRs asking for a specific site, or that link to one, are closed.

## Repository layout

| Path | What |
| --- | --- |
| `apps/ios` | iOS app (SwiftUI, XcodeGen, local package `Packages/MangaKit`) |
| `apps/android` | Android app (phones and Android TV), forked from [Mihon](https://github.com/mihonapp/mihon) |
| `apps/desktop` | Desktop app (Tauri 2 + Svelte 5) for Windows, macOS and Linux |
| `apps/web` | The yorin.app website (SvelteKit, static) |
| `backend` | Supabase migrations and edge functions |
| `contracts/fixtures` | Golden fixtures every platform must pass |
| `docs` | Plans and release guides |

Tasks run through [just](https://github.com/casey/just): `brew install just` (or `cargo install just`), then `just`
lists them. Run the commands below from the repo root.

## Build from a clean clone

You never need the maintainer's secrets. Everything that is git-ignored is optional, and the apps build and run
without it (some features are then switched off). Tracked `*.example` files show what can go in each ignored file.

### iOS (`apps/ios`)

Requirements: macOS with the Xcode and Swift versions in [`apps/ios/README.md`](apps/ios/README.md), and
`brew install xcodegen swiftlint swiftformat`.

```sh
swift test --package-path apps/ios/Packages/MangaKit   # fast loop: the package's parser and unit tests
just gen-ios                                            # generates apps/ios/Tachiyomi.xcodeproj (not committed)
```

Then open `apps/ios/Tachiyomi.xcodeproj` and run the `Yorin` scheme on a simulator, or from the command line:

```sh
cd apps/ios
xcodebuild build -project Tachiyomi.xcodeproj -scheme Yorin \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
```

Unit tests: `just test-ios <simulator UDID>` (`xcrun simctl list devices` shows the UDIDs).

There are two targets from the same code: `Yorin` (plain, public) and `YorinFriends` (adds the social features,
compiled in with `SHIORI_SOCIAL`). Work against `Yorin` unless you are changing social code.

Optional local files, both git-ignored and included with `#include?`, so the build works without them:

| Copy | To | For |
| --- | --- | --- |
| `apps/ios/Secrets.xcconfig.example` | `apps/ios/Secrets.xcconfig` | `TMDB_READ_TOKEN` (richer movie and TV pages) |
| `apps/ios/Config/Friends.local.xcconfig.example` | `apps/ios/Config/Friends.local.xcconfig` | Your own Friends backend (`YorinFriends` only, see "Accounts backend") |

To run on your own device, pick your team under Signing & Capabilities and change the bundle identifier (the
`app.yorin.*` IDs are registered to the maintainer). Don't commit either change.

### Android (`apps/android`)

Requirements: JDK 21 and the Android SDK. Tell Gradle where the SDK is with `ANDROID_HOME`, or an
`apps/android/local.properties` containing `sdk.dir=...` (git-ignored, your own file).

```sh
cd apps/android
./gradlew -Pshiori.social=false :app:assembleDebug   # plain build
./gradlew -Pshiori.social=true  :app:assembleDebug   # Friends build
./gradlew check                                       # what CI and reviewers expect to pass
```

Debug builds are signed with your own `~/.android/debug.keystore`, which Android Studio and Gradle create on first
use (release builds reuse that key, so run a debug build first on a fresh machine). No keystore or signing
properties from the maintainer are needed, and no build includes analytics or crash reporting. The Friends build reads its backend
from `friends.supabaseUrl` and `friends.supabaseKey` in `local.properties` (or `-P`); without them it builds with
those screens hidden, and with them it must point at your own backend (see "Accounts backend"). `just build-android` makes
the release APKs the way releases do; it is meant for the maintainer's Mac (it expects JDK 21 at
`/usr/libexec/java_home` and the SDK at `~/Library/Android/sdk`).

`apps/android` began as a Mihon fork but no longer follows upstream Mihon. Read
[`apps/android/AGENTS.md`](apps/android/AGENTS.md) for the code conventions.

### Desktop (`apps/desktop`)

Requirements: Node 24 with corepack (`corepack enable` once), Rust stable through rustup, and on Linux the Tauri
system packages (WebKitGTK 4.1; on Ubuntu `libwebkit2gtk-4.1-dev libayatana-appindicator3-dev librsvg2-dev patchelf`).

```sh
just desktop-web        # the UI in a browser with Tauri mocked, http://localhost:5174 (fastest loop)
just desktop-dev        # the real app: Rust plus the webview
just desktop-check      # typecheck, lint, unit tests, production UI build
just desktop-test-rust  # cargo fmt, clippy -D warnings, cargo test (also regenerates src/lib/ipc/bindings.ts)
just desktop-build      # debug app bundle ("Yorin Dev", its own data folder)
```

`desktop-build` skips the updater artifacts when there is no updater key, which is the normal case for contributors.
The video player loads LGPL libmpv at runtime when it is present (`apps/desktop/scripts/fetch-libmpv.sh`) and falls
back to hls.js otherwise. If you change a Tauri command, commit the regenerated `bindings.ts`. More in
[`apps/desktop/README.md`](apps/desktop/README.md).

### Website (`apps/web`)

Requirements: Node 24 with corepack.

```sh
just web-dev     # http://localhost:5180
just web-check   # typecheck, lint, unit tests, production build
```

The build reads the public GitHub releases; `YORIN_OFFLINE=1` skips that. More in
[`apps/web/README.md`](apps/web/README.md).

## Accounts backend

Accounts, sync and the Friends features talk to a Supabase backend. See
[`backend/yorin/README.md`](backend/yorin/README.md) for how to set one up and point the apps at it. **Forks and
local builds must use their own backend project**, never the maintainer's: set your own URL and publishable key
through the override files above, or leave them empty to build with those features off.

## Pull requests

- Open an issue first for anything bigger than a small fix, so we can agree on the approach.
- One topic per PR. Keep the plain apps free of social code: on iOS it reaches shared screens only through
  `SocialFeatures` (`apps/ios/App/Shell/SocialFeatures.swift`), and the plain build must pass
  `apps/ios/scripts/leak-guard.sh`.
- Changing `contracts/` means every platform that reads it has to pass again (iOS `MediaCoreTests` and
  `MediaFixtureExportTests`, Android unit tests). Say in the PR which ones you ran.
- Never change the Android applicationIds, iOS bundle IDs, URL schemes or release asset names: installed apps update
  in place from them.
- Run the checks for what you touched before opening the PR (the commands above). The "PR checks" workflow runs the
  desktop, website and MangaKit checks on GitHub-hosted runners; a maintainer approves the run for first-time
  contributors.
- Don't commit secrets, personal backups (`*.tachibk`), generated Xcode projects or build output.

## Licences

Each app keeps its own licence and third-party notices: `apps/android/LICENSE` (Apache 2.0, from Mihon),
`apps/ios/NOTICE`, `apps/desktop/THIRD_PARTY.md`, `apps/web/THIRD_PARTY.md`. By contributing you agree that your
contribution is licensed under the licence of the part of the repo it changes.
