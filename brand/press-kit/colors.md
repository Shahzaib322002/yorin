# Yorin colours and type

Source of truth: `apps/web/src/lib/styles/tokens.css` (copied from the desktop tokens), the Crescent O
component `apps/desktop/src/lib/ds/brand/CrescentO.svelte` and `docs/brand-launch-animation.md`.

## Brand colours

| Name | Hex | RGB | Use |
| --- | --- | --- | --- |
| Night | `#0F1030` | 15 16 48 | Main dark background, ink on light backgrounds |
| Indigo | `#1E1F55` | 30 31 85 | Mark on light backgrounds, text on the gold primary |
| Moon | `#F3EAD3` | 243 234 211 | The crescent on dark backgrounds |
| Cream (paper) | `#F6F1E6` | 246 241 230 | Text on dark, light background |
| Star gold | `#FFC27A` | 255 194 122 | The star, primary accent on dark |
| Star deep | `#F2A54E` | 242 165 78 | The star on cream / light backgrounds |
| Tile top | `#2A2B6E` | 42 43 110 | App icon gradient, top left |
| Tile bottom | `#121338` | 18 19 56 | App icon gradient, bottom right |

The app icon tile is a linear gradient from Tile top (top left) to Tile bottom (bottom right).

## UI palettes

| | Night ring (dark, default) | Moonlit (light) |
| --- | --- | --- |
| Background | `#0F1030` | `#F6F1E6` |
| Text | `#F6F1E6` | `#16173A` |
| Secondary text | `#F6F1E6` at 68 % | `#16173A` at 68 % |
| Primary / accent | `#FFC27A` (text on it `#1E1F55`) | `#3436A0` (text on it `#FFFFFF`) |

Supporting highlight colours used in the site's artwork: pink `#FF5C8A`, amber `#FFB547`, glow blue
`rgb(80 82 220)`.

## Typeface

- **Outfit** (variable, weights 100–900; SIL Open Font License) for all Latin text. Headlines 600–650 with
  tight tracking (-0.04em at display sizes), body 400–500.
- **Zen Kaku Gothic New** Medium for Japanese (夜輪).
- The wordmark is custom lettering, not typed Outfit: always use the files, never retype "Yorin".
- Font files in the repo: `apps/web/static/fonts/` (Outfit-Variable.woff, Zen subset).
