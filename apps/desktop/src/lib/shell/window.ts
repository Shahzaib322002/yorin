import { isTauri } from '$lib/platform';

/** Window chrome actions (custom caption buttons on Windows/Linux). No-ops in the browser. */
async function win() {
  const { getCurrentWindow } = await import('@tauri-apps/api/window');
  return getCurrentWindow();
}

export const windowControls = {
  minimize: async () => isTauri && (await win()).minimize(),
  toggleMaximize: async () => isTauri && (await win()).toggleMaximize(),
  close: async () => isTauri && (await win()).close(),
};
