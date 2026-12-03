import { describe, expect, it } from 'vitest';
import { ago, initials, names, normaliseCode, prettyCode, remoteImg } from './format';

describe('account format', () => {
  it('sends remote images through the app route', () => {
    expect(remoteImg('https://cdn.x/a b.png', true, false)).toBe(
      'yorin://localhost/img?u=https%3A%2F%2Fcdn.x%2Fa%20b.png',
    );
    expect(remoteImg('https://cdn.x/a.png', true, true)).toMatch(/^http:\/\/yorin\.localhost\/img\?u=/);
    expect(remoteImg('https://cdn.x/a.png', false, false)).toBe('https://cdn.x/a.png');
    expect(remoteImg(null, true, false)).toBeNull();
  });

  it('reads and shows friend codes', () => {
    expect(normaliseCode(' abcd-23 45xyz')).toBe('ABCD2345');
    expect(prettyCode('abcd2345')).toBe('ABCD 2345');
  });

  it('says how long ago', () => {
    const now = 1_000_000_000_000;
    expect(ago(null, now)).toBe('never');
    expect(ago(now - 10_000, now)).toBe('just now');
    expect(ago(now - 5 * 60_000, now)).toBe('5 min ago');
    expect(ago(now - 3 * 3_600_000, now)).toBe('3 h ago');
  });

  it('names people', () => {
    const m = names(
      [{ userId: 'a', displayName: '', avatarUrl: null, status: 'accepted', incoming: false, createdAt: 0 }],
      'me',
    );
    expect([m.get('a'), m.get('me')]).toEqual(['A friend', 'You']);
    expect(initials('Ann Bee')).toBe('AB');
    expect(initials('mika')).toBe('MI');
  });
});
