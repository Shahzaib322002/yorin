# Releasing Yorin (iOS, formerly Shiori)

The iOS apps are sideloaded with SideStore (free Apple ID), so there is no App Store or TestFlight update path.
Each build checks a public GitHub repo for a newer release of itself and hands the IPA to SideStore. This mirrors
the Android app (`apps/android/RELEASING-SHIORI.md`). The app lives in `apps/ios` of the monorepo; paths below are
from the repo root unless they start inside `apps/ios`.

## Builds and their release assets

Both are targets in `apps/ios/project.yml` and build **from the same commit**:

| Target / scheme | Flavor | Bundle ID | Home screen name | `SHIORI_LEGACY_NAME` | `SHIORI_UPDATE_ASSET` (release asset) |
| --- | --- | --- | --- | --- | --- |
| YorinFriends | social | `app.yorin.ios.friends` | Yorin Friends | Shiori Friends | `Yorin-Friends.ipa` |
| Yorin | plain | `app.yorin.ios` | Yorin | Shiori | `Yorin.ipa` |

The two bundle IDs differ, so both apps install side by side. Before the monorepo the targets were `Tachiyomi`
(`Tachiyomi-Friends.ipa`), `ShioriFriends` and `Shiori` (`Shiori-Friends.ipa` / `Shiori.ipa`). Those installs never update to the Yorin builds: a different bundle ID is a
different app, so moving over means a backup from the old app restored into the new one.

