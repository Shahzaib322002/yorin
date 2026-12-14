import { Reader } from './reader';

export { Reader } from './reader';
export { sanitize } from './sanitize';
export type { Block } from './sanitize';
export type { Locator } from './locator';
export type { Settings, StoredSettings, Profile } from './settings';
export {
  DEFAULT_SETTINGS,
  DEFAULT_STORED,
  STORED_KEYS,
  contrastRatio,
  ensureContrast,
  normalizeProfiles,
  normalizeSettings,
  storedSettings,
} from './settings';
export type { HostMessage, ReaderMessage, SentenceOut, TtsAction } from './bridge';
export { chapterSentences, splitSentences } from './tts';

declare global {
  interface Window {
    novelReader?: { receive(msg: string | object): void; reader: Reader };
  }
}

/** Create the reader in `mount` (default: document.body), expose window.novelReader and announce `ready`. */
export function install(win: Window & typeof globalThis = window, mount?: HTMLElement): Reader {
  const reader = new Reader(win, mount ?? win.document.body);
  win.novelReader = { receive: (m) => reader.receive(m), reader };
  // Posted after the current task so a host can attach its listener first.
  setTimeout(() => reader.announceReady(), 0);
  return reader;
}
