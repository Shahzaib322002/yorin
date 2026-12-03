import { applyTheme, type Scheme } from '$lib/ds/tokens/theme.ts';
import { cachedSettings, loadSettings, saveSettings } from '$lib/ipc';
import { defaults, sanitize, type Settings } from './schema';

/** The live, persisted settings. Read `settings.value.x`; write with `settings.set('x', v)`. */
class SettingsStore {
  value = $state<Settings>(sanitize(typeof window === 'undefined' ? null : cachedSettings()));
  loaded = $state(false);
  systemDark = $state(false);
  #timer: ReturnType<typeof setTimeout> | undefined;

  scheme: Scheme = $derived(
    this.value.themeMode === 'system' ? (this.systemDark ? 'dark' : 'light') : this.value.themeMode,
  );

  async init() {
    if (typeof window === 'undefined') return;
    const media = window.matchMedia('(prefers-color-scheme: dark)');
    this.systemDark = media.matches;
    media.addEventListener('change', (e) => (this.systemDark = e.matches));
    try {
      this.value = sanitize(await loadSettings());
    } catch (err) {
      console.warn('settings: load failed, using defaults', err);
    }
    this.loaded = true;
  }

  set<K extends keyof Settings>(key: K, v: Settings[K]) {
    this.value = sanitize({ ...$state.snapshot(this.value), [key]: $state.snapshot(v) });
    this.#persist();
  }

  update(patch: Partial<Settings>) {
    this.value = sanitize({ ...$state.snapshot(this.value), ...$state.snapshot(patch) });
    this.#persist();
  }

  reset() {
    this.value = structuredClone(defaults);
    this.#persist();
  }

  #persist() {
    clearTimeout(this.#timer);
    const snapshot = $state.snapshot(this.value);
    this.#timer = setTimeout(
      () => void saveSettings(snapshot).catch((e) => console.warn('settings: save', e)),
      150,
    );
  }

  /** Applies theme, palette, text scale and motion to the document. Call from an effect. */
  apply(root: HTMLElement) {
    const v = this.value;
    const scheme = this.scheme;
    applyTheme(root, scheme === 'dark' ? v.darkPalette : v.lightPalette, scheme, v.pureBlack);
    root.style.setProperty('--text-scale', String(v.textScale));
    root.dataset.reduceMotion = v.reduceMotion === 'on' ? 'on' : 'off';
    root.dataset.mode = v.mode;
  }
}

export const settings = new SettingsStore();
