# Releasing Yorin from the monorepo

**Primary path (since 2026-12): the release workflows in the public `yorinapp/yorin`**, on GitHub-hosted runners
(free for public repos), each gated by the owner's approval of the `release` environment (section 0). The manual
steps in sections 1–5 stay as the fallback, as does `.github/workflows/desktop-release.yml` on the self-hosted
runners in `yorinapp/yorin-private` (`docs/SELF_HOSTED_RUNNERS.md`). Every step that pushes, tags or approves is run
by the owner. The detailed platform guides are `docs/RELEASING-IOS.md`, `apps/android/RELEASING-SHIORI.md` and
`docs/RELEASING-DESKTOP.md`.

## 0. Release workflows in `yorinapp/yorin` (primary)

| Workflow | Tag | Builds on | Publishes to |
| --- | --- | --- | --- |
| `release-ios.yml` | `ios-v<MARKETING_VERSION>-<CURRENT_PROJECT_VERSION>` | `xcode-27` (macOS 27, Xcode 27.x) | release `v<version>-<build>` on `yorinapp/yorin-ios` (4 IPAs), then the SideStore sources on its `main` |
| `release-android.yml` | `android-v<versionName>-<versionCode>` | `ubuntu-24.04`, JDK 21 | release `v<name>-<code>` on `yorinapp/yorin-android` (4 APKs) |
| `release-desktop.yml` | `desktop-v<version>` | `macos-26` (arm64 + x64 cross), `windows-2025`, `ubuntu-22.04` | `v<version>` on `yorinapp/yorin-desktop` with `latest.json`, published as latest |

Each runs on a matching tag push or from Actions › *workflow* › Run workflow on `main`, never on pull requests.
`dry_run` (Run workflow only) builds without publishing and keeps the builds as run artifacts for 3 days; on a public
repo any signed-in GitHub user can download those, so dry-run only what you'd release anyway. Every job checks
`github.repository == 'yorinapp/yorin'` (forks and `yorin-private` skip them), runs on GitHub-hosted runners only, and
starts with a read-only `GITHUB_TOKEN`. Every job that sees a secret uses the `release` environment, so it waits for
your approval: once for iOS, once for Android, twice for desktop (the four builds, then the publish job). A tag that
doesn't match the version in the code, a release that already exists, or missing release notes stop the run before
anything is built or published.

### 0.1 Cutting a release

1. **In `yorin-private`:** bump the versions (section 1; desktop: `apps/desktop/scripts/set-version.sh <version>`), add
   the in-app What's new entries, and write the release notes (Markdown, shown in the apps' update sheets):

   | Platform | Notes file |
   | --- | --- |
   | iOS | `release-notes/ios-<CURRENT_PROJECT_VERSION>.md`, e.g. `release-notes/ios-71.md` |
   | Android | `release-notes/android-<versionCode>.md`, e.g. `release-notes/android-68.md` |
   | Desktop | `apps/desktop/RELEASE_NOTES.md` (bullets for this release, as before) |

   Commit on `main`.
2. **Export to public:** `docs/GOING-PUBLIC.md` section 4 (a new squashed commit on top of the public `main`).
3. **Start the release** from the export clone (tags go on the exported commit), one tag per platform:

   ```sh
   v=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' apps/ios/project.yml)
   b=$(sed -n 's/^ *CURRENT_PROJECT_VERSION: //p' apps/ios/project.yml)
   git tag "ios-v$v-$b" && git push origin "ios-v$v-$b"

   code=$(sed -n 's/^ *versionCode = //p' apps/android/app/build.gradle.kts)
   name=$(sed -n 's/^ *versionName = "\(.*\)"/\1/p' apps/android/app/build.gradle.kts)
   git tag "android-v$name-$code" && git push origin "android-v$name-$code"

   d=$(jq -r .version apps/desktop/src-tauri/tauri.conf.json)
   git tag "desktop-v$d" && git push origin "desktop-v$d"
   ```

   Or without a tag (and for a dry run): `gh workflow run release-ios.yml --repo yorinapp/yorin --ref main -f dry_run=true`
   (likewise `release-android.yml`, `release-desktop.yml`).
