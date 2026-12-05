import { api } from '$lib/api';
import { commands } from '$lib/ipc/bindings';
import { isTauri } from '$lib/platform';

/**
 * Suwayomi servers (`docs/SUWAYOMI.md`): Android extensions can't run on this computer, so they run on a Suwayomi
 * server the user hosts, and each source installed there is a manga source here like any other (`/sources/<id>`).
 * Added in Sources › Servers; the server page (`/suwayomi/<serverId>`) lists its sources and its extensions.
 */
export interface SuwayomiSource {
  /** The Yorin source id: the manga source page is `/sources/<id>`. */
  id: string;
  remoteId: string;
  name: string;
  lang: string;
  displayName: string;
  iconUrl: string | null;
  nsfw: boolean;
  supportsLatest: boolean;
}

export interface SuwayomiServer {
  serverId: string;
  name: string;
  url: string;
  /** Host and path, for the quiet line under the name. */
  host: string;
  userName: string;
  /** False when the keychain lost the password: add the server again. */
  signedIn: boolean;
  sources: SuwayomiSource[];
}

export interface SuwayomiAbout {
  name: string;
  version: string;
  buildType: string;
  /** The address as it will be stored. */
  url: string;
}

export interface SuwayomiExtension {
  pkgName: string;
  name: string;
  lang: string;
  versionName: string;
  iconUrl: string | null;
  installed: boolean;
  hasUpdate: boolean;
  obsolete: boolean;
  nsfw: boolean;
}

export type SuwayomiAction = 'install' | 'update' | 'uninstall';

export interface SuwayomiApi {
  list(): Promise<SuwayomiServer[]>;
  /** "Test connection": the server's name and version with these credentials; nothing is stored. */
  test(address: string, username: string, password: string): Promise<SuwayomiAbout>;
  /** Checks the server and adds it (the password goes to the system keychain). */
  add(name: string, address: string, username: string, password: string): Promise<SuwayomiServer>;
  /** Forgets the server and its password; its titles stay in the library. */
  remove(serverId: string): Promise<void>;
  /** Re-reads the server's sources. */
  refreshSources(serverId: string): Promise<SuwayomiServer>;
  /** The server's extensions; `refresh` re-reads its extension repositories first. */
  extensions(serverId: string, refresh: boolean): Promise<SuwayomiExtension[]>;
  /** Installs, updates or removes an extension on the server, then re-reads its sources. */
  extensionAction(serverId: string, pkgName: string, action: SuwayomiAction): Promise<SuwayomiServer>;
}

/** The setup guide on the website. */
export const SUWAYOMI_GUIDE = 'https://yorin.app/guides/suwayomi';

/** The one sentence above the fields and on the Sources hub. */
export const SUWAYOMI_WHY =
  "Android extensions can't run on this computer directly, so they run on a Suwayomi server you host.";

/** Opens a link in the system browser. */
export const openLink = (url: string) => api.openExternal(url).catch(() => undefined);

const cast = <T>(p: Promise<unknown>) => p as Promise<T>;

const tauriSuwayomiApi: SuwayomiApi = {
  list: () => cast(commands.suwayomiServers()),
  test: (address, username, password) => cast(commands.suwayomiTest(address, username, password)),
  add: (name, address, username, password) => cast(commands.suwayomiAdd(name, address, username, password)),
  remove: async (serverId) => void (await commands.suwayomiRemove(serverId)),
  refreshSources: (serverId) => cast(commands.suwayomiRefreshSources(serverId)),
  extensions: (serverId, refresh) => cast(commands.suwayomiExtensions(serverId, refresh)),
  extensionAction: (serverId, pkgName, action) =>
    cast(commands.suwayomiExtensionAction(serverId, pkgName, action)),
};

