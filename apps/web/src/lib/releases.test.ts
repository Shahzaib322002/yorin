import { describe, expect, it } from 'vitest';
import { renderMarkdown } from './markdown.ts';
import {
  cleanNotes,
  countByPlatform,
  dropSection,
  formatSize,
  hasLinux,
  latestDesktop,
  mergeTimeline,
  normalizeDesktopReleases,
  normalizeReleases,
  pickDesktopAssets,
  parseTag,
  releaseTitle,
  type GhRelease,
} from './releases.ts';

const rel = (over: Partial<GhRelease>): GhRelease => ({
  tag_name: 'v0.21.3-54',
  name: 'Yorin 0.21.3 (54) - Movies & TV',
  body: '',
  draft: false,
  prerelease: false,
  published_at: '2026-11-29T20:47:22Z',
  html_url: 'https://example.invalid/r',
  assets: [
    { name: 'Yorin-arm64.apk', size: 43_941_734, browser_download_url: 'https://example.invalid/plain' },
    { name: 'Yorin-Friends-arm64.apk', size: 43_942_535, browser_download_url: 'https://example.invalid/f' },
  ],
  ...over,
});

describe('tags and titles', () => {
  it('parses mobile and desktop tags', () => {
    expect(parseTag('v0.21.3-52')).toEqual({ version: '0.21.3', build: 52 });
    expect(parseTag('v1.0.0')).toEqual({ version: '1.0.0', build: null });
    expect(parseTag('nightly')).toBeNull();
  });
  it('keeps only the subtitle of a release name', () => {
    expect(releaseTitle('Yorin 0.21.3 (54) - Movies & TV')).toBe('Movies & TV');
    expect(releaseTitle('Shiori 0.21.3 (51)')).toBeNull();
    expect(releaseTitle('Something else')).toBe('Something else');
  });
});

describe('normalizeReleases', () => {
  it('links only the plain asset and skips drafts and pre-releases', () => {
    const out = normalizeReleases('android', [
      rel({}),
      rel({ tag_name: 'v0.21.4-55', draft: true }),
      rel({ tag_name: 'v0.21.4-56', prerelease: true }),
    ]);
    expect(out).toHaveLength(1);
    expect(out[0]!.asset?.name).toBe('Yorin-arm64.apk');
    expect(out[0]!.asset?.url).toBe('https://example.invalid/plain');
    expect(out[0]!.title).toBe('Movies & TV');
  });
  it('drops releases without the plain asset or named for the social build', () => {
    const out = normalizeReleases('ios', [
      rel({ assets: [{ name: 'Yorin-Friends.ipa', size: 1, browser_download_url: 'x' }] }),
      rel({
        name: 'Shiori Friends 0.21.3 (44)',
        assets: [{ name: 'Yorin.ipa', size: 1, browser_download_url: 'x' }],
      }),
    ]);
    expect(out).toEqual([]);
  });
  it('merges platforms newest first', () => {
    const ipa = [{ name: 'Yorin.ipa', size: 1, browser_download_url: 'x' }];
    const a = normalizeReleases('ios', [rel({ published_at: '2026-11-01T00:00:00Z', assets: ipa })]);
    const b = normalizeReleases('android', [rel({ published_at: '2026-11-02T00:00:00Z' })]);
    const c = normalizeDesktopReleases([desk({ published_at: '2026-11-03T00:00:00Z' })]);
    const timeline = mergeTimeline(a, b, c);
    expect(timeline.map((r) => r.platform)).toEqual(['desktop', 'android', 'ios']);
    expect(countByPlatform(timeline)).toEqual({ all: 3, ios: 1, android: 1, desktop: 1 });
  });
  it('accepts the old Shiori APK names and picks the TV APK, never the Friends ones', () => {
    const asset = (name: string) => ({
      name,
      size: 1,
      browser_download_url: `https://example.invalid/${name}`,
    });
    const old = normalizeReleases('android', [
      rel({
        assets: [
          asset('Shiori-Friends-arm64.apk'),
          asset('Shiori-Friends-armeabi-v7a.apk'),
          asset('Shiori-arm64.apk'),
          asset('Shiori-armeabi-v7a.apk'),
        ],
      }),
    ]);
    expect(old[0]!.asset.name).toBe('Shiori-arm64.apk');
    expect(old[0]!.tvAsset?.name).toBe('Shiori-armeabi-v7a.apk');
    const next = normalizeReleases('android', [
      rel({
        assets: [
          asset('Yorin-Friends-armeabi-v7a.apk'),
          asset('Yorin-armeabi-v7a.apk'),
          asset('Yorin-arm64.apk'),
        ],
      }),
    ]);
    expect(next[0]!.asset.name).toBe('Yorin-arm64.apk');
    expect(next[0]!.tvAsset?.name).toBe('Yorin-armeabi-v7a.apk');
    const armOnly = normalizeReleases('android', [rel({})]);
    expect(armOnly[0]!.tvAsset).toBeNull();
    expect(normalizeReleases('android', [rel({ assets: [asset('Yorin-Friends-arm64.apk')] })])).toEqual([]);
  });
  it('ignores the bundle-ID copy of the IPA and accepts the old Shiori.ipa', () => {
    const out = normalizeReleases('ios', [
      rel({
        assets: [
          { name: 'app.yorin.ios.ipa', size: 2, browser_download_url: 'copy' },
          { name: 'Yorin.ipa', size: 1, browser_download_url: 'plain' },
        ],
      }),
      rel({
        tag_name: 'v0.21.3-51',
        published_at: '2026-11-29T17:24:54Z',
        assets: [
          { name: 'Shiori-Friends.ipa', size: 1, browser_download_url: 'f' },
          { name: 'Tachiyomi-Friends.ipa', size: 1, browser_download_url: 't' },
          { name: 'Shiori.ipa', size: 1, browser_download_url: 'old' },
        ],
      }),
    ]);
    expect(out.map((r) => r.asset.url)).toEqual(['plain', 'old']);
  });
});

