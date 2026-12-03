import { describe, expect, it } from 'vitest';
import { acceptsProgress, activeTransfers, phaseLabel, transferProgress } from './status';
import { downloads, type DownloadItem } from './store.svelte';

function item(id: number, state: string, extra: Partial<DownloadItem> = {}): DownloadItem {
  return {
    id,
    kind: 'episode',
    mode: 'anime',
    ownerId: 1,
    targetId: id,
    title: 'Frieren',
    label: `Episode ${id}`,
    state,
    progress: 0,
    bytes: 0,
    totalBytes: null,
    error: null,
    quality: null,
    cover: null,
    createdAt: 0,
    finishedAt: null,
    auto: false,
    waiting: null,
    ...extra,
  };
}

describe('download badge', () => {
  it('counts only active transfers, not queued, waiting, paused or failed items', () => {
    const items = [
      item(1, 'downloading', { progress: 0.5 }),
      item(2, 'preparing'),
      item(3, 'queued'),
      item(4, 'queued', { auto: true, waiting: 'on battery' }),
      item(5, 'paused', { progress: 0.3 }),
      item(6, 'failed'),
      item(7, 'done', { progress: 1 }),
    ];
    expect(activeTransfers(items).map((d) => d.id)).toEqual([1, 2]);
    // The ring is the mean of the transfers only.
    expect(transferProgress(items)).toBeCloseTo(0.25);
  });

  it('shows nothing when nothing transfers (the title bar once read the design mock: "2 downloading")', () => {
    expect(transferProgress([])).toBe(0);
    expect(transferProgress([item(1, 'queued', { waiting: 'on battery' }), item(2, 'paused')])).toBe(0);
    downloads.items = [];
    expect(downloads.running).toBe(0);
    expect(downloads.transferProgress).toBe(0);
    downloads.items = [
      item(1, 'downloading', { progress: 0.4 }),
      item(2, 'queued', { waiting: 'on battery' }),
    ];
    expect(downloads.running).toBe(1);
    expect(downloads.transferProgress).toBeCloseTo(0.4);
    downloads.items = [];
  });

  it('says why a held item waits instead of calling it downloading', () => {
    expect(phaseLabel(item(1, 'queued', { auto: true, waiting: 'on battery' }))).toBe('Waiting (on battery)');
    expect(phaseLabel(item(1, 'queued', { auto: true, waiting: 'on a metered connection' }))).toBe(
      'Waiting (on a metered connection)',
    );
    expect(phaseLabel(item(1, 'queued'))).toBe('Queued');
    expect(phaseLabel(item(1, 'downloading', { progress: 0.42 }))).toBe('Downloading · 42%');
  });

  it('ignores a late progress tick for an item that was paused or cancelled', () => {
    expect(acceptsProgress(item(1, 'downloading'))).toBe(true);
    expect(acceptsProgress(item(1, 'preparing'))).toBe(true);
    expect(acceptsProgress(item(1, 'paused'))).toBe(false);
    expect(acceptsProgress(item(1, 'queued'))).toBe(false);
  });
});
