import { describe, expect, it } from 'vitest';
import { createMockServersApi, serverHref, serverLine } from './servers';

describe('media servers', () => {
  it('describes a server in one quiet line', () => {
    const s = {
      sourceId: '7',
      provider: 'jellyfin:7',
      kind: 'jellyfin',
      kindName: 'Jellyfin',
      name: 'Den Server',
      url: 'http://nas.local:8096',
      host: 'nas.local',
      userName: 'sample-user',
      signedIn: true,
    };
    expect(serverLine(s)).toBe('Jellyfin · nas.local · sample-user');
    expect(serverLine({ ...s, signedIn: false })).toBe('Signed out: add it again');
    expect(serverHref(s)).toBe('/server/7');
  });

  it('adds and removes servers (browser mock)', async () => {
    const api = createMockServersApi();
    const before = (await api.list()).length;
    await expect(api.add('nas.local:8096', 'sample-user', '')).rejects.toBeTruthy();
    const added = await api.add('nas.local:8096', 'sample-user', 'pw');
    expect(added.host).toBe('nas.local');
    expect(await api.list()).toHaveLength(before + 1);
    await api.remove(added.sourceId);
    expect(await api.list()).toHaveLength(before);
  });
});
