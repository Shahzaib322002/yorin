/** Window-level UI state that is not a setting: open sheets, the palette, toasts. */
export type Toast = {
  id: number;
  title: string;
  detail?: string;
  action?: { label: string; run: () => void };
  tone?: 'default' | 'success' | 'danger';
  /** A soft leading icon instead of the tone's (tracker updates use the list icon). */
  icon?: string;
};

class UiStore {
  paletteOpen = $state(false);
  paletteQuery = $state('');
  whatsNewOpen = $state(false);
  updateOpen = $state(false);
  shortcutsOpen = $state(false);
  toasts = $state<Toast[]>([]);
  /** The tracker whose login sheet is open (it shows login results itself; the global toast stays quiet). */
  loginSheet = $state<string | null>(null);
  /** Width of the window, for responsive decisions in script. */
  width = $state(1280);
  #id = 1;

  toast(t: Omit<Toast, 'id'>, ms = 4200) {
    const id = this.#id++;
    this.toasts = [...this.toasts, { ...t, id }];
    setTimeout(() => this.dismiss(id), ms);
    return id;
  }

  dismiss(id: number) {
    this.toasts = this.toasts.filter((t) => t.id !== id);
  }

  openPalette(query = '') {
    this.paletteQuery = query;
    this.paletteOpen = true;
  }
}

export const ui = new UiStore();
