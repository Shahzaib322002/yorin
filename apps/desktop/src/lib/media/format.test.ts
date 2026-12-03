import { describe, expect, it } from 'vitest';
import { formatSpeed } from './format';

describe('formatSpeed', () => {
  it('formats torrent download speeds', () => {
    expect(formatSpeed(2.5 * 1024 ** 2)).toBe('2.5 MB/s');
    expect(formatSpeed(310 * 1024)).toBe('310 KB/s');
  });
});
