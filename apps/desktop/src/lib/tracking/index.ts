import { isTauri } from '$lib/platform';
import type { TrackingApi } from './api';
import { mockTrackingApi } from './mock';
import { tauriTrackingApi } from './tauri';

/** Trackers and Discover: the core over IPC inside Tauri, the in-memory mock in the browser. */
export const trackingApi: TrackingApi = isTauri ? tauriTrackingApi : mockTrackingApi;

export type { TrackingApi } from './api';
export type * from './types';
