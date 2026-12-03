// @ts-nocheck -- plain Node script run by CI, not part of the typed app.
// Release helper for .github/workflows/release-desktop.yml and the fallback desktop-release.yml
// (docs/RELEASING-DESKTOP.md). Talks to the GitHub REST API with GH_TOKEN (the release PAT) on RELEASE_REPO
// (yorinapp/yorin-desktop). Node 24, no deps.
//
//   node scripts/release.mjs prepare                 find or create the draft release for VERSION, print its id
//   node scripts/release.mjs publish                 publish draft RELEASE_ID as the latest release (installed apps update)
//   node scripts/release.mjs collect <target> <dir>  copy this job's bundles into <dir> with release names
//   node scripts/release.mjs upload <files…>         upload to RELEASE_ID (replacing assets of the same name)
//   node scripts/release.mjs latest-json             build latest.json from the release's .sig assets, upload it
//
// The updater reads https://github.com/<repo>/releases/latest/download/latest.json, so only a published, non-draft,
// non-prerelease release is ever seen by installed apps.
import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { basename, join } from 'node:path';

const API = 'https://api.github.com';
const env = (name) => {
  const v = process.env[name];
  if (!v) throw new Error(`${name} is not set`);
  return v;
};

async function gh(path, init = {}) {
  const url = path.startsWith('http') ? path : `${API}${path}`;
  const res = await fetch(url, {
    ...init,
    headers: {
      authorization: `Bearer ${env('GH_TOKEN')}`,
      'x-github-api-version': '2022-11-28',
      accept: 'application/vnd.github+json',
      'user-agent': 'yorin-desktop-release',
      ...init.headers,
    },
  });
  if (!res.ok) {
    throw new Error(`${init.method ?? 'GET'} ${url}: ${res.status} ${await res.text()}`);
  }
  return res;
}

const repo = () => env('RELEASE_REPO');
const tag = () => `v${env('VERSION')}`;

async function allReleases() {
  const out = [];
  for (let page = 1; ; page++) {
    const batch = await (await gh(`/repos/${repo()}/releases?per_page=100&page=${page}`)).json();
    out.push(...batch);
    if (batch.length < 100) return out;
  }
}

async function assets(id) {
  const out = [];
  for (let page = 1; ; page++) {
    const batch = await (await gh(`/repos/${repo()}/releases/${id}/assets?per_page=100&page=${page}`)).json();
    out.push(...batch);
    if (batch.length < 100) return out;
  }
}

async function prepare() {
  const existing = (await allReleases()).find((r) => r.tag_name === tag());
  if (existing && !existing.draft) {
    throw new Error(`${repo()} already has a published release ${tag()}; bump the version first`);
  }
  if (existing) {
    console.error(`reusing draft ${existing.html_url}`);
    console.log(existing.id);
    return;
  }
  const body = readFileSync(env('RELEASE_NOTES_FILE'), 'utf8');
  const created = await (
    await gh(`/repos/${repo()}/releases`, {
      method: 'POST',
      body: JSON.stringify({
        tag_name: tag(),
        name: `Yorin ${env('VERSION')}`,
        body,
        draft: true,
        prerelease: false,
      }),
    })
  ).json();
  console.error(`created draft ${created.html_url}`);
  console.log(created.id);
}

async function publish() {
  const id = env('RELEASE_ID');
  const res = await (
    await gh(`/repos/${repo()}/releases/${id}`, {
      method: 'PATCH',
      body: JSON.stringify({ draft: false, prerelease: false, make_latest: 'true' }),
    })
  ).json();
  console.error(`published ${res.html_url}`);
}

// Bundles → release names. `target/<triple>/release/bundle/<kind>/…`; names say the OS and the architecture.
function collect(triple, outDir) {
  const version = env('VERSION');
  const root = join('target', triple, 'release', 'bundle');
  const arch = triple.startsWith('aarch64') ? 'arm64' : 'x64';
  const rules = [
    ['dmg', /\.dmg$/, `Yorin_${version}_macos_${arch}.dmg`],
    ['macos', /\.app\.tar\.gz$/, `Yorin_${version}_macos_${arch}.app.tar.gz`],
    ['macos', /\.app\.tar\.gz\.sig$/, `Yorin_${version}_macos_${arch}.app.tar.gz.sig`],
    ['nsis', /-setup\.exe$/, `Yorin_${version}_windows_${arch}-setup.exe`],
    ['nsis', /-setup\.exe\.sig$/, `Yorin_${version}_windows_${arch}-setup.exe.sig`],
    ['msi', /\.msi$/, `Yorin_${version}_windows_${arch}.msi`],
    ['msi', /\.msi\.sig$/, `Yorin_${version}_windows_${arch}.msi.sig`],
    ['appimage', /\.AppImage$/, `Yorin_${version}_linux_${arch}.AppImage`],
    ['appimage', /\.AppImage\.sig$/, `Yorin_${version}_linux_${arch}.AppImage.sig`],
    ['deb', /\.deb$/, `Yorin_${version}_linux_${arch}.deb`],
    ['deb', /\.deb\.sig$/, `Yorin_${version}_linux_${arch}.deb.sig`],
    ['rpm', /\.rpm$/, `Yorin_${version}_linux_${arch}.rpm`],
    ['rpm', /\.rpm\.sig$/, `Yorin_${version}_linux_${arch}.rpm.sig`],
  ];
  mkdirSync(outDir, { recursive: true });
  let n = 0;
  for (const [kind, re, name] of rules) {
    const dir = join(root, kind);
    if (!existsSync(dir)) continue;
    const hits = readdirSync(dir).filter((f) => re.test(f) && statSync(join(dir, f)).isFile());
    if (hits.length > 1) throw new Error(`more than one ${re} in ${dir}: ${hits.join(', ')}`);
    if (hits.length === 1) {
      copyFileSync(join(dir, hits[0]), join(outDir, name));
      console.log(`${kind}/${hits[0]} -> ${name}`);
      n++;
    }
  }
  if (n === 0) throw new Error(`no bundles under ${root}`);
}

