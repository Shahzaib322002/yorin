import { listen } from '@tauri-apps/api/event';
import {
  commands,
  type CorePrefs_Serialize as CorePrefs,
  type DownloadItem_Serialize as DownloadItem,
  type DownloadStatus_Serialize as DownloadStatus,
  type SyncStatus_Serialize as SyncStatus,
} from '$lib/ipc/bindings';
import { isTauri } from '$lib/platform';
import { ui } from '$lib/stores/ui.svelte';
import { acceptsProgress, activeTransfers, transferProgress } from './status';
import { SpeedMeter } from './view';

export type { CorePrefs, DownloadItem, DownloadStatus, SyncStatus };

type ProgressEvent = {
  id: number;
  state: string;
  progress: number;
  bytes: number;
  totalBytes: number | null;
};

/** Defaults the browser preview shows (the core owns the real values in `core-prefs.json`). */
const previewPrefs: CorePrefs = {
  downloads: {
    folder: null,
    atOnce: 2,
    perSource: 2,
    quality: '720p',
    saveSubtitles: true,
    deleteAfterWatching: false,
    deleteAfterReading: false,
    limitGb: 0,
    paused: false,
  },
  auto: {
    newChapters: false,
    chapterCategories: [],
    chapterExcluded: [],
    rollingEpisodes: false,
    rollingCount: 2,
    rollingTitles: {},
    pauseOnBattery: true,
    pauseOnMetered: true,
  },
  notifications: {
    newChapters: true,
    newEpisodes: true,
    airing: true,
    downloads: true,
    checkHours: 6,
    lastCheck: 0,
  },
  sync: {
    folder: null,
    enabled: false,
    installId: '',
    deviceName: 'This computer',
    lastSync: 0,
    lastError: null,
  },
  backups: { intervalHours: 12, keep: 2, folder: null, lastBackup: 0, lastError: null },
  tray: true,
  torrent: {
    enabled: true,
    acknowledged: false,
    requireVpn: false,
    uploadKbps: 0,
    cacheGb: 2,
    keepUntilQuit: false,
    defaultOnApplied: true,
    vpnDefaultOffApplied: true,
  },
  account: { enabled: false },
  libraryUpdate: {
    skipUnread: true,
    skipCompleted: true,
    skipNotStarted: true,
    predictRelease: true,
    skipTrackerFinished: false,
    categories: [],
    excluded: [],
    refreshMetadata: false,
  },
};

/**
 * The download queue, live: the list from `downloads_list`, refreshed on `downloads-changed` and patched in place by
 * `downloads-progress` (at most every 250 ms per item). Also the core prefs (downloads, notifications, sync,
 * backups, tray) and the sync status, which several screens share.
 */
class DownloadsStore {
  items = $state<DownloadItem[]>([]);
  prefs = $state<CorePrefs>(previewPrefs);
  sync = $state<SyncStatus | null>(null);
  /** Bumped on every change, so pages with per-title states refetch. */
  version = $state(0);
  /** `chapter:<id>` / `episode:<id>` → item, for the row buttons. */
  byTarget = $derived(new Map(this.items.map((d) => [`${d.kind}:${d.targetId}`, d])));
  /** Bytes per second of each transfer, measured from the progress events (the queue shows speed and time left). */
  speeds = $state<Record<number, number>>({});
  #meter = new SpeedMeter();
  #started = false;

  get active() {
    return this.items.filter((d) => d.state !== 'done');
  }
  get finished() {
    return this.items.filter((d) => d.state === 'done');
  }
  /** Transferring right now (the sidebar badge and the title bar ring). */
  get transfers() {
    return activeTransfers(this.items);
  }
  get running() {
    return this.transfers.length;
  }
  /** The mean progress of the transfers (the title bar ring). */
  get transferProgress() {
    return transferProgress(this.items);
  }

