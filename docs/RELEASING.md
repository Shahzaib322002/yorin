# Releasing Yorin from the monorepo

The interim procedure until the release and public-export workflows exist (phases 3–4 of
`docs/PLATFORM_ARCHITECTURE.md`). Every step that pushes or publishes is run by the user. The detailed platform guides
are `docs/RELEASING-IOS.md`, `apps/android/RELEASING-SHIORI.md` and `docs/RELEASING-DESKTOP.md`; this page says what changed with the monorepo.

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

Private tags in this repo: `ios/v<version>-<build>` and `android/v<version>-<build>`. Public tags stay
`v<version>-<build>` in the release repos (`yorinapp/yorin-ios`, `yorinapp/yorin-android`), as the in-app updaters parse them.
