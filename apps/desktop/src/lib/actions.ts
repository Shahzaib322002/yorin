import type { MenuItem } from '$lib/ds/components/contextmenu.svelte';
import type { Title } from '$lib/types/title';
import { titleHref } from '$lib/nav';
import { ui } from '$lib/stores/ui.svelte';

/** The context menu for any title, wherever it appears. Mock actions toast with Undo, as optimistic updates will. */
export function titleMenu(item: Title, goto: (href: string) => unknown): MenuItem[] {
  const video = item.kind !== 'manga';
  return [
    { label: 'Open', icon: 'forward', run: () => goto(titleHref(item.kind, item.id)) },
    {
      label: video ? 'Resume' : 'Continue reading',
      icon: video ? 'play' : 'manga',
      shortcut: 'Mod+Enter',
      run: () =>
        ui.toast({
          title: video ? 'The player arrives in M2' : 'The reader arrives in M1',
          detail: item.title,
        }),
    },
    { separator: true },
    {
      label: video ? 'Mark next episode watched' : 'Mark next chapter read',
      icon: 'check-circle',
      shortcut: 'M',
      run: () =>
        ui.toast({
          title: video ? 'Marked watched' : 'Marked read',
          detail: item.title,
          tone: 'success',
          action: { label: 'Undo', run: () => {} },
        }),
    },
    {
      label: 'Set category…',
      icon: 'tag',
      shortcut: 'C',
      run: () => ui.toast({ title: 'Categories arrive in M1' }),
    },
    {
      label: 'Download next 5',
      icon: 'download',
      run: () =>
        ui.toast({
          title: 'Queued 5 for download',
          detail: item.title,
          action: { label: 'Undo', run: () => {} },
        }),
    },
    { separator: true },
    {
      label: 'Copy link',
      icon: 'link',
      run: () => void navigator.clipboard?.writeText(`yorin://title/${item.kind}/${item.id}`),
    },
    {
      label: 'Remove from library',
      icon: 'trash',
      danger: true,
      shortcut: 'Delete',
      run: () =>
        ui.toast({
          title: 'Removed from library',
          detail: item.title,
          action: { label: 'Undo', run: () => {} },
        }),
    },
  ];
}
