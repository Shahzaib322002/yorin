/**
 * How often the reader writes progress, ported from the iOS `ProgressWriteThrottle`: at most once per
 * `interval`, finishing a chapter at once. Pages read in between are written when the interval is up.
 */
export type Decision = { kind: 'now' } | { kind: 'later'; ms: number };

export class ProgressThrottle {
  lastWrite: number | null = null;
  interval: number;
  constructor(interval = 3000) {
    this.interval = interval;
  }

  decide(now: number, force = false): Decision {
    if (force || this.lastWrite === null) {
      this.lastWrite = now;
      return { kind: 'now' };
    }
    const elapsed = now - this.lastWrite;
    if (elapsed >= this.interval || elapsed < 0) {
      this.lastWrite = now;
      return { kind: 'now' };
    }
    return { kind: 'later', ms: this.interval - elapsed };
  }

  wrote(now: number) {
    this.lastWrite = now;
  }
}

export interface ProgressState {
  chapterId: string;
  page: number;
  total: number;
  read: boolean;
}

type Write = (p: ProgressState) => void | Promise<void>;

/**
 * Feeds page changes through the throttle and writes the latest one: at once when allowed, else once the
 * interval is up. Same-state updates write nothing; a chapter change flushes the old chapter first; a chapter
 * once read stays read for the session.
 */
export class ProgressWriter {
  #throttle: ProgressThrottle;
  #pending: ProgressState | null = null;
  #last: ProgressState | null = null;
  #timer: ReturnType<typeof setTimeout> | null = null;
  #readChapters = new Set<string>();
  #write: Write;
  #now: () => number;

  constructor(write: Write, interval = 3000, now: () => number = () => Date.now()) {
    this.#write = write;
    this.#now = now;
    this.#throttle = new ProgressThrottle(interval);
  }

  update(state: ProgressState, force = false) {
    if (state.read) this.#readChapters.add(state.chapterId);
    const next = { ...state, read: state.read || this.#readChapters.has(state.chapterId) };
    if (this.#pending && this.#pending.chapterId !== next.chapterId) this.flush();
    if (same(next, this.#pending ?? this.#last)) return;
    // Becoming read is worth writing at once (trackers and the library follow it).
    const becameRead = next.read && !(this.#last?.chapterId === next.chapterId && this.#last.read);
    const d = this.#throttle.decide(this.#now(), force || becameRead);
    if (d.kind === 'now') {
      this.#clearTimer();
      this.#pending = null;
      this.#emit(next);
    } else {
      this.#pending = next;
      this.#timer ??= setTimeout(() => {
        this.#timer = null;
        const p = this.#pending;
        this.#pending = null;
        if (p) {
          this.#throttle.wrote(this.#now());
          this.#emit(p);
        }
      }, d.ms);
    }
  }

  /** Writes a pending page now (closing the reader, switching chapters). */
  flush() {
    this.#clearTimer();
    const p = this.#pending;
    this.#pending = null;
    if (p) {
      this.#throttle.wrote(this.#now());
      this.#emit(p);
    }
  }

  dispose() {
    this.flush();
  }

  #emit(p: ProgressState) {
    this.#last = p;
    void Promise.resolve(this.#write(p)).catch((e) => console.warn('reader: saveProgress', e));
  }

  #clearTimer() {
    if (this.#timer) clearTimeout(this.#timer);
    this.#timer = null;
  }
}

function same(a: ProgressState | null, b: ProgressState | null): boolean {
  return !!a && !!b && a.chapterId === b.chapterId && a.page === b.page && a.read === b.read;
}
