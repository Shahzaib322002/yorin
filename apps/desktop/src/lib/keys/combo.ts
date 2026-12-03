/**
 * Key combos as strings: "Mod+K", "Shift+Mod+P", "Alt+1", "Escape", "?". `Mod` is ⌘ on macOS and Ctrl
 * elsewhere (plan §1.4). Pure functions so they are unit-tested.
 */
export type Combo = { key: string; mod: boolean; shift: boolean; alt: boolean; ctrl: boolean };

export function parseCombo(spec: string): Combo {
  const parts = spec.split('+').map((s) => s.trim());
  const key = parts.pop() ?? '';
  const has = (m: string) => parts.some((p) => p.toLowerCase() === m);
  return { key: normalizeKey(key), mod: has('mod'), shift: has('shift'), alt: has('alt'), ctrl: has('ctrl') };
}

function normalizeKey(key: string): string {
  const k = key.length === 1 ? key.toLowerCase() : key;
  const aliases: Record<string, string> = {
    Esc: 'Escape',
    Space: ' ',
    Del: 'Delete',
    Up: 'ArrowUp',
    Down: 'ArrowDown',
    Left: 'ArrowLeft',
    Right: 'ArrowRight',
  };
  return aliases[k] ?? k;
}

export type KeyLike = Pick<KeyboardEvent, 'key' | 'code' | 'metaKey' | 'ctrlKey' | 'shiftKey' | 'altKey'>;

export function matches(combo: Combo, e: KeyLike, mac: boolean): boolean {
  const modPressed = mac ? e.metaKey : e.ctrlKey;
  const ctrlPressed = mac ? e.ctrlKey : false;
  if (combo.mod !== modPressed) return false;
  if (combo.ctrl !== ctrlPressed) return false;
  if (combo.alt !== e.altKey) return false;
  // Digits and letters are matched by physical key so Alt/Shift layouts still work (Alt+1 on macOS types "¡").
  let key = e.key.length === 1 ? e.key.toLowerCase() : e.key;
  if (/^Digit\d$/.test(e.code)) key = e.code.slice(5);
  else if (/^Key[A-Z]$/.test(e.code) && (e.altKey || combo.mod)) key = e.code.slice(3).toLowerCase();
  // Symbols that need Shift ("?") match without demanding the Shift flag.
  const symbol = combo.key.length === 1 && !/[a-z0-9]/.test(combo.key);
  if (!symbol && combo.shift !== e.shiftKey) return false;
  return key === combo.key;
}

/** How a combo is shown: "⌘K" on macOS, "Ctrl+K" elsewhere. */
export function formatCombo(spec: string, mac: boolean): string {
  const c = parseCombo(spec);
  const names: Record<string, string> = {
    Escape: 'Esc',
    ' ': 'Space',
    ArrowUp: '↑',
    ArrowDown: '↓',
    ArrowLeft: '←',
    ArrowRight: '→',
    Enter: '↩',
    Backspace: '⌫',
    ',': ',',
  };
  const key = names[c.key] ?? (c.key.length === 1 ? c.key.toUpperCase() : c.key);
  if (mac) return `${c.ctrl ? '⌃' : ''}${c.alt ? '⌥' : ''}${c.shift ? '⇧' : ''}${c.mod ? '⌘' : ''}${key}`;
  return [c.ctrl || c.mod ? 'Ctrl' : '', c.alt ? 'Alt' : '', c.shift ? 'Shift' : '', key]
    .filter(Boolean)
    .join('+');
}

/** True when focus is in a text field, where single-letter shortcuts must not fire. */
export function isTyping(target: EventTarget | null): boolean {
  const el = target as HTMLElement | null;
  if (!el || !el.tagName) return false;
  return (
    el.isContentEditable || el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.tagName === 'SELECT'
  );
}
