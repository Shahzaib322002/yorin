import { describe, expect, it } from 'vitest';
import { createMockSuwayomiApi, suwayomiHref, suwayomiLine } from './suwayomi';

describe('Suwayomi servers', () => {
  it('describes a server and links its page', () => {
    const s = {
      serverId: '42',
      name: 'Home server',
      url: 'http://192.168.1.20:4567',
      host: '192.168.1.20:4567',
      userName: '',
      signedIn: true,
      sources: [],
    };
    expect(suwayomiLine(s)).toBe('Suwayomi · 192.168.1.20:4567 · 0 sources');
    expect(suwayomiLine({ ...s, signedIn: false })).toBe('Password missing: add it again');
    expect(suwayomiHref(s)).toBe('/suwayomi/42');
  });

  it('the browser stand-in tests, adds, installs and removes', async () => {
    const api = createMockSuwayomiApi();
    await expect(api.test('nas.local:4567', 'sample-user', '')).rejects.toMatchObject({ kind: 'source' });
    expect((await api.test('nas.local:4567', '', '')).version).toBe('v2.4.2373');
    const added = await api.add('', 'nas.local:4567', '', '');
    expect(added.name).toBe('nas.local');
    expect(await api.list()).toHaveLength(2);
    const before = added.sources.length;
    const after = await api.extensionAction(
      added.serverId,
      'eu.kanade.tachiyomi.extension.all.newsource',
      'install',
    );
    expect(after.sources.length).toBe(before + 1);
    await api.remove(added.serverId);
    expect(await api.list()).toHaveLength(1);
  });
});
