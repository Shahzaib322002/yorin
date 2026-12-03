# Yorin press kit

Logos, icons and social images for Yorin (夜輪 · YOH-rin), "Your nights, in one ring." Manga, anime,
movies and TV on iPhone, Android and desktop. Website: yorin.app.

Everything here is rendered from the brand sources in this repo by `generate.mjs` (see the end). Colours and
type: [colors.md](colors.md). The whole folder as one download: `yorin-press-kit.zip`.

## The pieces

- **Crescent O mark**: a ring cut into a crescent (thin at the top right, thick at the bottom left) with a
  four-point star. Moon `#F3EAD3` crescent and gold `#FFC27A` star on dark; indigo `#1E1F55` with
  `#F2A54E` on light.
- **Wordmark**: custom "Yorin" lettering; the star is the dot of the i and the o is a crescent.
- **App icon**: the mark on the night gradient tile (`#2A2B6E` → `#121338`).

## Which file for what

| Need | File |
| --- | --- |
| Google OAuth consent screen logo (120×120, square, ≤1 MB) | `app-icon/app-icon-120.png` |
| Discord application icon, OAuth app logos (GitHub, Trakt, Simkl, AniList…), profile pictures | `social/avatar-512.png` (circle-crop safe) or `app-icon/app-icon-512.png` |
| App store / web store listing icon | `app-icon/app-icon-1024.png` (square; stores round it themselves) |
| Icon with the rounded corners already applied (slides, docs, press) | `app-icon/app-icon-rounded-1024.png` |
| Favicon / tiny UI | `app-icon/app-icon-16.png`, `-32`, `-48` (thicker crescent for small sizes) |
| README header, website, press article on dark | `lockup/lockup-horizontal-dark.svg` |
| Same on white / light | `lockup/lockup-horizontal-light.svg` |
| Link preview (Open Graph / Twitter card) | `social/og-1200x630.png` |
| Social post | `social/post-1080x1080.png` |
| Profile banner (X, Discord server, GitHub social preview crop) | `social/banner-1500x500.png` |

Prefer the SVGs wherever they are accepted; PNGs are for places that need a bitmap.

## File index

| Folder | Files |
| --- | --- |
| `app-icon/` | `app-icon-{16,32,48,64,120,128,180,192,256,512,1024}.png` square, opaque; `app-icon.svg`; `app-icon-rounded-{512,1024}.png` + `app-icon-rounded.svg` (squircle, transparent corners) |
| `mark/` | `mark-color` (moon + gold, for dark), `mark-color-light` (indigo + deep gold, for light), `mark-gold`, `mark-white`, `mark-night`: each `.svg` + `-{64,128,256,512,1024}.png`, transparent. `mark-on-night` (flat `#0F1030` square): `.svg` + same PNG sizes |
| `wordmark/` | `wordmark-cream` / `-white` (for dark), `-night` (for light), `-gold`: one colour, star included. `wordmark-cream-star` / `-white-star` / `-night-star`: letters plus the gold star, as in the apps. Each `.svg` + `-{128,256,512}.png` (heights), transparent |
| `lockup/` | `lockup-horizontal-{dark,light}` (`.svg` + `-{128,256,512}.png` heights), `lockup-stacked-{dark,light}` and `lockup-stacked-jp-{dark,light}` with the 夜輪 · YOH-rin line (`.svg` + `-{256,512,1024}.png` heights), transparent. "dark" = for dark backgrounds |
| `social/` | `og-1200x630.png`, `post-1080x1080.png`, `banner-1500x500.png`, `avatar-512.png` |

All text in the SVGs is outlined (no fonts needed).

## Clear space and minimum size

- **Clear space**: keep free space on every side of at least **half the height of the Y** (for the mark
  alone: a quarter of the mark's width). The transparent files already include a small margin, but not the
  full clear space.
- **Minimum sizes**: mark 16 px (below 32 px use the `app-icon-16/32/48` files, which thicken the crescent);
  wordmark 14 px tall; horizontal lockup 20 px tall; stacked lockup 64 px tall; the 夜輪 line only from
  160 px tall.

## Do / don't

Do

- Use the dark variants on night or photos with dark areas, the light variants on cream or white.
- Keep the star gold (`#FFC27A`, or `#F2A54E` on light); use the one-colour files when only one colour is
  possible.
- Scale proportionally, from the SVG when you can.

Don't

- Retype "Yorin" in a font, recolour parts of the crescent, or add outlines, gradients or shadows to the mark.
- Rotate, flip or stretch the mark: the thin side of the crescent stays at the top right, under the star.
- Rearrange the lockup, change the spacing, or put the mark on busy or mid-tone backgrounds without contrast.
- Use the old Shiori name or icons.

## Regenerating

```sh
PATH=/opt/homebrew/bin:$PATH node brand/press-kit/generate.mjs
```

Reads the mark from `apps/desktop/src/lib/ds/brand/CrescentO.svelte`, the wordmark from `Wordmark.svelte`,
the icon artwork from `apps/web/scripts/brand/`, fonts from `apps/web/static/fonts`, and renders with the
Playwright Chromium from `apps/web` (as `apps/web/scripts/gen-images.mjs`). `tools/text2path.py` (fontTools)
outlines the 夜輪 line. The script checks that the transparent files are transparent and rebuilds the zip.
