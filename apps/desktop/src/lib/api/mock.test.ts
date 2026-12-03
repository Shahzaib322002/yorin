import { describe, expect, it } from 'vitest';
import { mockApi as api } from './mock';

describe('mock manga API', () => {
  it('serves a believable library that reacts to writes', async () => {
    const lib = await api.library();
    expect(lib.length).toBe(40);
    expect(new Set(lib.flatMap((e) => e.categoryIds)).size).toBe(4);
    let changes = 0;
    const off = await api.onLibraryChanged(() => changes++);
    const first = lib[0]!;
    await api.removeFromLibrary([first.id]);
    expect((await api.library()).some((e) => e.id === first.id)).toBe(false);
    await api.setFavorite(first.id, true, [2]);
    expect((await api.library()).find((e) => e.id === first.id)?.categoryIds).toEqual([2]);
    expect(changes).toBe(2);
    off();
  });

  it('ranks library search hits by title first', async () => {
    const ids = await api.searchLibrary('lantern');
    const lib = await api.library();
    const titles = ids.map((id) => lib.find((e) => e.id === id)!.title);
    expect(titles[0]).toBe('Lanternfall Station');
  });

  it('pages a source and asks for a challenge on Atlas until solved', async () => {
    const sources = await api.sources();
    expect(sources[0]!.isLocal).toBe(true);
    const moon = sources.find((s) => s.name === 'Moonleaf Comics')!;
    const p1 = await api.popular(moon.id, 1);
    expect(p1.mangas).toHaveLength(24);
    expect(p1.hasNextPage).toBe(true);
    const atlas = sources.find((s) => s.name === 'Atlas Scans')!;
    await expect(api.popular(atlas.id, 1)).rejects.toMatchObject({ kind: 'Challenge' });
    expect(await api.openChallenge('https://atlas-scans.example/')).toBe(true);
    expect((await api.popular(atlas.id, 1)).mangas.length).toBeGreaterThan(0);
  });

  it('marks earlier chapters read', async () => {
    const lib = await api.library();
    const target = lib.find((e) => e.readCount === 0 && e.total > 5)!;
    const chs = await api.chapters(target.id);
    await api.markPreviousRead(chs[2]!.id);
    const after = await api.chapters(target.id);
    expect(after.filter((c) => c.read).length).toBe(chs.length - 3);
  });
});
