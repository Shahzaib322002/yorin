import { isTauri } from '$lib/platform';
import type { MediaApi } from './api';
import { mockMediaApi } from './mock';
import { tauriMediaApi } from './tauri';

/** The media API for the screens: the core over IPC inside Tauri, the in-memory mock in the browser. */
export const mediaApi: MediaApi = isTauri ? tauriMediaApi : mockMediaApi;

export type { MediaApi, MediaMode } from './api';
export type * from './types';
