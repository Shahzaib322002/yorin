# Launch animation

One short logo intro at app start, the same on desktop, iOS and Android: the Crescent O's crescent sweeps
around its ring, the star lights with a soft bloom, then the logo eases out into the app. Simple enough to
see every day.

| Platform | Where |
| --- | --- |
| Desktop | `apps/desktop/src/lib/shell/LaunchIntro.svelte`, mounted in `src/routes/+layout.svelte`; window colour in `tauri.conf.json` / `tauri.macos.conf.json` and `match_launch_background` in `src-tauri/src/lib.rs`; first paint in `src/app.html` |
| iOS | `apps/ios/App/Shell/LaunchIntro.swift` (`.launchIntro()` in `TachiyomiApp.swift`); launch screen `UILaunchScreen` in both Info.plists with `Yorin/LaunchBackground` and `Yorin/LaunchMark` |
| Android (mihon repo) | `res/drawable/splash_icon_animated.xml` (Android 12+), `splash_icon.xml` (older), `values-v31/splash.xml`, splash colours in `values{,-night}/colors.xml`, exit in `MainActivity.setSplashScreenExitAnimation` |

## Geometry

Everything is in the mark's 100-unit box (the same paths as `CrescentO.svelte` and the launcher foreground):

- Ring: outer circle centre (48.2, 51.8) r 29, hole centre (52.8, 47.2) r 20.8, even-odd fill. Thin at the
  top right, thick at the bottom left.
- Star: the four-point star centred on (75.42, 24.58).
- Sweep: a circle at the ring's centre, r 21.5, stroke 17 (covers the whole band), starting at -45° (the
  ring's thin tip, under the star) and running clockwise. The reveal grows from that start.
- Size: 168 pt/px for the 100-unit box on iOS and desktop (ring ≈ 97 pt across), centred on the full screen
  or window. Android's splash icon size is set by the system, and it shows only the middle of an icon
  without a background (a 160 dp view of the 288 dp, 108-unit drawable: about ±30 units). So on Android the
  mark is scaled to 0.636 and centred on its bounding box, the bloom is r 36 and the flare r 10 at most
  (both transparent at their edges), and nothing drawn reaches more than 28 units from the centre.

## Colours

| | Dark | Light |
| --- | --- | --- |
| Background | `#0F1030` night | `#F6F1E6` cream |
| Ring | `#F3EAD3` moon | `#1E1F55` indigo |
| Faint track (start frame) | ring at 14 % | ring at 10 % |
| Star | `#FFC27A` | `#F2A54E` (a touch deeper so it reads on cream) |
| Bloom | moon `#F3EAD3` | `#3436A0` |
| Star flare | star colour at 55 % → 0 | same |

Bloom gradient (radial, r 46 at the ring centre): 0 % at 0.4, 20 % at 0.62, 6 % at 0.8, 0 % at 1 – a halo just
outside the ring, never a filter blur.

The scheme follows the app's theme (desktop and iOS) or the system night mode (Android splash).

## Timeline

All times from the first frame. Curves are CSS cubic-béziers; in keyframed values the curve applies to each
segment.

| Element | Time | Change | Curve |
| --- | --- | --- | --- |
| Start frame | 0 | faint track only, turned -28°, at 94 % | – |
| Mark (track + crescent) | 0–700 ms | rotate -28° → 0, scale 0.94 → 1 | (0.2, 0.8, 0.2, 1) |
| Crescent sweep | 60–580 ms | reveal 0 → 100 % clockwise from the thin tip | (0.55, 0, 0.25, 1) |
| Bloom | 360–840 ms | opacity 0 → 1 (55 %) → 0.6; scale 0.75 → 1 → 1.04 | ease-out |
| Star | 440–820 ms | opacity 0 → 1, scale 0 → 1.2 → 1, rotate -90° → -8° → 0 (peak at 60 %) | (0.3, 0.9, 0.3, 1.2) |
| Star flare | 480–900 ms | opacity 0 → 1 (35 %) → 0, scale 0.4 → 1.6 | ease-out |
| Exit: logo | exit + 0–260 ms | opacity → 0, scale → 1.14 | (0.4, 0, 0.7, 0.2) |
| Exit: background | exit + 40–340 ms | opacity → 0, revealing the app | (0.2, 0, 0.2, 1) |

The exit starts at **max(app ready, 640 ms)**: by 640 ms the ring has closed and the star is in. With the app
ready at once the whole intro takes ≈ 980 ms, of which ≈ 700 ms is the logo itself. If the app isn't ready
after the entrance (860 ms), the bloom breathes slowly (0.6 ↔ 0.85, 1.6 s) until it is (desktop only; on iOS
and Android the app's first screen is up by then).

## Rules

- Never slows startup: the app loads and renders underneath from the start; the intro only covers it.
- Cold start only: never when returning from the background, on a configuration change, or on a webview
  reload in the same session (desktop: `sessionStorage`; iOS: once per process; Android: only when
  `savedInstanceState == null`, as before).
- Reduce Motion (iOS setting, desktop system or Settings > Reduce motion, Android "Remove animations"): the
  finished logo, still, then a plain 180 ms fade from 200 ms.
- iOS: the launch screen is static by requirement. It shows the background and `LaunchMark`, which is the
  intro's exact first frame (rendered from the same paths at @2x/@3x), centred on the full screen
  (`UIImageRespectsSafeAreaInsets` false), so the hand-off is seamless.
- Android 12+: the animated vector is the splash icon (860 ms, the system allows ≤ 1000 ms). A vector can't
  mask, so the sweep is a stroke in the splash colour lying over the ring and retracting
  (`trimPathStart`), with the faint track drawn on top. Before Android 12 the splash shows the finished logo
  still, then the same exit.
- Desktop: an overlay in the webview, pure CSS/SVG. The window's colour before the webview paints is the
  night background (`backgroundColor`), switched to cream at setup when the system is light; `app.html`
  paints the same colour before `app.css` loads. The macOS window stays solid.

## Preview

The standalone preview (HTML/SVG, dark and light, a "ready at" slider and Reduce Motion) was used to tune
this; its CSS is the desktop component's CSS.
