# Releasing Yorin Desktop

Yorin Desktop (`apps/desktop`) ships from `.github/workflows/release-desktop.yml` in the **public** `yorinapp/yorin`
(GitHub-hosted runners, gated by the owner's approval of the `release` environment; `docs/RELEASING.md` section 0) to a
release on the public `yorinapp/yorin-desktop` repo, published as the latest release once every file and `latest.json`
are uploaded. The fallback is `.github/workflows/desktop-release.yml`
in the private `yorinapp/yorin-private`, on the self-hosted runners (`docs/SELF_HOSTED_RUNNERS.md`); its secrets are
repository secrets there (`YORIN_DESKTOP_RELEASE_TOKEN` instead of `YORIN_RELEASE_TOKEN`) and Linux builds only with
`YORIN_LINUX_BUILD` (section 1.4). Installed apps check `https://github.com/yorinapp/yorin-desktop/releases/latest/download/latest.json`, so an
update reaches users only when the release is **published** as a normal (non-prerelease) release: the primary workflow
does that itself; the fallback leaves a draft for you to publish (section 2).

Every step below that creates a repo, sets a secret, pushes or publishes is **run by you**. Values are never pasted into
commands: `gh secret set` reads them from a prompt, a file or a pipe.

What a release contains (`<v>` = the version):

| OS | Files | Notes |
| --- | --- | --- |
| macOS 12+ Apple silicon | `Yorin_<v>_macos_arm64.dmg`, `…_macos_arm64.app.tar.gz` + `.sig` | Ad-hoc signed, not notarized (Developer ID signing + notarization switch on with the Apple secrets, section 7). Bundles the LGPL libmpv (mpv player). |
| macOS 12+ Intel | `Yorin_<v>_macos_x64.dmg`, `…_macos_x64.app.tar.gz` + `.sig` | Same, cross-compiled on the Apple silicon runner (`macos-26`) for `x86_64-apple-darwin` with the x64 libmpv. |
| Windows 10/11 x64 | `Yorin_<v>_windows_x64-setup.exe` + `.sig` | NSIS per-user installer (the updater uses it). No MSI (WiX validation can't run on the self-hosted runner, and the hosted build keeps the same assets). Not code-signed (plan D9). Bundles the LGPL libmpv. |
| Linux x64 | `Yorin_<v>_linux_x64.AppImage` + `.sig`, `.deb` (+ `.sig` when Tauri signs it) | Always from `release-desktop.yml` (`ubuntu-22.04`); from the fallback only when its Linux job runs (section 1.4). AppImage updates itself; deb users update by downloading the new package. |
| All | `latest.json` | Built by the publish job from the `.sig` files. |

Video: macOS and Windows play through libmpv (media-kit's LGPL build, `apps/desktop/scripts/fetch-libmpv.sh`, licences
in `apps/desktop/licenses/NOTICE.md`; `Yorin.app/Contents/Frameworks` on macOS, `libmpv-2.dll` next to `Yorin.exe` on
Windows). Linux has no native video surface yet (the GtkGLArea spike is still open, plan §3.1), so it plays through
hls.js in the webview and bundles no libmpv or FFmpeg.

## 1. One-time setup

### 1.1 The public release repo

`yorinapp/yorin-desktop` (moved from `<old-owner>/yorin-desktop`: transfer it in its Settings › Danger Zone › Transfer
ownership › `yorinapp`). GitHub redirects the old URLs, so apps installed with the old updater endpoint
(`https://github.com/<old-owner>/yorin-desktop/releases/latest/download/latest.json`) keep updating, and builds from now on
use the `yorinapp` endpoint in `tauri.conf.json`. Never create a new repo under the old name: that breaks the redirect.

From scratch it would be:

```sh
gh repo create yorinapp/yorin-desktop --public --add-readme \
  --description "Yorin for Windows, macOS and Linux: downloads and updates"
```

It needs at least one commit (the README) so a release has a branch to tag. Put install help in that README later; the
source stays here.

### 1.2 The release token

`release-desktop.yml` uses `YORIN_RELEASE_TOKEN` in the `release` environment of `yorinapp/yorin` (one token for the
iOS, Android and desktop release repos; `docs/RELEASING.md` section 0.2). The rest of this section is the fallback
workflow's token in `yorinapp/yorin-private`.

The fallback workflow uploads cross-repo with the `YORIN_DESKTOP_RELEASE_TOKEN` secret (`GH_TOKEN` in every upload step; the
job's own `GITHUB_TOKEN` can't write to another repo). It is a fine-grained personal access token that can write
releases on `yorinapp/yorin-desktop` only.

**After the move to `yorinapp`:** a fine-grained token belongs to one resource owner. The old token was created with
the maintainer's personal account as owner, so it can't see `yorinapp/yorin-desktop`; recreate it with owner **yorinapp** (the org must allow
fine-grained tokens: org › Settings › Personal access tokens) and set the secret again on `yorinapp/yorin`. Secrets
moved with the monorepo, so the other ones stay.

1. github.com › Settings › Developer settings › Personal access tokens › Fine-grained tokens › **Generate new token**.
2. Resource owner **yorinapp**, Repository access **Only select repositories › yorinapp/yorin-desktop**, expiry as you
   like (note the date: releases fail with 401 after it).
3. Repository permissions: **Contents: Read and write** (Metadata: Read is added automatically). Nothing else.
4. Generate, then store it (gh prompts for the value; paste it there, not on the command line):

```sh
gh secret set YORIN_DESKTOP_RELEASE_TOKEN --repo yorinapp/yorin
```

### 1.3 The updater key (already done)

`TAURI_SIGNING_PRIVATE_KEY` is set on `yorinapp/yorin-private` from `~/.yorin/desktop-updater.key`, and goes into the
`release` environment of the public `yorinapp/yorin` the same way (`docs/RELEASING.md` section 0.2, with
`--env release`). The key has no password, so
`TAURI_SIGNING_PRIVATE_KEY_PASSWORD` can stay unset. If you ever add a password or rotate the key:

```sh
gh secret set TAURI_SIGNING_PRIVATE_KEY --repo yorinapp/yorin < ~/.yorin/desktop-updater.key
gh secret set TAURI_SIGNING_PRIVATE_KEY_PASSWORD --repo yorinapp/yorin     # prompts
```

A new key also means a new public key in `apps/desktop/src-tauri/tauri.conf.json` (`plugins.updater.pubkey`), and apps
installed with the old public key can't take updates signed with the new key: rotate only with a manual reinstall.

### 1.4 Linux builds in the fallback workflow (GitHub-hosted, gated)

`release-desktop.yml` in the public repo always builds Linux. In the fallback `desktop-release.yml`, macOS and Windows
build on the self-hosted runners (`docs/SELF_HOSTED_RUNNERS.md`). Linux x64 builds on GitHub's
`ubuntu-22.04` runner (job `build-linux`: AppImage + `.deb`), which costs Actions minutes while `yorinapp/yorin` is
private. The job runs only when

```yaml
if: ${{ !github.event.repository.private || vars.YORIN_LINUX_BUILD == 'true' }}
```

so: always once the repo is public, and while it is private only after

```sh
gh variable set YORIN_LINUX_BUILD --repo yorinapp/yorin --body true     # off again: gh variable delete YORIN_LINUX_BUILD --repo yorinapp/yorin
```

When it runs, `latest.json` must include `linux-x86_64` (the `latest.json` job fails otherwise) and the release notes
list Linux. When it is skipped, the release is macOS and Windows only and `latest.json` has no Linux entry, so Linux
installs simply see no update for that version.

## 2. Cutting a release

**Primary:** `docs/RELEASING.md` section 0.1: bump with `set-version.sh` and write `apps/desktop/RELEASE_NOTES.md` in
`yorin-private`, export, push the tag `desktop-v<version>` to `yorinapp/yorin` (or Actions › Release desktop › Run
workflow), approve the `release` environment twice (the four builds, then the publish job). The publish job uploads
to a draft, writes `latest.json` and then publishes the release (`scripts/release.mjs publish`); nothing is left to do.

**Fallback** (`desktop-release.yml` in `yorinapp/yorin-private`), from an up-to-date `main`:

```sh
apps/desktop/scripts/set-version.sh 0.1.0        # tauri.conf.json, package.json, Cargo.toml + Cargo.lock
git commit -am "Desktop 0.1.0"
git tag desktop-v0.1.0
git push origin main desktop-v0.1.0              # starts "Desktop release"
```

(Or Actions › Desktop release › Run workflow on `main`: it uses the version in `tauri.conf.json`.) The tag must equal
`desktop-v<version>`; the first job fails otherwise, and also when a published `v<version>` already exists.

```sh
gh run list --repo yorinapp/yorin-private --workflow desktop-release.yml --limit 1   # primary: --repo yorinapp/yorin --workflow release-desktop.yml
gh run watch --repo yorinapp/yorin-private <run id>
gh release view v0.1.0 --repo yorinapp/yorin-desktop        # the draft: 15–17 assets incl. latest.json
```

A full run takes roughly 30–60 minutes (notarization adds a few minutes per Mac job). If a job fails, fix and use
**Re-run failed jobs**: uploads replace assets of the same name and the `latest.json` job runs again at the end. Edit
the release notes on the draft if you like, then re-run only the `latest.json` job so the in-app "What's new" matches.
In `release-desktop.yml` the uploads and `latest.json` are all in the publish job, which reuses the draft: re-running
it (or the failed builds and then it) replaces the assets.

Publish (fallback only; the primary workflow publishes by itself):

```sh
gh release edit v0.1.0 --repo yorinapp/yorin-desktop --draft=false --latest
curl -sL https://github.com/yorinapp/yorin-desktop/releases/latest/download/latest.json | jq '.version, (.platforms|keys)'
```

Never mark a desktop release as a prerelease: `releases/latest` skips prereleases, so the updater would not see it.

## 3. Testing the updater: 0.1.0 → 0.1.1

1. Release and publish **0.1.0** (section 2). Install it on each machine: the `.dmg` on a Mac, `-setup.exe` on Windows,
   the `.AppImage` on Linux (`chmod +x`, run it from a writable folder such as `~/Applications`).
2. Launch it once, open About / Settings and confirm 0.1.0.
3. Release and publish **0.1.1** the same way.
4. Relaunch 0.1.0 (or tray › Check for Updates…). The update is found at launch, downloads in the background and shows
   "Restart to update"; restart. Expected:
   - macOS: the app relaunches as 0.1.1 with no Gatekeeper prompt (only the first install needs Open Anyway);
     `xattr /Applications/Yorin.app` shows no `com.apple.quarantine`. With Developer ID builds (section 7),
     `spctl -a -vv /Applications/Yorin.app` says "Notarized Developer ID".
   - Windows: the NSIS installer runs in passive mode (a small progress window), Yorin restarts as 0.1.1.
   - Linux AppImage: the file is replaced in place and restarts as 0.1.1. A `.deb`/`.rpm` install is not updated by
     the app.
5. Negative check (optional): a tampered bundle must be refused. That was proven locally on macOS in M0
   (`YORIN_UPDATER_ENDPOINT` + `YORIN_UPDATE_SELFTEST`, see `apps/desktop/README.md`, "Releases").

The 0.1.0/0.1.1 pair can stay published, or delete them afterwards (`gh release delete v0.1.1 --repo
yorinapp/yorin-desktop --cleanup-tag`) before the first public version.

## 4. What to check on Windows and Linux machines

Nothing of this has run on a real Windows or Linux machine yet.

**Windows 10 and 11 (x64):**

- SmartScreen: "Windows protected your PC" › More info › Run anyway (expected: unsigned). The installer installs per
  user (`%LOCALAPPDATA%\Yorin`), no admin prompt. On Windows 10 without WebView2 the installer downloads it (needs
  internet).
- Window: our caption buttons (minimise, maximise, close) work; drag by the title bar; Snap Layouts / Win+arrows;
  Windows 11 shows the Mica sidebar, Windows 10 a solid one; light/dark follows the system.
- Library, reader, a manga source, `.tachibk` restore, drag-and-drop of a CBZ.
- Playback: an anime/movie stream plays through hls.js (the stats overlay says hls.js); headers reach the stream (the
  loopback proxy); subtitles.
- Tracker login in the browser comes back to the app (`tachiyomi://` registered at first launch); the session survives
  a restart (Windows Credential Manager › Generic credentials, `app.yorin.desktop`).
- Tray icon and menu; a test notification (Settings › Notifications); a download resumes after quitting.
- Update 0.1.0 → 0.1.1 (section 3); uninstall from Settings › Apps removes it.

**Linux (Ubuntu 22.04/24.04 GNOME on Wayland and X11, Fedora or KDE if you can):**

- AppImage: Ubuntu 24.04 needs `sudo apt install libfuse2t64` (22.04: `libfuse2`) to run AppImages. `.deb`:
  `sudo apt install ./Yorin_<v>_linux_x64.deb` (pulls WebKitGTK 4.1). `.rpm`: `sudo dnf install ./Yorin_<v>_linux_x64.rpm`.
- Video through hls.js needs the distro's GStreamer plugins (the .deb/.rpm recommend them):
  `sudo apt install gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-libav` (Fedora:
  `gstreamer1-plugins-good gstreamer1-plugins-bad-free gstreamer1-plugin-libav`). Check a stream plays, with sound.
- Login sessions and secrets use the kernel keyring (`keyutils`): log in to a tracker, restart the app (should stay),
  then reboot (it may not survive a reboot; note it if so).
- `tachiyomi://` deep links (tracker login) open the running app; the tray icon (GNOME needs the AppIndicator
  extension); notifications; the window decorations are the system's.
- Update 0.1.0 → 0.1.1 with the AppImage.

Report anything odd with the OS, desktop and the `Yorin` log lines from a terminal launch.

## 5. Opening an unsigned build (what users see)

The first releases are unsigned on all three OSes; the release notes say this too.

- **macOS:** opening Yorin the first time says it "can't be opened" / "Apple could not verify…". Either right-click
  (Control-click) Yorin in Applications › **Open** › Open (macOS 14 and earlier), or try to open it once, then **System
  Settings › Privacy & Security**, scroll to "Yorin was blocked…" › **Open Anyway** › confirm with your password (macOS
  15 and later, where right-click › Open no longer bypasses). Terminal alternative:
  `xattr -dr com.apple.quarantine /Applications/Yorin.app`. Only the first launch needs this; updates installed by the
  app are not quarantined.
- **Windows:** SmartScreen says "Windows protected your PC": **More info › Run anyway**. Some browsers also flag the
  download as uncommon: keep it (Edge: … › Keep › Show more › Keep anyway).
- **Linux:** nothing to bypass; make the AppImage executable (`chmod +x Yorin_<v>_linux_x64.AppImage`).

## 6. Local builds

- `just desktop-build` (= `pnpm tauri build --debug --bundles app` with the dev config): unchanged, no libmpv bundled
  (the dev build loads `~/.yorin/dev-libmpv`, which is GPL and never shipped).
- A local release-like macOS bundle with the LGPL libmpv:
  ```sh
  cd apps/desktop
  scripts/fetch-libmpv.sh arm64                  # → src-tauri/libmpv/ (gitignored)
  pnpm tauri build --bundles app --config src-tauri/tauri.libmpv.conf.json
  ```

## 7. Later: Apple Developer ID signing and notarization (optional)

Not used for the first releases (decision 2026-11-30: ship unsigned for now). Without these secrets the workflow signs
the macOS builds ad hoc, skips notarization and prints a warning; users open the app as in section 5. Once the secrets
below exist, the next release is Developer ID signed and notarized with no workflow change, and Yorin opens like any
notarized Mac app. Updates from an unsigned build to a signed one work (the updater checks its own minisign signature,
not Apple's).

**a. The certificate** (needs the Account Holder role on the developer account):

1. Xcode › Settings › Accounts › select your Apple ID › your team › **Manage Certificates…** › `+` ›
   **Developer ID Application**. (Or developer.apple.com › Certificates, Identifiers & Profiles › Certificates › `+` ›
   Developer ID Application, upload a CSR from Keychain Access › Certificate Assistant › Request a Certificate From a
   Certificate Authority, download and double-click the .cer.)
2. Find its exact name and your Team ID:
   ```sh
   security find-identity -v -p codesigning | grep "Developer ID Application"
   # → "Developer ID Application: <Your Name> (<TEAMID>)"
   ```
3. Keychain Access › login › **My Certificates** › right-click "Developer ID Application: …" (the row with the private
   key under it) › **Export…** › format **Personal Information Exchange (.p12)** › save as `~/Desktop/yorin-devid.p12`
   with a strong export password.
4. Secrets:
   ```sh
   base64 -i ~/Desktop/yorin-devid.p12 | gh secret set APPLE_CERTIFICATE --repo yorinapp/yorin
   gh secret set APPLE_CERTIFICATE_PASSWORD --repo yorinapp/yorin        # prompts: the export password
   gh secret set APPLE_SIGNING_IDENTITY --repo yorinapp/yorin            # prompts: Developer ID Application: <Your Name> (<TEAMID>)
   ```

**b. Notarization**, one of the two:

- **App Store Connect API key** (recommended; no Apple ID password involved): appstoreconnect.apple.com › Users and
  Access › Integrations › App Store Connect API › Team Keys › `+`, name "Yorin notarization", access **Developer** ›
  Generate › **Download API Key** (`AuthKey_<KEYID>.p8`, downloadable once). Note the **Key ID** and the **Issuer ID**
  shown above the list.
  ```sh
  gh secret set APPLE_API_KEY_ID --repo yorinapp/yorin                  # prompts: the Key ID
  gh secret set APPLE_API_ISSUER --repo yorinapp/yorin                  # prompts: the Issuer ID
  gh secret set APPLE_API_PRIVATE_KEY --repo yorinapp/yorin < ~/Downloads/AuthKey_<KEYID>.p8
  ```
- **Apple ID + app-specific password**: account.apple.com › Sign-In and Security › App-Specific Passwords › `+`
  ("Yorin notarization").
  ```sh
  gh secret set APPLE_ID --repo yorinapp/yorin                          # prompts: your Apple ID email
  gh secret set APPLE_PASSWORD --repo yorinapp/yorin                    # prompts: the app-specific password
  gh secret set APPLE_TEAM_ID --repo yorinapp/yorin                     # prompts: <TEAMID>
  ```

Then move the `.p12` and `.p8` into your password manager and delete them from Desktop/Downloads. The workflow uses
the API key when all three `APPLE_API_*` secrets exist, else the Apple ID trio, else it signs without notarizing (with
a warning). `gh secret list --repo yorinapp/yorin` shows what is set (names only).
