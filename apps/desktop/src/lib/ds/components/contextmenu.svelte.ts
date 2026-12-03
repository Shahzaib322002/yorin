import type { Action } from 'svelte/action';

/** Right-click menus everywhere (plan §1.12 #7). One host renders whichever menu is open. */
export type MenuItem =
  | { label: string; icon?: string; shortcut?: string; danger?: boolean; disabled?: boolean; run: () => void }
  | { separator: true };

class MenuState {
  items = $state<MenuItem[]>([]);
  x = $state(0);
  y = $state(0);
  open = $state(false);

  show(items: MenuItem[], x: number, y: number) {
    this.items = items;
    this.x = x;
    this.y = y;
    this.open = true;
  }

  close() {
    this.open = false;
  }
}

export const menuState = new MenuState();

export const contextMenu: Action<HTMLElement, MenuItem[] | (() => MenuItem[])> = (node, param) => {
  let items = param;
  const open = (e: MouseEvent) => {
    e.preventDefault();
    e.stopPropagation();
    menuState.show(typeof items === 'function' ? items() : items, e.clientX, e.clientY);
  };
  // Shift+F10 / the context-menu key opens it from the keyboard.
  const key = (e: KeyboardEvent) => {
    if (e.key === 'ContextMenu' || (e.shiftKey && e.key === 'F10')) {
      e.preventDefault();
      const r = node.getBoundingClientRect();
      menuState.show(typeof items === 'function' ? items() : items, r.left + 12, r.top + 12);
    }
  };
  node.addEventListener('contextmenu', open);
  node.addEventListener('keydown', key);
  return {
    update(next) {
      items = next;
    },
    destroy() {
      node.removeEventListener('contextmenu', open);
      node.removeEventListener('keydown', key);
    },
  };
};
