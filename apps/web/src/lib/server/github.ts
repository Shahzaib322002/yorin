import {
  latestDesktop,
  mergeTimeline,
  normalizeDesktopReleases,
  normalizeReleases,
  type DesktopRelease,
  type GhRelease,
  type Release,
} from '$lib/releases.ts';
import { desktopRepo, repos } from '$lib/site.ts';

export type { DesktopAsset, DesktopRelease } from '$lib/releases.ts';

/**
 * Release data, fetched from the GitHub Releases API once per build (every page is prerendered, so this never
 * runs in a visitor's browser). Any failure (offline, rate limit, renamed repo) yields an empty list and the
 * pages fall back to plain "latest release" links. `GITHUB_TOKEN`, when set in the build environment, only
 * raises the rate limit; it is never sent to the client.
 */

export type ReleaseData = {
  ios: Release[];
  android: Release[];
  desktop: Release[];
  /** The newest desktop release's installers, for the download page. */
  desktopLatest: DesktopRelease | null;
  /** iOS, Android and desktop releases together, newest first. */
  timeline: Release[];
  fetchedAt: string | null;
};

const EMPTY: ReleaseData = {
  ios: [],
  android: [],
  desktop: [],
  desktopLatest: null,
  timeline: [],
  fetchedAt: null,
};

async function fetchRaw({ owner, repo }: { owner: string; repo: string }): Promise<GhRelease[]> {
  const headers: Record<string, string> = {
    Accept: 'application/vnd.github+json',
    'User-Agent': 'yorin-website-build',
    'X-GitHub-Api-Version': '2022-11-28',
  };
  const token = process.env.GITHUB_TOKEN;
  if (token) headers.Authorization = `Bearer ${token}`;
  try {
    const res = await fetch(`https://api.github.com/repos/${owner}/${repo}/releases?per_page=20`, {
      headers,
      signal: AbortSignal.timeout(10_000),
    });
    if (!res.ok) {
      console.warn(`[releases] ${repo}: HTTP ${res.status}; using fallback links`);
      return [];
    }
    const json = (await res.json()) as unknown;
    return Array.isArray(json) ? (json as GhRelease[]) : [];
  } catch (e) {
    console.warn(`[releases] ${repo}: ${(e as Error).message}; using fallback links`);
    return [];
  }
}

let cached: Promise<ReleaseData> | undefined;

export function getReleases(): Promise<ReleaseData> {
  if (process.env.YORIN_OFFLINE === '1') return Promise.resolve(EMPTY);
  cached ??= Promise.all([fetchRaw(repos.ios), fetchRaw(repos.android), fetchRaw(desktopRepo)]).then(
    ([rawIos, rawAndroid, rawDesktop]) => {
      const ios = normalizeReleases('ios', rawIos);
      const android = normalizeReleases('android', rawAndroid);
      const desktop = normalizeDesktopReleases(rawDesktop);
      return {
        ios,
        android,
        desktop,
        desktopLatest: latestDesktop(rawDesktop),
        timeline: mergeTimeline(ios, android, desktop),
        fetchedAt: ios.length || android.length || desktop.length ? new Date().toISOString() : null,
      };
    },
  );
  return cached;
}
