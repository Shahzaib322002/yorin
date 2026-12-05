import { describe, expect, it } from 'vitest';
import { accountLine, createMockTorBoxApi } from './torbox';

describe('TorBox', () => {
  it('describes the account in one line', () => {
    expect(accountLine({ plan: 'Pro', premiumExpiresAt: '2027-01-05T12:00:00Z' }, 'en-GB')).toBe(
      'Pro plan · until 5 Jan 2027',
    );
    expect(accountLine({ plan: null, premiumExpiresAt: null })).toBe('Connected');
    expect(accountLine({ plan: 'Free', premiumExpiresAt: 'not a date' })).toBe('Free plan');
    expect(accountLine(null)).toBe('Connected');
  });

  it('connects only with a key TorBox accepts (browser mock)', async () => {
    const api = createMockTorBoxApi();
    expect(await api.connected()).toBe(false);
    await expect(api.connect('  ')).rejects.toBeTruthy();
    await expect(api.connect('bad')).rejects.toBeTruthy();
    expect(await api.connected()).toBe(false);
    expect((await api.connect(' synthetic-torbox-key-0000 ')).plan).toBe('Pro');
    expect(await api.connected()).toBe(true);
    await api.disconnect();
    expect(await api.connected()).toBe(false);
  });
});
