import { menuState, type MenuItem } from '$lib/ds/components/contextmenu.svelte';

/** Opens a menu under the clicked control (sort/filter pickers and "More" buttons). */
export function openMenu(e: MouseEvent, items: MenuItem[]) {
  e.preventDefault();
  e.stopPropagation();
  const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
  // Opened on the next frame so the host's outside-click listener doesn't see this click.
  requestAnimationFrame(() => menuState.show(items, r.left, r.bottom + 6));
}

/** A menu row that shows a check when on. */
export function checkItem(label: string, on: boolean, run: () => void): MenuItem {
  return { label, icon: on ? 'check' : undefined, run };
}
