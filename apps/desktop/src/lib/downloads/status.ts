/** What the download badges and labels show, from the queue items (pure, so it is tested without the core). */

type Phase = { state: string; progress?: number | null; error?: string | null; waiting?: string | null };

/** Transferring right now: preparing or downloading. Queued, waiting, paused and failed items are not. */
export function isTransferring(d: Pick<Phase, 'state'>): boolean {
  return d.state === 'downloading' || d.state === 'preparing';
}

/** The items transferring right now (the sidebar badge and the title bar ring count only these). */
export function activeTransfers<T extends Pick<Phase, 'state'>>(items: readonly T[]): T[] {
  return items.filter(isTransferring);
}

/** The title bar ring: the mean progress of the active transfers, 0 when none. */
export function transferProgress(items: readonly Phase[]): number {
  const active = activeTransfers(items);
  if (!active.length) return 0;
  return active.reduce((a, d) => a + Math.min(1, Math.max(0, d.progress ?? 0)), 0) / active.length;
}

/** The phase as the queue shows it (iOS wording). */
export function phaseLabel(d: Phase): string {
  switch (d.state) {
    case 'preparing':
      return 'Preparing';
    case 'downloading':
      return `Downloading · ${Math.round((d.progress ?? 0) * 100)}%`;
    case 'queued':
      return d.waiting ? `Waiting (${d.waiting})` : 'Queued';
    case 'paused':
      return 'Paused';
    case 'failed':
      return d.error ? `Failed · ${d.error}` : 'Download failed';
    default:
      return 'Downloaded';
  }
}

/**
 * A progress event patches an item only while it is still transferring: a late tick from a task that was just paused
 * or cancelled must not turn the row back into "Downloading".
 */
export function acceptsProgress(d: Pick<Phase, 'state'>): boolean {
  return isTransferring(d);
}
