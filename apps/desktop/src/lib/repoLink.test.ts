import { describe, expect, it } from 'vitest';
import { explainRepoFailure, failedRepoLinkKind, repoLinkKind, repoLinkMessage } from './repoLink';

describe('repoLinkKind', () => {
  it('spots Aniyomi repositories from the address', () => {
    expect(repoLinkKind('https://example.invalid/owner/extensions/raw/repo/index.pb')).toBe('aniyomi');
    expect(repoLinkKind('https://example.invalid/owner/aniyomi-extensions')).toBe('aniyomi');
  });

  it('leaves other addresses to the fetch', () => {
    expect(repoLinkKind('https://example.invalid/owner/manga/index.json')).toBeNull();
    expect(repoLinkKind('not a link')).toBeNull();
  });
});

describe('failedRepoLinkKind', () => {
  it('names Mihon repositories in the manga field only', () => {
    expect(failedRepoLinkKind('https://example.invalid/repo/index.min.json', 'manga')).toBe('mihon');
    expect(failedRepoLinkKind('https://example.invalid/repo/repo.json', 'manga')).toBe('mihon');
    expect(failedRepoLinkKind('https://example.invalid/repo/repo.json', 'plugins')).toBe('unusable');
  });

  it('calls an object that is no Aidoku source list unusable', () => {
    const map =
      'Not an extension repo (index.json): invalid type: map, expected a sequence at line 1 column 0';
    expect(failedRepoLinkKind('https://example.invalid/repo/index.min.json', 'manga', map)).toBe('unusable');
    expect(failedRepoLinkKind('https://example.invalid/repo/repo.json', 'manga', map)).toBe('unusable');
  });

  it('calls everything else unusable', () => {
    expect(failedRepoLinkKind('https://example.invalid/repo/index.json', 'manga')).toBe('unusable');
    expect(failedRepoLinkKind('https://example.invalid/repo/index.pb', 'media')).toBe('aniyomi');
  });
});

describe('repoLinkMessage', () => {
  it('explains and hints', () => {
    expect(repoLinkMessage('aniyomi', 'media')).toContain('Aniyomi');
    expect(repoLinkMessage('mihon', 'manga')).toContain('Suwayomi');
    expect(repoLinkMessage('unusable', 'media')).toContain('media.json');
  });
});

describe('explainRepoFailure', () => {
  const link = 'https://example.invalid/repo/index.json';

  it('keeps connection problems as they are', () => {
    const r = explainRepoFailure(link, 'media', { kind: 'Network', message: 'connection refused' });
    expect(r).toEqual({ kind: null, text: 'connection refused' });
  });

  it('explains error statuses and unknown data', () => {
    expect(
      explainRepoFailure(link, 'media', { kind: 'Network', message: 'HTTP 404 from example.invalid' }).kind,
    ).toBe('unusable');
    expect(
      explainRepoFailure(link, 'manga', { kind: 'Integrity', message: 'Not an extension repo' }).kind,
    ).toBe('unusable');
  });
});
