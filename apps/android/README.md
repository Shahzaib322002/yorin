<div align="center">

<a href="https://yorin.app">
    <img src="./.github/assets/logo.png" alt="Yorin logo" title="Yorin logo" width="80"/>
</a>

# Yorin for Android

### Manga, anime, movies and TV in one app
Yorin is free on iPhone, Android, Mac, Windows and Linux. This is the Android app, based on
[Mihon](https://github.com/mihonapp/mihon) (Apache-2.0).

[![Discord](https://img.shields.io/badge/Discord-join-7389D8?labelColor=6A7EC2&logo=discord&logoColor=FFFFFF)](https://discord.gg/T8rUAeHfu2)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-0877d2?labelColor=27303D)](/LICENSE)

## Download

[![Yorin releases](https://img.shields.io/github/release/yorinapp/yorin-android.svg?maxAge=3600&label=Stable&labelColor=06599d&color=043b69)](https://yorin.app/download)

*Requires Android 8.0 or higher.*

## Features

<div align="left">

* Local reading of content.
* A configurable reader with multiple viewers, reading directions and other settings.
* Tracker support: [MangaBaka](https://mangabaka.org), [MyAnimeList](https://myanimelist.net/), [AniList](https://anilist.co/), [Kitsu](https://kitsu.app/), [MangaUpdates](https://mangaupdates.com), [Shikimori](https://shikimori.one), [Bangumi](https://bgm.tv/), and [Hikka](https://hikka.io/) support.
* Categories to organize your library.
* Light and dark themes.
* Schedule updating your library for new chapters.
* Create backups locally to read offline or to your desired cloud service.
* Plus much more...

</div>

## Yorin account backend

The optional Yorin account (cloud sync, friends, recommendations) talks to a Supabase project that is not built in.
Without one the account feature is hidden and everything else works. To build against your own backend (set it up
with `backend/yorin/README.md` in the Yorin monorepo, "Run your own backend"), copy `account.local.properties.example`
to `account.local.properties` (git-ignored) and fill in:

```properties
yorin.account.url=https://YOUR-PROJECT-REF.supabase.co
yorin.account.key=sb_publishable_YOUR_KEY
```

`-Pyorin.account.url=…` / `-Pyorin.account.key=…` or the `YORIN_ACCOUNT_URL` / `YORIN_ACCOUNT_KEY` env vars override
the file. The key is the project's publishable key, never a service-role key. Please don't point forks at the
official Yorin project.

## Torrent streaming

The same feature as desktop's (`apps/desktop/README.md`, "Torrent streaming"), with one difference the owner chose:
it is on by default, but "Only when a VPN is connected" is on by default too, so without a VPN torrents stay hidden.
The first torrent the user picks shows a one-time warning that everyone in the torrent can see their IP address
(Play or Cancel). Settings › Anime, Movies & TV › Torrent streaming (also found by searching settings for "torrent",
"magnet", "P2P" or "VPN") turns it off. Only streams that Stremio add-ons already return are played (`infoHash` +
`fileIdx` + `sources`, or `magnet:` links); there is no torrent search and downloads never use torrents.

- **Engine:** `torrent-core/` (Rust, `libyorin_torrent_jni.so`) wraps the desktop's `yorin-torrent` crate (librqbit
  9.1.0): the session never listens (no port, UPnP or local discovery), upload is off (`disable-upload`), only the
  chosen file is downloaded, and closing a stream deletes the torrent and its data. A loopback server serves the file
  at `http://127.0.0.1:<port>/t/<random token>/<name>` with byte ranges for ExoPlayer. HTTPS trackers are not used
  (the engine has no TLS on Android); UDP trackers and DHT find the peers.
- **Gate** (`mihon.feature.media.torrent`): torrents are listed and started only with the setting on and, with "Only
  when a VPN is connected", while the active network has `TRANSPORT_VPN`. Otherwise the picker keeps
  "N torrent streams hidden" ("· Needs a VPN" when the VPN is why). While a torrent plays the VPN is checked every
  4 s; losing it pauses the torrent (the player then moves on to a web stream), its return resumes it.
- **Picker and player:** torrents are listed under "Torrents (P2P)" after every web and debrid stream (phone sheet
  and TV panel), never autoplay, prefetch or fail over into each other; picking one starts it, the player shows a P2P
  chip (peers, speed, downloaded %) and lets the torrent go as soon as it plays something else or closes.
- **Data:** `<cache>/torrents/<info hash>/`, cap 2 GB (1–10 GB in Settings; older torrents go first, the playing one
  never). Deleted when a stream closes, when the engine stops (a minute after the last torrent) and at launch.
- **Try it:** debug builds' "Test Streams" add-on returns Sintel (Blender, CC BY) as a torrent and a dead one.

### Building the engine

Gradle builds `torrent-core` with `torrent-core/build-android.sh` (task `buildTorrentCore`) for the ABIs in
`-Pyorin.torrentAbis` (default `arm64-v8a,armeabi-v7a`, the release APKs; add `x86_64` for an emulator; empty
skips it, and torrent streaming then shows as unavailable). It needs:

```sh
rustup target add aarch64-linux-android armv7-linux-androideabi   # x86_64-linux-android for an emulator
sdkmanager "ndk;29.0.14206865"   # the NDK in gradle/mihon.versions.toml; or set ANDROID_NDK_HOME
```

Host checks: `cd torrent-core && cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test`
(the engine's own tests and live check are in `apps/desktop/crates/yorin-torrent`).

## Contributing

[Code of conduct](./CODE_OF_CONDUCT.md) · [Contributing guide](./CONTRIBUTING.md)

Pull requests are welcome. For major changes, please open an issue first to discuss what you would like to change.

Before reporting a new issue, take a look at the [FAQ](https://yorin.app/#faq), the [changelog](https://yorin.app/changelog) and the already opened [issues](https://github.com/yorinapp/yorin/issues); if you got any questions, join our [Discord server](https://discord.gg/T8rUAeHfu2).


### Credits

Yorin for Android is built on Mihon. Thank you to all the people who have contributed to it!

<a href="https://github.com/mihonapp/mihon/graphs/contributors">
    <img src="https://contrib.rocks/image?repo=mihonapp/mihon" alt="Mihon app contributors" title="Mihon app contributors" width="800"/>
</a>

Anime extension support uses the extension API, repository formats and extension loader of
[Aniyomi](https://github.com/aniyomiorg/aniyomi) (Apache-2.0); the copied files name it in their headers.

### Disclaimer

The developer(s) of this application does not have any affiliation with the content providers available, and this application hosts zero content.

### License

<pre>
Copyright © 2015 Javier Tomás
Copyright © 2024 Mihon Open Source Project
Copyright © The Aniyomi Open Source Project

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
</pre>

</div>
