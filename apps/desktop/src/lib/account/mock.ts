import type { AccountApi } from './api';
import type { AccountStatus, Activity, Device, Friend, Profile, QrLogin, Recommendation } from './types';

/** The browser mock: sign-in succeeds at once, friends and the feed are a small fixed cast, nothing leaves memory. */
const listeners = new Set<() => void>();
const emit = () => listeners.forEach((fn) => fn());
const now = () => Date.now();
const min = 60_000;

let enabled = false;
let profile: Profile | null = null;
let lastSync: number | null = null;
/** The browser mock starts on the waitlist; the invite code YORIN2026 lets it in. */
let beta: 'approved' | 'waitlist' = 'waitlist';
let devices: Device[] = [];
let friends: Friend[] = [
  {
    userId: 'u-mika',
    displayName: 'Mika',
    avatarUrl: null,
    status: 'accepted',
    incoming: false,
    createdAt: now() - 9e8,
  },
  {
    userId: 'u-ren',
    displayName: 'Ren',
    avatarUrl: null,
    status: 'pending',
    incoming: true,
    createdAt: now() - 3e6,
  },
];
let inbox: Recommendation[] = [
  {
    id: 'r1',
    sender: 'u-mika',
    recipient: 'me',
    kind: 'anime',
    note: 'The best thing I watched this year. Start with the first episode, trust me.',
    seen: false,
    createdAt: now() - 40 * min,
    item: {
      title: 'Frieren: Beyond Journey’s End',
      cover: null,
      item_key: 'media:1:/frieren',
      external_ids: { anilist: '154587' },
      source_id: '1',
      url: '/frieren',
    },
  },
  {
    id: 'r2',
    sender: 'u-mika',
    recipient: 'me',
    kind: 'movie',
    note: '',
    seen: true,
    createdAt: now() - 3 * 24 * 60 * min,
    item: { title: 'Sintel', cover: null, item_key: '', external_ids: {}, source_id: '', url: '' },
  },
];
const feed: Activity[] = [
  {
    id: 'a1',
    userId: 'u-mika',
    kind: 'finished',
    itemKind: 'manga',
    createdAt: now() - 2 * 60 * min,
    item: { title: 'Berserk', cover: null, item_key: '', external_ids: {}, source_id: '', url: '' },
  },
  {
    id: 'a2',
    userId: 'u-mika',
    kind: 'added',
    itemKind: 'tv',
    createdAt: now() - 26 * 60 * min,
    item: { title: 'Severance', cover: null, item_key: '', external_ids: {}, source_id: '', url: '' },
  },
];

function status(): AccountStatus {
  return {
    available: true,
    enabled,
    signedIn: profile != null,
    signingIn: null,
    userId: profile?.userId ?? null,
    email: profile ? 'you@example.com' : null,
    profile,
    sync: {
      running: false,
      lastSync,
      lastError: null,
      library: profile ? 42 : 0,
      progress: profile ? 615 : 0,
      categories: profile ? 4 : 0,
      lastPushed: profile ? 3 : 0,
      lastPulled: profile ? 5 : 0,
      lastApplied: profile ? 2 : 0,
    },
    deviceId: 'MOCK-DEVICE',
    beta: profile ? beta : null,
  };
}

function signInNow() {
  profile = {
    userId: 'me',
    displayName: 'You',
    avatarUrl: null,
    friendCode: 'K7MQ2XRA',
    shareActivity: false,
  };
  if (beta === 'approved') lastSync = now();
  devices = [
    { id: 'mock-device', name: 'This computer', platform: 'desktop', appVersion: '0.1.5', lastSeen: now() },
    { id: 'phone', name: 'iPhone', platform: 'ios', appVersion: '1.60', lastSeen: now() - 50 * min },
  ];
  emit();
}

const delay = <T>(v: T, ms = 250) => new Promise<T>((r) => setTimeout(() => r(v), ms));

export const mockAccountApi: AccountApi = {
  status: async () => status(),
  setEnabled: async (on) => {
    enabled = on;
    emit();
    return status();
  },
  signIn: async () => void setTimeout(signInNow, 600),
  completeLink: async () => signInNow(),
  cancelSignIn: async () => {},
  qrStart: async (): Promise<QrLogin> => {
    setTimeout(signInNow, 8000);
    const cells = Array.from({ length: 21 * 21 }, (_, i) => ((i * 7919) % 5 < 2 ? 1 : 0));
    const path = cells
      .map((c, i) => (c ? `M${(i % 21) + 2} ${Math.floor(i / 21) + 2}h1v1h-1z` : ''))
      .join('');
    return {
      svg: `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 25 25"><rect width="25" height="25" fill="#fff"/><path d="${path}" fill="#000"/></svg>`,
      link: 'yorin://login?code=mock',
      pairCode: '0420',
      expiresAt: now() + 5 * min,
    };
  },
  approve: async () => delay({ deviceName: 'Living room TV', platform: 'tv', pairCode: '0420' }),
  signOut: async () => {
    profile = null;
    lastSync = null;
    emit();
    return status();
  },
  deleteAccount: async () => {
    profile = null;
    emit();
    return status();
  },
  exportTo: async () => {},
  updateProfile: async (name, share) => {
    if (profile)
      profile = {
        ...profile,
        displayName: name ?? profile.displayName,
        shareActivity: share ?? profile.shareActivity,
      };
    emit();
    return status();
  },
  devices: async () => devices,
  removeDevice: async (id) => (devices = devices.filter((d) => d.id !== id)),
  syncNow: async () => {
    if (beta === 'approved') lastSync = now();
    return delay(status(), 700);
  },
  redeemInvite: async (code) => {
    if (code.replace(/\W/g, '').toUpperCase() !== 'YORIN2026') return delay('invalid' as const);
    beta = 'approved';
    lastSync = now();
    emit();
    return delay('approved' as const);
  },

  friends: async () => friends,
  requestFriend: async (code) =>
    code.replace(/\W/g, '').toUpperCase() === 'K7MQ2XRA' ? 'self' : 'requested',
  acceptFriend: async (id) =>
    (friends = friends.map((f) => (f.userId === id ? { ...f, status: 'accepted', incoming: false } : f))),
  removeFriend: async (id) => (friends = friends.filter((f) => f.userId !== id)),
  inbox: async () => inbox,
  markSeen: async (id) => void (inbox = inbox.map((r) => (r.id === id ? { ...r, seen: true } : r))),
  feed: async () => feed,
  recommend: async (to) => delay(to.length),
  openItem: async (kind, item) => ({
    type: 'search',
    query: item.title,
    mode: kind === 'manga' ? 'manga' : kind === 'anime' ? 'anime' : 'movies',
  }),

  onChanged: async (fn) => {
    listeners.add(fn);
    return () => listeners.delete(fn);
  },
  onApprove: async () => () => {},
  onQrExpired: async () => () => {},
  onError: async () => () => {},
};
