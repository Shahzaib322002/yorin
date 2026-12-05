import { listen } from '@tauri-apps/api/event';
import { commands } from '$lib/ipc/bindings';
import type { TrackingApi } from './api';
import type { ImportProgress, LoginEvent, TrackToast } from './types';

const cast = <T>(p: Promise<unknown>) => p as Promise<T>;
const done = async (p: Promise<unknown>) => void (await p);
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const any = (v: unknown) => v as any;

/** The tracking API over the tauri-specta commands (`src-tauri/src/tracking`). */
export const tauriTrackingApi: TrackingApi = {
  accounts: () => cast(commands.trackerAccounts()),
  loginStart: (t, oob) => cast(commands.trackerLoginStart(t, oob ?? null)),
  loginPaste: (t, input) => done(commands.trackerLoginPaste(t, input)),
  loginCancel: () => done(commands.trackerLoginCancel()),
  loginPassword: (t, u, p) => done(commands.trackerLoginPassword(t, u, p)),
  logout: (t) => done(commands.trackerLogout(t)),

  get: (o, id) => cast(commands.trackGet(o, id)),
  pull: (o, id) => cast(commands.trackPull(o, id)),
  search: (t, kind, q) => cast(commands.trackSearch(t, kind, q)),
  bind: (o, id, t, hit) => cast(commands.trackBind(o, id, t, any(hit))),
  update: (o, id, entry) => cast(commands.trackUpdate(o, id, any(entry))),
  unbind: (o, id, t, remote) => cast(commands.trackUnbind(o, id, t, remote)),
  undo: (o, id) => cast(commands.trackUndo(o, id)),
  retry: (o, id, t) => cast(commands.trackRetry(o, id, t)),
  retryAll: () => done(commands.trackRetryAll()),
  catchUp: (o, id, p) => cast(commands.trackCatchUp(o, id, p)),
  importLibrary: (t) => cast(commands.trackLibraryImport(t)),
  dashboard: () => cast(commands.trackingDashboard()),
  importPreview: () => cast(commands.trackerImportPreview()),
  importRun: (items, sourceIds) => cast(commands.trackerImportRun(any(items), sourceIds)),
  onImportProgress: (fn) => listen<ImportProgress>('tracker-import-progress', (e) => fn(e.payload)),

  discoverRows: (mode) => cast(commands.discoverRows(mode)),
  schedule: (from, days) => cast(commands.discoverSchedule(from, days)),
  because: (mode) => cast(commands.discoverBecause(mode)),
  trending: (mode, page) => cast(commands.discoverTrending(mode, page)),
  tmdbKeySet: () => cast(commands.discoverTmdbKeySet()),
  setTmdbKey: (key) => done(commands.discoverSetTmdbKey(key)),

  titleAliases: () => cast(commands.titleAliases()),
  refreshTitleAliases: () => done(commands.titleAliasesRefresh()),
  onTitleAliases: (fn) => listen('title-aliases-changed', () => fn()),

  onChanged: (fn) => listen('tracking-changed', () => fn()),
  onToast: (fn) => listen<TrackToast>('tracking-toast', (e) => fn(e.payload)),
  onLogin: (fn) => listen<LoginEvent>('tracking-login', (e) => fn(e.payload)),
};
