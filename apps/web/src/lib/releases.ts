import { assetPatterns, type MobilePlatform, type Platform } from './site.ts';

/** The fields we read from the GitHub Releases API. */
export type GhRelease = {
  tag_name: string;
  name: string | null;
  body: string | null;
  draft: boolean;
  prerelease: boolean;
  published_at: string | null;
  html_url: string;
  assets: GhAsset[];
};

export type GhAsset = { name: string; size: number; browser_download_url: string };

export type ReleaseAsset = { name: string; size: number; url: string };

export type Release = {
  platform: Platform;
  version: string;
  build: number | null;
  /** The part of the release name after the version, e.g. "Movies & TV". */
  title: string | null;
  date: string | null;
  url: string;
  notes: string;
  /** The main download: the IPA, the arm64 APK, or the first desktop installer found. */
  asset: ReleaseAsset;
  /** Android only: the 32-bit `armeabi-v7a` APK most Android TVs need (releases from 0.22.3 on carry it). */
  tvAsset?: ReleaseAsset | null;
};

const toAsset = (a: GhAsset): ReleaseAsset => ({ name: a.name, size: a.size, url: a.browser_download_url });

const byDateDesc = (a: { date: string | null }, b: { date: string | null }) =>
  (b.date ?? '').localeCompare(a.date ?? '');

/** `v0.21.3-52` (mobile) or `v0.21.3` (desktop) → version and build, the same rule as the in-app updaters. */
export function parseTag(tag: string): { version: string; build: number | null } | null {
  const m = /^v?(\d+(?:\.\d+){1,3})(?:-(\d+))?$/.exec(tag.trim());
  if (!m) return null;
  return { version: m[1]!, build: m[2] ? Number(m[2]) : null };
}

/** "Yorin 0.21.3 (54) - Movies & TV" → "Movies & TV"; a bare "Yorin 0.21.3 (54)" → null. */
export function releaseTitle(name: string | null): string | null {
  if (!name) return null;
  const m = /^\s*(?:yorin|shiori)\s+v?[\d.]+(?:\s*\(\d+\))?\s*(?:[-–—:·]\s*(.+))?$/i.exec(name);
  if (!m) return name.trim() || null;
  return m[1]?.trim() || null;
}

/**
 * Lines that must not reach the public site: anything about the private social (Friends) builds, and the
 * per-file instructions that name those builds' assets.
 */
const PRIVATE_LINE =
  /friends|league|arena|yorin cards|\bcards?\b|social|which file|tachiyomi[-\w]*\.ipa|\.ipa\b|\.apk\b/i;

/** A heading that only repeats the release name, e.g. `# Yorin 0.22.5 (65)`; the page shows the version already. */
const NAME_HEADING = /^#{1,6}\s*(?:yorin|shiori)\s+v?\d[\d.]*(?:\s*\(\d+\))?\s*$/i;

