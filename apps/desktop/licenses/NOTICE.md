# Yorin Desktop: libmpv and FFmpeg notice

The macOS and Windows builds of Yorin include **libmpv** and **FFmpeg** as separate dynamic libraries: in
`Yorin.app/Contents/Frameworks` on macOS, and as `libmpv-2.dll` (libmpv with FFmpeg linked into the same DLL) next to
`Yorin.exe` on Windows. They are LGPL builds, loaded at run time and never linked into Yorin itself. Yorin starts
without them (it then plays through the webview), and you may replace them with your own compatible build of the same
libraries: put your `libmpv.dylib` (and the libraries it needs) in that folder on macOS, or your `libmpv-2.dll` next to
`Yorin.exe` on Windows, or point the `YORIN_LIBMPV` environment variable at it.

The Linux builds include no libmpv or FFmpeg (they play through the webview for now).

## What is included (macOS)

From [media-kit/libmpv-darwin-build](https://github.com/media-kit/libmpv-darwin-build) release **v0.7.3**, flavor
`video-full` (`libmpv-libs_v0.7.3_macos-<arm64|amd64>-video-full.tar.gz`), unmodified apart from the library search
path (`install_name_tool -add_rpath @loader_path`) and the code signature:

| Library | Version | Licence | Source |
| --- | --- | --- | --- |
| mpv (libmpv), built with `-Dgpl=false` | 0.36.0 | LGPL-2.1-or-later | https://github.com/mpv-player/mpv/archive/refs/tags/v0.36.0.tar.gz |
| FFmpeg (libavcodec, libavformat, libavfilter, libavutil, libswresample, libswscale), no `--enable-gpl`, no `--enable-nonfree`, `--enable-version3` | 6.0 | LGPL-3.0-or-later | https://ffmpeg.org/releases/ffmpeg-6.0.tar.xz |
| libass | 0.17.1 | ISC | https://github.com/libass/libass/releases/download/0.17.1/libass-0.17.1.tar.xz |
| FriBidi | 1.0.13 | LGPL-2.1-or-later | https://github.com/fribidi/fribidi/releases/download/v1.0.13/fribidi-1.0.13.tar.xz |
| HarfBuzz | 8.1.1 | MIT | https://github.com/harfbuzz/harfbuzz/archive/8.1.1.tar.gz |
| FreeType | 2.13.2 | FreeType License (FTL) | https://downloads.sourceforge.net/project/freetype/freetype2/2.13.2/freetype-2.13.2.tar.xz |
| libpng | 1.6.40 | libpng License | https://github.com/pnggroup/libpng/archive/v1.6.40.tar.gz |
| dav1d | 1.2.1 | BSD-2-Clause | https://code.videolan.org/videolan/dav1d/-/archive/1.2.1/dav1d-1.2.1.tar.bz2 |
| Mbed TLS (libmbedtls, libmbedx509, libmbedcrypto) | 3.4.1 | Apache-2.0 | https://github.com/Mbed-TLS/mbedtls/archive/refs/tags/v3.4.1.tar.gz |
| libxml2 | 2.11.5 | MIT | https://download.gnome.org/sources/libxml2/2.11/libxml2-2.11.5.tar.xz |
| uchardet | 0.0.8 | MPL-1.1 or GPL-2.0-or-later or LGPL-2.1-or-later (used under MPL-1.1/LGPL) | https://www.freedesktop.org/software/uchardet/releases/uchardet-0.0.8.tar.xz |

The exact build recipes (configure flags, patches, the pinned source checksums) are in
https://github.com/media-kit/libmpv-darwin-build/tree/v0.7.3 (`packages.lock.nix`, `nix/packages/mk-pkg-*`).

The licence texts are in this folder: `LGPL-2.1.txt`, `LGPL-3.0.txt` and `GPL-3.0.txt` (the LGPL-3.0 is a set of
additional permissions on top of the GPL-3.0). The permissive licences (ISC, MIT, BSD-2-Clause, FTL, libpng,
Apache-2.0, MPL-1.1) are linked from the table; their notices are also in each source archive.

## What is included (Windows)

From [media-kit/libmpv-win32-video-build](https://github.com/media-kit/libmpv-win32-video-build) release
**2023-09-24** (`mpv-dev-x86_64-20230924-git-652a1dd.7z`, SHA-256
`dce982222d7a23e4a1c6f0fb6cc39f6e899a6714624b95ea49cff6558ee97572`), the file `libmpv-2.dll`, unmodified. It is one DLL
with mpv and its libraries linked in statically:

| Component | Version | Licence | Source |
| --- | --- | --- | --- |
| mpv (libmpv), built with `-Dgpl=false` | 0.36.0-403-g652a1dd907 | LGPL-2.1-or-later | https://github.com/mpv-player/mpv/tree/652a1dd907 |
| FFmpeg, `--disable-gpl --disable-nonfree --enable-version3` | 6.0 | LGPL-3.0-or-later | https://ffmpeg.org/releases/ffmpeg-6.0.tar.xz |
| libass, FriBidi, HarfBuzz, FreeType, dav1d, Mbed TLS, libxml2, uchardet, libplacebo, Little CMS, zimg, libwebp, libsoxr, Speex, libmysofa, libbs2b, shaderc, SPIRV-Cross, zlib and the other libraries in the build recipe | as pinned by the recipe | LGPL-2.1-or-later or permissive (ISC, MIT, BSD, FTL, Apache-2.0, MPL) | the recipe below |

The exact build recipe (every library, its pinned source, configure flags and patches) is
https://github.com/media-kit/libmpv-win32-video-build/tree/f5a6f879c9b8bef6a73e52c8c0f35e51636c96e5 (`packages/*.cmake`,
`.github/workflows/`): mpv with `-Dgpl=false` (`packages/mpv.cmake`), FFmpeg with `--disable-gpl`
(`packages/ffmpeg.cmake`).

## Source offer

For at least three years after we last distribute a given Yorin build, we will give anyone a copy of the complete
corresponding source code of the LGPL libraries above (the archives listed, plus the build recipes), on a medium
customarily used for software interchange, for no more than our cost of physically performing the distribution. Ask
through an issue at https://github.com/yorinapp/yorin-desktop/issues. The same sources are available from the links
above at no charge.

## Patents

FFmpeg contains decoders for formats that may be covered by patents in some countries. Yorin uses them only to play
media you choose to open; check the law where you live.
