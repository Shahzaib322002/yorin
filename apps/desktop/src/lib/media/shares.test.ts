import { describe, expect, it } from 'vitest';
import { createMockSharesApi, crumbs, filterEntries, shareHref, shareLine } from './shares';

describe('shared folders', () => {
  it('describes a share and links its folders', () => {
    const s = {
      sourceId: '7',
      provider: 'share:7',
      kind: 'webdav',
      kindName: 'WebDAV',
      name: 'nas.local',
      url: 'http://nas.local/dav',
      host: 'nas.local/dav',
      userName: 'sample-user',
      signedIn: true,
    };
    expect(shareLine(s)).toBe('WebDAV · nas.local/dav · sample-user');
    expect(shareLine({ ...s, signedIn: false })).toBe('Password missing: add it again');
    expect(shareHref(s)).toBe('/share/7');
    expect(shareHref(s, '/TV Shows/A & B')).toBe('/share/7?path=%2FTV%20Shows%2FA%20%26%20B');
  });

  it('splits a path into breadcrumbs', () => {
    expect(crumbs('/')).toEqual([{ name: 'Root', path: '/' }]);
    expect(crumbs('/Movies/Extras')).toEqual([
      { name: 'Root', path: '/' },
      { name: 'Movies', path: '/Movies' },
      { name: 'Extras', path: '/Movies/Extras' },
    ]);
  });

  it('searches the current folder by name (browser mock)', async () => {
    const api = createMockSharesApi();
    const [share] = await api.list();
    const root = await api.folder(share!.sourceId, '/');
    expect(root[0]!.folder).toBe(true);
    expect(filterEntries(root, 'ALIEN').map((e) => e.title)).toEqual(['Alien (1979)']);
    expect(filterEntries(root, '  ')).toHaveLength(root.length);
    await expect(api.folder(share!.sourceId, '/missing')).rejects.toBeTruthy();
    const added = await api.add('nas.local/dav', '', '');
    expect(await api.list()).toHaveLength(2);
    await api.remove(added.sourceId);
    expect(await api.list()).toHaveLength(1);
  });
});
