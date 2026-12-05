# Third-party software in Yorin Desktop

Everything bundled into the app is permissively licensed. Mihon, Zangetsu, Stremio and Aidoku code is reference
only: nothing of theirs is copied here, and no third-party artwork ships (covers and stills in M0 are
generated at runtime).

## Bundled into the app

| Component | Use | Licence |
| --- | --- | --- |
| [Outfit](https://github.com/Outfitio/Outfit-Fonts) (`static/fonts/Outfit-Variable.ttf`) | UI and display typeface | SIL Open Font License 1.1 |
| [Zen Kaku Gothic New](https://github.com/googlefonts/zen-kakugothic) (`static/fonts/ZenKakuGothicNew-*.ttf`) | Japanese text | SIL Open Font License 1.1 |
| [Lucide](https://lucide.dev) (`@lucide/svelte`) | Icons | ISC |
| [Svelte](https://svelte.dev), [SvelteKit](https://svelte.dev/docs/kit) | UI framework (compiled in) | MIT |
| [Tauri](https://tauri.app) 2 and its official plugins (updater, process, os, window-state, single-instance, notification) | App shell | MIT or Apache-2.0 |
| [souvlaki](https://github.com/Sinono3/souvlaki) | Media keys and Now Playing (mpv path) | MIT |
| [notify](https://github.com/notify-rs/notify) | Watching the sync folder | CC0-1.0 or Artistic-2.0 |
| `@tauri-apps/api`, `@tauri-apps/plugin-*` | JS side of the shell | MIT or Apache-2.0 |
| [specta](https://github.com/specta-rs/specta), [tauri-specta](https://github.com/specta-rs/tauri-specta) | Typed IPC bindings | MIT |
| [hls.js](https://github.com/video-dev/hls.js) | HLS playback in the webview (fallback engine, previews) | Apache-2.0 |
| [rusqlite](https://github.com/rusqlite/rusqlite) with bundled [SQLite](https://sqlite.org) | Database (`yorin-db`) | MIT; SQLite is public domain |
| [libloading](https://github.com/nagisa/rust_libloading) | Opens libmpv at runtime (`yorin-player`) | ISC |
| [objc2](https://github.com/madsmtm/objc2) and the `objc2-*` framework crates | macOS video surface (`yorin-player`) | MIT (Zlib/Apache-2.0 for some crates) |
| [rquickjs](https://github.com/DelSkayn/rquickjs) with [QuickJS-NG](https://github.com/quickjs-ng/quickjs) | Extension runtime (`yorin-js`) | MIT |
| [html5ever](https://github.com/servo/html5ever) | HTML parsing for the extension host (`yorin-html`) | MIT or Apache-2.0 |
| [wasmi](https://github.com/wasmi-labs/wasmi) | WebAssembly interpreter for Aidoku sources (`yorin-aidoku`) | MIT or Apache-2.0 |
| [image](https://github.com/image-rs/image) (png, jpeg, webp, gif) | Aidoku source canvases (`yorin-aidoku`) | MIT or Apache-2.0 |
| [chrono-tz](https://github.com/chronotope/chrono-tz) | Time zones for Aidoku `parse_date` | MIT or Apache-2.0 |
| [regex](https://github.com/rust-lang/regex), [fancy-regex](https://github.com/fancy-regex/fancy-regex) (+ bit-set, bit-vec) | Jsoup `:matches`/`[attr~=]`, chapter number recognition | MIT or Apache-2.0; fancy-regex MIT |
| [reqwest](https://github.com/seanmonstar/reqwest), [rustls](https://github.com/rustls/rustls) with [ring](https://github.com/briansmith/ring) | Source networking (`yorin-net`) | MIT or Apache-2.0; ring Apache-2.0 AND ISC |
| [cookie_store](https://github.com/pfernie/cookie_store), [cookie](https://github.com/rwf2/cookie-rs) | The shared cookie jar | MIT or Apache-2.0 |
| [encoding_rs](https://github.com/hsivonen/encoding_rs) | Response charsets | (Apache-2.0 or MIT) AND BSD-3-Clause |
| [url](https://github.com/servo/rust-url), md-5, sha2, base64 | URLs, hashes for the host API and integrity checks | MIT or Apache-2.0 |
| [RustCrypto](https://github.com/RustCrypto/block-ciphers) aes, cbc, ctr, ecb (+ cipher, inout) | `__mediaHost.aes` for media sources (`yorin-media-src`) | MIT or Apache-2.0 |
| [unicode-normalization](https://github.com/unicode-rs/unicode-normalization), [futures-util](https://github.com/rust-lang/futures-rs) | Title matching (`yorin-media-core`), parallel add-on requests (`yorin-stremio`) | MIT or Apache-2.0 |
| [keyring](https://github.com/open-source-cooperative/keyring-rs) | Media source secrets and configured Stremio add-on URLs in the OS keychain | MIT or Apache-2.0 |
| [flate2](https://github.com/rust-lang/flate2-rs) (miniz_oxide) | `.tachibk` gzip (`yorin-backup`) | MIT or Apache-2.0 |
| [zip](https://github.com/zip-rs/zip2) | CBZ reading for the Local source | MIT |
| [tokio](https://tokio.rs) | Async runtime (also Tauri's) | MIT |
| [rfd](https://github.com/PolyMeilex/rfd), `tauri-plugin-opener` | Native file dialogs, opening links in the browser | MIT; MIT or Apache-2.0 |
| [rqbit / librqbit](https://github.com/ikatson/rqbit) 9.1.0 and its `librqbit-*` crates (bencode, core, dht, peer-protocol, tracker-comms, utp, upnp, lsd, …) | Opt-in torrent streaming (`yorin-torrent`) | Apache-2.0 (no NOTICE file upstream) |
| [aws-lc-rs](https://github.com/aws/aws-lc-rs) / aws-lc-sys | SHA-1 for torrent pieces (rqbit's `sha1-ring` backend) | ISC AND (Apache-2.0 OR ISC); AWS-LC includes OpenSSL-licensed and BSD/MIT code (see its LICENSE) |
| [netdev](https://github.com/shellrow/netdev) | Network interfaces for the "VPN connected" check | MIT |
| [crypto-js](https://github.com/brix/crypto-js) 4.2.0 (`crates/yorin-nuvio/src/vendor/crypto-js.js`, unmodified, licence next to it) | `CryptoJS` for Nuvio-format plugins (`yorin-nuvio`) | MIT |
| governor, dashmap, bitvec, memmap2, intervaltree, backon, nix and the rest of rqbit's tree | Torrent engine internals | MIT or Apache-2.0 (a few MIT-only / BSD; see `cargo tree -p yorin-torrent`) |
| serde, serde_json, thiserror and the rest of the Rust dependency tree | Rust core | MIT or Apache-2.0 (see `cargo tree`; `cargo deny` arrives with CI) |

The Yorin name, the Crescent O mark and the wordmark are the project's own (`~/Documents/YorinBrand`).

## Development only (not shipped)

Vite, Vitest, Testing Library, jsdom, ESLint, Prettier, svelte-check, TypeScript (MIT / Apache-2.0 / BSD) and
Playwright (Apache-2.0) for screenshots; chrono (MIT/Apache-2.0) in the extension conformance tests. GRDB.swift (MIT) through `crates/yorin-db/tools/export-schema`, which
exports the iOS migrations to SQL.

**libmpv for development:** the player spike loads libmpv from `~/.yorin/dev-libmpv/<os>/` (or `YORIN_LIBMPV`).
On the developer Mac this is the libmpv + FFmpeg set copied out of IINA 1.5.2's `Contents/Frameworks` (a **GPL**
build, fine for local development, never redistributed). Nothing of it is in the repo or in any bundle.

## libmpv and FFmpeg (macOS and Windows release builds)

macOS release bundles carry media-kit's LGPL libmpv build (mpv 0.36.0 with `-Dgpl=false`, FFmpeg 6.0 LGPL-3.0, plus
libass, FriBidi, HarfBuzz, FreeType, libpng, dav1d, Mbed TLS, libxml2, uchardet) in `Contents/Frameworks`. Windows
installers carry media-kit's LGPL Windows build as one `libmpv-2.dll` next to `Yorin.exe` (FFmpeg and the other
libraries linked into that DLL statically). Both are fetched pinned and checksum-verified by `scripts/fetch-libmpv.sh`
and loaded at run time, never linked into Yorin, so users can replace them. Versions, licences and the source offer:
[`licenses/NOTICE.md`](licenses/NOTICE.md), shipped with the licence texts (`Contents/Resources/licenses` on macOS,
the `licenses` folder next to `Yorin.exe` on Windows).

## Linux release builds

The Linux AppImage and `.deb` bundle no libmpv or FFmpeg: there is no native video surface on Linux yet, so video plays
through hls.js in the system WebKitGTK webview. The `.deb` depends on the distribution's WebKitGTK 4.1 packages
(LGPL-2.1+, not shipped by us); the AppImage carries the WebKitGTK and GTK libraries `linuxdeploy` collects from the
Ubuntu 22.04 build machine (LGPL-2.1+ / LGPL-2.0+, unmodified, replaceable by extracting the AppImage).
