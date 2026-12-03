import { api, errorText } from '$lib/api';
import { ui } from '$lib/stores/ui.svelte';
import { plural } from './format';
import { backupUi } from './stores.svelte';

export type DropPlan = { backup: string | null; local: string[]; other: string[] };

const base = (p: string) => p.split(/[\\/]/).filter(Boolean).pop() ?? p;

/**
 * Sorts dropped paths: the first backup (.tachibk / .proto.gz) opens the restore sheet; comic archives
 * (.cbz / .zip) and folders (no extension) go to the Local source; anything else is reported.
 */
export function planDrop(paths: string[]): DropPlan {
  const plan: DropPlan = { backup: null, local: [], other: [] };
  for (const p of paths) {
    const name = base(p).toLowerCase();
    if (/\.(tachibk|proto\.gz)$/.test(name)) {
      if (!plan.backup) plan.backup = p;
      else plan.other.push(p);
    } else if (/\.(cbz|zip)$/.test(name) || !/\.[a-z0-9]{1,5}$/.test(name)) plan.local.push(p);
    else plan.other.push(p);
  }
  return plan;
}

/** Acts on a drop onto the window. */
export async function handleDrop(paths: string[]) {
  const plan = planDrop(paths);
  if (plan.backup) void backupUi.openRestore(plan.backup);
  if (plan.local.length) {
    try {
      const res = await api.importLocal(plan.local);
      ui.toast({
        title: res.added ? `Added ${plural(res.added, 'title')} to Local` : 'Nothing to import',
        detail: res.added
          ? res.titles.slice(0, 3).join(', ') + (res.titles.length > 3 ? '…' : '')
          : res.skipped.length
            ? `Skipped ${res.skipped.join(', ')}`
            : undefined,
        tone: res.added ? 'success' : 'default',
      });
    } catch (e) {
      ui.toast({ title: 'Import failed', detail: errorText(e), tone: 'danger' });
    }
  }
  if (plan.other.length && !plan.backup && !plan.local.length) {
    ui.toast({
      title: "Yorin can't open that",
      detail: `Drop a backup (.tachibk) or comics (.cbz, .zip, folders). ${base(plan.other[0]!)}`,
    });
  }
}