const desk = (over: Partial<GhRelease>): GhRelease => ({
  tag_name: 'v0.1.8',
  name: 'Yorin 0.1.8',
  body: 'Yorin 0.1.8 for macOS and Windows.\n\n## What’s new\n\n- **Sign in with your phone:** a QR code.\n- **Friends:** add friends by code.\n\n## Install\n\n- **macOS** 12 or later: open the .dmg.\n',
  draft: false,
  prerelease: false,
  published_at: '2026-12-02T16:55:29Z',
  html_url: 'https://example.invalid/d',
  assets: [
    { name: 'latest.json', size: 1, browser_download_url: 'j' },
    { name: 'Yorin_0.1.8_macos_arm64.app.tar.gz', size: 1, browser_download_url: 'tgz' },
    { name: 'Yorin_0.1.8_macos_arm64.dmg', size: 30_000_000, browser_download_url: 'dmg-arm' },
    { name: 'Yorin_0.1.8_macos_x64.dmg', size: 31_000_000, browser_download_url: 'dmg-x64' },
    { name: 'Yorin_0.1.8_windows_x64-setup.exe', size: 20_000_000, browser_download_url: 'exe' },
    { name: 'Yorin_0.1.8_windows_x64-setup.exe.sig', size: 1, browser_download_url: 'sig' },
  ],
  ...over,
});

describe('desktop releases', () => {
  it('becomes timeline entries without the Install section or private lines', () => {
    const out = normalizeDesktopReleases([
      desk({}),
      desk({ tag_name: 'v0.1.9', draft: true }),
      desk({ tag_name: 'v0.2.0', prerelease: true }),
      desk({ tag_name: 'v0.1.0', assets: [{ name: 'latest.json', size: 1, browser_download_url: 'j' }] }),
    ]);
    expect(out).toHaveLength(1);
    const r = out[0]!;
    expect(r.platform).toBe('desktop');
    expect(r.version).toBe('0.1.8');
    expect(r.build).toBeNull();
    expect(r.title).toBeNull();
    expect(r.asset.url).toBe('dmg-arm');
    expect(r.notes).toContain('Sign in with your phone');
    expect(r.notes).not.toMatch(/install|\.dmg|friends/i);
  });
  it('picks the installers of the newest release and knows when Linux is missing', () => {
    const linux = [
      { name: 'Yorin_0.1.2_linux_x64.AppImage', size: 1, browser_download_url: 'appimage' },
      { name: 'Yorin_0.1.2_linux_x64.deb', size: 1, browser_download_url: 'deb' },
    ];
    const latest = latestDesktop([
      desk({ tag_name: 'v0.1.2', published_at: '2026-12-02T10:05:15Z', assets: linux }),
      desk({}),
    ])!;
    expect(latest.version).toBe('0.1.8');
    expect(latest.macArm?.url).toBe('dmg-arm');
    expect(latest.windows?.url).toBe('exe');
    expect(hasLinux(latest)).toBe(false);
    const withLinux = pickDesktopAssets(desk({ assets: linux }));
    expect(withLinux.appImage?.url).toBe('appimage');
    expect(hasLinux(withLinux)).toBe(true);
    expect(latestDesktop([])).toBeNull();
  });
  it('drops a section up to the next heading of the same level', () => {
    expect(dropSection('# A\n\n## Install\n\nx\n\n### Sub\n\ny\n\n## Next\n\nz', /^install/i)).toBe(
      '# A\n\n## Next\n\nz',
    );
  });
});

describe('cleanNotes', () => {
  it('drops a leading heading that only repeats the release name', () => {
    expect(cleanNotes('# Yorin 0.22.5 (65)\n\n- Fix.')).toBe('- Fix.');
    expect(cleanNotes('# Yorin 0.22.5 (65) - Recents\n\n- Fix.')).toBe(
      '# Yorin 0.22.5 (65) - Recents\n\n- Fix.',
    );
  });
  it('drops every line about the social builds', () => {
    const body = [
      '# Shiori is now Yorin',
      '',
      '- New icon.',
      '- Friends builds: "Yorin Friends", with the Arena, League and Yorin Cards unchanged.',
      '',
      'Which file: `Shiori-Friends.ipa` (Yorin Friends), `Shiori.ipa` (Yorin without social features).',
    ].join('\n');
    const out = cleanNotes(body);
    expect(out).toBe('# Shiori is now Yorin\n\n- New icon.');
    expect(out).not.toMatch(/friend|league|arena/i);
  });
});

describe('renderMarkdown', () => {
  it('renders the subset and escapes HTML', () => {
    const html = renderMarkdown(
      '## Hi\n\n- **Bold** and `code`\n- <script>x</script>\n\nSee [docs](https://a.b/c).',
    );
    expect(html).toContain('<h4>Hi</h4>');
    expect(html).toContain('<li><strong>Bold</strong> and <code>code</code></li>');
    expect(html).toContain('&lt;script&gt;');
    expect(html).toContain('<a href="https://a.b/c" rel="noopener noreferrer">docs</a>');
  });
  it('ignores non-http links', () => {
    expect(renderMarkdown('[x](javascript:alert(1))')).not.toContain('<a');
  });
});

it('formats sizes', () => {
  expect(formatSize(16_747_456)).toBe('17 MB');
});
