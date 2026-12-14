/**
 * Chapter HTML in, blocks out. Pure: the only DOM it needs is `DOMParser`.
 *
 * Paragraph rules (the contract the fixtures in contracts/fixtures/novels/blocks pin down):
 *  1. Block elements p, h1-h6, blockquote and li each start a block. Containers (div, section, article, table, ...)
 *     are transparent; text that sits directly in a container becomes a paragraph of its own.
 *  2. Inside a container ("loose" text), every <br> ends the paragraph. Inside p, headings, blockquote and li a <br>
 *     stays as a line break in the block.
 *  3. A block that contains other blocks is split: text before, between and after the children each become blocks
 *     of the surrounding kind (p inside blockquote stays "blockquote", p inside li stays "li").
 *  4. A table row (tr) is one block, its cells joined with " | ". Cells' inner blocks are flattened to text.
 *  5. img and hr are blocks of their own with empty text (images count 0 characters).
 *  6. Unknown or inline wrappers (span, font, abbr, ...) are unwrapped. em/strong/i/b/u/s/sup/sub/small/ruby/rt/rp
 *     and in-book links are kept. External links become <span class="ext" data-href="..."> (plain text, URL kept).
 *  7. Text is NFC-normalised, whitespace collapsed, zero-width spaces dropped. Blocks with no text are dropped
 *     (img and hr excepted). Blocks whose whole text matches a boilerplate pattern are dropped (not headings).
 *
 * `text` of a block equals the textContent of the rendered block, with each <br> counting as one "\n" character.
 * Offsets in locators are UTF-16 code units of `text`.
 */

export type BlockTag = 'p' | 'h1' | 'h2' | 'h3' | 'h4' | 'h5' | 'h6' | 'blockquote' | 'li' | 'img' | 'hr';

export interface Block {
  index: number;
  tag: BlockTag;
  text: string;
  /** Inner HTML of the block, in the normalised form built here. */
  html: string;
  /** li only: "•" or "3.", empty for the continuation blocks of the same item. */
  marker?: string;
  /** img only. */
  src?: string;
  alt?: string;
  dir?: string;
  lang?: string;
}

export interface SanitizeOptions {
  /** Relative img src values are resolved against it. */
  baseUrl?: string;
  /** Smart typography: straight quotes become curly, `--` an em dash, `...` an ellipsis (the block text changes with it). */
  smart?: boolean;
}