  start() {
    if (this.#started || !isTauri) return;
    this.#started = true;
    void this.refresh();
    void this.loadPrefs();
    void this.refreshSync();
    void listen('downloads-changed', () => void this.refresh());
    void listen('core-prefs-changed', () => void this.loadPrefs());
    void listen('sync-changed', () => void this.refreshSync());
    void listen<ProgressEvent>('downloads-progress', (e) => {
      const it = this.items.find((d) => d.id === e.payload.id);
      // A late tick after Pause / Cancel must not make the row look like it is downloading again.
      if (!it || !acceptsProgress(it)) return;
      it.state = e.payload.state;
      it.progress = e.payload.progress;
      it.bytes = e.payload.bytes;
      it.totalBytes = e.payload.totalBytes;
      const speed = this.#meter.sample(it.id, e.payload.bytes, Date.now());
      if (speed !== undefined) this.speeds[it.id] = speed;
    });
  }

  async refresh() {
    if (!isTauri) return;
    try {
      this.items = await commands.downloadsList();
      this.version++;
    } catch {
      /* the core isn't ready yet */
    }
  }

  async loadPrefs() {
    if (!isTauri) return;
    try {
      this.prefs = await commands.corePrefsGet();
    } catch {
      /* keep the last */
    }
  }

  async refreshSync() {
    if (!isTauri) return;
    try {
      this.sync = await commands.syncStatus();
    } catch {
      /* not started */
    }
  }

  /** Changes part of the prefs (a snapshot is sent, never the live proxy). */
  async setPrefs(change: (p: CorePrefs) => void) {
    const next = structuredClone($state.snapshot(this.prefs)) as CorePrefs;
    change(next);
    this.prefs = next;
    if (!isTauri) return;
    try {
      this.prefs = await commands.corePrefsSet(next);
    } catch (e) {
      ui.toast({ title: "Couldn't save", detail: String(e), tone: 'danger' });
      void this.loadPrefs();
    }
  }

  of(kind: 'chapter' | 'episode', targetId: number): DownloadItem | undefined {
    return this.byTarget.get(`${kind}:${targetId}`);
  }

  /** Queues these; more than one says so in a toast unless `quiet` (the caller has its own). */
  async enqueue(kind: 'chapter' | 'episode', ids: number[], quiet = false) {
    if (!isTauri) {
      ui.toast({ title: 'Downloads need the desktop app' });
      return 0;
    }
    try {
      const n = await commands.downloadsEnqueue(kind, ids);
      if (n > 1 && !quiet) ui.toast({ title: `${n} downloads queued` });
      return n;
    } catch (e) {
      ui.toast({ title: "Couldn't queue the download", detail: String(e), tone: 'danger' });
      return 0;
    }
  }

  pause = (ids: number[]) => run(() => commands.downloadsPause(ids));
  resume = (ids: number[]) => run(() => commands.downloadsResume(ids));
  remove = (ids: number[]) => run(() => commands.downloadsDelete(ids));
  removeTitle = (kind: 'chapter' | 'episode', ownerId: number) =>
    run(() => commands.downloadsDeleteTitle(kind, ownerId));
  pauseAll = (paused: boolean) => run(() => commands.downloadsPauseAll(paused));
  reorder = (ids: number[]) => run(() => commands.downloadsReorder(ids));
  reveal = (id: number | null) => run(() => commands.downloadsReveal(id));

  async backUpNow() {
    if (!isTauri) return;
    try {
      const path = await commands.backupNow();
      ui.toast({ title: 'Backup created', detail: path, tone: 'success' });
    } catch (e) {
      ui.toast({ title: 'Backup failed', detail: String(e), tone: 'danger' });
    }
  }

  async syncNow() {
    if (!isTauri) return;
    if (!this.prefs.sync.enabled || !this.prefs.sync.folder) {
      ui.toast({ title: 'Choose a sync folder first', detail: 'Settings › Sync & Backup' });
      return;
    }
    try {
      this.sync = await commands.syncNow();
      if (this.sync.lastError)
        ui.toast({ title: 'Sync had a problem', detail: this.sync.lastError, tone: 'danger' });
    } catch (e) {
      ui.toast({ title: 'Sync failed', detail: String(e), tone: 'danger' });
    }
  }

  /** States of one title's chapters (`chapter`, manga id) or episodes (`episode`, media id), by target id. */
  async statesFor(kind: 'chapter' | 'episode', ownerId: number): Promise<Map<number, DownloadStatus>> {
    if (!isTauri) return new Map();
    try {
      const list = await commands.downloadsFor(kind, ownerId);
      return new Map(list.map((s) => [s.targetId, s]));
    } catch {
      return new Map();
    }
  }
}

async function run(f: () => Promise<unknown>) {
  if (!isTauri) return;
  try {
    await f();
  } catch (e) {
    ui.toast({ title: 'Something went wrong', detail: String(e), tone: 'danger' });
  }
}

export const downloads = new DownloadsStore();

// The browser preview has no queue: `window.__yorinDownloads.items = [...]` fakes states for screenshots, and
// `window.__yorinDownloads.demo()` fills a sample queue (every type and state, with speeds).
if (import.meta.env.DEV && !isTauri && typeof window !== 'undefined') {
  const hook = downloads as DownloadsStore & { demo?: () => void };
  hook.demo = () =>
    void import('./demo').then((m) => {
      downloads.items = m.demoItems();
      downloads.speeds = m.demoSpeeds();
    });
  (window as unknown as { __yorinDownloads: DownloadsStore }).__yorinDownloads = hook;
}

/** "1.4 GB", "820 MB", "12 KB". */
export function formatBytes(bytes: number | null | undefined): string {
  const b = bytes ?? 0;
  if (b >= 1e9) return `${(b / 1e9).toFixed(b >= 1e10 ? 0 : 1)} GB`;
  if (b >= 1e6) return `${Math.round(b / 1e6)} MB`;
  if (b >= 1e3) return `${Math.round(b / 1e3)} KB`;
  return `${b} B`;
}

export { phaseLabel } from './status';
