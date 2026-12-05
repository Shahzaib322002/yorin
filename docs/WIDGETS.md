# Home Screen widgets + Live Activities

Written 2026-12-05. Two widgets and one Live Activity, all reading data the app publishes — the widgets never
touch the database.

> Not embedded in the sideloaded build right now: LiveContainer does not support app extensions (its README
> Limitations: "App extensions aren't supported"), and embedding `YorinWidgets.appex` breaks launching there —
> LiveContainer fails mapping `YorinWidgets.appex.lcpatch` ("Bad file descriptor"). The extension target stays
> in the project; re-add the dependency on the Yorin target in `project.yml` for a normally-installed (signed,
> not LiveContainer) build. The app detects the missing extension (`DownloadLiveActivity.isAvailable`) and
> simply never starts a Live Activity; the publisher no-ops without the App Group container. Widgets could
> never show on the Home Screen from inside LiveContainer anyway: SpringBoard does not know the app exists
> there.

## What exists

- **Continue Watching** (small + medium): the titles left off, their episode line ("S1·E5 · 12m left") and a
  progress bar. Small shows the first title, medium the first three. Tapping a row opens that title in the app
  (`yorin://media/<media id>`, `MediaLinks` in `App/Shell/DeepLinks.swift`).
- **Downloads** (small + medium): the active downloads with progress, speed ("2.4 MB/s") and time left
  ("3 min left"). Tapping one opens the app.
- **Download Live Activity**: the first downloading item on the lock screen and Dynamic Island (title, progress,
  speed). Started when a download starts, updated as it moves (at most every 2 s), ended when it finishes, fails
  or pauses.

## How it works

The app and the widgets share one App Group, `group.app.yorin.ios`, and one file in it, `widget-data.json`
(`App/Widgets/Shared/WidgetSharedData.swift`, Foundation only so both targets compile it). The app publishes
(`App/Widgets/WidgetDataPublisher.swift`, throttled to one write every 0.5 s — the speed display's cadence — and
a `WidgetCenter.reloadAllTimelines()` on each write):

- Continue Watching, from `MediaLibraryModel.load` (all modes, newest first, at most 8 rows).
- Active downloads, from `MediaDownloadCenter` (`progressed` and `changed`, so progress ticks and state changes
  both publish).

The widget extension (`YorinWidgets` target, `App/Widgets/Extension/`, `@main YorinWidgets`) reads the file on
its timeline and refreshes on its own after a minute as a backstop. The Live Activity's attributes
(`DownloadActivityAttributes`, in `Shared/`) are started, updated and ended by `DownloadLiveActivity`
(`App/Widgets/DownloadLiveActivity.swift`), driven from the same `publishWidgets()` hook in the download center.

## Targets and signing

- `YorinWidgets` (`apps/ios/project.yml`, `type: app-extension`, bundle `app.yorin.ios.widgets`) is attached to
  the plain `Yorin` target only, as a dependency (Xcode embeds it automatically). `YorinFriends` has no widget
  extension: its build excludes `App/Widgets/Extension/` and never starts a Live Activity (the extension is
  looked up in the bundle first) or publishes anything (no App Group entitlement).
- Entitlements: `App/Yorin.entitlements` and `App/Widgets/YorinWidgets.entitlements` both carry
  `group.app.yorin.ios`. `NSSupportsLiveActivities` is in both Info.plists (they must stay identical apart from
  the Friends keys; `scripts/leak-guard.sh` checks).
- The widget target's sources are only `App/Widgets/Extension/` + `App/Widgets/Shared/`; the app target
  excludes `Widgets/Extension/` (the `@main` entry point must not compile into the app). The app target compiles
  `Shared/` (the store) and `App/Widgets/WidgetDataPublisher.swift` + `DownloadLiveActivity.swift`.

## Limits (read before promising anything)

- **Nothing here was verified on a device.** No Xcode on the Linux VM: the extension target, the entitlements,
  the App Group and the Live Activity were all checked by reading only. The first device build is the real test.
- **The App Group needs the group in the provisioning profile.** An unsigned/sideloaded build may get the widget
  but no shared container: then `containerURL()` is nil, publishing is a no-op and the widgets show their empty
  states. With a proper (developer/AltStore/SideStore) profile that includes the group, sharing works.
- **Widget reloads are budgeted by iOS.** The publisher reloads timelines on every (throttled) publish, but the
  system may coalesce or delay them; the widget's own 60 s timeline refresh is the backstop. Download progress
  in the widget is therefore approximate, never second-accurate.
- **One Live Activity at a time**, for the first downloading item. The widget lists the rest.
- **Live Activities can be off.** The user can disable them in Settings (or the system can refuse the request);
  the request failure is swallowed and the widget still shows the download.
- **No cover art in the widgets yet.** The shared data carries titles and progress only; images would need the
  widget to fetch covers itself.

## Tests

`AppTests/WidgetDataTests.swift`: the shared store round-trips through JSON in a temp directory, and the
publisher's download mapping (titles, speed, time left, states, finished/paused items hidden). The Continue
Watching mapping is not covered (it needs history rows from the database). The widget UI and the Live Activity
have no tests: they need a device build.
