import { listen } from '@tauri-apps/api/event';
import { commands } from '$lib/ipc/bindings';
import type { AccountApi } from './api';

const cast = <T>(p: Promise<unknown>) => p as Promise<T>;
const done = async (p: Promise<unknown>) => void (await p);
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const any = (v: unknown) => v as any;

/** The account API over the tauri-specta commands (`src-tauri/src/account.rs`). */
export const tauriAccountApi: AccountApi = {
  status: () => cast(commands.accountStatus()),
  setEnabled: (on) => cast(commands.accountSetEnabled(on)),
  signIn: (p) => done(commands.accountSignIn(p)),
  completeLink: (link) => done(commands.accountCompleteLink(link)),
  cancelSignIn: () => done(commands.accountCancelSignIn()),
  qrStart: () => cast(commands.accountQrStart()),
  approve: (code) => cast(commands.accountApprove(code)),
  signOut: () => cast(commands.accountSignOut()),
  deleteAccount: (confirm) => cast(commands.accountDelete(confirm)),
  exportTo: (path) => done(commands.accountExport(path)),
  updateProfile: (name, share) => cast(commands.accountProfileUpdate(name, share)),
  devices: () => cast(commands.accountDevices()),
  removeDevice: (id) => cast(commands.accountDeviceRemove(id)),
  syncNow: () => cast(commands.accountSyncNow()),
  redeemInvite: (code) => cast(commands.accountRedeemInvite(code)),

  friends: () => cast(commands.accountFriends()),
  requestFriend: (code) => cast(commands.accountFriendRequest(code)),
  acceptFriend: (id) => cast(commands.accountFriendAccept(id)),
  removeFriend: (id) => cast(commands.accountFriendRemove(id)),
  inbox: () => cast(commands.accountInbox()),
  markSeen: (id) => done(commands.accountRecommendationSeen(id)),
  feed: () => cast(commands.accountFeed()),
  recommend: (friends, owner, id, note) => cast(commands.accountRecommend(friends, owner, id, note)),
  openItem: (kind, item) => cast(commands.accountOpenItem(kind, any(item))),

  onChanged: (fn) => listen('account-changed', () => fn()),
  onApprove: (fn) => listen<string>('account-approve', (e) => fn(e.payload)),
  onQrExpired: (fn) => listen('account-qr-expired', () => fn()),
  onError: (fn) => listen<string>('account-error', (e) => fn(e.payload)),
};
