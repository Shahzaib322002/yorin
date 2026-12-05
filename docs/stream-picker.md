# A calmer stream picker

Shared spec for "Where to watch" and the player's Sources sheet on desktop, iOS and Android (phone and TV). Owner,
2026-12-04: "Sources in the player can clog, some having thousands of options." Loading (results arriving per
provider, timeouts, retry) belongs to the loader; the picker is built over a list of **provider groups that grows as
providers answer**, never assuming all results are in.

## Layout

1. **Filter chips** at the top (one scrolling row; on TV a focusable row above the list).
2. **Best match**: one row, the stream Play would pick (Play's order over the loaded streams that pass the filters),
   labelled "Best match · <provider>". It updates as providers answer. It also stays in its group. Never a torrent
   (torrents only play when picked): with only torrents loaded there is no Best match row.
3. **Provider groups** (source / add-on / plugin / server) in the loader's order. Each group is collapsed to its best
   **3** streams (Play's order within the group) with **Show all N** (N = streams passing the filters). Expanded, a
   group shows every stream and **Show fewer**. A loading group shows its spinner row, a failed one its error, as today.
4. A group with more than **30** streams (before filters) gets a **search field** when expanded: case-insensitive,
   every word of the query must appear in the stream's text (name, title, release line, quality, server label).
5. Lists render **lazily** (List / LazyColumn / a virtual list): a group with thousands of streams draws only the rows
   on screen.
6. **Live loading** (`docs/LIVE_STREAMS.md`): providers still searching show a spinner row each and "Still searching:
   A, B and N more"; a timed-out or failed provider shows why with Retry; groups join as providers answer.

Rows keep each platform's existing stream row design.

## Filters

Chips show only for a facet with at least two values among the loaded streams. Within a facet chips are OR, across
facets AND; nothing selected = everything. Filters apply to the Best match row and every group. A group left empty by
the filters shows one line, "None of its N streams match the filters".

| Facet | Values | From |
| --- | --- | --- |
| Quality | **4K** (2160p, 4K, UHD), **1080p**, **720p**, **Other** (everything else, including unknown) | the platform's quality label / release text |
| Language | audio and subtitle languages named by the stream (display names) | the release parser's audio/sub languages, the stream's audio language |
| Type | **Web** (plain HTTP), **Debrid** (debrid / TorBox / cached links), **P2P** (torrent `infoHash` / `magnet:`) | the stream's URL and release text |
| Sub/Dub (anime) | **Sub**, **Dub** ("both" counts as either) | the stream's kind (`SubDubChoice` / release kinds) |

## Logic (pure, unit-tested on each platform)

- `qualityBucket(stream)`, `typeOf(stream)`, `languages(stream)`, `subDub(stream)`.
- `facets(streams)`: the chip values present, in the order above (languages by count, then name).
- `filter(streams, selection)`.
- `bestMatch(groups, selection)`: Play's first stream among the filtered loaded streams.
- `visible(group, selection, expanded, query)`: the rows to draw (preview 3 / all / searched) and the "Show all N" count.
