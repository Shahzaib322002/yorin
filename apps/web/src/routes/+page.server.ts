import { getReleases } from '$lib/server/github.ts';
import { versionLabel } from '$lib/releases.ts';

export async function load() {
  const { ios, android, desktopLatest } = await getReleases();
  return {
    iosVersion: ios[0] ? versionLabel(ios[0]) : null,
    androidVersion: android[0] ? versionLabel(android[0]) : null,
    desktopVersion: desktopLatest?.version ?? null,
    version: (ios[0] ?? android[0])?.version ?? null,
  };
}
