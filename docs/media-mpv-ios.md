# iOS player: the mpv engine (media batch 6)

The iOS player has two engines behind one `PlaybackEngine`: AVPlayer, as before, and libmpv from
[MPVKit](https://github.com/mpvkit/MPVKit). The player UI, gestures, skips, resume, progress, tracking hooks,
failover and offline copies are the same for both; only the video surface and the decoding differ.

## Which engine plays what

Settings › Watching › **Player engine**:

| Setting | Behaviour |
| --- | --- |
| Automatic (default) | AVPlayer for HLS and MP4. mpv for MKV, WebM (and other file types AVPlayer never opens), and for streams that list ASS/SSA subtitles. A stream AVPlayer fails to open, for a reason other than the network, gets one more try on mpv before failover moves to the next stream; it then goes straight to mpv for the rest of the session. |
| Always AVPlayer | The old behaviour: MKV streams are unsupported (pickers disable them, the player offers "Open in VLC / Infuse / Outplayer"). |
| Always mpv | Everything plays with mpv. |

Code: `PlaybackEngineRouter` and `PlayerEnginePreference` (`App/Player/PlayerEngineChoice.swift`),
`HybridPlaybackEngine` (routing, the AVPlayer → mpv retry), `MPVEngine` (`App/Player/MPV/`).

## What mpv does differently

- **Video:** mpv's `gpu-next` output over Vulkan (MoltenVK) into a `CAMetalLayer` (`MPVVideoView`), with
  VideoToolbox decoding. Fit / Fill / Stretch map to `panscan` and `video-aspect-override`; pinch zoom is the same
  view transform as AVPlayer's.
- **Subtitles:**
  - ASS/SSA (embedded or external files) and picture subtitles (PGS, VobSub, DVB) are drawn by mpv with libass,
    keeping their fonts, colours and positions. Subtitle delay and two-tap sync go to mpv as `sub-delay` and
    `sub-speed`.
  - Plain text tracks inside the file (SubRip, WebVTT, mov_text) are handed to the app's own overlay through
    `sub-text`, so they look exactly like AVPlayer's and follow the Subtitle style settings.
  - External SRT/VTT tracks (the source's and OpenSubtitles results) stay on the overlay as before; external ASS/SSA
    files are downloaded by the app (with the stream's headers) and added to mpv with `sub-add`.
- **Tracks:** every embedded audio and subtitle track from mpv's `track-list` shows in Audio & Subtitles; the
  per-title track memory and preferred languages pick them as with AVPlayer.
- **Network:** remote items always go through the loopback proxy, so URLSession does the TLS checks, the
  request headers and the cookies (FFmpeg's TLS in this build has no CA store). Offline copies play from disk
  (downloaded HLS through the proxy, as before).
- **Volume boost:** mpv's own volume (up to 200%), for every container.
- **Background:** mpv stops drawing (`vid=no`) in the background and resumes on return; audio keeps playing.

## Not available on the mpv path

- Picture in Picture and AirPlay video (both need an `AVPlayerLayer`). The PiP button hides itself; Settings says
  so for "Always mpv".
- Quality changes on an HLS stream played by mpv apply from the next load (`hls-bitrate`), not live.
- MKV downloads: downloads still pick HLS/MP4 streams (`DownloadStreamChoice.isDownloadable`); a downloaded copy
  plays through mpv when the setting or its subtitles route it there.

## Licences

MPVKit is pinned to **1.1.0-n9.0.2** (`apps/ios/project.yml`, `exactVersion`). The app links the **`MPVKit`
product only, the LGPL build**. The `MPVKit-GPL` product (GPL FFmpeg and mpv, plus Samba) is never linked; Xcode
still downloads its binaries while resolving the package, which has no effect on the app.

What the LGPL product brings in, by licence:

| Library | Licence |
| --- | --- |
| libmpv (built without GPL parts), FFmpeg (LGPL build), libplacebo, FriBidi, libbluray | LGPL 2.1 or later |
| MPVKit's own bundles | LGPL 3.0 |
| GnuTLS | LGPL 2.1 or later |
| GMP, Nettle / Hogweed | LGPL 3 or GPL 2 (used under LGPL 3) |
| uchardet | MPL 1.1 / GPL 2 / LGPL 2.1 |
| FreeType | FreeType licence (BSD-style) |
| libass | ISC |
| HarfBuzz, Little CMS, libdovi | MIT |
| dav1d, uavs3d | BSD |
| libunibreak | zlib |
| MoltenVK, shaderc, OpenSSL 3 | Apache 2.0 |

**Static linking.** MPVKit's xcframeworks are static archives, so the libraries are linked into the app binary,
not shipped as separate dylibs. The LGPL allows that, provided whoever receives the app can relink it against a
modified version of the libraries. In practice:

- **Yorin (public):** the app's source is public (squashed releases, `docs/RELEASING.md`) and MPVKit, mpv and
  FFmpeg sources are public at the pinned version, so a recipient can rebuild and relink. Keep the licence notices
  in `apps/ios/NOTICE` and name the libraries in the release notes or About.
- **Yorin Friends (private, sideloaded to friends):** handing the IPA to someone is distribution. To stay inside the
  LGPL, offer recipients, on request, the means to relink: the app's object files (or its source) and the build
  steps. If that is not acceptable, the alternative is building the libraries as dynamic frameworks (MPVKit's
  build scripts produce static ones, so this means maintaining a modified build), so they can be swapped without
  the app's code. This is the user's decision.
- Never switch to `MPVKit-GPL`: it would put the whole app under the GPL.

This is a summary for planning, not legal advice.

## Size

The LGPL libraries add roughly 50–70 MB to the app binary (the estimate in `docs/MEDIA_PLAN.md`); measure on the
next release IPA.
