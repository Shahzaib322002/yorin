# Subtitle languages: only the languages you want

Shared spec for desktop, iOS and Android (owner, 2026-12-04: "In settings, can I make a list of only the languages I
want shown, nothing else, so I don't get shown a lot?"). Batch C added the "Subtitle languages" preference that
filtered online results (OpenSubtitles, SubtitleCat). It now filters every subtitle list in the player. Code: desktop
`src/lib/player/subtitle-langs.ts` + `TracksPanel.svelte` + `AudioSettings.svelte`, iOS
`MediaCore/SubtitleFiles.swift` (`SubtitleLanguages`) + `PlayerSubtitlePanels.swift` + `WatchingSettingsView.swift`,
Android `PlayerPreferences` + `PlayerSheets.kt` + `SettingsWatchingScreen.kt`.

## The preference

- An ordered list of language codes (primary subtag; `pt-br` and `es-419` kept as they are). Default unchanged: the
  device/system language, then English.
- **Chosen**: the user saved a list (desktop: the saved list is not empty; iOS/Android: the stored key exists).
  Until then the list only filters online results, as in batch C, so nothing disappears for anyone who never opened
  the setting.

## Filtering the player's subtitle panel

Once chosen, every section is filtered: **embedded** tracks, tracks **from the stream / add-on** (and HLS
renditions), and **online** results. A track stays when:

1. its language matches a listed one with the platform's existing matcher, unchanged (desktop `sameLanguage`, iOS
   `MediaLanguage.matches`, Android's equivalent: `en` = `eng` = `en-US` = "English"); or
2. it is the **selected** track (never hidden while on); or
3. it is a **custom** file the user loaded (always shown).

Tracks with **no known language** (no tag, `und`, unparseable) are not hidden: they are listed under **Other** at
the end of their section (or as one "Other" group, per platform layout). "Off" is always there.

When something was hidden, the panel shows one quiet line at the end, **"N more in other languages"**, with a
**Show all languages** toggle (switch or button) that reveals them for this playback only (not saved; the next
playback starts filtered again). Without anything hidden there is no line.

The settings line in the panel ("Subtitle languages: English, Estonian · Edit") may link to the setting.

## Auto-selection

Unchanged: the preferred subtitle is still picked from **all** tracks with the existing rules (the filter is only
what the panel lists). Since the picked track is the selected one, it is always visible.

## Editing the setting

Settings › (Watching / Audio & subtitles) › **Subtitle languages** opens a list editor:

- the chosen languages first, in order, each with a checkmark (and drag handles or up/down where the platform
  makes it easy: reordering is optional; order only decides the display order of online results),
- then every other language (flag + name), alphabetical, tap to add,
- a **search** field filtering both by name or code,
- the footer: "The player lists subtitles in these languages. Others stay one tap away under Show all languages.
  Subtitles without a language are always shown under Other."
- removing the last language is not possible (at least one stays).

## Tests (each platform)

- Filter: a list with embedded `eng`, `jpn`, `spa`, an untagged track and a selected `spa` track, preference
  `["en"]` chosen → shows English, Spanish (selected) and the untagged one under Other; hidden count 1 (Japanese);
  Show all → all four. Not chosen → embedded and stream tracks all shown, online filtered by the default list.
- Language codes: `eng`/`en-US`/`English` match `en`; `pt-BR` matches `pt-br`.
- Auto-selection still picks the preferred language when the list hides others.
