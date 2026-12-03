import { describe, expect, it, vi } from 'vitest';
import { formatCombo, matches, parseCombo, type KeyLike } from './combo';
import { keys } from './scopes.svelte';

const key = (k: Partial<KeyLike> & { key: string }): KeyLike => ({
  code: '',
  metaKey: false,
  ctrlKey: false,
  shiftKey: false,
  altKey: false,
  ...k,
});

describe('key combos', () => {
  it('parses specs', () => {
    expect(parseCombo('Shift+Mod+P')).toEqual({ key: 'p', mod: true, shift: true, alt: false, ctrl: false });
    expect(parseCombo('Esc').key).toBe('Escape');
  });

  it('maps Mod to ⌘ on macOS and Ctrl elsewhere', () => {
    const k = parseCombo('Mod+K');
    expect(matches(k, key({ key: 'k', metaKey: true }), true)).toBe(true);
    expect(matches(k, key({ key: 'k', ctrlKey: true }), true)).toBe(false);
    expect(matches(k, key({ key: 'k', ctrlKey: true }), false)).toBe(true);
  });

  it('matches Alt+digit by physical key (⌥1 types ¡ on macOS)', () => {
    expect(matches(parseCombo('Alt+1'), key({ key: '¡', code: 'Digit1', altKey: true }), true)).toBe(true);
  });

  it('formats per platform', () => {
    expect(formatCombo('Shift+Mod+L', true)).toBe('⇧⌘L');
    expect(formatCombo('Shift+Mod+L', false)).toBe('Ctrl+Shift+L');
  });
});

describe('scope stack', () => {
  const press = (k: string, init: KeyboardEventInit = {}) => {
    const e = new KeyboardEvent('keydown', { key: k, cancelable: true, ...init });
    keys.handle(e);
    return e;
  };

  it('gives keys to the newest scope, and modal scopes block the rest', () => {
    const page = vi.fn();
    const sheet = vi.fn();
    const popPage = keys.push('page', [{ combo: 'm', run: page }]);
    press('m');
    expect(page).toHaveBeenCalledTimes(1);
    const popSheet = keys.push('sheet', [{ combo: 'Escape', run: sheet }], { modal: true });
    press('m');
    expect(page).toHaveBeenCalledTimes(1);
    press('Escape');
    expect(sheet).toHaveBeenCalledTimes(1);
    popSheet();
    press('m');
    expect(page).toHaveBeenCalledTimes(2);
    popPage();
  });

  it('ignores single keys while typing unless allowed', () => {
    const run = vi.fn();
    const pop = keys.push('page', [{ combo: 'm', run }]);
    const input = document.createElement('input');
    document.body.append(input);
    const e = new KeyboardEvent('keydown', { key: 'm', bubbles: true, cancelable: true });
    Object.defineProperty(e, 'target', { value: input });
    keys.handle(e);
    expect(run).not.toHaveBeenCalled();
    pop();
    input.remove();
  });
});
