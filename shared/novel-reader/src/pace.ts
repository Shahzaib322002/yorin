/**
 * Words and reading pace, for `status: 'timeLeft'`. Words are runs of letters or digits; each CJK character counts
 * as half a word (about 500 characters a minute at the default pace). The pace starts at the host's saved `wpm` (or
 * 230) and moves towards what the reader measures: forward moves within a chapter, 1 s to 10 min apart, at a
 * plausible speed (jumps and long pauses are ignored).
 */

export const DEFAULT_WPM = 230;
/** How many minutes of reading the starting pace weighs. */
const PRIOR_MINUTES = 2;
const MIN_SAMPLE_MS = 1000;
const MAX_SAMPLE_MS = 10 * 60 * 1000;
const MIN_RATE = 30;
const MAX_RATE = 2000;

const CJK = /[぀-ヿ㐀-䶿一-鿿豈-﫿]/g;
const WORD = /[\p{L}\p{N}][\p{L}\p{N}\p{M}'’-]*/gu;

export function countWords(text: string): number {
  const cjk = text.match(CJK)?.length ?? 0;
  const words = text.replace(CJK, ' ').match(WORD)?.length ?? 0;
  return words + cjk / 2;
}

export class Pace {
  private words = 0;
  private minutes = 0;
  private last: { key: string; words: number; at: number } | null = null;

  constructor(public seed = 0) {}

  get wpm(): number {
    const prior = this.seed > 0 ? this.seed : DEFAULT_WPM;
    return Math.round((this.words + prior * PRIOR_MINUTES) / (this.minutes + PRIOR_MINUTES));
  }

  /** The reader is at `words` words into chapter `key` at time `at` (ms). */
  sample(key: string, words: number, at: number) {
    const l = this.last;
    this.last = { key, words, at };
    if (!l || l.key !== key) return;
    const dw = words - l.words;
    const dt = at - l.at;
    if (dw <= 0 || dt < MIN_SAMPLE_MS || dt > MAX_SAMPLE_MS) return;
    const minutes = dt / 60000;
    const rate = dw / minutes;
    if (rate < MIN_RATE || rate > MAX_RATE) return;
    this.words += dw;
    this.minutes += minutes;
  }
}
