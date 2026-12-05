import type { DownloadItem_Serialize as DownloadItem } from '$lib/ipc/bindings';

/** A sample queue for the browser preview (`window.__yorinDownloads.demo()`): every type and state. Dev only. */
let next = 1;
const day = 86_400_000;
const now = Date.UTC(2026, 11, 4, 12);

function item(
  p: Partial<DownloadItem> & Pick<DownloadItem, 'kind' | 'mode' | 'ownerId' | 'title' | 'label'>,
) {
  const id = next++;
  return {
    id,
    targetId: id * 10,
    state: 'done',
    progress: 1,
    bytes: null,
    totalBytes: null,
    error: null,
    quality: p.kind === 'episode' ? '1080p' : null,
    cover: null,
    createdAt: now - day,
    finishedAt: null,
    auto: false,
    waiting: null,
    ...p,
  } satisfies DownloadItem;
}

export function demoItems(): DownloadItem[] {
  next = 1;
  const eps = (
    mode: string,
    ownerId: number,
    title: string,
    from: number,
    n: number,
    size: number,
    ago: number,
  ) =>
    Array.from({ length: n }, (_, i) =>
      item({
        kind: 'episode',
        mode,
        ownerId,
        title,
        label: mode === 'tv' ? `S1 · E${from + i}` : `Episode ${from + i}`,
        bytes: size + i * 9e6,
        finishedAt: now - ago - i * 60_000,
      }),
    );
  const chs = (ownerId: number, title: string, from: number, n: number, ago: number) =>
    Array.from({ length: n }, (_, i) =>
      item({
        kind: 'chapter',
        mode: 'manga',
        ownerId,
        title,
        label: `Chapter ${from + i}`,
        bytes: 14e6 + i * 2e6,
        finishedAt: now - ago - i * 60_000,
      }),
    );
  return [
    // The queue, in order.
    item({
      kind: 'episode',
      mode: 'anime',
      ownerId: 1,
      title: "Frieren: Beyond Journey's End",
      label: 'Episode 5',
      state: 'downloading',
      progress: 0.62,
      bytes: 255e6,
      totalBytes: 412e6,
    }),
    item({
      kind: 'episode',
      mode: 'movie',
      ownerId: 5,
      title: 'Perfect Days',
      label: 'Movie',
      state: 'downloading',
      progress: 0.18,
      bytes: 380e6,
      totalBytes: 2.1e9,
    }),
    item({
      kind: 'chapter',
      mode: 'manga',
      ownerId: 7,
      title: 'Witch Hat Atelier',
      label: 'Chapter 78',
      state: 'preparing',
      progress: 0,
    }),
    item({
      kind: 'episode',
      mode: 'tv',
      ownerId: 3,
      title: 'Severance',
      label: 'S2 · E6',
      state: 'paused',
      progress: 0.12,
      bytes: 168e6,
      totalBytes: 1.4e9,
    }),
    item({
      kind: 'episode',
      mode: 'anime',
      ownerId: 2,
      title: 'Dandadan',
      label: 'Episode 12',
      state: 'queued',
      progress: 0,
      waiting: 'on battery',
      auto: true,
    }),
    item({
      kind: 'episode',
      mode: 'anime',
      ownerId: 2,
      title: 'Dandadan',
      label: 'Episode 13',
      state: 'queued',
      progress: 0,
    }),
    item({
      kind: 'chapter',
      mode: 'manga',
      ownerId: 8,
      title: 'Sakamoto Days',
      label: 'Chapter 154',
      state: 'failed',
      progress: 0.4,
      error: 'The source returned 503',
    }),
    // Finished.
    ...eps('anime', 1, "Frieren: Beyond Journey's End", 1, 4, 380e6, 2 * 3600_000),
    ...eps('tv', 3, 'Severance', 1, 5, 1.1e9, day),
    item({
      kind: 'episode',
      mode: 'movie',
      ownerId: 6,
      title: 'Dune: Part Two',
      label: 'Movie',
      bytes: 4.6e9,
      quality: '2160p',
      finishedAt: now - 3 * day,
    }),
    ...chs(8, 'Sakamoto Days', 151, 3, 5 * day),
    ...chs(9, 'Hikaru Died That Summer', 31, 1, 6 * day),
    ...eps('anime', 4, 'The Apothecary Diaries', 1, 2, 340e6, 8 * day),
  ];
}

/** Bytes per second for the transfers above. */
export function demoSpeeds(): Record<number, number> {
  return { 1: 4.2e6, 2: 11.8e6 };
}
