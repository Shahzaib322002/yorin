import { goto } from '$app/navigation';
import { playback } from '$lib/player/playback.svelte';
import { settings } from '$lib/settings/settings.svelte';
import type { ModeId as Mode } from '$lib/ds/tokens/tokens';

/** Where a notification leads (the core's `notify::Route`): a path, and the mode to switch to first. */
export type NotificationRoute = { path: string; mode: string | null };

/** The mode to switch to for a route, or null to stay (unknown, disabled or already there). */
export function modeFor(
  route: NotificationRoute,
  current: Mode,
  enabled: Record<Mode, boolean>,
): Mode | null {
  const m = route.mode as Mode | null;
  if (!m || !(m in enabled) || !enabled[m] || m === current) return null;
  return m;
}

/** Opens a notification's place. A full-size player becomes the corner player instead of stopping. */
export function openRoute(route: NotificationRoute) {
  if (!route.path.startsWith('/')) return;
  const mode = modeFor(route, settings.value.mode, settings.value.enabledModes);
  if (mode) settings.set('mode', mode);
  if (playback.mode === 'full') playback.mode = 'mini';
  void goto(route.path);
}