4. **Approve:** the run waits at "Waiting for review". Actions › the run › **Review deployments** › tick `release` ›
   **Approve and deploy**. Desktop asks again before its publish job.
5. Nothing else: every release is published by its workflow (desktop included, as the latest release), and
   `deploy-website.yml` then rebuilds and deploys yorin.app with the new versions.

Watch it with `gh run list --repo yorinapp/yorin --limit 5` and `gh run watch --repo yorinapp/yorin <run id>`.

### 0.2 One-time setup (owner)

Run these once, from any machine logged in to `gh` as the owner. Values are never typed on the command line: `gh`
prompts for them or reads a file.

**a. The release token** (`YORIN_RELEASE_TOKEN`): github.com › Settings › Developer settings › Personal access tokens ›
Fine-grained tokens › Generate new token. Resource owner **yorinapp**; Repository access **Only select repositories**:
`yorinapp/yorin-ios`, `yorinapp/yorin-android`, `yorinapp/yorin-desktop`; Repository permissions **Contents: Read and
write** (Metadata: Read is added automatically), nothing else. Note the expiry date: releases fail with 401 after it.
If `yorin-ios`'s `main` is protected, allow this token's pushes (the SideStore sources commit).

**b. The `release` environment** with you as the required reviewer, deployable only from `main` and `*-v*` tags:

```sh
gh api -X PUT repos/yorinapp/yorin/environments/release --input - <<EOF
{
  "reviewers": [{ "type": "User", "id": $(gh api user --jq .id) }],
  "prevent_self_review": false,
  "can_admins_bypass": false,
  "deployment_branch_policy": { "protected_branches": false, "custom_branch_policies": true }
}
EOF
gh api -X POST repos/yorinapp/yorin/environments/release/deployment-branch-policies -f name=main -f type=branch
gh api -X POST repos/yorinapp/yorin/environments/release/deployment-branch-policies -f name='*-v*' -f type=tag
gh api repos/yorinapp/yorin/environments/release --jq '{reviewers: [.protection_rules[].reviewers[]?.reviewer.login], branch_policy: .deployment_branch_policy}'
```

(`prevent_self_review` stays false: you start the run and approve it yourself.)

**c. Secrets in the environment** (names only here; each command prompts or reads the file):

```sh
e=(--repo yorinapp/yorin --env release)
gh secret set YORIN_RELEASE_TOKEN "${e[@]}"                                   # the token from (a)
gh secret set TAURI_SIGNING_PRIVATE_KEY "${e[@]}" < ~/.yorin/desktop-updater.key
base64 -i ~/.android/debug.keystore | gh secret set ANDROID_SIGNING_KEYSTORE_B64 "${e[@]}"
gh secret set FRIENDS_SUPABASE_URL "${e[@]}"                                  # https://<league ref>.supabase.co
gh secret set FRIENDS_SUPABASE_KEY "${e[@]}"                                  # the League's publishable key
gh secret set TMDB_READ_TOKEN "${e[@]}"                                       # optional (iOS and Android)
# optional, desktop only: TAURI_SIGNING_PRIVATE_KEY_PASSWORD and the APPLE_* secrets (docs/RELEASING-DESKTOP.md §7)
gh secret list "${e[@]}"
```

The keystore is the Android release key: every installed Yorin APK was signed with it, so never replace it with a
new one (installs would stop updating).

**d. Variables in the environment** (public values):

```sh
gh variable set YORIN_ACCOUNT_URL "${e[@]}"            # https://<account ref>.supabase.co (the Yorin account backend)
gh variable set YORIN_ACCOUNT_KEY "${e[@]}"            # its publishable key
# optional: the Android signing certificate, checked against every APK
keytool -list -v -keystore ~/.android/debug.keystore -storepass android -alias androiddebugkey | sed -n 's/^[[:space:]]*SHA256: //p' \
  | gh variable set ANDROID_CERT_SHA256 "${e[@]}"
# optional: pin the Xcode of the xcode-27 image, e.g. 27.2 (default: the image's default Xcode)
# gh variable set YORIN_XCODE "${e[@]}" --body 27.2
gh variable list "${e[@]}"
```

