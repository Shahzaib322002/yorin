/** Yorin account (beta): the shapes `src-tauri/src/account.rs` returns (contracts/fixtures/sync/README.md). */

export type Provider = 'google' | 'discord';
/** The closed beta: only approved accounts sync (contract § Closed beta). */
export type BetaStatus = 'approved' | 'waitlist' | 'blocked';
/** What redeeming an invite code answered. */
export type Redeem = 'approved' | 'invalid' | 'expired' | 'used_up' | 'blocked';
export type SharedKind = 'manga' | 'anime' | 'movie' | 'tv';

export interface Profile {
  userId: string;
  displayName: string;
  avatarUrl: string | null;
  /** 8 letters and digits friends type to add you. */
  friendCode: string;
  shareActivity: boolean;
}

export interface CloudSync {
  running: boolean;
  lastSync: number | null;
  lastError: string | null;
  library: number;
  progress: number;
  categories: number;
  lastPushed: number;
  lastPulled: number;
  lastApplied: number;
}

export interface AccountStatus {
  /** This build has an account backend (`YORIN_ACCOUNT_URL` / `YORIN_ACCOUNT_KEY`). */
  available: boolean;
  enabled: boolean;
  signedIn: boolean;
  signingIn: Provider | null;
  userId: string | null;
  email: string | null;
  profile: Profile | null;
  sync: CloudSync;
  deviceId: string;
  /** `waitlist` / `blocked` once a sync was refused, `approved` after one went through, null before. */
  beta: BetaStatus | null;
}

export interface Device {
  id: string;
  name: string;
  platform: string;
  appVersion: string;
  lastSeen: number;
}

export interface QrLogin {
  svg: string;
  link: string;
  pairCode: string;
  expiresAt: number;
}

export interface Approved {
  deviceName: string;
  platform: string;
  pairCode: string;
}

export interface Friend {
  userId: string;
  displayName: string;
  avatarUrl: string | null;
  status: 'pending' | 'accepted' | string;
  incoming: boolean;
  createdAt: number;
}

export type FriendRequest = 'requested' | 'accepted' | 'not_found' | 'self';

/** A title as recommendations and the feed carry it (snake_case: it is the server's JSON). */
export interface SharedItem {
  title: string;
  cover: string | null;
  item_key: string;
  external_ids: Partial<Record<string, string>>;
  source_id: string;
  url: string;
}

export interface Recommendation {
  id: string;
  sender: string;
  recipient: string;
  kind: SharedKind | string;
  item: SharedItem;
  note: string;
  seen: boolean;
  createdAt: number;
}

export interface Activity {
  id: string;
  userId: string;
  kind: 'added' | 'finished' | 'started' | 'rated' | string;
  item: SharedItem;
  itemKind: SharedKind | string | null;
  createdAt: number;
}

export type TitleOwner = 'manga' | 'media';

export type OpenTarget =
  | { type: 'manga'; id: number }
  | { type: 'media'; kind: string; id: number }
  | { type: 'search'; query: string; mode: string };
