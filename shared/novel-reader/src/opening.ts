/**
 * Chapter headings: "Chapter 2: The Stair", "Ch. 12 - Low Tide", "4. A Letter", "IX. Dusk", "Chapter Two" are
 * split into a small kicker ("Chapter two") and the title ("The Stair"). A heading that is only a number becomes a
 * large numeral under the kicker "Chapter". The reader hides the leading part with CSS and leaves the text in the
 * DOM, so search, read aloud and locators keep the original characters.
 */

const ONES = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen'];
const TENS = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety'];

/** "twenty-three" for 1..99, "one hundred" for 100, digits above that. */
export function numberWords(n: number): string {
  if (!Number.isInteger(n) || n < 0 || n > 100) return String(n);
  if (n === 100) return 'one hundred';
  if (n < 20) return ONES[n]!;
  const t = TENS[Math.floor(n / 10)]!;
  return n % 10 === 0 ? t : `${t}-${ONES[n % 10]}`;
}

/** A Roman numeral (I..MMMM) as a number; null when it is not a well-formed one. */
export function fromRoman(s: string): number | null {
  const t = s.toUpperCase();
  if (!/^M{0,4}(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})$/.test(t) || t === '') return null;
  const v: Record<string, number> = { I: 1, V: 5, X: 10, L: 50, C: 100, D: 500, M: 1000 };
  let n = 0;
  for (let i = 0; i < t.length; i++) {
    const a = v[t[i]!]!;
    const b = v[t[i + 1] ?? ''] ?? 0;
    n += a < b ? -a : a;
  }
  return n;
}

function fromWords(s: string): number | null {
  const parts = s.toLowerCase().split(/[\s-]+/).filter(Boolean);
  let n = 0;
  for (const p of parts) {
    const o = ONES.indexOf(p);
    const t = TENS.indexOf(p);
    if (o > 0) n += o;
    else if (t > 1) n += t * 10;
    else if (p === 'hundred' && n >= 1) n *= 100;
    else if (p === 'and') continue;
    else return null;
  }
  return n > 0 ? n : null;
}

export interface Opening {
  /** "Chapter two", or "Chapter" when the heading was only a number. */
  kicker: string;
  /** The rest, or the number in digits when there was no rest. */
  title: string;
  /** Characters of the heading before the title (the part to hide); 0 when the heading is only a number. */
  prefix: number;
  /** The heading was only a number: draw it large. */
  numeral: boolean;
}

const WORD_NUM = '(?:(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|and)(?:[\\s-]+|\\b))+';
const WITH_WORD = new RegExp(`^(chapter|ch\\.?)\\s*(${WORD_NUM})\\s*(?:[:.\\-–—]\\s*)?(.*)$`, 'i');
const WITH_NUM = /^(chapter|ch\.?)\s*(\d{1,4}|[ivxlcdm]+)\b\s*(?:[:.\-–—]\s*)?(.*)$/i;
const BARE = /^(\d{1,3}|[IVXLC]+)\s*(?:[.:\-–—)]\s*|$)(.*)$/;

/** Splits a chapter heading; null when it does not start like one. */
export function splitHeading(text: string): Opening | null {
  const t = text.replace(/^\s+/, '');
  const lead = text.length - t.length;
  let n: number | null = null;
  let rest = '';
  let numStart = 0;
  let m = WITH_NUM.exec(t);
  if (m) {
    const num = m[2]!;
    n = /^\d+$/.test(num) ? Number(num) : fromRoman(num);
    rest = m[3] ?? '';
    numStart = t.indexOf(num);
  } else if ((m = WITH_WORD.exec(t))) {
    n = fromWords(m[2]!);
    rest = m[3] ?? '';
    numStart = t.length - (m[0].length - m[0].indexOf(m[2]!));
  } else if ((m = BARE.exec(t))) {
    const num = m[1]!;
    n = /^\d+$/.test(num) ? Number(num) : fromRoman(num);
    rest = m[2] ?? '';
    numStart = 0;
  }
  if (n === null || n < 1 || !m) return null;
  const title = rest.trim();
  if (!title) return { kicker: 'Chapter', title: String(n), prefix: lead + numStart, numeral: true };
  const prefix = lead + t.length - rest.length;
  return { kicker: `Chapter ${numberWords(n)}`, title, prefix, numeral: false };
}
