import { isTauri } from '$lib/platform';
import type { MangaApi } from './api';
import { mockApi } from './mock';
import { tauriApi } from './tauri';

/** The manga API for the screens: the core over IPC inside Tauri, the in-memory mock in the browser. */
export const api: MangaApi = isTauri ? tauriApi : mockApi;

export type { MangaApi } from './api';
export type * from './types';
export { challengeOf, errorText, isApiError } from './errors';
