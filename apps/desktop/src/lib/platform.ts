/** Where the UI runs. The browser build (Vite dev, screenshots) mocks everything Tauri would provide. */
export type Platform = 'macos' | 'windows' | 'linux';

export const isTauri = typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;

function detect(): Platform {
  if (typeof window === 'undefined') return 'macos';
  // `?platform=windows` previews another OS's chrome in the browser.
  const forced = new URLSearchParams(window.location.search).get('platform');
  if (forced === 'macos' || forced === 'windows' || forced === 'linux') return forced;
  const ua = navigator.userAgent;
  if (/Windows/i.test(ua)) return 'windows';
  if (/Mac/i.test(ua)) return 'macos';
  return 'linux';
}

export const platform: Platform = detect();
export const isMac = platform === 'macos';

/** The modifier label: ⌘ on macOS, Ctrl elsewhere. */
export const modKey = isMac ? '⌘' : 'Ctrl';
