import { isTauri } from '$lib/platform';
import { mockUpdate } from '$lib/whatsnew/releases';

/**
 * The update flow: idle → checking → available → downloading → ready (restart) | error | current.
 * In Tauri it drives `@tauri-apps/plugin-updater` against the channel's `latest.json`; in the browser and
 * with `?mockUpdate` it plays a fake update so the sheets can be designed and tested.
 */
export type UpdateState =
  | { kind: 'idle' }
  | { kind: 'checking' }
  | { kind: 'current'; checkedAt: Date }
  | { kind: 'available'; version: string; date?: string; notes: string[]; size?: string }
  | { kind: 'downloading'; version: string; received: number; total: number }
  | { kind: 'ready'; version: string }
  | { kind: 'error'; message: string };

type PluginUpdate = {
  version: string;
  date?: string;
  body?: string;
  downloadAndInstall: (
    cb: (e: { event: string; data?: { contentLength?: number; chunkLength?: number } }) => void,
  ) => Promise<void>;
};

class Updater {
  state = $state<UpdateState>({ kind: 'idle' });
  #update: PluginUpdate | null = null;
  #mock =
    !isTauri || (typeof location !== 'undefined' && new URLSearchParams(location.search).has('mockUpdate'));

  get hasUpdate() {
    return (
      this.state.kind === 'available' || this.state.kind === 'downloading' || this.state.kind === 'ready'
    );
  }

  async check(): Promise<void> {
    this.state = { kind: 'checking' };
    try {
      if (this.#mock) {
        await new Promise((r) => setTimeout(r, 900));
        this.state = {
          kind: 'available',
          version: mockUpdate.version,
          date: mockUpdate.date,
          notes: mockUpdate.notes,
          size: mockUpdate.size,
        };
        return;
      }
      const { check } = await import('@tauri-apps/plugin-updater');
      const update = (await check()) as PluginUpdate | null;
      this.#update = update;
      this.state = update
        ? {
            kind: 'available',
            version: update.version,
            date: update.date,
            notes: releaseNotes(update.body ?? ''),
          }
        : { kind: 'current', checkedAt: new Date() };
    } catch (err) {
      this.state = { kind: 'error', message: err instanceof Error ? err.message : String(err) };
    }
  }

  async install(): Promise<void> {
    if (this.state.kind !== 'available') return;
    const version = this.state.version;
    if (this.#mock) {
      const total = 14_200_000;
      for (let received = 0; received <= total; received += 710_000) {
        this.state = { kind: 'downloading', version, received, total };
        await new Promise((r) => setTimeout(r, 120));
      }
      this.state = { kind: 'ready', version };
      return;
    }
    let total = 0;
    let received = 0;
    try {
      await this.#update?.downloadAndInstall((e) => {
        if (e.event === 'Started') total = e.data?.contentLength ?? 0;
        if (e.event === 'Progress') received += e.data?.chunkLength ?? 0;
        this.state = { kind: 'downloading', version, received, total };
      });
      this.state = { kind: 'ready', version };
    } catch (err) {
      this.state = { kind: 'error', message: err instanceof Error ? err.message : String(err) };
    }
  }

  async restart(): Promise<void> {
    if (this.#mock) {
      location.reload();
      return;
    }
    const { relaunch } = await import('@tauri-apps/plugin-process');
    await relaunch();
  }

  dismiss() {
    if (this.state.kind === 'error' || this.state.kind === 'current') this.state = { kind: 'idle' };
  }
}

export const updater = new Updater();

/**
 * The bullets of the release's "What's new" section (the release body is Markdown with an Install section the
 * update sheet doesn't need). Links become their text and `code` loses its backticks; **bold** stays for the sheet.
 * Releases without the section give one generic line.
 */
export function releaseNotes(body: string): string[] {
  const lines = body.split('\n');
  const start = lines.findIndex((l) => /^#{1,3}\s*what'?s new/i.test(l.trim()));
  if (start < 0) return ['Fixes and improvements.'];
  const out: string[] = [];
  for (const raw of lines.slice(start + 1)) {
    const l = raw.trim();
    if (/^#{1,3}\s/.test(l)) break;
    if (!/^[-*]\s+/.test(l)) continue;
    out.push(
      l
        .replace(/^[-*]\s+/, '')
        .replace(/\[([^\]]+)\]\([^)]+\)/g, '$1')
        .replace(/`([^`]+)`/g, '$1'),
    );
  }
  return out.length ? out : ['Fixes and improvements.'];
}

/** "**Bold:** rest" → segments for the sheet (no HTML). */
export function boldSegments(text: string): { text: string; bold: boolean }[] {
  return text
    .split(/(\*\*[^*]+\*\*)/g)
    .filter(Boolean)
    .map((t) =>
      t.startsWith('**') && t.endsWith('**')
        ? { text: t.slice(2, -2), bold: true }
        : { text: t, bold: false },
    );
}
