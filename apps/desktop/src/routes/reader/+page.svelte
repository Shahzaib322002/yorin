<script lang="ts">
  import { goto } from '$app/navigation';
  import { page } from '$app/state';
  import { MockReaderSource, type MockVariant } from '$lib/reader/mock';
  import Reader from '$lib/reader/Reader.svelte';
  // Installs the Tauri reader source when running in the app (side effect of the API module).
  import '$lib/api';
  import { getReaderSource } from '$lib/reader/source';
  import type { ReaderChapterInfo } from '$lib/reader/types';
  import { libraryTitle } from '$lib/tracking/titles';

  /**
   * The full-window reader, outside the shell: `/reader?manga=<id>&chapter=<id>`. `?mock` (or `?mock=strip` for
   * the 200-page webtoon) reads the generated mock chapters whatever source is installed; otherwise the reader
   * uses `readerSource` (the Tauri IPC source once `setReaderSource()` ran, the mock in a plain browser).
   * Read once: the reader moves between chapters itself and mirrors the chapter in the URL.
   */
  const query = page.url.searchParams;
  const mock = query.get('mock');
  const variant: MockVariant = mock === 'strip' ? 'strip' : 'paged';
  const source = mock !== null ? new MockReaderSource() : getReaderSource();
  const fallback = MockReaderSource.start(variant);
  const mangaId = query.get('manga') ?? (mock !== null ? fallback.mangaId : '');
  const chapterId = query.get('chapter') ?? (mock !== null ? fallback.chapterId : '');

  let mangaTitle = $state('');
  const title = $derived(mangaTitle ? libraryTitle(mangaTitle, 'manga') : 'Reader');

  function onchapter(c: ReaderChapterInfo) {
    mangaTitle = c.mangaTitle;
    const url = new URL(page.url.href);
    url.searchParams.set('manga', c.mangaId);
    url.searchParams.set('chapter', c.id);
    void goto(url, { shallow: true, replace: true });
  }

  function onexit() {
    if (history.length > 1) history.back();
    else void goto('/');
  }
</script>

<svelte:head><title>{title} · Yorin</title></svelte:head>

<Reader
  {source}
  {mangaId}
  {chapterId}
  initialMode={mock === 'strip' ? 'strip' : undefined}
  {onchapter}
  {onexit}
/>
