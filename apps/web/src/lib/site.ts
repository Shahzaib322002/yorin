/** Site-wide constants: names, URLs and download targets. Only the plain (non-social) builds are linked. */

export const site = {
  name: 'Yorin',
  kana: '夜輪',
  pronunciation: 'YOH-rin',
  tagline: 'Your nights, in one ring.',
  description:
    'Yorin is one calm app for manga, anime, movies and TV, with tracking and recommendations. Free on iPhone, Android phones and TVs, Mac, Windows and Linux.',
  origin: 'https://yorin.app',
  handle: 'Yorin contributors',
} as const;

const gh = 'https://github.com/yorinapp';

export const repos = {
  ios: { owner: 'yorinapp', repo: 'yorin-ios', asset: 'Yorin.ipa' },
  android: { owner: 'yorinapp', repo: 'yorin-android' },
} as const;

/**
 * The plain build's assets, matched by name. Older releases call them `Shiori.ipa` and `Shiori-*.apk` (Android up
 * to 0.22.5 (65)), newer ones `Yorin.ipa` and `Yorin-*.apk`; both are accepted. The social build's `*-Friends*`
 * files and the bundle-ID copies of the IPA never match.
 */
export const assetPatterns = {
  ios: /^(?:Yorin|Shiori)\.ipa$/,
  android: /^(?:Yorin|Shiori)-arm64\.apk$/,
  androidTv: /^(?:Yorin|Shiori)-armeabi-v7a\.apk$/,
} as const;

export type MobilePlatform = keyof typeof repos;
/** Every platform with releases: the two mobile apps and the desktop app. */
export type Platform = MobilePlatform | 'desktop';

export const platformLabels: Record<Platform, string> = {
  ios: 'iOS',
  android: 'Android',
  desktop: 'Desktop',
};

/** Public desktop releases (desktop-release.yml); asset names carry the version, so they are read at build time. */
export const desktopRepo = { owner: 'yorinapp', repo: 'yorin-desktop' } as const;

export const links = {
  iosReleases: `${gh}/yorin-ios/releases`,
  iosLatest: `${gh}/yorin-ios/releases/latest`,
  /** GitHub serves the newest release's asset at this stable URL. */
  iosIpa: `${gh}/yorin-ios/releases/latest/download/${repos.ios.asset}`,
  iosSource: 'https://raw.githubusercontent.com/yorinapp/yorin-ios/main/sidestore/yorin.json',
  androidReleases: `${gh}/yorin-android/releases`,
  androidLatest: `${gh}/yorin-android/releases/latest`,
  desktopReleases: `${gh}/yorin-desktop/releases`,
  desktopLatest: `${gh}/yorin-desktop/releases/latest`,
  discord: 'https://discord.gg/T8rUAeHfu2',
  /** Community-maintained list of repository URLs (kept outside this project on purpose). */
  sourcesHub: 'https://github.com/harold0011/ext-index#repository-urls',
  github: 'https://github.com/yorinapp',
  /** The monorepo: every app, the backend and the docs. The open-source home. */
  source: `${gh}/yorin`,
  issues: `${gh}/yorin/issues`,
  license: `${gh}/yorin/blob/main/LICENSE`,
  sideStore: 'https://sidestore.io',
  sideStoreDocs: 'https://docs.sidestore.io',
  obtainium: 'https://obtainium.imranr.dev',
} as const;

/** SideStore deep links: the same `install` link the in-app updater uses, and `source` to add the repo. */
export const sideStoreInstall = `sidestore://install?url=${encodeURIComponent(links.iosIpa)}`;
export const sideStoreAddSource = `sidestore://source?url=${encodeURIComponent(links.iosSource)}`;
/**
 * Obtainium tracks the repo; the asset filter keeps it on the plain APK. It accepts the old `Shiori-` names too, so
 * it works before and after the rename.
 */
export const obtainiumAdd = `obtainium://add/${gh}/yorin-android`;
export const obtainiumFilter = '^(Yorin|Shiori)-arm64\\.apk$';
export const obtainiumFilterTv = '^(Yorin|Shiori)-armeabi-v7a\\.apk$';

export const nav = [
  { href: '/#modes', label: 'Features' },
  { href: '/download', label: 'Download' },
  { href: '/changelog', label: 'Changelog' },
  { href: '/#faq', label: 'FAQ' },
] as const;