/** The browser stand-in: one sample server with two sources and three extensions (synthetic data). */
export function createMockSuwayomiApi(): SuwayomiApi {
  const source = (id: string, name: string, lang: string, nsfw = false): SuwayomiSource => ({
    id,
    remoteId: `70000000000000000${id.slice(-2)}`,
    name,
    lang,
    displayName: `${name} (${lang.toUpperCase()})`,
    iconUrl: null,
    nsfw,
    supportsLatest: true,
  });
  let exts: SuwayomiExtension[] = [
    {
      pkgName: 'eu.kanade.tachiyomi.extension.fr.archivescans',
      name: 'Archive Scans',
      lang: 'fr',
      versionName: '1.4.2',
      iconUrl: null,
      installed: true,
      hasUpdate: true,
      obsolete: false,
      nsfw: true,
    },
    {
      pkgName: 'eu.kanade.tachiyomi.extension.all.newsource',
      name: 'New Source',
      lang: 'all',
      versionName: '1.4.1',
      iconUrl: null,
      installed: false,
      hasUpdate: false,
      obsolete: false,
      nsfw: false,
    },
    {
      pkgName: 'eu.kanade.tachiyomi.extension.en.samplecomics',
      name: 'Sample Comics',
      lang: 'en',
      versionName: '1.4.10',
      iconUrl: null,
      installed: true,
      hasUpdate: false,
      obsolete: false,
      nsfw: false,
    },
  ];
  const sourcesOf = (): SuwayomiSource[] =>
    exts
      .filter((e) => e.installed)
      .map((e, i) => source(`14424985005419545${10 + i}`, e.name, e.lang === 'all' ? 'en' : e.lang, e.nsfw));
  let servers: SuwayomiServer[] = [
    {
      serverId: '1205204917553230240',
      name: 'Home server',
      url: 'http://192.168.1.20:4567',
      host: '192.168.1.20:4567',
      userName: 'sample-user',
      signedIn: true,
      sources: sourcesOf(),
    },
  ];
  const find = (id: string) => {
    const s = servers.find((x) => x.serverId === id);
    if (!s) throw { kind: 'notFound', message: 'This server was removed' };
    return s;
  };
  const check = (address: string, username: string, password: string) => {
    const host =
      address
        .trim()
        .replace(/^\w+:\/\//, '')
        .split('/')[0] ?? '';
    if (!host) throw { kind: 'source', message: "That doesn't look like a server address" };
    if (username && !password) throw { kind: 'source', message: 'Wrong username or password' };
    return host;
  };
  return {
    list: async () => servers.map((s) => ({ ...s, sources: [...s.sources] })),
    test: async (address, username, password) => {
      const host = check(address, username, password);
      return { name: 'Suwayomi-Server', version: 'v2.4.2373', buildType: 'Stable', url: `http://${host}` };
    },
    add: async (name, address, username, password) => {
      const host = check(address, username, password);
      const server: SuwayomiServer = {
        serverId: String(3000 + servers.length),
        name: name.trim() || host.split(':')[0] || host,
        url: `http://${host}`,
        host,
        userName: username,
        signedIn: true,
        sources: sourcesOf(),
      };
      servers = [...servers, server];
      return server;
    },
    remove: async (serverId) => {
      servers = servers.filter((s) => s.serverId !== serverId);
    },
    refreshSources: async (serverId) => {
      const s = find(serverId);
      s.sources = sourcesOf();
      return { ...s };
    },
    extensions: async (serverId) => {
      find(serverId);
      return exts.map((e) => ({ ...e }));
    },
    extensionAction: async (serverId, pkgName, action) => {
      const s = find(serverId);
      exts = exts.map((e) =>
        e.pkgName !== pkgName
          ? e
          : action === 'uninstall'
            ? { ...e, installed: false, hasUpdate: false }
            : { ...e, installed: true, hasUpdate: false },
      );
      s.sources = sourcesOf();
      return { ...s };
    },
  };
}

export const suwayomiApi: SuwayomiApi = isTauri ? tauriSuwayomiApi : createMockSuwayomiApi();

/** The quiet line under a server's name: `Suwayomi · host · user`, or what's wrong. */
export const suwayomiLine = (s: SuwayomiServer) =>
  s.signedIn
    ? ['Suwayomi', s.host, s.userName, `${s.sources.length} ${s.sources.length === 1 ? 'source' : 'sources'}`]
        .filter(Boolean)
        .join(' · ')
    : 'Password missing: add it again';

export const suwayomiHref = (s: Pick<SuwayomiServer, 'serverId'>) => `/suwayomi/${s.serverId}`;