async function upload(files) {
  const id = env('RELEASE_ID');
  const have = await assets(id);
  for (const file of files) {
    const name = basename(file);
    const old = have.find((a) => a.name === name);
    if (old) await gh(`/repos/${repo()}/releases/assets/${old.id}`, { method: 'DELETE' });
    const data = readFileSync(file);
    await gh(
      `https://uploads.github.com/repos/${repo()}/releases/${id}/assets?name=${encodeURIComponent(name)}`,
      {
        method: 'POST',
        headers: { 'content-type': 'application/octet-stream', 'content-length': String(data.length) },
        body: data,
      },
    );
    console.log(`uploaded ${name} (${(data.length / 1048576).toFixed(1)} MB)`);
  }
}

// Tauri's updater looks for `{os}-{arch}-{bundle}` first, then `{os}-{arch}` (tauri-plugin-updater).
const PLATFORMS = [
  [/_macos_arm64\.app\.tar\.gz$/, ['darwin-aarch64', 'darwin-aarch64-app']],
  [/_macos_x64\.app\.tar\.gz$/, ['darwin-x86_64', 'darwin-x86_64-app']],
  [/_windows_x64-setup\.exe$/, ['windows-x86_64', 'windows-x86_64-nsis']],
  [/_windows_x64\.msi$/, ['windows-x86_64-msi']],
  [/_linux_x64\.AppImage$/, ['linux-x86_64', 'linux-x86_64-appimage']],
  [/_linux_x64\.deb$/, ['linux-x86_64-deb']],
  [/_linux_x64\.rpm$/, ['linux-x86_64-rpm']],
];
// Linux joins when its gated job ran (YORIN_LINUX=true from desktop-release.yml).
const REQUIRED = [
  'darwin-aarch64',
  'darwin-x86_64',
  'windows-x86_64',
  ...(process.env.YORIN_LINUX === 'true' ? ['linux-x86_64'] : []),
];

async function latestJson() {
  const id = env('RELEASE_ID');
  const release = await (await gh(`/repos/${repo()}/releases/${id}`)).json();
  const list = await assets(id);
  const platforms = {};
  for (const asset of list) {
    const rule = PLATFORMS.find(([re]) => re.test(asset.name));
    if (!rule) continue;
    const sig = list.find((a) => a.name === `${asset.name}.sig`);
    if (!sig) continue;
    const signature = (
      await (
        await gh(`/repos/${repo()}/releases/assets/${sig.id}`, {
          headers: { accept: 'application/octet-stream' },
        })
      ).text()
    ).trim();
    // The public download URL the published release will have (drafts' asset URLs need auth).
    const url = `https://github.com/${repo()}/releases/download/${release.tag_name}/${encodeURIComponent(asset.name)}`;
    for (const key of rule[1]) platforms[key] = { signature, url };
  }
  const missing = REQUIRED.filter((k) => !platforms[k]);
  if (missing.length) throw new Error(`no signed updater bundle for ${missing.join(', ')}`);
  const manifest = {
    version: env('VERSION'),
    notes: release.body ?? '',
    pub_date: new Date().toISOString(),
    platforms,
  };
  mkdirSync('release-out', { recursive: true });
  const file = join('release-out', 'latest.json');
  writeFileSync(file, JSON.stringify(manifest, null, 2) + '\n');
  console.log(Object.keys(platforms).sort().join('\n'));
  await upload([file]);
}

const [cmd, ...args] = process.argv.slice(2);
try {
  if (cmd === 'prepare') await prepare();
  else if (cmd === 'collect') collect(args[0], args[1]);
  else if (cmd === 'upload') await upload(args);
  else if (cmd === 'latest-json') await latestJson();
  else if (cmd === 'publish') await publish();
  else throw new Error(`unknown command ${cmd ?? ''}`);
} catch (e) {
  console.error(`::error::${e.message}`);
  process.exit(1);
}
