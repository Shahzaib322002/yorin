import { isMac } from '$lib/platform';
import { isTyping, matches, parseCombo, type Combo } from './combo';

/**
 * The keyboard scope stack (plan §2.2: palette > dialog > player > page > global). The newest scope gets each
 * key first; a `modal` scope (palette, dialogs, sheets) stops keys from reaching the scopes below it, except
 * bindings marked `global`.
 */
export type Binding = {
  combo: string;
  run: (e: KeyboardEvent) => void;
  /** Also fire while typing in a text field (for Mod combos and Escape). */
  inInputs?: boolean;
  /** Shown in the shortcuts help. */
  label?: string;
};

type Scope = { id: number; name: string; modal: boolean; bindings: (Binding & { parsed: Combo })[] };

class KeyScopes {
  #stack: Scope[] = [];
  #next = 1;
  /** Names of the active scopes, top last, for debugging and the DS page. */
  active = $state<string[]>([]);

  push(name: string, bindings: Binding[], opts: { modal?: boolean } = {}): () => void {
    const scope: Scope = {
      id: this.#next++,
      name,
      modal: !!opts.modal,
      bindings: bindings.map((b) => ({ ...b, parsed: parseCombo(b.combo) })),
    };
    this.#stack.push(scope);
    this.#sync();
    return () => {
      this.#stack = this.#stack.filter((s) => s.id !== scope.id);
      this.#sync();
    };
  }

  #sync() {
    this.active = this.#stack.map((s) => s.name);
  }

  handle = (e: KeyboardEvent) => {
    if (e.defaultPrevented || e.isComposing) return;
    const typing = isTyping(e.target);
    for (let i = this.#stack.length - 1; i >= 0; i--) {
      const scope = this.#stack[i]!;
      for (const b of scope.bindings) {
        if (typing && !b.inInputs) continue;
        if (matches(b.parsed, e, isMac)) {
          e.preventDefault();
          b.run(e);
          return;
        }
      }
      if (scope.modal) return;
    }
  };

  /** Every binding with a label, top scope first. */
  help(): { scope: string; combo: string; label: string }[] {
    return [...this.#stack]
      .reverse()
      .flatMap((s) =>
        s.bindings.filter((b) => b.label).map((b) => ({ scope: s.name, combo: b.combo, label: b.label! })),
      );
  }
}

export const keys = new KeyScopes();

/** Svelte action/attachment helper: pushes a scope while the calling component is mounted. */
export function useScope(name: string, bindings: () => Binding[], opts: { modal?: boolean } = {}) {
  $effect(() => keys.push(name, bindings(), opts));
}
