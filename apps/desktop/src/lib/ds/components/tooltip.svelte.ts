import type { Action } from 'svelte/action';

/** One shared tooltip, shown after a short hover or on keyboard focus. Rendered by `TooltipHost`. */
export type TooltipSpec = { text: string; shortcut?: string; side?: 'top' | 'bottom' | 'right' };

class TooltipState {
  spec = $state<TooltipSpec | null>(null);
  rect = $state<DOMRect | null>(null);
  #timer: ReturnType<typeof setTimeout> | undefined;
  /** Once one tooltip showed, neighbours show at once (as macOS does). */
  #warmUntil = 0;

  show(spec: TooltipSpec, el: HTMLElement, immediate = false) {
    clearTimeout(this.#timer);
    const delay = immediate || Date.now() < this.#warmUntil ? 0 : 480;
    this.#timer = setTimeout(() => {
      this.spec = spec;
      this.rect = el.getBoundingClientRect();
    }, delay);
  }

  hide() {
    clearTimeout(this.#timer);
    if (this.spec) this.#warmUntil = Date.now() + 600;
    this.spec = null;
  }
}

export const tooltipState = new TooltipState();

export const tooltip: Action<HTMLElement, TooltipSpec | string | undefined> = (node, param) => {
  let spec: TooltipSpec | undefined = typeof param === 'string' ? { text: param } : param;
  const enter = () => spec?.text && tooltipState.show(spec, node);
  const focus = () => spec?.text && node.matches(':focus-visible') && tooltipState.show(spec, node, true);
  const leave = () => tooltipState.hide();
  node.addEventListener('mouseenter', enter);
  node.addEventListener('focus', focus);
  node.addEventListener('mouseleave', leave);
  node.addEventListener('blur', leave);
  node.addEventListener('mousedown', leave);
  return {
    update(next) {
      spec = typeof next === 'string' ? { text: next } : next;
    },
    destroy() {
      leave();
      node.removeEventListener('mouseenter', enter);
      node.removeEventListener('focus', focus);
      node.removeEventListener('mouseleave', leave);
      node.removeEventListener('blur', leave);
      node.removeEventListener('mousedown', leave);
    },
  };
};
