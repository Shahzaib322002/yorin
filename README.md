<div align="center">

<img src="brand/press-kit/social/banner-1500x500.png" alt="Yorin 夜輪" width="100%">

### Manga, manhwa, anime, movies and TV in one free app.

<a href="https://github.com/yorinapp/yorin-ios/releases/latest"><img alt="iOS" src="https://img.shields.io/github/v/release/yorinapp/yorin-ios?label=iOS&logo=apple&logoColor=white&color=F3EAD3&style=for-the-badge&labelColor=0F1030"></a>
<a href="https://github.com/yorinapp/yorin-android/releases/latest"><img alt="Android" src="https://img.shields.io/github/v/release/yorinapp/yorin-android?label=Android&logo=android&logoColor=white&color=3DDC84&style=for-the-badge&labelColor=0F1030"></a>
<a href="https://github.com/yorinapp/yorin-desktop/releases/latest"><img alt="Desktop" src="https://img.shields.io/github/v/release/yorinapp/yorin-desktop?label=Desktop&logo=tauri&logoColor=white&color=24C8DB&style=for-the-badge&labelColor=0F1030"></a>

<a href="https://github.com/yorinapp/yorin-ios/releases"><img alt="iOS downloads" src="https://img.shields.io/github/downloads/yorinapp/yorin-ios/total?label=iOS%20downloads&logo=github&color=FFC27A&style=flat-square&labelColor=0F1030"></a>
<a href="https://github.com/yorinapp/yorin-android/releases"><img alt="Android downloads" src="https://img.shields.io/github/downloads/yorinapp/yorin-android/total?label=Android%20downloads&logo=github&color=FFC27A&style=flat-square&labelColor=0F1030"></a>
<a href="https://github.com/yorinapp/yorin-desktop/releases"><img alt="Desktop downloads" src="https://img.shields.io/github/downloads/yorinapp/yorin-desktop/total?label=desktop%20downloads&logo=github&color=FFC27A&style=flat-square&labelColor=0F1030"></a>

<a href="https://discord.gg/T8rUAeHfu2"><img alt="Discord" src="https://img.shields.io/discord/1577816190506504325?label=Discord&logo=discord&logoColor=white&color=5865F2&style=flat-square&labelColor=0F1030"></a>
<a href="https://yorin.app"><img alt="Website" src="https://img.shields.io/badge/yorin.app-FFC27A?logo=googlechrome&logoColor=0F1030&style=flat-square&labelColor=0F1030"></a>
<a href="LICENSE"><img alt="Licence" src="https://img.shields.io/badge/licence-Apache%202.0-F3EAD3?style=flat-square&labelColor=0F1030"></a>
<a href="CONTRIBUTING.md"><img alt="PRs welcome" src="https://img.shields.io/badge/PRs-welcome-3FB98F?style=flat-square&labelColor=0F1030"></a>

**iPhone · iPad · Android · Android TV · Mac · Windows · Linux**

