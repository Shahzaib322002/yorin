import { commands } from '$lib/ipc/bindings';
import { isTauri, platform } from '$lib/platform';
import { settings } from '$lib/settings/settings.svelte';
import { mpvSupport } from './engines';
import type { AudioOutput } from './prefs';

/**
 * Audio output: one setting (`player.audioOutput`) chosen in Settings › Anime, Movies & TV and shown again in the
 * player's output menu and Audio & Subtitles. A pick applies at once to whatever plays (mpv moves the sound
 * mid-file) and to every later file; an unplugged device plays to the system default until it's back. Only mpv can
 * choose: the webview engine always plays to the system output.
 */

export type OutputKind = 'tv' | 'headphones' | 'speaker';

/**
 * "Speakers (Realtek(R) Audio)" → title "Speakers", detail "Realtek(R) Audio": Windows names an output after the
 * endpoint and then, in brackets, the adapter. Names without a trailing bracket stay whole.
 */
export function splitDeviceName(name: string): { title: string; detail: string | null } {
  const s = name.trim();
  if (!s.endsWith(')')) return { title: s, detail: null };
  let depth = 0;
  for (let i = s.length - 1; i >= 0; i--) {
    if (s[i] === ')') depth++;
    else if (s[i] === '(' && --depth === 0) {
      const title = s.slice(0, i).trim();
      const detail = s.slice(i + 1, -1).trim();
      return title && detail ? { title, detail } : { title: s, detail: null };
    }
  }
  return { title: s, detail: null };
}

/** A guess from the name, for the icon only: HDMI and DisplayPort outputs are named after the screen. */
export function outputKind(name: string): OutputKind {
  const { title, detail } = splitDeviceName(name);
  if (/head(phone|set)|earphone|earbud|airpods|\bbuds\b|hands-?free/i.test(title)) return 'headphones';
  if (/\btv\b|hdmi|displayport|monitor|projector|display/i.test(title)) return 'tv';
  if (
    detail &&
    /nvidia|amd high definition|radeon|intel\(r\) display|display audio|hdmi|displayport/i.test(detail)
  )
    return 'tv';
  return 'speaker';
}

export const systemDefaultHint =
  platform === 'windows'
    ? 'Follows Windows sound settings'
    : platform === 'macos'
      ? 'Follows the Mac’s sound output'
      : 'Follows the system sound output';

/** One line of an output picker (Settings, the player's menu, Audio & Subtitles). */
export type OutputRow = {
  /** The device id; '' = the system default. */
  key: string;
  title: string;
  detail: string | null;
  kind: OutputKind | 'default';
  selected: boolean;
  /** The saved output while it isn't connected: shown, not pickable. */
  missing: boolean;
};

/** Browser mode (no core): a believable set for the UI. */
const MOCK: AudioOutput[] = [
  { id: 'mock/speakers', name: 'Speakers (Realtek(R) Audio)' },
  { id: 'mock/tv', name: 'LG TV SSCR2 (NVIDIA High Definition Audio)' },
  { id: 'mock/headphones', name: 'Headphones (WH-1000XM5 Stereo)' },
];

class AudioOutputs {
  /** The connected outputs, as the system names them. */
  devices = $state<AudioOutput[]>([]);
  /** False when playback here goes through the webview (no libmpv or no native surface). */
  supported = $state(true);
  /** The list has been read at least once. */
  loaded = $state(false);
  #support: Promise<boolean> | null = null;
  #busy: Promise<void> | null = null;

  /** The saved choice; null = the system default. */
  get chosen(): AudioOutput | null {
    return settings.value.player.audioOutput;
  }

  /** The saved output isn't connected: the system default plays until it is. */
  get missing(): boolean {
    const c = this.chosen;
    return !!c && this.loaded && !this.devices.some((d) => d.id === c.id);
  }

  /** What every picker lists: the system default, the connected outputs, and the saved one while it's unplugged. */
  get rows(): OutputRow[] {
    const chosen = this.chosen;
    const rows: OutputRow[] = [
      {
        key: '',
        title: 'System default',
        detail: systemDefaultHint,
        kind: 'default',
        selected: chosen === null || !this.supported,
        missing: false,
      },
    ];
    if (!this.supported) return rows;
    for (const d of this.devices) {
      const n = splitDeviceName(d.name);
      const selected = chosen?.id === d.id;
      rows.push({ key: d.id, ...n, kind: outputKind(d.name), selected, missing: false });
    }
    if (chosen && this.missing)
      rows.push({
        key: chosen.id,
        title: splitDeviceName(chosen.name).title,
        detail: 'Not connected · using the system default',
        kind: outputKind(chosen.name),
        selected: true,
        missing: true,
      });
    return rows;
  }

  /** Picks a row: '' is the system default; an unplugged output can't be picked again until it's back. */
  pick(key: string) {
    if (key === '') return this.choose(null);
    const device = this.devices.find((d) => d.id === key);
    if (device) this.choose(device);
  }

  /** Re-reads the list (outputs come and go: a TV switched on, headphones paired). Calls in flight are shared. */
  refresh(): Promise<void> {
    return (this.#busy ??= this.#load().finally(() => (this.#busy = null)));
  }

  async #load() {
    if (!isTauri) {
      this.devices = MOCK;
      this.loaded = true;
      return;
    }
    this.#support ??= mpvSupport().then((s) => s.mpv && s.surface);
    this.supported = await this.#support;
    try {
      this.devices = this.supported ? await commands.playerAudioDevices() : [];
    } catch {
      this.devices = [];
    }
    this.loaded = true;
  }

  /** Saves the choice and moves whatever plays now to it. */
  choose(device: AudioOutput | null) {
    const audioOutput = device ? { id: device.id, name: device.name } : null;
    settings.set('player', { ...settings.value.player, audioOutput });
    if (isTauri && this.supported)
      void commands.playerCommand({ kind: 'setAudioDevice', id: audioOutput?.id ?? null }).catch(() => {
        // nothing is playing: the next file starts there
      });
  }
}

export const audioOutputs = new AudioOutputs();
