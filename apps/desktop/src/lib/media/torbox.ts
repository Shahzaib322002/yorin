import { commands } from '$lib/ipc/bindings';
import { isTauri } from '$lib/platform';

/**
 * TorBox, a debrid service (`docs/TORBOX.md`): with an API key, the add-ons' torrents TorBox has cached play as
 * "TB ⚡" web streams. The key lives in the OS keychain; the webview only ever sends it once, to connect.
 */
export interface TorBoxAccount {
  /** "Pro", "Essential"…; null for a plan Yorin doesn't know. */
  plan: string | null;
  /** ISO 8601, when the plan ends. */
  premiumExpiresAt: string | null;
}

export interface TorBoxApi {
  /** A key is stored (no network). */
  connected(): Promise<boolean>;
  /** The account behind the stored key. */
  account(): Promise<TorBoxAccount>;
  /** Checks the key with TorBox, then stores it. */
  connect(key: string): Promise<TorBoxAccount>;
  disconnect(): Promise<void>;
}

const tauriTorBoxApi: TorBoxApi = {
  connected: async () => (await commands.torboxStatus()).connected,
  account: () => commands.torboxAccount() as Promise<TorBoxAccount>,
  connect: (key) => commands.torboxConnect(key) as Promise<TorBoxAccount>,
  disconnect: async () => void (await commands.torboxDisconnect()),
};

/** The browser stand-in: any key but "bad" connects to a sample Pro plan. */
export function createMockTorBoxApi(): TorBoxApi {
  let key: string | null = null;
  const sample: TorBoxAccount = { plan: 'Pro', premiumExpiresAt: '2027-01-05T12:00:00Z' };
  return {
    connected: async () => key != null,
    account: async () => {
      if (key == null) throw { kind: 'NotFound', message: 'No TorBox API key' };
      return { ...sample };
    },
    connect: async (k) => {
      const trimmed = k.trim();
      if (!trimmed || /\s/.test(trimmed))
        throw { kind: 'Source', message: 'Paste the API key from torbox.app › Settings' };
      if (trimmed === 'bad') throw { kind: 'Source', message: "TorBox didn't accept your API key" };
      key = trimmed;
      return { ...sample };
    },
    disconnect: async () => {
      key = null;
    },
  };
}

export const torboxApi: TorBoxApi = isTauri ? tauriTorBoxApi : createMockTorBoxApi();

/** "Pro plan · until 5 Jan 2027", "Connected". */
export function accountLine(a: TorBoxAccount | null, locale?: string): string {
  if (!a) return 'Connected';
  const until = a.premiumExpiresAt ? new Date(a.premiumExpiresAt) : null;
  const date =
    until && !Number.isNaN(until.getTime())
      ? until.toLocaleDateString(locale, { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' })
      : null;
  const plan = a.plan ? `${a.plan} plan` : 'Connected';
  return date ? `${plan} · until ${date}` : plan;
}