/** Curly quotes, em dashes and ellipses; `prev` is the character before `s` in the same block. */
export function smarten(s: string, prev = ''): string {
  let out = '';
  let last = prev;
  const opens = (c: string) => c === '' || /[\s([{\u2014\u2013\u201C\u2018\-/]/.test(c);
  for (let i = 0; i < s.length; i++) {
    const c = s[i]!;
    if (c === '"') out += opens(last) ? '\u201C' : '\u201D';
    else if (c === "'") out += opens(last) ? '\u2018' : '\u2019';
    else if (c === '-' && s[i + 1] === '-') {
      out += '\u2014';
      i++;
      while (s[i + 1] === '-') i++;
    } else if (c === '.' && s[i + 1] === '.' && s[i + 2] === '.') {
      out += '\u2026';
      i += 2;
    } else out += c;
    last = out[out.length - 1]!;
  }
  return out;
}

const DROP = new Set([
  'script', 'style', 'iframe', 'form', 'input', 'button', 'svg', 'noscript', 'head', 'title', 'meta', 'link',
  'object', 'embed', 'select', 'textarea', 'template', 'canvas', 'audio', 'video', 'math', 'frame', 'frameset',
]);
const KEEP_INLINE = new Set(['em', 'strong', 'i', 'b', 'u', 's', 'sup', 'sub', 'small', 'ruby', 'rt', 'rp']);
const CONTAINERS = new Set([
  'div', 'section', 'article', 'main', 'body', 'html', 'header', 'footer', 'aside', 'nav', 'figure', 'figcaption',
  'details', 'summary', 'address', 'center', 'dl', 'dt', 'dd', 'pre', 'hgroup', 'fieldset', 'legend', 'table',
  'thead', 'tbody', 'tfoot', 'caption', 'colgroup', 'td', 'th',
]);
const BLOCK_SELECTOR = [
  'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'blockquote', 'ul', 'ol', 'li', 'img', 'hr', 'table', 'tr', ...CONTAINERS,
].join(',');
const HEADING = /^h[1-6]$/;

/** Whole-block patterns, case-insensitive, never applied to headings, images or rules. */
export const BOILERPLATE: RegExp[] = [
  // "Previous Chapter | Next Chapter", "« Prev Chapter", "Table of Contents"
  /^(?:[«‹<]\s*)?(?:prev(?:ious)?\.?\s+chapter|next\s+chapter|table of contents|index)(?:\s*[|·•/\-–—]\s*(?:prev(?:ious)?\.?\s+chapter|next\s+chapter|table of contents|index))*(?:\s*[»›>])?$/i,
  // "Translator: Someone", "Editor: Someone" (short lines only)
  /^(?:translator|translated by|editor|edited by|proofreader|proofread by)\s*[:：]\s*.{0,60}$/i,
  // "Read the latest chapters at example.org"
  /^read (?:the )?(?:latest|newest) chapters? (?:at|on|only at)\s+\S+$/i,
  /^click (?:here )?to (?:read|continue to) the next chapter\.?$/i,
  /^[(\[]?end of chapter(?:\s*\d+)?[)\]]?\.?$/i,
];

/** What a block is besides its tag, for the reader's layout only (it is not part of the block contract): a figure's
 * caption, a table row (rows of one table scroll sideways together) or a line of preformatted code. */
export type BlockRole = 'caption' | 'row' | 'code';
const CAPTION_CLASS = /(?:^|[\s_-])(?:caption|figcaption|img-?cap|image-?cap|photo-?cap)(?:[\s_-]|$)/i;

interface ListState { type: 'ul' | 'ol'; n: number }
interface Ctx {
  tag: BlockTag;
  loose: boolean;
  list?: ListState;
  li?: { marker: string; used: boolean };
  dir?: string;
  lang?: string;
  role?: BlockRole;
  pre?: boolean;
}
interface Run { html: string; text: string; ctx: Ctx }

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const escAttr = (s: string) => esc(s).replace(/"/g, '&quot;');

function lower(el: Element): string {
  return el.tagName.toLowerCase();
}

function resolveUrl(url: string, base?: string): string {
  if (!base) return url;
  try {
    return new URL(url, base).href;
  } catch {
    return url;
  }
}

const SCHEME = /^([a-z][a-z0-9+.-]*):/i;

class Sanitizer {
  blocks: (Omit<Block, 'index'> & { role?: BlockRole })[] = [];
  run: Run | null = null;

  constructor(private opts: SanitizeOptions) {}

  private ensureRun(ctx: Ctx): Run {
    if (!this.run) this.run = { html: '', text: '', ctx };
    return this.run;
  }

  /** Preformatted text: spaces and line breaks stay. */
  private addPre(raw: string, ctx: Ctx) {
    raw
      .normalize('NFC')
      .replace(/\r\n?/g, '\n')
      .split('\n')
      .forEach((line, i) => {
        if (i > 0) this.addBr(ctx);
        if (!line) return;
        const r = this.ensureRun(ctx);
        r.text += line;
        r.html += esc(line);
      });
  }

  private addText(raw: string, ctx: Ctx) {
    if (ctx.pre) return this.addPre(raw, ctx);
    let s = raw.normalize('NFC').replace(/[​﻿]/g, '').replace(/\s+/g, ' ');
    const run = this.run;
    if (!run || run.text === '' || run.text.endsWith(' ') || run.text.endsWith('\n')) s = s.replace(/^ /, '');
    if (this.opts.smart) s = smarten(s, run?.text.slice(-1) ?? '');
    if (s === '') return;
    const r = this.ensureRun(ctx);
    r.text += s;
    r.html += esc(s);
  }

  private trimEnd(r: Run) {
    if (r.text.endsWith(' ')) {
      r.text = r.text.slice(0, -1);
      r.html = r.html.replace(/ (?=(?:<\/[a-z0-9]+>)*$)/, '');
    }
  }

  private addBr(ctx: Ctx) {
    const r = this.ensureRun(ctx);
    this.trimEnd(r);
    r.text += '\n';
    r.html += '<br>';
  }

  flush() {
    const r = this.run;
    this.run = null;
    if (!r) return;
    this.trimEnd(r);
    let html = r.html
      .replace(/(?:<br>)+((?:<\/[a-z0-9]+>)*)$/, '$1')
      .replace(/^((?:<[a-z0-9]+(?: [^>]*)?>)*)(?:<br>)+/, '$1');
    let text = r.text.replace(/^\n+|\n+$/g, '');
    for (let prev = ''; prev !== html; ) {
      prev = html;
      html = html.replace(/<([a-z]+)><\/\1>/g, '');
    }
    const tmp = { text, html } as Run;
    this.trimEnd(tmp);
    text = tmp.text;
    html = tmp.html;
    if (text.trim() === '') return;
    const ctx = r.ctx;
    const b: Omit<Block, 'index'> = { tag: ctx.tag, text, html };
    if (ctx.tag === 'li') {
      b.marker = ctx.li && !ctx.li.used ? ctx.li.marker : '';
      if (ctx.li) ctx.li.used = true;
    }
    if (ctx.dir) b.dir = ctx.dir;
    if (ctx.lang) b.lang = ctx.lang;
    this.blocks.push(ctx.role ? { ...b, role: ctx.role } : b);
  }

  private inline(node: Node, ctx: Ctx) {
    if (node.nodeType === 3) {
      this.addText((node as Text).data, ctx);
      return;
    }
    if (node.nodeType !== 1) return;
    const el = node as Element;
    const tag = lower(el);
    if (DROP.has(tag)) return;
    if (tag === 'br') return this.addBr(ctx);
    if (tag === 'img') return;
    if (KEEP_INLINE.has(tag)) {
      this.ensureRun(ctx).html += `<${tag}>`;
      this.inlineChildren(el, ctx);
      this.ensureRun(ctx).html += `</${tag}>`;
      return;
    }
    if (tag === 'a') return this.anchor(el, ctx);
    // Blocks flattened into a table cell are separated by a space.
    const blockish = CONTAINERS.has(tag) || tag === 'p' || tag === 'li' || tag === 'blockquote' || HEADING.test(tag);
    if (blockish) this.addText(' ', ctx);
    this.inlineChildren(el, ctx);
    if (blockish) this.addText(' ', ctx);
  }

  private inlineChildren(el: Element, ctx: Ctx) {
    for (const c of Array.from(el.childNodes)) this.inline(c, ctx);
  }

  private anchor(el: Element, ctx: Ctx) {
    const href = (el.getAttribute('href') ?? '').trim();
    const scheme = SCHEME.exec(href)?.[1]?.toLowerCase();
    const unsafe = scheme === 'javascript' || scheme === 'data' || scheme === 'vbscript';
    if (!href || unsafe) return this.inlineChildren(el, ctx);
    const external = scheme !== undefined || href.startsWith('//');
    const open = external ? `<span class="ext" data-href="${escAttr(href)}">` : `<a href="${escAttr(href)}">`;
    this.ensureRun(ctx).html += open;
    this.inlineChildren(el, ctx);
    this.ensureRun(ctx).html += external ? '</span>' : '</a>';
  }

  private withAttrs(ctx: Ctx, el: Element, patch: Partial<Ctx> = {}): Ctx {
    const c: Ctx = { ...ctx, ...patch };
    const dir = el.getAttribute('dir');
    const lang = el.getAttribute('lang');
    if (dir === 'ltr' || dir === 'rtl') c.dir = dir;
    if (lang && /^[A-Za-z0-9-]{1,35}$/.test(lang)) c.lang = lang;
    if (!c.role && CAPTION_CLASS.test(el.getAttribute('class') ?? '') && !HEADING.test(lower(el))) c.role = 'caption';
    return c;
  }

  walk(parent: Node, ctx: Ctx) {
    for (const node of Array.from(parent.childNodes)) {
      if (node.nodeType === 3) {
        this.addText((node as Text).data, ctx);
        continue;
      }
      if (node.nodeType !== 1) continue;
      const el = node as Element;
      const tag = lower(el);
      if (DROP.has(tag)) continue;

      if (tag === 'img') {
        this.flush();
        this.image(el);
      } else if (tag === 'hr') {
        this.flush();
        this.blocks.push({ tag: 'hr', text: '', html: '' });
      } else if (tag === 'br') {
        if (ctx.loose) this.flush();
        else this.addBr(ctx);
      } else if (HEADING.test(tag)) {
        this.flush();
        this.walk(el, this.withAttrs(ctx, el, { tag: tag as BlockTag, loose: false }));
        this.flush();
      } else if (tag === 'p') {
        this.flush();
        this.walk(el, this.withAttrs(ctx, el, { loose: false }));
        this.flush();
      } else if (tag === 'blockquote') {
        this.flush();
        this.walk(el, this.withAttrs(ctx, el, { tag: 'blockquote', loose: false }));
        this.flush();
      } else if (tag === 'ul' || tag === 'ol') {
        this.flush();
        const start = tag === 'ol' ? parseInt(el.getAttribute('start') ?? '1', 10) : 1;
        const list: ListState = { type: tag, n: (Number.isFinite(start) ? start : 1) - 1 };
        this.walk(el, this.withAttrs(ctx, el, { list, loose: true }));
        this.flush();
      } else if (tag === 'li') {
        this.flush();
        const list = ctx.list ?? { type: 'ul' as const, n: 0 };
        list.n += 1;
        const marker = list.type === 'ol' ? `${list.n}.` : '•';
        this.walk(el, this.withAttrs(ctx, el, { tag: 'li', loose: false, li: { marker, used: false } }));
        this.flush();
      } else if (tag === 'tr') {
        this.flush();
        this.row(el, { ...ctx, role: 'row' });
        this.flush();
      } else if (CONTAINERS.has(tag)) {
        this.flush();
        const patch: Partial<Ctx> = { loose: ctx.tag === 'p' ? true : ctx.loose };
        if (tag === 'figcaption') patch.role = 'caption';
        if (tag === 'pre') Object.assign(patch, { role: 'code', pre: true, loose: false });
        this.walk(el, this.withAttrs(ctx, el, patch));
        this.flush();
      } else if (!el.querySelector(BLOCK_SELECTOR)) {
        this.inline(el, ctx);
      } else {
        // Wrapper around blocks (span, font, a around an image, ...): transparent.
        this.walk(el, ctx);
      }
    }
  }

  private row(tr: Element, ctx: Ctx) {
    let first = true;
    for (const cell of Array.from(tr.children)) {
      const t = lower(cell);
      if (t !== 'td' && t !== 'th') continue;
      const sep = !first && this.run !== null;
      if (sep) {
        const r = this.run!;
        this.trimEnd(r);
        r.text += ' | ';
        r.html += ' | ';
      }
      const before = this.run?.text.length ?? 0;
      this.inlineChildren(cell, { ...ctx, loose: false });
      if (sep && this.run && this.run.text.length === before) {
        this.run.text = this.run.text.slice(0, -3);
        this.run.html = this.run.html.slice(0, -3);
      } else if (this.run && this.run.text.length > before) {
        first = false;
      }
    }
  }

  private image(el: Element) {
    let src = (el.getAttribute('src') || el.getAttribute('data-src') || '').trim();
    const scheme = SCHEME.exec(src)?.[1]?.toLowerCase();
    if (!src || scheme === 'javascript' || scheme === 'vbscript') return;
    if (scheme !== 'data') src = resolveUrl(src, this.opts.baseUrl);
    const alt = (el.getAttribute('alt') ?? '').normalize('NFC').replace(/\s+/g, ' ').trim();
    this.blocks.push({
      tag: 'img',
      text: '',
      html: `<img src="${escAttr(src)}" alt="${escAttr(alt)}">`,
      src,
      alt,
    });
  }
}

export function isBoilerplate(text: string): boolean {
  const t = text.trim();
  return BOILERPLATE.some((re) => re.test(t));
}

export function sanitize(html: string, opts: SanitizeOptions = {}): Block[] {
  return sanitizeBlocks(html, opts).blocks;
}

/** `sanitize`, and the role of each block (same indices) for the reader's layout. */
export function sanitizeBlocks(html: string, opts: SanitizeOptions = {}): { blocks: Block[]; roles: (BlockRole | undefined)[] } {
  const doc = new DOMParser().parseFromString(html, 'text/html');
  const s = new Sanitizer(opts);
  const root = doc.body ?? doc.documentElement;
  const rootEl = doc.documentElement;
  const ctx: Ctx = { tag: 'p', loose: true };
  for (const el of [rootEl, root]) {
    const dir = el?.getAttribute('dir');
    const lang = el?.getAttribute('lang');
    if (dir === 'ltr' || dir === 'rtl') ctx.dir = dir;
    if (lang && /^[A-Za-z0-9-]{1,35}$/.test(lang)) ctx.lang = lang;
  }
  s.walk(root, ctx);
  s.flush();
  const out: Block[] = [];
  const roles: (BlockRole | undefined)[] = [];
  for (const { role, ...b } of s.blocks) {
    if (b.tag !== 'img' && b.tag !== 'hr') {
      if (b.text.trim() === '') continue;
      if (!HEADING.test(b.tag) && isBoilerplate(b.text)) continue;
    }
    roles.push(role);
    out.push({ index: out.length, ...b });
  }
  return { blocks: out, roles };
}
