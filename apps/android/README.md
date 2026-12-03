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

## Contributing

[Code of conduct](./CODE_OF_CONDUCT.md) · [Contributing guide](./CONTRIBUTING.md)

Pull requests are welcome. For major changes, please open an issue first to discuss what you would like to change.

Before reporting a new issue, take a look at the [FAQ](https://yorin.app/#faq), the [changelog](https://yorin.app/changelog) and the already opened [issues](https://github.com/yorinapp/yorin/issues); if you got any questions, join our [Discord server](https://discord.gg/T8rUAeHfu2).


### Credits

Yorin for Android is built on Mihon. Thank you to all the people who have contributed to it!

<a href="https://github.com/mihonapp/mihon/graphs/contributors">
    <img src="https://contrib.rocks/image?repo=mihonapp/mihon" alt="Mihon app contributors" title="Mihon app contributors" width="800"/>
</a>

### Disclaimer

The developer(s) of this application does not have any affiliation with the content providers available, and this application hosts zero content.

### License

<pre>
Copyright © 2015 Javier Tomás
Copyright © 2024 Mihon Open Source Project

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