**e. Allowed actions**: if the repo allows selected actions only (`docs/GOING-PUBLIC.md` section 5), the release
workflows also need `actions/setup-java`, `actions/upload-artifact` and `actions/download-artifact`:

```sh
gh api -X PUT repos/yorinapp/yorin/actions/permissions/selected-actions --input - <<'EOF'
{ "github_owned_allowed": false, "verified_allowed": false,
  "patterns_allowed": ["actions/checkout@*", "actions/setup-node@*", "actions/setup-java@*",
    "actions/upload-artifact@*", "actions/download-artifact@*", "pnpm/action-setup@*",
    "dtolnay/rust-toolchain@*", "Swatinem/rust-cache@*"] }
EOF
```

**f. Try it:** dry-run each workflow once (`gh workflow run … -f dry_run=true`, approve) and check the artifacts.

Secrets set on the repository instead of the environment would reach jobs without approval: keep them all in
`release`. `pr-checks.yml` never names the environment, and fork pull requests get no secrets at all.

## Manual release (fallback)

Sections 1–5: building on the Mac and publishing by hand, for when the workflows can't run. Section 1 (versions) is
also step 1 of the workflow path.

## 1. Version

One product version, per-platform build numbers kept equal:

```sh
apps/ios/scripts/bump-ios-build.sh 55            # iOS: apps/ios/project.yml
# Android: versionCode/versionName in apps/android/app/build.gradle.kts, as RELEASING-SHIORI.md says
git commit -am "Build 55"
```

## 2. iOS: both IPAs from one commit

There is no `friends` branch any more: `YorinFriends` and `Yorin` build from the same commit.

```sh
just build-ios          # = apps/ios/scripts/build-ipas.sh → build-out/ios/
```

It writes `Yorin.ipa`, `Yorin-Friends.ipa` and their bundle-ID copies `app.yorin.ios.ipa` and
`app.yorin.ios.friends.ipa` (SideStore installs those), and fails if the plain `Yorin.ipa` doesn't pass the leak
guard. Publish all four as one release:

```sh
version=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' apps/ios/project.yml)
build=$(sed -n 's/^ *CURRENT_PROJECT_VERSION: //p' apps/ios/project.yml)
/opt/homebrew/bin/gh release create "v$version-$build" build-out/ios/*.ipa \
  --repo yorinapp/yorin-ios --title "Yorin $version ($build)" --notes "What changed" --latest
```

## 3. Android: APKs from `apps/android`, releases on `yorinapp/yorin-android`

Android is developed only in `apps/android`; the old `mihon` repo, its `friends`/`shiori-public` branches and its
`build-out/` are retired. All four APKs come from one commit and keep their asset names, which the in-app updater looks
for (`apps/android/RELEASING-SHIORI.md`):

```sh
# versionCode (always) and versionName in apps/android/app/build.gradle.kts, committed (section 1)
just release-android-apks       # = apps/android/scripts/build-shiori.sh all → build-out/android/
```

