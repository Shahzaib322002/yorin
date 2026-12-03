import { MockReaderSource } from './mock';
import type { ReaderDataSource } from './types';

/**
 * The reader's data source. The browser build (and `?mock` on any build) uses the mock; the Tauri side calls
 * `setReaderSource()` once at startup with its IPC-backed implementation. `readerSource` is a live binding:
 * importers see the replacement.
 */
export let readerSource: ReaderDataSource = new MockReaderSource();

export function setReaderSource(source: ReaderDataSource) {
  readerSource = source;
}

export function getReaderSource(): ReaderDataSource {
  return readerSource;
}
