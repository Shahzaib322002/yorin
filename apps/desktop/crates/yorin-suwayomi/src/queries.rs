//! The GraphQL documents, exactly as `docs/SUWAYOMI.md` lists them (the same text on every platform). Flat manga and
//! chapter fields only: master moved per-user read state under `user`. `fetchManga` and `fetchChapters` are deprecated
//! in favour of `fetchMangaAndChapters` but exist on current stable, master and older servers.

/// Manga fields (`types/MangaType.kt`).
pub const MANGA_FIELDS: &str = "id title thumbnailUrl author artist description genre status url realUrl initialized";

/// Extension fields (`types/ExtensionType.kt`).
pub const EXTENSION_FIELDS: &str = "pkgName name lang versionName iconUrl isInstalled hasUpdate isObsolete isNsfw";

/// Test connection (`queries/InfoQuery.kt`).
pub const ABOUT: &str = "query { aboutServer { name version buildType } }";

/// The installed sources (`queries/SourceQuery.kt`); the server's Local source (id `"0"`) is dropped after.
pub const SOURCES: &str = "query { sources { nodes { id name lang displayName iconUrl isNsfw supportsLatest } } }";

/// Popular / latest / search: `$type` is `POPULAR`, `LATEST` or `SEARCH`; pages count from 1.
pub fn fetch_source_manga() -> String {
    format!(
        "mutation($source: LongString!, $type: FetchSourceMangaType!, $page: Int!, $query: String) {{ \
         fetchSourceManga(input: {{source: $source, type: $type, page: $page, query: $query}}) {{ \
         hasNextPage mangas {{ {MANGA_FIELDS} }} }} }}"
    )
}

/// Details of one manga.
pub fn fetch_manga() -> String {
    format!("mutation($id: Int!) {{ fetchManga(input: {{id: $id}}) {{ manga {{ {MANGA_FIELDS} }} }} }}")
}

/// A manga's chapters, fetched from the source by the server.
pub const FETCH_CHAPTERS: &str = "mutation($mangaId: Int!) { fetchChapters(input: {mangaId: $mangaId}) { chapters { id name chapterNumber scanlator uploadDate sourceOrder } } }";

/// A chapter's pages, as server paths (`/api/v1/manga/{id}/chapter/{sourceOrder}/page/{n}`).
pub const FETCH_CHAPTER_PAGES: &str =
    "mutation($chapterId: Int!) { fetchChapterPages(input: {chapterId: $chapterId}) { pages } }";

/// The extensions the server knows.
pub fn extensions() -> String {
    format!("query {{ extensions {{ nodes {{ {EXTENSION_FIELDS} }} }} }}")
}

/// The extensions after re-reading the server's repositories.
pub fn fetch_extensions() -> String {
    format!("mutation {{ fetchExtensions(input: {{}}) {{ extensions {{ {EXTENSION_FIELDS} }} }} }}")
}

/// Install, update or remove an extension on the server (`id` = pkgName).
pub const UPDATE_EXTENSION: &str = "mutation($id: String!, $install: Boolean, $update: Boolean, $uninstall: Boolean) { updateExtension(input: {id: $id, patch: {install: $install, update: $update, uninstall: $uninstall}}) { extension { pkgName isInstalled hasUpdate } } }";
