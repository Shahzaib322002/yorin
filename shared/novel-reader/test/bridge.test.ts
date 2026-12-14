import { describe, expect, it, vi } from 'vitest';
import { EVENT_NAME, parseHostMessage, postToHost } from '../src/bridge';
import { Reader } from '../src/reader';

describe('bridge transports', () => {
  it('prefers webkit', () => {
    const postMessage = vi.fn();
    const w = { webkit: { messageHandlers: { novel: { postMessage } } }, dispatchEvent: vi.fn() } as never;
    postToHost({ type: 'tapCentre' }, w);
    expect(postMessage).toHaveBeenCalledWith({ type: 'tapCentre' });
  });
  it('uses NovelHost with a JSON string', () => {
    const post = vi.fn();
    postToHost({ type: 'ready' }, { NovelHost: { post }, dispatchEvent: vi.fn() } as never);
    expect(post).toHaveBeenCalledWith('{"type":"ready"}');
  });
  it('falls back to a CustomEvent (and tauri emit when present)', () => {
    const emit = vi.fn();
    const seen: unknown[] = [];
    window.addEventListener(EVENT_NAME, (e) => seen.push((e as CustomEvent).detail));
    (window as never as { __TAURI__: unknown }).__TAURI__ = { event: { emit } };
    postToHost({ type: 'chapterEnd', chapter: 3 });
    delete (window as never as { __TAURI__?: unknown }).__TAURI__;
    expect(emit).toHaveBeenCalledWith(EVENT_NAME, { type: 'chapterEnd', chapter: 3 });
    expect(seen).toEqual([{ type: 'chapterEnd', chapter: 3 }]);
  });
  it('parses host messages', () => {
    expect(parseHostMessage('{"type":"next"}')).toEqual({ type: 'next' });
    expect(parseHostMessage('nope')).toBeNull();
    expect(parseHostMessage({ type: 'open', html: 1 })).toBeNull();
    expect(parseHostMessage({ type: 'bogus' })).toBeNull();
  });
});

describe('reader (no layout engine)', () => {
  it('renders blocks with data-b, the title, and posts position', () => {
    vi.useFakeTimers();
    const sent: { type: string }[] = [];
    const mount = document.createElement('div');
    document.body.appendChild(mount);
    const r = new Reader(window as never, mount, (m) => sent.push(m));
    r.receive(
      JSON.stringify({
        type: 'open',
        html: '<p>One</p><p>Two <a href="https://x.example/">out</a></p>',
        chapter: 4,
        title: 'Chapter 4',
        settings: { theme: 'night', lang: 'en' },
      }),
    );
    expect(mount.querySelector('.nr-title .nr-kicker')?.textContent).toBe('Chapter');
    expect(mount.querySelector('.nr-title h1')?.textContent).toBe('4');
    expect([...mount.querySelectorAll('[data-b]')].map((e) => e.getAttribute('data-b'))).toEqual(['0', '1']);
    expect(mount.querySelector('#nr-root')?.getAttribute('data-theme')).toBe('night');
    vi.advanceTimersByTime(600);
    expect(sent.find((m) => m.type === 'position')).toMatchObject({ locator: { chapter: 4, block: 0 } });
    r.receive({ type: 'next' });
    expect(sent.some((m) => m.type === 'chapterEnd')).toBe(true);
    r.receive({ type: 'prev' });
    expect(sent.some((m) => m.type === 'chapterStart')).toBe(true);
    (mount.querySelector('.ext') as HTMLElement).click();
    expect(sent.find((m) => m.type === 'linkTapped')).toMatchObject({ href: 'https://x.example/', external: true });
    vi.useRealTimers();
  });

  it('does not repeat a title the chapter opens with', () => {
    const mount = document.createElement('div');
    document.body.appendChild(mount);
    const r = new Reader(window as never, mount, () => {});
    r.receive({
      type: 'open',
      html: '<h2>Chapter 4: Tide</h2><p>One</p>',
      chapter: 4,
      title: 'Chapter 4:  Tide',
      settings: { theme: 'night', lang: 'en' },
    });
    expect(mount.querySelector('.nr-title')).toBeNull();
    expect(mount.querySelectorAll('[data-b]')).toHaveLength(2);
  });

  it('does not repeat a title the opening heading only partly matches', () => {
    const mount = document.createElement('div');
    document.body.appendChild(mount);
    const r = new Reader(window as never, mount, () => {});
    const open = (html: string, chapter: number, title: string) =>
      r.receive({ type: 'open', html, chapter, title, settings: {} });
    open('<h1>Part One</h1><h2>Chapter 4</h2><p>One</p>', 4, 'Chapter 4 — Tide');
    expect(mount.querySelector('.nr-title')).toBeNull();
    open('<h2>Prologue</h2><p>One</p>', 5, 'Chapter 5');
    expect(mount.querySelector('.nr-title')).not.toBeNull();
    open('<h2>1</h2><p>One</p>', 12, 'Chapter 12');
    expect(mount.querySelector('.nr-title')).not.toBeNull();
  });
});