Each release also carries **a copy of every IPA named after its bundle ID** (`app.yorin.ios.ipa`,
`app.yorin.ios.friends.ipa`). SideStore needs it: `sidestore://install?url=` takes the app's bundle ID from the file
name of the URL (`AppManager.resolveApp` in SideStore: `url.deletingPathExtension().lastPathComponent`), then
refuses the IPA when its real bundle ID differs ("The bundle ID app.yorin.ios does not match the one specified by
the source (Yorin)"). The `SHIORI_UPDATE_ASSET` name still decides which variant a release is for; the app installs
the `<bundle ID>.ipa` from the **same** release.

One release per build holds all four files: `Yorin.ipa`, `app.yorin.ios.ipa`, `Yorin-Friends.ipa`,
`app.yorin.ios.friends.ipa`. The `-plain` second release of builds 52–53 is gone (the bundle IDs no longer
collide), and the update check no longer accepts the suffix.

## Naming: Yorin brand, Shiori plumbing

Since build 52 the app is called **Yorin** (夜輪, "YOH-rin"; "Your nights, in one ring."), as on Android
(`apps/android/RELEASING-SHIORI.md`). Only what users see changed: the home screen name, the primary icon (Crescent O,
`YorinIcon` in the asset catalog), About, onboarding, What's new and the brand word in UI text.

The home screen name of both targets is the `YORIN_DISPLAY_NAME` build setting in the `ReaderApp` template of
`project.yml` (`Yorin`), which feeds `INFOPLIST_KEY_CFBundleDisplayName`; `Brand.name` reads it. The old names live
on in `SHIORI_LEGACY_NAME` (`Shiori` / `Shiori Friends`, Info.plist key `ShioriLegacyName`), which `Brand.isShiori`
reads. It decides the Friends League profile's `app` (`tachiyomi-ios` unless the legacy name is exactly `Shiori`), so
YorinFriends keeps the old ShioriFriends value and the server sees the same app as before.

The previous icons stay as alternates in both builds under their old set names (`ShioriIcon`, `AppIcon`,
`AppIconLight`, `AppIconBlue`, `AppIconClassic`), so an icon someone picked stays picked.

Since 2026-12-03 the bundle IDs (`app.yorin.ios`, `app.yorin.ios.friends`), targets and schemes (`Yorin`,
`YorinFriends`), release assets (`Yorin.ipa`, `Yorin-Friends.ipa`) and background task IDs (`app.yorin.ios.*`)
carry the new name too. There are no app groups or keychain access groups to migrate. The Friends League session is
in the app's own Keychain, so the new bundle ID starts a new anonymous player.

What other services or data formats depend on keeps its old name on purpose:

- module and type names (`Tachiyomi`, `TachiyomiTests`, `Tachiyomi.xcodeproj`, `Brand.isShiori`, ...),
- `UpdateConfig.repo` (`<old-owner>/shiori-ios`, now `yorinapp/yorin-ios`: GitHub redirects the old name), and the old
  asset names in old releases, which the older builds look for,
- URL schemes and OAuth redirects (`tachiyomi://`, e.g. `tachiyomi://myanimelist-auth`, `tachiyomi://trakt-auth`),
- UserDefaults keys, database and file names, sync folders such as "Shiori Sync", backup formats (`ShioriExtras`,
  app ID `shiori-ios`), and the tracker user agent `Tachiyomi-iOS`,
- the media repository format name "Shiori" (`media.json`), shared with Android and the extension repos.

Release titles can say Yorin (`--title "Yorin $version ($build)"`); the tag scheme and asset names stay as below.

### Flavors

Social (Friends League, Arena, Cards, suggestions) is a compile-time flavor. In `project.yml` the `PlainApp` template
(target Yorin) compiles `App` without `App/Friends`, uses `App/Info.plist` and no xcconfig. The `SocialApp` template
(target YorinFriends) adds `App/Friends`, `Resources/ShioriCards`, `Config/Friends.xcconfig`,
`Config/Friends-Info.plist` (App/Info.plist plus `FriendsSupabaseURL`/`Key` and `UIAppFonts`), sets
`YORIN_DISPLAY_NAME: Yorin Friends` and adds `SHIORI_SOCIAL` to `SWIFT_ACTIVE_COMPILATION_CONDITIONS`.

Shared code reaches social only through the `SocialFeatures` protocol (`App/Shell/SocialFeatures.swift`);
`Social.make()` in `TachiyomiApp.swift` returns `FriendsSocialFeatures` under `SHIORI_SOCIAL` and nil otherwise.
`#if SHIORI_SOCIAL` appears only there and in `Routes.swift`.


**Leak guard.** `apps/ios/scripts/leak-guard.sh <Yorin.app|Yorin.ipa>` fails if the plain build has Supabase hosts,
social type names, the Friends Info.plist keys or the Cards pack, or a wrong update asset, name or bundle ID. It also checks that
`Config/Friends-Info.plist` hasn't drifted from `App/Info.plist`. `build-ipas.sh` runs it on every `Yorin.ipa`.

`SHIORI_UPDATE_ASSET` is a per-target build setting in `project.yml`. It reaches the app as the `ShioriUpdateAsset`
key in the Info.plist (`$(SHIORI_UPDATE_ASSET)`), which `UpdateVariant.assetName()` reads. Without it the app
falls back to `Yorin-Friends.ipa` for `app.yorin.ios.friends` and `Yorin.ipa` otherwise.

Never upload a Friends build under a plain name. `Yorin.ipa` is always the plain Yorin target.

## Update check

`UpdateConfig.repo` in `App/Updater/UpdateRules.swift` is `yorinapp/yorin-ios`. Builds before 0.22.8 ask for
`<old-owner>/shiori-ios`; GitHub redirects the API, release and raw URLs of a transferred repo, so they keep updating
(never create a new repo named `<old-owner>/shiori-ios`: that would break the redirect). Setting it to `OWNER/REPO` turns
the check off. The app requests `https://api.github.com/repos/yorinapp/yorin-ios/releases?per_page=20` without auth
on a cold launch (at most hourly) and on every return to the foreground (at most every 6 hours). Settings → About →
Check for updates always checks. Rate limits and being offline are ignored unless the check was forced.

A build is offered the newest release that:

- is not a draft and not a pre-release,
- has the tag `v<MARKETING_VERSION>-<CURRENT_PROJECT_VERSION>`, e.g. `v0.21.3-51`, with a build number **higher**
  than the installed `CFBundleVersion`,
- carries that build's own asset (table above).

If several newer releases qualify, the sheet shows all their notes, newest first.

The update a check finds is remembered across launches (`app_update_pending`) until it's installed, skipped or
replaced by a newer one. It shows once nothing else is on screen: after onboarding, after What's new has finished
animating away, and not over another sheet or the reader (it waits up to 20 seconds, then tries again on the next
return to the foreground). "Skip this version" hides only that tag, and the next tag is offered again. "Later",
swiping the sheet away or installing keeps it off screen for 6 hours.

"Install with SideStore" opens `sidestore://install?url=<URL of <bundle ID>.ipa in the same release>`. If SideStore
isn't installed it tries `altstore://install?url=...`, and then opens the release page in Safari. A release without
the `<bundle ID>.ipa` copy opens only the release page, because SideStore would refuse it.

### SideStore sources

Each variant also has an AltStore-format source, so SideStore can list Yorin and update it itself. Settings → About
→ "Add Yorin to SideStore" opens `sidestore://source?url=…` for this build's file:

| Build | Source |
| --- | --- |
| Yorin Friends | `https://raw.githubusercontent.com/yorinapp/yorin-ios/main/sidestore/yorin-friends.json` |
| Yorin | `https://raw.githubusercontent.com/yorinapp/yorin-ios/main/sidestore/yorin.json` |

(Installed builds still open the `<old-owner>/shiori-ios` URL of the same file, which redirects.)

They are separate files so someone can add only the build they use. The old `tachiyomi-friends.json`,
`shiori-friends.json` and `shiori.json` stay as they are for the old bundle IDs. They are v1 sources
(no `version` key), so SideStore skips its permission review. SideStore does check `version`, `buildVersion` and
`size` against the IPA, so regenerate them from the published release with `apps/ios/scripts/make_sidestore_source.py`
(step 4), never by hand. The icon is the Crescent O (`sidestore/yorin-icon.png`, copied from `YorinIcon`).
`python3 apps/ios/scripts/test_make_sidestore_source.py` tests the script.

### Builds 51 and 52

Their "Install with SideStore" links to `Tachiyomi-Friends.ipa`, `Shiori-Friends.ipa` or `Shiori.ipa`. Current
SideStore turns that into the bundle ID `Tachiyomi-Friends`, `Shiori-Friends` or `Shiori` and refuses the IPA. No
upload can fix that, since the file name is in the link. (SideStore 0.6.2 and older read the bundle ID from the IPA
and are fine.) Update those once by hand, after which the in-app button works:

- in SideStore, My Apps → + → paste the link to the bundle-ID-named IPA from the
  release, or
- download the variant's IPA from the release page in Safari and share it to SideStore (a local file is read for
  its real bundle ID), or
