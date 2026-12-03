const INHERITED = ['--mode-accent', '--mode-on', '--mode-glow', '--page-x'];

/**
 * Moves an element to `<body>` so no ancestor can clip it (`overflow: hidden`), trap it in a stacking context
 * (`isolation`, `z-index`) or re-anchor `position: fixed` (`transform`, `filter`). Use it on the single root
 * element of an `{#if}` block: Svelte removes that node wherever it lives, after its outro transitions.
 */
export function portal(node: HTMLElement, target: HTMLElement | string = 'body') {
  const host = typeof target === 'string' ? document.querySelector<HTMLElement>(target) : target;
  // Custom properties are inherited from where the element was written (the mode / kind accent of the page), so
  // carry them along before moving it.
  const css = getComputedStyle(node);
  for (const name of INHERITED) {
    const v = css.getPropertyValue(name);
    if (v) node.style.setProperty(name, v);
  }
  (host ?? document.body).appendChild(node);
  return {
    destroy() {
      node.remove();
    },
  };
}
