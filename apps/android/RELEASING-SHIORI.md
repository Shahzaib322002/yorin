# Releasing Yorin (Android, formerly Shiori)

There are two builds from the same code. Both are R8-minified `release` builds, signed with the standard Android
debug key (`~/.android/debug.keystore`) like the debug builds shipped up to 44, so they update those in place:

| Build | Gradle | applicationId | Launcher name | Release assets |
| --- | --- | --- | --- | --- |
| Yorin Friends (social) | default | `app.yorin.friends` | Yorin Friends | `Yorin-Friends-arm64.apk`, `Yorin-Friends-armeabi-v7a.apk` |
| Yorin (no social) | `-Pshiori.social=false` | `app.yorin` | Yorin | `Yorin-arm64.apk`, `Yorin-armeabi-v7a.apk` |

The `armeabi-v7a` APKs are for 32-bit devices, mostly Android TVs; everything else takes `arm64`.

The plain build gets no Supabase config, so the Arena, Cards, suggestions, recaps and their settings stay hidden,
and it has no "Yorin Cards" launcher shortcut.

Both builds need the Yorin account backend in the git-ignored `account.local.properties` (README, "Yorin account
backend"); without it the build warns `Yorin account is not configured` and the account feature is hidden. A new
worktree has no copy: copy it from the main checkout before building a release.

## Naming: Yorin brand, Shiori plumbing

Since versionCode 52 the app is called **Yorin** (夜輪, "YOH-rin"; "Your nights, in one ring."), and the social
build **Yorin Friends**. Only what users see changed: launcher names (`launcher_name` in `app/build.gradle.kts`), the
icon, splash, About, What's new and the brand word in the base strings. Everything an installed app or its data
depends on keeps the Shiori (or Mihon) name on purpose, so existing installs keep updating with nothing lost:

- applicationIds `app.yorin.friends` and `app.yorin`, and the signing key,
- `SHIORI_UPDATE_REPO` (`<old-owner>/shiori-android`, now `yorinapp/yorin-android`, reached through GitHub's redirect)
  and the release asset names `Yorin-Friends-arm64.apk`,
  `Yorin-arm64.apk` and their `-armeabi-v7a.apk` twins: the updater of every installed build looks for exactly
  these,
- the `-Pshiori.social` flag, `scripts/build-shiori.sh` and this file's name,
- URL schemes and OAuth redirects (`mihon://`, `tachiyomi://`, e.g. `mihon://myanimelist-auth`), shortcut actions
  (`app.yorin.*`), backup formats (`ShioriExtras`, app ID `shiori-android`), preference keys, database names,
  folders such as "Shiori Cards", and package and class names,
- the media repository format name "Shiori format", which iOS and the extension repos share.

Release titles can say Yorin (`--title "Yorin $name ($code)"`); the tag scheme and asset names stay as below.

## Update check

Both builds list `https://api.github.com/repos/<SHIORI_UPDATE_REPO>/releases?per_page=20` every time they come to
the foreground. `SHIORI_UPDATE_REPO` is a BuildConfig field in `app/build.gradle.kts` (`yorinapp/yorin-android`; builds before 0.22.6 ask for
`<old-owner>/shiori-android`, which GitHub redirects; `OWNER/REPO` turns the check off).

A build is offered the newest release that:

- is not a draft and not a pre-release,
- has the tag `v<versionName>-<versionCode>`, e.g. `v0.21.3-40`, with a versionCode **higher** than the installed one,
- has that build's own asset (table above), signed with the same key as the installed app. A device whose first ABI
  (`Build.SUPPORTED_ABIS[0]`) is `armeabi-v7a` takes the `-armeabi-v7a.apk` asset and falls back to the `-arm64.apk`
  one for releases without it; every other device takes `-arm64.apk`.

The release notes (body) are shown in the update dialog as Markdown.

## Scheme

Every release carries **both builds, each for both ABIs**, tag `v<versionName>-<versionCode>`, and all four APKs
share the versionCode:

- `Yorin-Friends-arm64.apk` and `Yorin-Friends-armeabi-v7a.apk`: Yorin Friends (`app.yorin.friends`),
- `Yorin-arm64.apk` and `Yorin-armeabi-v7a.apk`: plain Yorin (`app.yorin`).

Never upload the Friends build under the plain name: `Yorin-arm64.apk` is always the plain build. If only the plain
build ever needs a release of its own, tag it `v<versionName>-<versionCode>-plain` with only the plain APKs;
Friends skips it because its asset is missing.

## Steps

**Primary:** `.github/workflows/release-android.yml` in the public `yorinapp/yorin` (`docs/RELEASING.md` section 0).
Bump the versions and write `release-notes/android-<versionCode>.md` in `yorin-private`, export, push the tag
`android-v<versionName>-<versionCode>` (or Run workflow on `main`) and approve the `release` environment. A
GitHub-hosted `ubuntu-24.04` runner with JDK 21 restores the release key to `~/.android/debug.keystore` from the
`ANDROID_SIGNING_KEYSTORE_B64` secret (no `keystore.properties`, no `MIHON_GITHUB_RELEASE`, so the signing config is
the same as on the Mac), writes `local.properties` (`friends.supabaseUrl`, `friends.supabaseKey`) and
`account.local.properties` from the environment, runs `scripts/build-shiori.sh all` under zsh, checks every APK's
applicationId (aapt2) and signing certificate (apksigner), and runs step 3 below.

**Fallback:** the manual steps below, on the Mac that has the key.

Releases are built in the monorepo (`yorinapp/yorin`, this folder is `apps/android`) and published to the
releases-only repo `yorinapp/yorin-android`. The old `mihon` repo and its `shiori-public` squash are retired;
`docs/RELEASING.md` (sections 3 and 4) has the full sequence.

1. Bump `versionCode` (always) and `versionName` (if wanted) in `app/build.gradle.kts`, and commit.
2. From the monorepo root run `just release-android-apks` (= `scripts/build-shiori.sh all`); it writes
   `Yorin-Friends-arm64.apk`, `Yorin-Friends-armeabi-v7a.apk`, `Yorin-arm64.apk` and `Yorin-armeabi-v7a.apk` to
   the monorepo's `build-out/android/`. Signing: with no keystore configured, Gradle signs with
   `~/.android/debug.keystore`, which is the release key every installed build was signed with.
3. Publish (user-run, from the monorepo root):

```sh
code=$(sed -n 's/^ *versionCode = //p' apps/android/app/build.gradle.kts)
name=$(sed -n 's/^ *versionName = "\(.*\)"/\1/p' apps/android/app/build.gradle.kts)
gh release create "v$name-$code" \
  build-out/android/Yorin-Friends-arm64.apk build-out/android/Yorin-Friends-armeabi-v7a.apk \
  build-out/android/Yorin-arm64.apk build-out/android/Yorin-armeabi-v7a.apk \
  --repo yorinapp/yorin-android --target main --title "Yorin $name ($code)" -F notes.md --latest
```

Skipping a version in the dialog hides only that tag; the next tag is offered again.