[Download](#download) · [Features](#features) · [Contributing](#contributing) · [Discord](https://discord.gg/T8rUAeHfu2) · [yorin.app](https://yorin.app)

</div>

---

Yorin (夜輪, "night ring") puts your reading and watching in one place: a fast manga reader and a full video player, on every
screen you own, with an optional account that keeps them all in sync. It's free, has no ads, and ships with no content: you
bring your own sources.

## Download

| Platform | Get it | Notes |
| --- | --- | --- |
| **iPhone and iPad** | [SideStore source](https://github.com/yorinapp/yorin-ios#install) | iOS 17 or newer |
| **Android** | [Latest APK](https://github.com/yorinapp/yorin-android/releases/latest) | Android 8.0 or newer, `arm64` for most phones |
| **Android TV** | [Latest APK](https://github.com/yorinapp/yorin-android/releases/latest) | `armeabi-v7a` for most TVs; remote-friendly layout |
| **Mac** | [Latest release](https://github.com/yorinapp/yorin-desktop/releases/latest) | macOS 12 or newer, Apple silicon and Intel |
| **Windows** | [Latest release](https://github.com/yorinapp/yorin-desktop/releases/latest) | Windows 10 and 11 |
| **Linux** | [Latest release](https://github.com/yorinapp/yorin-desktop/releases/latest) | AppImage and .deb |

Every app updates itself. More help: [yorin.app/download](https://yorin.app/download) and the
[Discord](https://discord.gg/T8rUAeHfu2).

## Screenshots

<p align="center">
  <img src="apps/web/static/shots/android-library-manga-360.jpg" width="23%" alt="The manga library">
  <img src="apps/web/static/shots/android-manga-360.jpg" width="23%" alt="A series page with chapters">
  <img src="apps/web/static/shots/android-reader-strip-360.jpg" width="23%" alt="The long-strip reader">
  <img src="apps/web/static/shots/android-movie-360.jpg" width="23%" alt="A movie page with Play, tracking and details">
</p>

<p align="center">
  <img src="apps/web/static/shots/desktop-home-1600.jpg" width="94%" alt="Yorin on desktop: Home with a Continue row across modes">
</p>

<p align="center">
  <img src="apps/web/static/shots/android-player-1280.jpg" width="94%" alt="The video player with subtitles">
</p>

<p align="center"><sub>Shown with openly licensed works: Pepper&amp;Carrot, Little Nemo in Slumberland and the Blender open movies.</sub></p>

## Features

- **Read:** manga, manhwa and webtoons with paged and long-strip readers, downloads, library updates and trackers.
- **Watch:** anime, movies and TV with an mpv-based player, subtitles, skip intro and resume anywhere.
- **Every screen:** native apps for iPhone, Android, Android TV, Mac, Windows and Linux, each designed for its platform.
- **Sync (optional):** sign in with Google or Discord to back up your library and keep progress in sync across devices.
  On a new device, scan a QR code from your phone instead of typing anything.
- **Friends (optional):** add friends with a code, send recommendations and see what they're into.
- **Bring your library:** restore backups from Mihon, Tachiyomi and Aniyomi.
- **Free:** no ads, no paywalls, no account needed.

> [!NOTE]
> Yorin ships with no sources and doesn't host or link any content. You add extension repositories yourself. Please don't
> ask for or share them in issues, pull requests or on Discord.

## Roadmap

- **Just shipped:** torrent streaming, TorBox and plugins (Nuvio, SkyStream); your own servers (Jellyfin, Emby,
  WebDAV/SMB folders, Suwayomi); search like Stremio, season cards, Play that continues with your last source, and a
  polished Android TV.
- **Next:** e-books (EPUB and PDF from your own server), music from your Jellyfin/Emby server and folders, "Continue
  on…" to hand playback to another Yorin device on your network, an Apple TV app, server extras (transcoding,
  downloads from your servers, folders as shows, Download in TorBox, maybe Plex), and translations for every app.
- **Ideas welcome:** open a [Discussion](https://github.com/yorinapp/yorin/discussions) or a feature request.

Good places to start: issues labelled [good first issue](https://github.com/yorinapp/yorin/labels/good%20first%20issue).

## Contributing

Bug fixes, features, translations and design help are all welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md): it has
build steps for every app from a clean clone, and none of them need our keys. Bigger changes: open an issue first, or talk
to us in `#dev-chat` on [Discord](https://discord.gg/T8rUAeHfu2).

Please read the [Code of Conduct](CODE_OF_CONDUCT.md). Report security issues privately as described in
[SECURITY.md](SECURITY.md).

### What's in this repo

| Path | What | Built with |
| --- | --- | --- |
| [`apps/ios`](apps/ios) | iPhone and iPad app | SwiftUI, XcodeGen, Swift packages in `Packages/MangaKit` |
| [`apps/android`](apps/android) | Android and Android TV app, forked from Mihon | Kotlin, Jetpack Compose |
| [`apps/desktop`](apps/desktop) | Mac, Windows and Linux app | Tauri 2, Rust, Svelte 5, libmpv |
| [`apps/web`](apps/web) | The website, [yorin.app](https://yorin.app) | SvelteKit |
| [`apps/admin`](apps/admin) | Account admin for the maintainers | SvelteKit on Cloudflare Workers |
| [`backend/yorin`](backend/yorin) | Accounts backend: sync, QR sign-in, friends ([run your own](backend/yorin/README.md)) | Supabase (Postgres, edge functions) |
| [`contracts/fixtures`](contracts/fixtures) | Golden fixtures every app's tests must pass (backups, sync) | JSON |
| [`brand/press-kit`](brand/press-kit) | Logos, app icons, wordmark, colours and social images | `node brand/press-kit/generate.mjs` |
| [`docs`](docs) | Architecture, plans and release guides | Markdown |

Run `just` to list the tasks: builds, tests and checks for each app.

## Licence

Yorin is licensed under the [Apache License 2.0](LICENSE). The Android app is based on
[Mihon](https://github.com/mihonapp/mihon) (Apache-2.0). The desktop and iOS players use [mpv](https://mpv.io) under the
LGPL; see [`apps/desktop/THIRD_PARTY.md`](apps/desktop/THIRD_PARTY.md).

<div align="center">
<sub>Made at night. 🌙</sub>
</div>
