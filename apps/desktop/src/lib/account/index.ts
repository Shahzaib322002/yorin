import { isTauri } from '$lib/platform';
import type { AccountApi } from './api';
import { mockAccountApi } from './mock';
import { tauriAccountApi } from './tauri';

/** Yorin account (beta): the core over IPC inside Tauri, the in-memory mock in the browser. */
export const accountApi: AccountApi = isTauri ? tauriAccountApi : mockAccountApi;

export type { AccountApi } from './api';
export type * from './types';