- add the variant's source (table above) and update from SideStore.

## Versioning

`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` live in `apps/ios/project.yml` (template `ReaderApp`) and are
shared by both targets. Keep the build number in step with the Android `versionCode`:

```sh
apps/ios/scripts/bump-ios-build.sh 52           # build only
apps/ios/scripts/bump-ios-build.sh 52 0.21.4    # build and marketing version
```

The script edits `apps/ios/project.yml` and reruns `xcodegen`. Commit the bump on `main`.

**Every release bumps the marketing version too** (from build 62, 0.22.0; then 0.22.1, 0.22.2, …; a big release may
go to the next minor). SideStore offers an update only when `version` changes and ignores `buildVersion`, so a
release that keeps 0.21.3 shows in the source but never as an update. Android's `versionName` follows the same
number. The in-app updater compares build numbers and works either way.

## Steps

1. Bump the build (above) and commit.
2. Build both IPAs and their bundle-ID copies into `build-out/ios/` from that one commit. They are unsigned because
   SideStore re-signs on install, and the plain `Yorin.ipa` must pass the leak guard (the script runs it):

   ```sh
   just build-ios        # = apps/ios/scripts/build-ipas.sh [YorinFriends Yorin]
   ```

   The script first builds the torrent library (`apps/ios/scripts/build-torrent-core.sh ios`: Rust, the
   `aarch64-apple-ios` target, `cargo build --locked --release`), so the Mac needs rustup with that target
   (`apps/ios/README.md`, "Torrent streaming").

3. Publish to the public releases repo as one release with all four files (`Yorin.ipa`, `app.yorin.ios.ipa`,
   `Yorin-Friends.ipa`, `app.yorin.ios.friends.ipa`):

   ```sh
   version=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' apps/ios/project.yml)
   build=$(sed -n 's/^ *CURRENT_PROJECT_VERSION: //p' apps/ios/project.yml)
   /opt/homebrew/bin/gh release create "v$version-$build" build-out/ios/*.ipa \
     --repo yorinapp/yorin-ios --title "Yorin $version ($build)" --notes "What changed" --latest
   ```

   The notes are shown as Markdown in the update sheet (headings, bullet lists, bold, italics, code and links).

4. Regenerate the SideStore sources from the published releases and commit them **locally** with the noreply
   author. Never create commits through the GitHub web UI or the contents API (`gh api …/contents`): they carry the
   account's real email.

   ```sh
   [ -d ../yorin-ios ] || git clone git@github.com:yorinapp/yorin-ios.git ../yorin-ios
   git -C ../yorin-ios pull --ff-only
   apps/ios/scripts/make_sidestore_source.py --out ../yorin-ios/sidestore "v$version-$build"
   git -C ../yorin-ios add sidestore
   git -C ../yorin-ios -c user.name=Yorin -c user.email=yorinapp@users.noreply.github.com \
     commit -m "SideStore sources: Yorin $version ($build)"
   git -C ../yorin-ios push origin main
   ```

If only one variant needs a release, upload only its IPA and its `<bundle ID>.ipa` copy, and regenerate the sources
from that tag (variants missing from it keep their file). The other builds skip the release because their asset is
missing.

## Releasing from the monorepo

**Primary:** `.github/workflows/release-ios.yml` in the public `yorinapp/yorin` (`docs/RELEASING.md` section 0). On
the tag `ios-v<MARKETING_VERSION>-<CURRENT_PROJECT_VERSION>` (or Run workflow on `main`), after the owner approves the
`release` environment, a GitHub-hosted `xcode-27` runner (macOS 27, Xcode 27.x; the `release` environment's variable
`YORIN_XCODE` pins a version) does steps 2–4 above: it writes the git-ignored `Config/Friends.local.xcconfig`, `Config/Account.local.xcconfig`
and `Secrets.xcconfig` from the environment's secrets and variables, installs Rust with the `aarch64-apple-ios` target (Cargo registry and
`apps/ios/TorrentCore/target` cached by `Cargo.lock`), runs `apps/ios/scripts/build-ipas.sh` (the torrent library, xcodegen,
unsigned builds, the leak guard on `Yorin.ipa`), publishes the four IPAs with the notes in
`release-notes/ios-<build>.md`, and commits the regenerated SideStore sources to `yorinapp/yorin-ios` `main` as
`Yorin <yorinapp@users.noreply.github.com>`.

**Fallback:** the manual steps above, run from the monorepo root of `yorin-private`.
