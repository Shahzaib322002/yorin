import { fireEvent, render, screen } from '@testing-library/svelte';
import { describe, expect, it } from 'vitest';
import Segmented from './Segmented.svelte';
import Toggle from './Toggle.svelte';

describe('primitives', () => {
  it('Toggle flips aria-checked and reports the change', async () => {
    let last: boolean | undefined;
    render(Toggle, { label: 'Pure black', onchange: (v: boolean) => (last = v) });
    const sw = screen.getByRole('switch', { name: 'Pure black' });
    expect(sw.getAttribute('aria-checked')).toBe('false');
    await fireEvent.click(sw);
    expect(sw.getAttribute('aria-checked')).toBe('true');
    expect(last).toBe(true);
  });

  it('Segmented moves with the arrow keys', async () => {
    let value = 'a';
    render(Segmented<string>, {
      label: 'View',
      value,
      onchange: (v: string) => (value = v),
      options: [
        { value: 'a', label: 'Grid' },
        { value: 'b', label: 'List' },
      ],
    });
    const group = screen.getByRole('radiogroup', { name: 'View' });
    await fireEvent.keyDown(group, { key: 'ArrowRight' });
    expect(value).toBe('b');
    expect(screen.getByRole('radio', { name: 'List' }).getAttribute('aria-checked')).toBe('true');
  });
});
