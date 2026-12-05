import { listen } from '@tauri-apps/api/event';
import { Channel } from '@tauri-apps/api/core';
import { commands, type StreamList as CoreStreamList } from '$lib/ipc/bindings';
import type { MediaApi } from './api';
import type { MediaSettingDef, MediaSourceSettings, StreamList } from './types';

/** f64 fields come out of specta as `number | null` (NaN); the core never sends NaN, so the shapes are the same. */
const cast = <T>(p: Promise<unknown>) => p as Promise<T>;
const done = async (p: Promise<unknown>) => void (await p);

function parse(json: string): unknown {
  try {
    return JSON.parse(json);
  } catch {
    return null;
  }
}

/**
 * The media API over the tauri-specta commands (`src-tauri/src/media/commands.rs`). The generated types are
 * structurally the ones in `types.ts`, except setting values, which cross as JSON text.
 */
export const tauriMediaApi: MediaApi = {
  repos: () => cast(commands.mediaRepos()),
  addRepo: (url) => cast(commands.mediaRepoAdd(url)),
  removeRepo: (url) => done(commands.mediaRepoRemove(url)),
  extensions: (refresh) => cast(commands.mediaExtensions(refresh)),
  installExtension: (repoUrl, id) => cast(commands.mediaExtensionInstall(repoUrl, id)),
  uninstallExtension: (sourceId) => done(commands.mediaExtensionUninstall(sourceId)),
  sourceSettings: async (sourceId): Promise<MediaSourceSettings> => {
    const s = await commands.mediaSourceSettings(sourceId);
    return {
      definitions: s.definitions.map((d): MediaSettingDef => ({
        key: d.key,
        label: d.label,
        type: d.type as MediaSettingDef['type'],
        default: parse(d.defaultJson),
        options: d.options,
      })),
      values: (parse(s.valuesJson) as Record<string, unknown>) ?? {},
    };
  },
  setSourceSetting: (sourceId, key, value) =>
    done(commands.mediaSourceSetSetting(sourceId, key, JSON.stringify(value ?? null))),

  sourceHome: (provider) => cast(commands.mediaSourceHome(provider)),
  catalogPage: (rowId, skip) => cast(commands.mediaCatalogPage(rowId, skip)),
  search: (provider, query, page) => cast(commands.mediaSearch(provider, query, page)),
  searchAll: (mode, query) => cast(commands.mediaSearchAll(mode, query)),

  addons: () => cast(commands.stremioAddons()),
  previewAddon: (link) => cast(commands.stremioPreview(link)),
  installAddon: (link) => cast(commands.stremioInstall(link)),
  removeAddon: (key) => done(commands.stremioRemove(key)),
  setAddonEnabled: (key, enabled) => done(commands.stremioSetEnabled(key, enabled)),
  reorderAddons: (keys) => done(commands.stremioReorder(keys)),

  pluginRepos: () => cast(commands.pluginRepos()),
  previewPluginRepo: (link) => cast(commands.pluginPreview(link)),
  addPluginRepo: (link) => cast(commands.pluginAdd(link)),
  updatePluginRepo: (url) => cast(commands.pluginUpdate(url)),
  removePluginRepo: (url) => done(commands.pluginRemove(url)),
  setPluginEnabled: (repoUrl, id, enabled) => done(commands.pluginSetEnabled(repoUrl, id, enabled)),

  open: (card) =>
    commands.mediaOpen({
      provider: card.provider,
      url: card.url,
      title: card.title,
      kind: card.kind,
      thumbnailUrl: card.thumbnailUrl,
    }),
  details: (id) => cast(commands.mediaDetails(id)),
  refresh: (id) => commands.mediaRefresh(id),
  episodes: (id) => cast(commands.mediaEpisodes(id)),
  similar: (id) => cast(commands.mediaSimilar(id)),
  setFavorite: (id, favorite, categoryIds) => done(commands.mediaSetFavorite(id, favorite, categoryIds)),
  setEpisodesSeen: (ids, seen) => done(commands.mediaSetSeen(ids, seen)),
  markPreviousSeen: (episodeId) => done(commands.mediaMarkPreviousSeen(episodeId)),

  library: (mode) => cast(commands.mediaLibrary(mode)),
  continueWatching: (mode, limit) => cast(commands.mediaContinue(mode, limit)),
  hideContinue: (mediaId) => done(commands.mediaHideContinue(mediaId)),
  unhideContinue: (mediaId) => done(commands.mediaUnhideContinue(mediaId)),
  categories: () => cast(commands.mediaCategories()),
  createCategory: (name, section) => cast(commands.mediaCategoryCreate(name, section ?? null)),
  setCategorySection: (id, section) => done(commands.mediaCategorySetSection(id, section)),
  renameCategory: (id, name) => done(commands.mediaCategoryRename(id, name)),
  deleteCategory: (id) => done(commands.mediaCategoryDelete(id)),
  reorderCategories: (ids) => done(commands.mediaCategoriesReorder(ids)),
  setCategories: (mediaIds, categoryIds) => done(commands.mediaSetCategories(mediaIds, categoryIds)),
  removeFromLibrary: (mediaIds) => done(commands.mediaLibraryRemove(mediaIds)),
  onLibraryChanged: (listener) => listen('media-changed', () => listener()),

  streams: (episodeId, category, audio) => cast(commands.mediaStreams(episodeId, category, audio ?? null)),
  streamsLive: (episodeId, category, audio, onList) => {
    const channel = new Channel<CoreStreamList>();
    channel.onmessage = (list) => onList(list as unknown as StreamList);
    return done(commands.mediaStreamsLive(episodeId, category, audio, channel));
  },
  play: (episodeId, streamId, category, online, audio) =>
    cast(commands.mediaPlay(episodeId, streamId, category, online ?? null, audio ?? null)),
  playIntro: (episodeId) => cast(commands.mediaPlayIntro(episodeId)),
  reportProgress: (report) => done(commands.mediaReportProgress(report)),
  moreSubtitles: (sessionId) => cast(commands.mediaMoreSubtitles(sessionId)),
  endSession: (sessionId) => done(commands.mediaEndSession(sessionId)),
  loadSubtitleFile: (sessionId, path) => cast(commands.mediaLoadSubtitleFile(sessionId, path)),
  subtitleCatSearch: (sessionId, query) => cast(commands.mediaSubtitlecatSearch(sessionId, query)),
  subtitleCatFiles: (url) => cast(commands.mediaSubtitlecatFiles(url)),
  subtitleCatLoad: (sessionId, f) => cast(commands.mediaSubtitlecatLoad(sessionId, f.url, f.lang, f.name)),
  rememberStream: (mediaId, providerId, quality) =>
    done(commands.mediaRememberStream(mediaId, providerId, quality)),
  pickDownloadStream: (episodeId, streamId, remember) =>
    done(commands.mediaPickDownloadStream(episodeId, streamId, remember)),
  downloadSource: (mediaId) => cast(commands.mediaDownloadSource(mediaId)),
  forgetDownloadSource: (mediaId) => done(commands.mediaForgetDownloadSource(mediaId)),

  matchCandidates: (mediaId, providerId, query) =>
    cast(commands.mediaMatchCandidates(mediaId, providerId, query)),
  setMatch: (mediaId, providerId, url) => done(commands.mediaSetMatch(mediaId, providerId, url)),

  anilistCandidates: (mediaId, query) => cast(commands.mediaAnilistCandidates(mediaId, query)),
  linkAniList: (mediaId, anilistId, malId) => done(commands.mediaLinkAnilist(mediaId, anilistId, malId)),
  detectAnime: (mediaId) => cast(commands.mediaDetectAnime(mediaId)),
  moveToAnime: (mediaId) => done(commands.mediaMoveToAnime(mediaId)),
  watchChoices: (mediaId) => cast(commands.mediaWatchChoices(mediaId)),
  switchSource: (mediaId, key) => done(commands.mediaSwitchSource(mediaId, key)),
};