It runs Gradle once per flavour (`-Pshiori.social=true`, then `false`), one run at a time, never stops the daemon, and
writes `Yorin-Friends-arm64.apk`, `Yorin-Friends-armeabi-v7a.apk`, `Yorin-arm64.apk` and `Yorin-armeabi-v7a.apk`
to `build-out/android/`, checking each APK's applicationId (`app.yorin.friends` / `app.yorin`). With no keystore
configured the builds sign with `~/.android/debug.keystore`, which **is** the release key: build on the Mac that has
it. Never run it while an iOS build is running. Copy `apps/android/account.local.properties` from the main checkout
into a new worktree first (the script warns when it's missing).

The plain APKs stay free of the social features exactly as before: `-Pshiori.social=false` builds `app.yorin` with no
Friends server config, so the Arena, Cards, suggestions, recaps and the Cards shortcut are not there.

Publish (user-run, from the monorepo root; write the notes to `notes.md` first):

```sh
code=$(sed -n 's/^ *versionCode = //p' apps/android/app/build.gradle.kts)
name=$(sed -n 's/^ *versionName = "\(.*\)"/\1/p' apps/android/app/build.gradle.kts)
/opt/homebrew/bin/gh release create "v$name-$code" \
  build-out/android/Yorin-Friends-arm64.apk build-out/android/Yorin-Friends-armeabi-v7a.apk \
  build-out/android/Yorin-arm64.apk build-out/android/Yorin-armeabi-v7a.apk \
  --repo yorinapp/yorin-android --target main --title "Yorin $name ($code)" -F notes.md --latest
git tag "android/v$name-$code" && git push origin "android/v$name-$code"
```

## 4. Android public source: none in the release repo any more

The `shiori-public` squashed push is retired. `yorinapp/yorin-android` is a **releases-only** repo: its `main` holds a
README that points to the source, and every release tags that `main` (`--target main` above). The source is published
by the monorepo itself, `yorinapp/yorin` (`apps/android`), when it goes public (plan phase 4, public export with the
noreply author below). Until then the old squashed source stays in `yorin-android`'s history, and Mihon's Apache-2.0
licence doesn't require publishing source for each release.

One-time switch of `yorin-android` to releases-only (user-run; a normal commit on top, no force push, so earlier
release tags and the old source history stay intact):

```sh
git clone git@github.com:yorinapp/yorin-android.git /tmp/yorin-android && cd /tmp/yorin-android
git rm -rq . && git checkout HEAD -- LICENSE
cat > README.md <<'EOF'
# Yorin for Android

Releases only: download `Yorin-arm64.apk` (or `Yorin-armeabi-v7a.apk` on 32-bit devices such as Android TVs) from
[Releases](https://github.com/yorinapp/yorin-android/releases/latest). Installed apps update themselves from here.

The source lives in [yorinapp/yorin](https://github.com/yorinapp/yorin) under `apps/android` (public soon). Yorin for
Android is based on [Mihon](https://github.com/mihonapp/mihon), Apache-2.0 (see LICENSE).
EOF
git add README.md LICENSE
git -c user.name=Yorin -c user.email=yorinapp@users.noreply.github.com commit -m "Releases only; source in yorinapp/yorin"
git log -1 --format='%an <%ae> / %cn <%ce>'     # must show only the noreply address
git push origin main
```

Apps built before the move still ask for `<old-owner>/shiori-android` and `<old-owner>/shiori-ios`; GitHub redirects the
moved repos, so they keep updating. Never create a new repo under an old name (`<old-owner>/shiori-android`, `<old-owner>/shiori-ios`): that
would break the redirect.

## Public commit author

Everything pushed to a public repo (release-repo commits, SideStore sources, the future public export of this repo) is
authored and committed as `Yorin <yorinapp@users.noreply.github.com>` only, set per command
(`git -c user.name=Yorin -c user.email=yorinapp@users.noreply.github.com …`) or with `GIT_AUTHOR_*`/`GIT_COMMITTER_*`.
Check with `git log -1 --format='%an <%ae> / %cn <%ce>'` before pushing. Never commit through the GitHub web UI or the
contents API: those carry the account's real email.

## 5. Tags

Release-workflow tags in the public `yorinapp/yorin`: `ios-v<version>-<build>`, `android-v<name>-<code>`,
`desktop-v<version>` (section 0). Private tags in this repo (manual path): `ios/v<version>-<build>` and
`android/v<version>-<build>`. Public tags stay `v<version>-<build>` in the release repos (`yorinapp/yorin-ios`,
`yorinapp/yorin-android`) and `v<version>` in `yorinapp/yorin-desktop`, as the in-app updaters parse them; the
workflows create those.