/** Release notes with private lines and a leading name-only heading removed, and blank runs collapsed. */
export function cleanNotes(body: string | null): string {
  if (!body) return '';
  const kept = body
    .replace(/\r\n?/g, '\n')
    .split('\n')
    .filter((line) => !PRIVATE_LINE.test(line));
  const first = kept.findIndex((line) => line.trim() !== '');
  if (first >= 0 && NAME_HEADING.test(kept[first]!.trim())) kept.splice(first, 1);
  return kept
    .join('\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

/**
 * Drops a Markdown section: its heading and everything up to the next heading of the same or a higher level.
 * Desktop notes end with an "Install" section that the download page already covers.
 */
export function dropSection(notes: string, heading: RegExp): string {
  const out: string[] = [];
  let skipLevel = 0;
  for (const line of notes.split('\n')) {
    const h = /^(#{1,6})\s+(.*)$/.exec(line);
    if (h) {
      const level = h[1]!.length;
      if (skipLevel && level <= skipLevel) skipLevel = 0;
      if (!skipLevel && heading.test(h[2]!.trim())) {
        skipLevel = level;
        continue;
      }
    }
    if (!skipLevel) out.push(line);
  }
  return out
    .join('\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

/** Published, non-pre-release mobile releases that carry the plain asset, newest first. */
export function normalizeReleases(platform: MobilePlatform, raw: GhRelease[]): Release[] {
  const pattern = assetPatterns[platform];
  return raw
    .filter((r) => !r.draft && !r.prerelease)
    .flatMap((r): Release[] => {
      const tag = parseTag(r.tag_name);
      if (!tag) return [];
      const a = r.assets.find((x) => pattern.test(x.name));
      // A release without the plain asset (older social-only builds) is not a public release.
      if (!a || PRIVATE_LINE.test(r.name ?? '')) return [];
      const release: Release = {
        platform,
        version: tag.version,
        build: tag.build,
        title: releaseTitle(r.name),
        date: r.published_at,
        url: r.html_url,
        notes: cleanNotes(r.body),
        asset: toAsset(a),
      };
      if (platform === 'android') {
        const tv = r.assets.find((x) => assetPatterns.androidTv.test(x.name));
        release.tvAsset = tv ? toAsset(tv) : null;
      }
      return [release];
    })
    .sort(byDateDesc);
}

/** One desktop download: the file's URL and size. */
export type DesktopAsset = { url: string; size: number };

/** The installers of one desktop release. */
export type DesktopRelease = {
  version: string;
  date: string | null;
  url: string;
  macArm: DesktopAsset | null;
  macIntel: DesktopAsset | null;
  windows: DesktopAsset | null;
  windowsMsi: DesktopAsset | null;
  appImage: DesktopAsset | null;
  deb: DesktopAsset | null;
  rpm: DesktopAsset | null;
};

/** Installer names as desktop-release.yml writes them, e.g. `Yorin_0.1.8_macos_arm64.dmg`. */
const desktopPatterns = {
  macArm: /_macos_arm64\.dmg$/,
  macIntel: /_macos_x64\.dmg$/,
  windows: /_windows_x64-setup\.exe$/,
  windowsMsi: /_windows_x64\.msi$/,
  appImage: /_linux_x64\.AppImage$/,
  deb: /_linux_x64\.deb$/,
  rpm: /_linux_x64\.rpm$/,
} as const;

/** Picks the installers out of a release; updater archives, signatures and `latest.json` are ignored. */
export function pickDesktopAssets(
  raw: Pick<GhRelease, 'tag_name' | 'published_at' | 'html_url' | 'assets'>,
): DesktopRelease {
  const find = (re: RegExp): DesktopAsset | null => {
    const a = raw.assets.find((x) => re.test(x.name));
    return a ? { url: a.browser_download_url, size: a.size } : null;
  };
  return {
    version: raw.tag_name.replace(/^v/, ''),
    date: raw.published_at,
    url: raw.html_url,
    macArm: find(desktopPatterns.macArm),
    macIntel: find(desktopPatterns.macIntel),
    windows: find(desktopPatterns.windows),
    windowsMsi: find(desktopPatterns.windowsMsi),
    appImage: find(desktopPatterns.appImage),
    deb: find(desktopPatterns.deb),
    rpm: find(desktopPatterns.rpm),
  };
}

/** True when a desktop release carries a Linux package (the Linux job does not run for every release). */
export function hasLinux(d: DesktopRelease | null): boolean {
  return Boolean(d && (d.appImage || d.deb || d.rpm));
}

/** Published, non-pre-release desktop releases with at least one installer, as timeline entries, newest first. */
export function normalizeDesktopReleases(raw: GhRelease[]): Release[] {
  return raw
    .filter((r) => !r.draft && !r.prerelease)
    .flatMap((r): Release[] => {
      const tag = parseTag(r.tag_name);
      if (!tag || PRIVATE_LINE.test(r.name ?? '')) return [];
      const main = Object.values(desktopPatterns)
        .map((re) => r.assets.find((x) => re.test(x.name)))
        .find((x) => x !== undefined);
      if (!main) return [];
      return [
        {
          platform: 'desktop',
          version: tag.version,
          build: tag.build,
          title: releaseTitle(r.name),
          date: r.published_at,
          url: r.html_url,
          notes: dropSection(cleanNotes(r.body), /^install/i),
          asset: toAsset(main),
        },
      ];
    })
    .sort(byDateDesc);
}

/** The newest published desktop release that has installers, or null. */
export function latestDesktop(raw: GhRelease[]): DesktopRelease | null {
  const newest = raw
    .filter((r) => !r.draft && !r.prerelease && parseTag(r.tag_name))
    .map(pickDesktopAssets)
    .filter((d) => d.macArm || d.macIntel || d.windows || d.windowsMsi || hasLinux(d))
    .sort(byDateDesc)[0];
  return newest ?? null;
}

/** Every platform's releases in one timeline, newest first. */
export function mergeTimeline(...lists: Release[][]): Release[] {
  return lists.flat().sort(byDateDesc);
}

/** How many entries each platform has, for the changelog filter. */
export function countByPlatform(list: Pick<Release, 'platform'>[]): Record<Platform | 'all', number> {
  const counts = { all: list.length, ios: 0, android: 0, desktop: 0 };
  for (const r of list) counts[r.platform]++;
  return counts;
}

export function formatSize(bytes: number): string {
  return `${Math.round(bytes / 1_000_000)} MB`;
}

export function formatDate(iso: string | null): string {
  if (!iso) return '';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '';
  return d.toLocaleDateString('en', { year: 'numeric', month: 'short', day: 'numeric', timeZone: 'UTC' });
}

export function versionLabel(r: Pick<Release, 'version' | 'build'>): string {
  return r.build == null ? r.version : `${r.version} (${r.build})`;
}
